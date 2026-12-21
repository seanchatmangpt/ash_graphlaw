# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.TwoStageLake do
  @moduledoc """
  Stage 1 bounded lake-to-kernel hydration and sealed write-forward flush for
  the Two-Stage Semantic Data Lake.

  Stage 2 (immutable SELECT-only QLever lake) emits packed 64-bit interned ID
  slices over bounded shared-memory ring frames. Stage 1 (`AshGraphLaw`) is
  strictly bounded to small working sets (`AshGraphLaw.Capability.Limits`):

    1. **Bounded Hydration (`hydrate_slice/2`)**: accepts a list of 64-bit
       unsigned interned IDs or a packed little-endian `uint64` binary frame,
       enforces the `max_slice_ids` and `max_slice_bytes` ceilings fail-closed,
       and canonically orders the slice for deterministic replay.
    2. **O* Policy Projection**: projects each interned ID through an explicit
       admission policy (`:policy` callback or allow/deny sets) into canonical
       N-Quad statements, refusing vacuous projections where nothing is admitted.
    3. **Dual-Digest Receipt Sealing**: seals the hydrated working set with
       both SHA-256 (`:crypto.hash(:sha256, ...)`) and SHA-512 ABI v2
       (`:crypto.hash(:sha512, ...)`, full 128-hex lowercase `sha512:`) over
       canonical sorted-key JSON (`AshGraphLaw.Evidence.canonical_json/1`),
       bound to an `AshGraphLaw.Model.Receipt`.
    4. **Sealed Write-Forward Flush (`emit_flush_batch/2`)**: verifies the
       hydrated working set's dual seals fail-closed and emits an immutable,
       content-addressed `FlushBatch` for Stage 2 bulk ingestion.
  """

  # Active digests use SHA-512 ABI v2 (full 128-hex lowercase `sha512:`).
  alias AshGraphLaw.Capability.Limits
  alias AshGraphLaw.Evidence
  alias AshGraphLaw.Model.Receipt

  @u64_max 0xFFFF_FFFF_FFFF_FFFF
  @default_max_slice_ids 65_536
  @hard_max_slice_ids Limits.hooks_max_state_quads()
  @default_max_slice_bytes Limits.max_request_bytes()
  @shm_frame_alignment 64

  defmodule HydratedWorkingSet do
    @moduledoc "Sealed Stage 1 working set hydrated from a bounded Stage 2 64-bit ID slice."

    @enforce_keys [
      :epoch,
      :source_graph,
      :policy_name,
      :input_ids,
      :admitted_ids,
      :rejected_ids,
      :nquads,
      :slice_sha256,
      :slice_sha512,
      :sha256_digest,
      :sha512_digest,
      :receipt,
      :standing
    ]
    defstruct [
      :epoch,
      :source_graph,
      :policy_name,
      :input_ids,
      :admitted_ids,
      :rejected_ids,
      :nquads,
      :slice_sha256,
      :slice_sha512,
      :sha256_digest,
      :sha512_digest,
      :receipt,
      :standing
    ]

    @type t :: %__MODULE__{
            epoch: non_neg_integer(),
            source_graph: String.t(),
            policy_name: String.t(),
            input_ids: [non_neg_integer()],
            admitted_ids: [non_neg_integer()],
            rejected_ids: [non_neg_integer()],
            nquads: String.t(),
            slice_sha256: String.t(),
            slice_sha512: String.t(),
            sha256_digest: String.t(),
            sha512_digest: String.t(),
            receipt: Receipt.t(),
            standing: :admitted
          }
  end

  defmodule FlushBatch do
    @moduledoc "Sealed write-forward flush batch emitted by Stage 1 for Stage 2 QLever ingestion."

    @enforce_keys [
      :batch_id,
      :epoch,
      :source_graph,
      :target_graph,
      :admitted_count,
      :nquads,
      :source_slice_sha256,
      :source_slice_sha512,
      :working_set_sha256,
      :working_set_sha512,
      :sha256_digest,
      :sha512_digest,
      :receipt,
      :standing
    ]
    defstruct [
      :batch_id,
      :epoch,
      :source_graph,
      :target_graph,
      :admitted_count,
      :nquads,
      :source_slice_sha256,
      :source_slice_sha512,
      :working_set_sha256,
      :working_set_sha512,
      :sha256_digest,
      :sha512_digest,
      :receipt,
      :standing
    ]

    @type t :: %__MODULE__{
            batch_id: String.t(),
            epoch: non_neg_integer(),
            source_graph: String.t(),
            target_graph: String.t(),
            admitted_count: pos_integer(),
            nquads: String.t(),
            source_slice_sha256: String.t(),
            source_slice_sha512: String.t(),
            working_set_sha256: String.t(),
            working_set_sha512: String.t(),
            sha256_digest: String.t(),
            sha512_digest: String.t(),
            receipt: Receipt.t(),
            standing: :sealed_for_flush
          }
  end

  @doc "Default maximum number of 64-bit interned IDs allowed in a single Stage 1 hydration slice."
  @spec default_max_slice_ids() :: pos_integer()
  def default_max_slice_ids, do: @default_max_slice_ids

  @doc "Hard Stage 1 ceiling on slice IDs (`AshGraphLaw.Capability.Limits.hooks_max_state_quads/0`)."
  @spec hard_max_slice_ids() :: pos_integer()
  def hard_max_slice_ids, do: @hard_max_slice_ids

  @doc "Default maximum byte size of a packed 64-bit ID slice (`AshGraphLaw.Capability.Limits.max_request_bytes/0`)."
  @spec default_max_slice_bytes() :: pos_integer()
  def default_max_slice_bytes, do: @default_max_slice_bytes

  @doc """
  Encodes a list of 64-bit unsigned interned IDs into a little-endian packed binary.

  Pass `align_64: true` to zero-pad the binary to a 64-byte boundary matching
  `arcus/internal/ringbuf/shm_ring.go` (`ShmDefaultFrameBytes = 64`).
  """
  @spec encode_id_frame([non_neg_integer()], keyword()) ::
          {:ok, binary()} | {:error, term()}
  def encode_id_frame(ids, opts \\ []) when is_list(ids) do
    align_64? = Keyword.get(opts, :align_64, false)

    with :ok <- validate_u64_list(ids) do
      packed =
        IO.iodata_to_binary(Enum.map(ids, fn id -> <<id::unsigned-little-size(64)>> end))

      if align_64? do
        rem_bytes = rem(byte_size(packed), @shm_frame_alignment)
        pad = if rem_bytes == 0, do: 0, else: @shm_frame_alignment - rem_bytes
        {:ok, packed <> :binary.copy(<<0>>, pad)}
      else
        {:ok, packed}
      end
    end
  end

  @doc """
  Decodes a packed little-endian 64-bit unsigned ID binary frame into a list of integers.

  Options:
    * `:require_64_byte_aligned` - when `true`, refuses binaries whose byte size
      is not a multiple of 64 bytes (default `false`).
    * `:drop_zero_padding` - when `true`, drops trailing `0` padding words
      (default `false`).
  """
  @spec decode_id_frame(binary(), keyword()) ::
          {:ok, [non_neg_integer()]} | {:error, term()}
  def decode_id_frame(bin, opts \\ []) when is_binary(bin) do
    require_aligned? = Keyword.get(opts, :require_64_byte_aligned, false)
    drop_zero_padding? = Keyword.get(opts, :drop_zero_padding, false)
    size = byte_size(bin)

    cond do
      size == 0 ->
        {:error, :empty_slice}

      rem(size, 8) != 0 ->
        {:error, {:unaligned_u64_frame, size}}

      require_aligned? and rem(size, @shm_frame_alignment) != 0 ->
        {:error, {:unaligned_64_byte_frame, size}}

      true ->
        ids = for <<id::unsigned-little-size(64) <- bin>>, do: id

        ids =
          if drop_zero_padding? do
            ids |> Enum.reverse() |> Enum.drop_while(&(&1 == 0)) |> Enum.reverse()
          else
            ids
          end

        {:ok, ids}
    end
  end

  @doc """
  Hydrates a bounded 64-bit interned ID slice from Stage 2 into a sealed Stage 1
  `HydratedWorkingSet`.

  Accepts either a list of 64-bit unsigned integers or a packed little-endian
  `uint64` binary frame.

  Options:
    * `:max_slice_ids` - maximum IDs permitted in this slice (default `65_536`,
      capped at `hard_max_slice_ids/0`).
    * `:max_slice_bytes` - maximum byte size of a binary slice (default `16 MiB`).
    * `:require_64_byte_aligned` - require 64-byte frame alignment for binary slices.
    * `:drop_zero_padding` - strip trailing zero words from padded binary frames.
    * `:epoch` - non-negative Stage 2 epoch number (default `0`).
    * `:source_graph` - Stage 2 source named graph IRI (default `"urn:qlever:lake:default"`).
    * `:policy_name` - name of the O* projection policy (default `"o_star_default"`).
    * `:policy` - `(non_neg_integer() -> {:admit, String.t() | [String.t()]} | :reject | {:reject, term()})`.
      If omitted, builds a default O* policy from `:allow_ids` / `:deny_ids` and `:source_graph`.
    * `:allow_ids` - optional `MapSet` or list of allowed IDs when `:policy` is not provided.
    * `:deny_ids` - optional `MapSet` or list of denied IDs when `:policy` is not provided.
    * `:authority` - authority label recorded in the receipt (default `"observe:stage1_hydrate"`).
    * `:revision` - revision string recorded in the receipt (default `"stage1-v1"`).
    * `:lease_id` - optional lease id recorded in the receipt.
  """
  @spec hydrate_slice([non_neg_integer()] | binary(), keyword()) ::
          {:ok, HydratedWorkingSet.t()} | {:error, term()}
  def hydrate_slice(slice, opts \\ []) do
    epoch = Keyword.get(opts, :epoch, 0)
    source_graph = opts |> Keyword.get(:source_graph, "urn:qlever:lake:default") |> normalize_graph_iri()
    policy_name = Keyword.get(opts, :policy_name, "o_star_default")
    authority = Keyword.get(opts, :authority, "observe:stage1_hydrate")
    revision = Keyword.get(opts, :revision, "stage1-v1")
    lease_id = Keyword.get(opts, :lease_id)

    with {:ok, max_ids} <- resolve_max_slice_ids(opts),
         {:ok, max_bytes} <- resolve_max_slice_bytes(opts),
         {:ok, raw_ids, packed_slice} <- normalize_slice_input(slice, max_ids, max_bytes, opts),
         :ok <- validate_epoch(epoch),
         {:ok, policy_fn} <- resolve_policy(opts, source_graph),
         {:ok, admitted_ids, rejected_ids, nquads} <- apply_o_star_policy(raw_ids, policy_fn) do
      slice_sha256 = sha256_hex(packed_slice)
      slice_sha512 = sha512_hex(packed_slice)

      plan_payload =
        Evidence.canonical_json(%{
          "op" => "stage1_hydrate",
          "epoch" => epoch,
          "source_graph" => source_graph,
          "policy_name" => policy_name,
          "slice_sha512" => slice_sha512
        })

      plan_sha512 = sha512_hex(plan_payload)
      subject_sha512 = sha512_hex(nquads)

      receipt = %Receipt{
        parent: "stage2:#{source_graph}@#{epoch}:#{slice_sha512}",
        child: "stage1:#{policy_name}@#{epoch}:#{subject_sha512}",
        step: "two_stage_lake:hydrate",
        authority: authority,
        revision: revision,
        added: length(admitted_ids),
        lease_id: lease_id,
        plan_blake3: plan_sha512,
        subject_blake3: subject_sha512,
        extra: %{
          "slice_sha256" => slice_sha256,
          "rejected_count" => length(rejected_ids)
        }
      }

      seal_payload =
        working_set_seal_payload(%{
          epoch: epoch,
          source_graph: source_graph,
          policy_name: policy_name,
          input_ids: raw_ids,
          admitted_ids: admitted_ids,
          rejected_ids: rejected_ids,
          nquads: nquads,
          slice_sha256: slice_sha256,
          slice_sha512: slice_sha512,
          receipt: receipt
        })

      working_set = %HydratedWorkingSet{
        epoch: epoch,
        source_graph: source_graph,
        policy_name: policy_name,
        input_ids: raw_ids,
        admitted_ids: admitted_ids,
        rejected_ids: rejected_ids,
        nquads: nquads,
        slice_sha256: slice_sha256,
        slice_sha512: slice_sha512,
        sha256_digest: sha256_hex(seal_payload),
        sha512_digest: sha512_hex(seal_payload),
        receipt: receipt,
        standing: :admitted
      }

      {:ok, working_set}
    end
  end

  @doc """
  Verifies both the SHA-256 and SHA-512 ABI v2 seals of a `HydratedWorkingSet`.
  """
  @spec verify_working_set(HydratedWorkingSet.t()) :: :ok | {:error, term()}
  def verify_working_set(%HydratedWorkingSet{} = ws) do
    seal_payload = working_set_seal_payload(ws)
    expected_sha256 = sha256_hex(seal_payload)
    expected_sha512 = sha512_hex(seal_payload)

    cond do
      ws.sha256_digest != expected_sha256 ->
        {:error, {:sha256_mismatch, expected: expected_sha256, got: ws.sha256_digest}}

      ws.sha512_digest != expected_sha512 ->
        {:error, {:sha512_mismatch, expected: expected_sha512, got: ws.sha512_digest}}

      true ->
        :ok
    end
  end

  @doc """
  Emits a sealed write-forward `FlushBatch` for Stage 2 QLever bulk ingestion
  from a verified `HydratedWorkingSet`.

  Fails closed if the working set's SHA-256 or SHA-512 seal does not verify.

  Options:
    * `:target_graph` - Stage 2 destination named graph IRI
      (default `"urn:qlever:lake:admitted:<epoch>"`).
    * `:authority` - authority label recorded in the flush receipt
      (default `"construct:stage1_flush"`).
    * `:revision` - revision string recorded in the flush receipt (default `"stage1-v1"`).
    * `:lease_id` - optional lease id (defaults to the working set receipt's `lease_id`).
  """
  @spec emit_flush_batch(HydratedWorkingSet.t(), keyword()) ::
          {:ok, FlushBatch.t()} | {:error, term()}
  def emit_flush_batch(%HydratedWorkingSet{} = ws, opts \\ []) do
    with :ok <- verify_working_set(ws) do
      target_graph =
        Keyword.get(opts, :target_graph, "urn:qlever:lake:admitted:#{ws.epoch}")

      authority = Keyword.get(opts, :authority, "construct:stage1_flush")
      revision = Keyword.get(opts, :revision, "stage1-v1")
      lease_id = Keyword.get(opts, :lease_id, ws.receipt.lease_id)

      plan_payload =
        Evidence.canonical_json(%{
          "op" => "stage1_flush",
          "epoch" => ws.epoch,
          "target_graph" => target_graph,
          "working_set_sha512" => ws.sha512_digest
        })

      plan_sha512 = sha512_hex(plan_payload)
      subject_sha512 = sha512_hex(ws.nquads)

      receipt = %Receipt{
        parent: ws.receipt.child,
        child: "stage2:#{target_graph}@#{ws.epoch}:#{subject_sha512}",
        step: "two_stage_lake:flush",
        authority: authority,
        revision: revision,
        added: length(ws.admitted_ids),
        lease_id: lease_id,
        plan_blake3: plan_sha512,
        subject_blake3: subject_sha512,
        extra: %{
          "working_set_sha256" => ws.sha256_digest,
          "working_set_sha512" => ws.sha512_digest
        }
      }

      seal_payload =
        flush_batch_seal_payload(%{
          epoch: ws.epoch,
          source_graph: ws.source_graph,
          target_graph: target_graph,
          admitted_count: length(ws.admitted_ids),
          nquads: ws.nquads,
          source_slice_sha256: ws.slice_sha256,
          source_slice_sha512: ws.slice_sha512,
          working_set_sha256: ws.sha256_digest,
          working_set_sha512: ws.sha512_digest,
          receipt: receipt
        })

      sha256_digest = sha256_hex(seal_payload)
      sha512_digest = sha512_hex(seal_payload)

      batch = %FlushBatch{
        batch_id: "flush-#{ws.epoch}-#{binary_part(sha512_digest, 0, 16)}",
        epoch: ws.epoch,
        source_graph: ws.source_graph,
        target_graph: target_graph,
        admitted_count: length(ws.admitted_ids),
        nquads: ws.nquads,
        source_slice_sha256: ws.slice_sha256,
        source_slice_sha512: ws.slice_sha512,
        working_set_sha256: ws.sha256_digest,
        working_set_sha512: ws.sha512_digest,
        sha256_digest: sha256_digest,
        sha512_digest: sha512_digest,
        receipt: receipt,
        standing: :sealed_for_flush
      }

      {:ok, batch}
    end
  end

  @doc """
  Verifies both the SHA-256 and SHA-512 ABI v2 seals of a `FlushBatch`.
  """
  @spec verify_flush_batch(FlushBatch.t()) :: :ok | {:error, term()}
  def verify_flush_batch(%FlushBatch{} = batch) do
    seal_payload = flush_batch_seal_payload(batch)
    expected_sha256 = sha256_hex(seal_payload)
    expected_sha512 = sha512_hex(seal_payload)

    cond do
      batch.sha256_digest != expected_sha256 ->
        {:error, {:sha256_mismatch, expected: expected_sha256, got: batch.sha256_digest}}

      batch.sha512_digest != expected_sha512 ->
        {:error, {:sha512_mismatch, expected: expected_sha512, got: batch.sha512_digest}}

      true ->
        :ok
    end
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp resolve_max_slice_ids(opts) do
    max_ids = Keyword.get(opts, :max_slice_ids, @default_max_slice_ids)

    cond do
      not is_integer(max_ids) or max_ids <= 0 ->
        {:error, {:invalid_max_slice_ids, max_ids}}

      max_ids > @hard_max_slice_ids ->
        {:error, {:max_slice_ids_exceeds_hard_limit, %{requested: max_ids, hard_limit: @hard_max_slice_ids}}}

      true ->
        {:ok, max_ids}
    end
  end

  defp resolve_max_slice_bytes(opts) do
    max_bytes = Keyword.get(opts, :max_slice_bytes, @default_max_slice_bytes)

    cond do
      not is_integer(max_bytes) or max_bytes <= 0 ->
        {:error, {:invalid_max_slice_bytes, max_bytes}}

      max_bytes > @default_max_slice_bytes ->
        {:error, {:max_slice_bytes_exceeds_hard_limit, %{requested: max_bytes, hard_limit: @default_max_slice_bytes}}}

      true ->
        {:ok, max_bytes}
    end
  end

  defp normalize_slice_input(bin, max_ids, max_bytes, opts) when is_binary(bin) do
    cond do
      byte_size(bin) > max_bytes ->
        {:error, {:slice_bytes_exceeded, %{bytes: byte_size(bin), max_bytes: max_bytes}}}

      true ->
        with {:ok, ids} <- decode_id_frame(bin, opts),
             {:ok, canonical_ids, packed} <- finalize_slice_ids(ids, max_ids, max_bytes) do
          {:ok, canonical_ids, packed}
        end
    end
  end

  defp normalize_slice_input(ids, max_ids, max_bytes, _opts) when is_list(ids) do
    with :ok <- validate_u64_list(ids),
         {:ok, canonical_ids, packed} <- finalize_slice_ids(ids, max_ids, max_bytes) do
      {:ok, canonical_ids, packed}
    end
  end

  defp normalize_slice_input(%{packed_ids: bin}, max_ids, max_bytes, opts) when is_binary(bin) do
    normalize_slice_input(bin, max_ids, max_bytes, opts)
  end

  defp normalize_slice_input(other, _max_ids, _max_bytes, _opts) do
    {:error, {:invalid_slice_input, other}}
  end

  defp normalize_graph_iri(iri) when is_binary(iri) do
    iri
    |> String.trim()
    |> String.trim_leading("<")
    |> String.trim_trailing(">")
  end

  defp finalize_slice_ids([], _max_ids, _max_bytes), do: {:error, :empty_slice}

  defp finalize_slice_ids(ids, max_ids, max_bytes) do
    count = length(ids)

    cond do
      count > max_ids ->
        {:error, {:slice_bound_exceeded, %{count: count, max_slice_ids: max_ids}}}

      count * 8 > max_bytes ->
        {:error, {:slice_bytes_exceeded, %{bytes: count * 8, max_bytes: max_bytes}}}

      true ->
        canonical_ids = ids |> Enum.uniq() |> Enum.sort()
        {:ok, packed} = encode_id_frame(canonical_ids)
        {:ok, canonical_ids, packed}
    end
  end

  defp validate_u64_list(ids) do
    case Enum.find(ids, fn id -> not (is_integer(id) and id >= 0 and id <= @u64_max) end) do
      nil -> :ok
      bad -> {:error, {:invalid_u64_id, bad}}
    end
  end

  defp validate_epoch(epoch) when is_integer(epoch) and epoch >= 0, do: :ok
  defp validate_epoch(other), do: {:error, {:invalid_epoch, other}}

  defp resolve_policy(opts, source_graph) do
    case Keyword.fetch(opts, :policy) do
      {:ok, fun} when is_function(fun, 1) ->
        {:ok, fun}

      {:ok, other} ->
        {:error, {:invalid_policy, other}}

      :error ->
        allow_set =
          case Keyword.get(opts, :allow_ids) do
            nil -> nil
            %MapSet{} = set -> set
            list when is_list(list) -> MapSet.new(list)
          end

        deny_set =
          case Keyword.get(opts, :deny_ids, []) do
            %MapSet{} = set -> set
            list when is_list(list) -> MapSet.new(list)
          end

        default_fun = fn id ->
          allowed? = is_nil(allow_set) or MapSet.member?(allow_set, id)
          denied? = MapSet.member?(deny_set, id)

          if allowed? and not denied? do
            {:admit, default_nquad(id, source_graph)}
          else
            :reject
          end
        end

        {:ok, default_fun}
    end
  end

  defp default_nquad(id, source_graph) do
    "<urn:graphlaw:id:#{id}> <urn:graphlaw:pred:hydratedFrom> <#{source_graph}> <#{source_graph}> ."
  end

  defp apply_o_star_policy(ids, policy_fn) do
    {admitted_ids, rejected_ids, quad_lines} =
      Enum.reduce(ids, {[], [], []}, fn id, {adm, rej, quads} ->
        case policy_fn.(id) do
          {:admit, line} when is_binary(line) ->
            {[id | adm], rej, [String.trim(line) | quads]}

          {:admit, lines} when is_list(lines) ->
            trimmed = Enum.map(lines, &String.trim/1)
            {[id | adm], rej, Enum.reverse(trimmed) ++ quads}

          :reject ->
            {adm, [id | rej], quads}

          {:reject, _reason} ->
            {adm, [id | rej], quads}
        end
      end)

    admitted_ids = Enum.reverse(admitted_ids)
    rejected_ids = Enum.reverse(rejected_ids)

    if admitted_ids == [] do
      {:error, {:o_star_vacuous, %{input_count: length(ids), rejected_count: length(rejected_ids)}}}
    else
      nquads =
        quad_lines
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.join("\n")
        |> Kernel.<>("\n")

      {:ok, admitted_ids, rejected_ids, nquads}
    end
  end

  defp working_set_seal_payload(ws) do
    Evidence.canonical_json(%{
      "kind" => "two_stage_lake_working_set",
      "epoch" => ws.epoch,
      "source_graph" => ws.source_graph,
      "policy_name" => ws.policy_name,
      "input_ids" => ws.input_ids,
      "admitted_ids" => ws.admitted_ids,
      "rejected_ids" => ws.rejected_ids,
      "nquads" => ws.nquads,
      "slice_sha256" => ws.slice_sha256,
      "slice_sha512" => ws.slice_sha512,
      "receipt" => Receipt.to_map(ws.receipt)
    })
  end

  defp flush_batch_seal_payload(batch) do
    Evidence.canonical_json(%{
      "kind" => "two_stage_lake_flush_batch",
      "epoch" => batch.epoch,
      "source_graph" => batch.source_graph,
      "target_graph" => batch.target_graph,
      "admitted_count" => batch.admitted_count,
      "nquads" => batch.nquads,
      "source_slice_sha256" => batch.source_slice_sha256,
      "source_slice_sha512" => batch.source_slice_sha512,
      "working_set_sha256" => batch.working_set_sha256,
      "working_set_sha512" => batch.working_set_sha512,
      "receipt" => Receipt.to_map(batch.receipt)
    })
  end

  defp sha256_hex(bin) when is_binary(bin) do
    :crypto.hash(:sha256, bin) |> Base.encode16(case: :lower)
  end

  defp sha512_hex(bin) when is_binary(bin) do
    "sha512:" <> (:crypto.hash(:sha512, bin) |> Base.encode16(case: :lower))
  end
end
