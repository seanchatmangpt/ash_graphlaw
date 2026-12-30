# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.CgapBridge do
  @moduledoc """
  Wire-contract bridge between `AshGraphLaw` and `~/cgap`.

  Implements pure, zero-process-state codecs and structural verifiers for five
  pinned `cgap` wire surfaces:

    * `pccf-verifier-wasm` — 736-byte PCCf hot-path envelope (64 B LE header +
      672 B Bulletproof) with stable `PCCF-R01` refusal on length mismatch.
    * `sha512_digest/1` — ABI v2 full 128-hex lowercase `sha512:` digest, and
      `16 MiB` GPU crossover / small-batch SIMD dispatch predicates.
    * `cgap-gate` — 128-byte `CgapFrameHeader` + embedded 80-byte
      `P28LicenseAttestation` penstock ingress verifier and A19 `CgapStatus`
      register (`CGAP_OK`, `CGAP_ERR_INVALID_MAGIC`, `CGAP_ERR_OABI_MISMATCH`,
      `CGAP_ERR_P28_SPOLIATION`).
    * `cgap-bn3` — 64-bit term-word `Sigil` codec (`0x00..=0x04`, refusing
      `0x05..=0xFF`) and 24-byte little-endian `BN3Statement` codec.
    * `cgap-bont` — `.oabi` v1 pack container (64-byte header + `slot_count` ×
      48-byte aligned records) with fail-closed loader checks.
  """

  import Bitwise

  # Note: active hashing has been migrated to OTP :crypto SHA-512 ABI v2.

  # ---------------------------------------------------------------------------
  # 1. pccf-verifier-wasm (736 B PCCf envelope)
  # ---------------------------------------------------------------------------

  @pccf_len 736
  @pccf_header_len 64
  @pccf_bulletproof_len 672
  @pccf_off_marking 0
  @pccf_off_aid 8
  @pccf_off_epoch_digest 24
  @pccf_off_epoch_gamma 56
  @pccf_off_bulletproof 64
  @pccf_magic "PCCF0001"
  @pccf_digest_domain "pccf-envelope-v1"
  @pccf_verifier_wasm_filename "pccf_verifier_wasm.wasm"

  @doc "Absolute path to the vendored `pccf_verifier_wasm.wasm` inside `:code.priv_dir(:ash_graphlaw)`."
  @spec pccf_verifier_wasm_path() :: String.t()
  def pccf_verifier_wasm_path do
    :ash_graphlaw
    |> :code.priv_dir()
    |> to_string()
    |> Path.join(@pccf_verifier_wasm_filename)
  end

  @doc """
  Loads and compiles the vendored `pccf_verifier_wasm.wasm` from `:code.priv_dir(:ash_graphlaw)`
  using `Wasmex`.
  """
  @spec load_pccf_verifier_wasm() :: {:ok, map()} | {:error, term()}
  def load_pccf_verifier_wasm do
    path = pccf_verifier_wasm_path()

    with :ok <- ensure_regular_file(path),
         {:ok, bytes} <- File.read(path),
         {:ok, store} <- Wasmex.Store.new(),
         {:ok, module} <- Wasmex.Module.compile(store, bytes) do
      {:ok,
       %{
         path: path,
         bytes: bytes,
         byte_size: byte_size(bytes),
         sha256: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower),
         sha512: "sha512:" <> (:crypto.hash(:sha512, bytes) |> Base.encode16(case: :lower)),
         store: store,
         module: module,
         imports: Wasmex.Module.imports(module),
         exports: Wasmex.Module.exports(module)
       }}
    end
  end

  defp ensure_regular_file(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular}} -> :ok
      {:ok, %File.Stat{type: :symlink}} -> {:error, {:symlink_rejected, path}}
      {:ok, %File.Stat{type: type}} -> {:error, {:non_regular_file, type, path}}
      {:error, _reason} = err -> err
    end
  end

  @doc "Exact PCCf hot-path envelope length in bytes (736)."
  @spec pccf_len() :: pos_integer()
  def pccf_len, do: @pccf_len

  @doc "PCCf header span in bytes (64)."
  @spec pccf_header_len() :: pos_integer()
  def pccf_header_len, do: @pccf_header_len

  @doc "PCCf Bulletproof span in bytes (672)."
  @spec pccf_bulletproof_len() :: pos_integer()
  def pccf_bulletproof_len, do: @pccf_bulletproof_len

  @doc "PCCf 736-byte envelope layout constants and field offsets."
  @spec pccf_constants() :: map()
  def pccf_constants do
    %{
      pccf_len: @pccf_len,
      pccf_header_len: @pccf_header_len,
      pccf_bulletproof_len: @pccf_bulletproof_len,
      off_marking: @pccf_off_marking,
      off_aid: @pccf_off_aid,
      off_epoch_digest: @pccf_off_epoch_digest,
      off_epoch_gamma: @pccf_off_epoch_gamma,
      off_bulletproof: @pccf_off_bulletproof
    }
  end

  @doc "Computes the canonical 32-byte SHA-256 digest over a 736-byte PCCf envelope (legacy 32-byte slot)."
  @spec compute_pccf_envelope_digest(<<_::5888>>) :: <<_::256>>
  def compute_pccf_envelope_digest(<<prefix::binary-size(24), _digest::binary-size(32), suffix::binary-size(680)>>) do
    :crypto.hash(:sha256, @pccf_digest_domain <> prefix <> suffix)
  end

  @doc """
  Seals a 736-byte PCCf envelope by writing `PCCF0001` into `epoch_gamma` (bytes 56..64)
  and the canonical 32-byte SHA-256 digest into `epoch_anchor_digest` (bytes 24..56).
  """
  @spec seal_pccf_envelope(binary()) ::
          {:ok, <<_::5888>>} | {:error, {:pccf_r01_bad_length, non_neg_integer(), String.t()}}
  def seal_pccf_envelope(
        <<prefix::binary-size(24), _digest::binary-size(32), _gamma::binary-size(8),
          bulletproof::binary-size(@pccf_bulletproof_len)>>
      ) do
    digest = :crypto.hash(:sha256, @pccf_digest_domain <> prefix <> @pccf_magic <> bulletproof)
    {:ok, <<prefix::binary, digest::binary, @pccf_magic::binary, bulletproof::binary>>}
  end

  def seal_pccf_envelope(bytes) when is_binary(bytes), do: pccf_bad_length_error(bytes)

  @doc """
  Verifies and parses a 736-byte PCCf hot-path envelope.

  Enforces exact 736-byte length (`PCCF-R01`), magic header `PCCF0001` at bytes
  56..64 (`PCCF-R02`), and canonical 32-byte SHA-256 digest at bytes 24..56 (`PCCF-R03`).
  """
  @spec verify_pccf_envelope(binary()) ::
          {:ok, map()}
          | {:error, {:pccf_r01_bad_length, non_neg_integer(), String.t()}}
          | {:error, {:pccf_r02_bad_magic, String.t()}}
          | {:error, {:pccf_r03_bad_digest, String.t()}}
  def verify_pccf_envelope(
        <<marking_le::unsigned-little-size(64), aid_slot::binary-size(16), epoch_anchor_digest::binary-size(32),
          epoch_gamma::binary-size(8), bulletproof::binary-size(@pccf_bulletproof_len)>> = frame
      ) do
    cond do
      epoch_gamma != @pccf_magic ->
        {:error, {:pccf_r02_bad_magic, "PCCF-R02 BadMagic"}}

      not :crypto.hash_equals(epoch_anchor_digest, compute_pccf_envelope_digest(frame)) ->
        {:error, {:pccf_r03_bad_digest, "PCCF-R03 BadDigest"}}

      true ->
        {:ok,
         %{
           marking_le: marking_le,
           aid_slot: aid_slot,
           epoch_anchor_digest: epoch_anchor_digest,
           epoch_gamma: epoch_gamma,
           bulletproof: bulletproof
         }}
    end
  end

  def verify_pccf_envelope(bytes) when is_binary(bytes), do: pccf_bad_length_error(bytes)

  defp pccf_bad_length_error(bytes) do
    got = byte_size(bytes)
    {:error, {:pccf_r01_bad_length, got, "PCCF-R01 BadLength got=#{got} want=#{@pccf_len}"}}
  end

  @doc """
  Encodes a PCCf envelope map into an exact 736-byte binary.
  """
  @spec encode_pccf_envelope(map()) :: {:ok, binary()} | {:error, term()}
  def encode_pccf_envelope(%{
        marking_le: marking_le,
        aid_slot: <<_::binary-size(16)>> = aid_slot,
        epoch_anchor_digest: <<_::binary-size(32)>> = epoch_anchor_digest,
        epoch_gamma: <<_::binary-size(8)>> = epoch_gamma,
        bulletproof: <<_::binary-size(@pccf_bulletproof_len)>> = bulletproof
      })
      when is_integer(marking_le) and marking_le >= 0 and marking_le <= 0xFFFF_FFFF_FFFF_FFFF do
    {:ok,
     <<marking_le::unsigned-little-size(64), aid_slot::binary, epoch_anchor_digest::binary, epoch_gamma::binary,
       bulletproof::binary>>}
  end

  def encode_pccf_envelope(_invalid), do: {:error, :invalid_pccf_fields}

  # ---------------------------------------------------------------------------
  # 1b. PccfV2 (768 B reconciled SHA-512 wire frame, 12 x 64 B cache lines)
  # ---------------------------------------------------------------------------

  @pccf_v2_len 768
  @pccf_v2_cache_line 64
  @pccf_v2_ladder_rungs 8
  @pccf_v2_ladder_len 512
  @pccf_v2_off_ladder 0x000
  @pccf_v2_off_header 0x200
  @pccf_v2_off_bounds 0x240
  @pccf_v2_off_deontic 0x280
  @pccf_v2_off_root_seal 0x2C0

  @pccf_v2_magic <<"PCCFV2", 0, 0>>
  @pccf_v2_version 2
  @pccf_v2_refusal_code 0xE607

  @pccf_v2_engine_commercial 0x01
  @pccf_v2_engine_charitable_direct 0x02

  @pccf_v2_receipt_phase0 0x01
  @pccf_v2_receipt_cnsa2_nss 0x02
  @pccf_v2_receipt_eu_nato_hybrid 0x03

  @pccf_v2_statutory_defined_mask 0x001F
  @pccf_v2_default_calver_ordinal 0x2612_2100

  @type pccf_v2_ladder_input :: binary() | [binary()]
  @type pccf_v2_policy_input :: binary() | map() | keyword()
  @type pccf_v2_refusal_reason ::
          :retired_736b_pccf
          | :bad_length
          | :bad_magic
          | :bad_version
          | :zero_root_seal
          | :bad_root_seal
          | :invalid_ladder
          | :zero_field
          | :bad_engine_profile
          | :bad_receipt_profile
          | :bad_statutory_flags
          | :conservation_mismatch
          | :bad_timing_window
          | :invalid_policy_opts
  @type pccf_v2_refusal :: {:error, {:refusal, 0xE607, pccf_v2_refusal_reason()}}

  @doc "Exact reconciled `PccfV2` wire-frame length in bytes (768)."
  @spec pccf_v2_len() :: 768
  def pccf_v2_len, do: @pccf_v2_len

  @doc "Reconciled 768-byte `PccfV2` cache-line layout constants matching `graphlaw/src/pccf.rs`."
  @spec pccf_v2_constants() :: map()
  def pccf_v2_constants do
    %{
      pccf_v2_len: @pccf_v2_len,
      cache_line_bytes: @pccf_v2_cache_line,
      ladder_rungs: @pccf_v2_ladder_rungs,
      ladder_len: @pccf_v2_ladder_len,
      off_ladder: @pccf_v2_off_ladder,
      off_header: @pccf_v2_off_header,
      off_bounds: @pccf_v2_off_bounds,
      off_deontic: @pccf_v2_off_deontic,
      off_root_seal: @pccf_v2_off_root_seal,
      magic: @pccf_v2_magic,
      version: @pccf_v2_version
    }
  end

  @doc """
  Builds and seals a 768-byte `PccfV2` SHA-512 envelope matching `graphlaw/src/pccf.rs`.

  Accepts either:
    * `seed_or_rungs` as a binary payload/seed (deriving an 8-rung SHA-512 ladder) or an
      8-element list of 64-byte chained SHA-512 rungs (`rung_n == SHA-512(rung_{n-1})`), and
    * `policy_or_opts` as a binary policy identifier, a keyword list, or a map of Line 8/9/10
      fields (`:policy`, `:engine_profile`, `:receipt_profile`, `:refusal_code`,
      `:statutory_flags`, `:oid_arc_tail`, `:calver_epoch_ordinal`, `:cron_tzdb_pin_prefix`,
      `:originated_cents`, `:settled_cents`, `:platform_fee_cents`, `:floor_haircut_cents`,
      `:admissible_deduction_cents`, `:carryforward_cents`, `:cwa_issued_epoch_sec`,
      `:return_cutoff_epoch_sec`, `:p28_sil_lease_id`, `:odrl_policy_oid_hash`).

  Writes magic `PCCFV2\\0\\0` at `0x200..0x208`, `version = 2` (u16 LE) at `0x208..0x20A`,
  and the 64-byte `SHA-512(0x000..0x2C0)` root seal at `0x2C0..0x300`.
  """
  @spec seal_pccf_v2(pccf_v2_ladder_input(), pccf_v2_policy_input()) ::
          {:ok, <<_::6144>>} | pccf_v2_refusal()
  def seal_pccf_v2(seed_or_rungs, policy_or_opts \\ %{}) do
    with {:ok, ladder} <- build_pccf_v2_ladder(seed_or_rungs),
         {:ok, fields} <- normalize_pccf_v2_opts(policy_or_opts) do
      line8 = encode_pccf_v2_line8(fields)
      line9 = encode_pccf_v2_line9(fields)
      line10 = encode_pccf_v2_line10(fields)
      body =
        <<ladder::binary-size(@pccf_v2_ladder_len), line8::binary-size(64), line9::binary-size(64),
          line10::binary-size(64)>>

      root_seal = :crypto.hash(:sha512, body)
      {:ok, <<body::binary-size(@pccf_v2_off_root_seal), root_seal::binary-size(64)>>}
    end
  end

  @doc """
  Verifies a 768-byte `PccfV2` envelope (`PCCFV2\\0\\0`, `version = 2`, 8-rung SHA-512 ladder,
  Line 8/9/10 invariants, and `0x2C0..0x300` SHA-512 root seal).

  Refuses retired 736-byte frames with `{:error, {:refusal, 0xE607, :retired_736b_pccf}}`
  and any malformed, corrupted, or tampered frame with `{:error, {:refusal, 0xE607, reason}}`.
  """
  @spec verify_pccf_v2(term()) :: {:ok, map()} | pccf_v2_refusal()
  def verify_pccf_v2(bytes) when is_binary(bytes) and byte_size(bytes) == @pccf_len do
    {:error, {:refusal, @pccf_v2_refusal_code, :retired_736b_pccf}}
  end

  def verify_pccf_v2(
        <<ladder::binary-size(@pccf_v2_ladder_len), magic::binary-size(8), version::unsigned-little-size(16),
          engine_profile::unsigned-size(8), receipt_profile::unsigned-size(8), refusal_code::unsigned-little-size(16),
          statutory_flags::unsigned-little-size(16), oid_arc_tail::binary-size(16),
          calver_epoch_ordinal::unsigned-little-size(64), cron_tzdb_pin_prefix::binary-size(24),
          originated_cents::unsigned-little-size(128), settled_cents::unsigned-little-size(128),
          platform_fee_cents::unsigned-little-size(64), floor_haircut_cents::unsigned-little-size(64),
          admissible_deduction_cents::unsigned-little-size(64), carryforward_cents::unsigned-little-size(64),
          cwa_issued_epoch_sec::signed-little-size(64), return_cutoff_epoch_sec::signed-little-size(64),
          p28_sil_lease_id::binary-size(16), odrl_policy_oid_hash::binary-size(32),
          root_seal::binary-size(64)>> = frame
      ) do
    body = binary_part(frame, 0, @pccf_v2_off_root_seal)
    rungs = for <<rung::binary-size(64) <- ladder>>, do: rung

    with :ok <- check_pccf_v2_identity(magic, version),
         :ok <- check_pccf_v2_root_seal(body, root_seal),
         :ok <- check_pccf_v2_ladder(rungs),
         :ok <- check_pccf_v2_nonzero_fields(oid_arc_tail, p28_sil_lease_id, odrl_policy_oid_hash),
         :ok <- check_pccf_v2_profiles(engine_profile, receipt_profile, statutory_flags),
         :ok <-
           check_pccf_v2_conservation(
             originated_cents,
             settled_cents,
             platform_fee_cents,
             floor_haircut_cents,
             admissible_deduction_cents,
             carryforward_cents
           ),
         :ok <- check_pccf_v2_timing(cwa_issued_epoch_sec, return_cutoff_epoch_sec) do
      {:ok,
       %{
         byte_length: @pccf_v2_len,
         magic: magic,
         version: version,
         ladder: rungs,
         engine_profile: engine_profile,
         receipt_profile: receipt_profile,
         refusal_code: refusal_code,
         statutory_flags: statutory_flags,
         oid_arc_tail: oid_arc_tail,
         calver_epoch_ordinal: calver_epoch_ordinal,
         cron_tzdb_pin_prefix: cron_tzdb_pin_prefix,
         originated_cents: originated_cents,
         settled_cents: settled_cents,
         platform_fee_cents: platform_fee_cents,
         floor_haircut_cents: floor_haircut_cents,
         admissible_deduction_cents: admissible_deduction_cents,
         carryforward_cents: carryforward_cents,
         cwa_issued_epoch_sec: cwa_issued_epoch_sec,
         return_cutoff_epoch_sec: return_cutoff_epoch_sec,
         p28_sil_lease_id: p28_sil_lease_id,
         odrl_policy_oid_hash: odrl_policy_oid_hash,
         root_seal: root_seal
       }}
    end
  end

  def verify_pccf_v2(_other) do
    {:error, {:refusal, @pccf_v2_refusal_code, :bad_length}}
  end

  defp build_pccf_v2_ladder(seed) when is_binary(seed) do
    rung0 = :crypto.hash(:sha512, seed)
    rest = Enum.scan(1..(@pccf_v2_ladder_rungs - 1), rung0, fn _idx, prev -> :crypto.hash(:sha512, prev) end)
    {:ok, IO.iodata_to_binary([rung0 | rest])}
  end

  defp build_pccf_v2_ladder(rungs) when is_list(rungs) and length(rungs) == @pccf_v2_ladder_rungs do
    if Enum.all?(rungs, &(is_binary(&1) and byte_size(&1) == 64)) and pccf_v2_ladder_chained?(rungs) do
      {:ok, IO.iodata_to_binary(rungs)}
    else
      {:error, {:refusal, @pccf_v2_refusal_code, :invalid_ladder}}
    end
  end

  defp build_pccf_v2_ladder(_other), do: {:error, {:refusal, @pccf_v2_refusal_code, :invalid_ladder}}

  defp pccf_v2_ladder_chained?([rung0 | _] = rungs) when length(rungs) == @pccf_v2_ladder_rungs do
    rung0 != <<0::512>> and
      rungs
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.all?(fn [prev, next] -> :crypto.hash_equals(:crypto.hash(:sha512, prev), next) end)
  end

  defp pccf_v2_ladder_chained?(_), do: false

  defp normalize_pccf_v2_opts(policy) when is_binary(policy), do: normalize_pccf_v2_opts(%{policy: policy})

  defp normalize_pccf_v2_opts(opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      normalize_pccf_v2_opts(Map.new(opts))
    else
      {:error, {:refusal, @pccf_v2_refusal_code, :invalid_policy_opts}}
    end
  end

  defp normalize_pccf_v2_opts(opts) when is_map(opts) do
    policy_bin = Map.get(opts, :policy, "")
    engine_profile = Map.get(opts, :engine_profile, @pccf_v2_engine_charitable_direct)
    receipt_profile = Map.get(opts, :receipt_profile, @pccf_v2_receipt_phase0)
    refusal_code = Map.get(opts, :refusal_code, 0)
    statutory_flags = Map.get(opts, :statutory_flags, 0)
    calver_epoch_ordinal = Map.get(opts, :calver_epoch_ordinal, @pccf_v2_default_calver_ordinal)
    cron_raw = Map.get(opts, :cron_tzdb_pin_prefix, "UTC")

    {originated_cents, settled_cents} = resolve_line9_defaults(opts)
    platform_fee_cents = Map.get(opts, :platform_fee_cents, 0)
    floor_haircut_cents = Map.get(opts, :floor_haircut_cents, 0)
    admissible_deduction_cents = Map.get(opts, :admissible_deduction_cents, 0)
    carryforward_cents = Map.get(opts, :carryforward_cents, 0)

    cwa_issued = Map.get(opts, :cwa_issued_epoch_sec, 0)
    return_cutoff = Map.get(opts, :return_cutoff_epoch_sec, 0)

    with :ok <- check_bool_opt(is_binary(policy_bin), :invalid_policy_opts),
         :ok <- check_pccf_v2_profiles(engine_profile, receipt_profile, statutory_flags),
         :ok <-
           check_bool_opt(
             is_integer(refusal_code) and refusal_code >= 0 and refusal_code <= 0xFFFF,
             :invalid_policy_opts
           ),
         :ok <-
           check_bool_opt(
             is_integer(calver_epoch_ordinal) and calver_epoch_ordinal >= 0 and
               calver_epoch_ordinal <= 0xFFFF_FFFF_FFFF_FFFF,
             :invalid_policy_opts
           ),
         {:ok, cron_tzdb_pin_prefix} <- pad_fixed_binary(cron_raw, 24),
         {:ok, oid_arc_tail} <-
           resolve_fixed_bytes(Map.get(opts, :oid_arc_tail), 16, fn ->
             binary_part(:crypto.hash(:sha512, "oid:" <> policy_bin), 0, 16)
           end),
         {:ok, p28_sil_lease_id} <-
           resolve_lease_id(Map.get(opts, :p28_sil_lease_id), policy_bin),
         {:ok, odrl_policy_oid_hash} <-
           resolve_fixed_bytes(Map.get(opts, :odrl_policy_oid_hash), 32, fn ->
             binary_part(:crypto.hash(:sha512, policy_bin), 0, 32)
           end),
         :ok <- check_pccf_v2_nonzero_fields(oid_arc_tail, p28_sil_lease_id, odrl_policy_oid_hash),
         :ok <-
           check_pccf_v2_conservation(
             originated_cents,
             settled_cents,
             platform_fee_cents,
             floor_haircut_cents,
             admissible_deduction_cents,
             carryforward_cents
           ),
         :ok <- check_pccf_v2_timing(cwa_issued, return_cutoff) do
      {:ok,
       %{
         engine_profile: engine_profile,
         receipt_profile: receipt_profile,
         refusal_code: refusal_code,
         statutory_flags: statutory_flags,
         oid_arc_tail: oid_arc_tail,
         calver_epoch_ordinal: calver_epoch_ordinal,
         cron_tzdb_pin_prefix: cron_tzdb_pin_prefix,
         originated_cents: originated_cents,
         settled_cents: settled_cents,
         platform_fee_cents: platform_fee_cents,
         floor_haircut_cents: floor_haircut_cents,
         admissible_deduction_cents: admissible_deduction_cents,
         carryforward_cents: carryforward_cents,
         cwa_issued_epoch_sec: cwa_issued,
         return_cutoff_epoch_sec: return_cutoff,
         p28_sil_lease_id: p28_sil_lease_id,
         odrl_policy_oid_hash: odrl_policy_oid_hash
       }}
    end
  end

  defp normalize_pccf_v2_opts(_other), do: {:error, {:refusal, @pccf_v2_refusal_code, :invalid_policy_opts}}

  defp check_bool_opt(true, _reason), do: :ok
  defp check_bool_opt(false, reason), do: {:error, {:refusal, @pccf_v2_refusal_code, reason}}

  defp resolve_line9_defaults(opts) do
    has_any_line9? =
      Enum.any?(
        [
          :originated_cents,
          :settled_cents,
          :platform_fee_cents,
          :floor_haircut_cents,
          :admissible_deduction_cents,
          :carryforward_cents
        ],
        &Map.has_key?(opts, &1)
      )

    if has_any_line9? do
      {Map.get(opts, :originated_cents, 0), Map.get(opts, :settled_cents, 0)}
    else
      {1, 1}
    end
  end

  defp pad_fixed_binary(bin, len) when is_binary(bin) and byte_size(bin) <= len do
    {:ok, bin <> :binary.copy(<<0>>, len - byte_size(bin))}
  end

  defp pad_fixed_binary(_, _), do: {:error, {:refusal, @pccf_v2_refusal_code, :invalid_policy_opts}}

  defp resolve_fixed_bytes(nil, _len, default_fun), do: {:ok, default_fun.()}

  defp resolve_fixed_bytes(bin, len, _default_fun) when is_binary(bin) and byte_size(bin) == len do
    {:ok, bin}
  end

  defp resolve_fixed_bytes(_, _, _), do: {:error, {:refusal, @pccf_v2_refusal_code, :invalid_policy_opts}}

  defp resolve_lease_id(nil, policy_bin) do
    {:ok, binary_part(:crypto.hash(:sha512, "lease:" <> policy_bin), 0, 16)}
  end

  defp resolve_lease_id(id, _policy_bin)
       when is_integer(id) and id >= 0 and id <= 0xFFFF_FFFF_FFFF_FFFF_FFFF_FFFF_FFFF_FFFF do
    {:ok, <<id::unsigned-little-size(128)>>}
  end

  defp resolve_lease_id(id, _policy_bin) when is_binary(id) and byte_size(id) == 16, do: {:ok, id}
  defp resolve_lease_id(_, _), do: {:error, {:refusal, @pccf_v2_refusal_code, :invalid_policy_opts}}

  defp encode_pccf_v2_line8(f) do
    <<@pccf_v2_magic::binary, @pccf_v2_version::unsigned-little-size(16),
      f.engine_profile::unsigned-size(8), f.receipt_profile::unsigned-size(8),
      f.refusal_code::unsigned-little-size(16), f.statutory_flags::unsigned-little-size(16),
      f.oid_arc_tail::binary-size(16), f.calver_epoch_ordinal::unsigned-little-size(64),
      f.cron_tzdb_pin_prefix::binary-size(24)>>
  end

  defp encode_pccf_v2_line9(f) do
    <<f.originated_cents::unsigned-little-size(128), f.settled_cents::unsigned-little-size(128),
      f.platform_fee_cents::unsigned-little-size(64), f.floor_haircut_cents::unsigned-little-size(64),
      f.admissible_deduction_cents::unsigned-little-size(64), f.carryforward_cents::unsigned-little-size(64)>>
  end

  defp encode_pccf_v2_line10(f) do
    <<f.cwa_issued_epoch_sec::signed-little-size(64), f.return_cutoff_epoch_sec::signed-little-size(64),
      f.p28_sil_lease_id::binary-size(16), f.odrl_policy_oid_hash::binary-size(32)>>
  end

  defp check_pccf_v2_identity(@pccf_v2_magic, @pccf_v2_version), do: :ok
  defp check_pccf_v2_identity(magic, _version) when magic != @pccf_v2_magic, do: {:error, {:refusal, 0xE607, :bad_magic}}
  defp check_pccf_v2_identity(_magic, _version), do: {:error, {:refusal, 0xE607, :bad_version}}

  defp check_pccf_v2_root_seal(_body, <<0::512>>), do: {:error, {:refusal, 0xE607, :zero_root_seal}}

  defp check_pccf_v2_root_seal(body, root_seal) do
    if :crypto.hash_equals(:crypto.hash(:sha512, body), root_seal) do
      :ok
    else
      {:error, {:refusal, @pccf_v2_refusal_code, :bad_root_seal}}
    end
  end

  defp check_pccf_v2_ladder(rungs) do
    if pccf_v2_ladder_chained?(rungs) do
      :ok
    else
      {:error, {:refusal, @pccf_v2_refusal_code, :invalid_ladder}}
    end
  end

  defp check_pccf_v2_nonzero_fields(oid_arc_tail, p28_sil_lease_id, odrl_policy_oid_hash) do
    if oid_arc_tail == <<0::128>> or p28_sil_lease_id == <<0::128>> or
         odrl_policy_oid_hash == <<0::256>> do
      {:error, {:refusal, @pccf_v2_refusal_code, :zero_field}}
    else
      :ok
    end
  end

  defp check_pccf_v2_profiles(engine_profile, receipt_profile, statutory_flags) do
    cond do
      engine_profile not in [@pccf_v2_engine_commercial, @pccf_v2_engine_charitable_direct] ->
        {:error, {:refusal, @pccf_v2_refusal_code, :bad_engine_profile}}

      receipt_profile not in [
        @pccf_v2_receipt_phase0,
        @pccf_v2_receipt_cnsa2_nss,
        @pccf_v2_receipt_eu_nato_hybrid
      ] ->
        {:error, {:refusal, @pccf_v2_refusal_code, :bad_receipt_profile}}

      not is_integer(statutory_flags) or statutory_flags < 0 or
          (statutory_flags &&& bnot(@pccf_v2_statutory_defined_mask)) != 0 ->
        {:error, {:refusal, @pccf_v2_refusal_code, :bad_statutory_flags}}

      true ->
        :ok
    end
  end

  defp check_pccf_v2_conservation(orig, settled, fee, haircut, deduction, carry)
       when is_integer(orig) and orig > 0 and is_integer(settled) and settled >= 0 and
              is_integer(fee) and fee >= 0 and is_integer(haircut) and haircut >= 0 and
              is_integer(deduction) and deduction >= 0 and is_integer(carry) and carry >= 0 do
    if settled + fee + haircut + deduction + carry == orig do
      :ok
    else
      {:error, {:refusal, @pccf_v2_refusal_code, :conservation_mismatch}}
    end
  end

  defp check_pccf_v2_conservation(_, _, _, _, _, _) do
    {:error, {:refusal, @pccf_v2_refusal_code, :conservation_mismatch}}
  end

  defp check_pccf_v2_timing(cwa_issued, return_cutoff)
       when is_integer(cwa_issued) and is_integer(return_cutoff) and
              cwa_issued >= -0x8000_0000_0000_0000 and cwa_issued <= 0x7FFF_FFFF_FFFF_FFFF and
              return_cutoff >= -0x8000_0000_0000_0000 and return_cutoff <= 0x7FFF_FFFF_FFFF_FFFF and
              return_cutoff >= cwa_issued do
    :ok
  end

  defp check_pccf_v2_timing(_, _) do
    {:error, {:refusal, @pccf_v2_refusal_code, :bad_timing_window}}
  end

  # ---------------------------------------------------------------------------
  # 2. ABI v2 SHA-512 digest + dispatch boundary
  # ---------------------------------------------------------------------------

  @sha512_chunk_len 1024
  @gpu_crossover_bytes 16 * 1024 * 1024
  @sha512_prefix "sha512:"
  @sha512_prefixed_len 135

  @doc "GPU dispatch crossover threshold in bytes (16 MiB)."
  @spec sha512_gpu_crossover_bytes() :: pos_integer()
  def sha512_gpu_crossover_bytes, do: @gpu_crossover_bytes

  @doc "Returns `true` when `payload_len >= 16 MiB` (GPU crossover threshold)."
  @spec should_dispatch_gpu?(non_neg_integer()) :: boolean()
  def should_dispatch_gpu?(payload_len) when is_integer(payload_len) and payload_len >= 0 do
    payload_len >= @gpu_crossover_bytes
  end

  @doc "Returns `true` for 4..=64 whole 1 KiB chunks with chunk count divisible by 4."
  @spec small_batch_eligible?(non_neg_integer()) :: boolean()
  def small_batch_eligible?(len) when is_integer(len) and len >= 0 do
    len >= 4 * @sha512_chunk_len and
      len <= 64 * @sha512_chunk_len and
      rem(len, @sha512_chunk_len) == 0 and
      rem(div(len, @sha512_chunk_len), 4) == 0
  end

  @doc "Computes the ABI v2 full 128-hex lowercase `sha512:` digest of `data`."
  @spec sha512_digest(binary()) :: String.t()
  def sha512_digest(data) when is_binary(data) do
    "sha512:" <> (:crypto.hash(:sha512, data) |> Base.encode16(case: :lower))
  end

  @doc "Validates a full 128-hex lowercase `sha512:` ABI v2 digest, failing closed with `0xE820`."
  @spec validate_sha512_digest(term()) :: :ok | {:error, {:refusal, 0xE820, String.t()}}
  def validate_sha512_digest(digest) do
    cond do
      not is_binary(digest) or not String.starts_with?(digest, @sha512_prefix) ->
        {:error, {:refusal, 0xE820, "digest must start with sha512: (ABI v2)"}}

      byte_size(digest) != @sha512_prefixed_len ->
        {:error, {:refusal, 0xE820, "digest must be 128 lowercase hex characters after sha512:"}}

      true ->
        <<"sha512:", hex::binary-size(128)>> = digest

        if Enum.all?(:binary.bin_to_list(hex), fn c ->
             (c >= ?0 and c <= ?9) or (c >= ?a and c <= ?f)
           end) do
          AshGraphLaw.DigestV2.validate_sha512_prefixed(digest)
        else
          {:error, {:refusal, 0xE820, "digest must be 128 lowercase hex characters after sha512:"}}
        end
    end
  end

  @doc "Verifies `data` against a full 128-hex lowercase `sha512:` ABI v2 digest, failing closed with `0xE820`."
  @spec verify_sha512_digest(term(), term()) :: :ok | {:error, {:refusal, 0xE820, String.t() | atom()}}
  def verify_sha512_digest(data, expected_digest) do
    with :ok <- AshGraphLaw.DigestV2.validate_sha512_prefixed(expected_digest) do
      AshGraphLaw.DigestV2.verify_digest(data, expected_digest)
    end
  end

  @doc """
  Verifies an ABI v2 digest token via `AshGraphLaw.DigestV2` (`sha512:<128 lowercase hex>` or
  `ni:///sha-512;<86 base64url>`).

  Refuses 64-hex `sha512:`, legacy 32-byte algorithm prefixes, non-binary tokens (such as
  `:sha256`), uppercase hex, or all-zero digests with `{:error, {:refusal, 0xE820, reason}}`.
  """
  @spec verify_digest_v2(term()) :: :ok | {:error, {:refusal, 0xE820, String.t()}}
  def verify_digest_v2("ni:///sha-512;" <> _ = uri) do
    AshGraphLaw.DigestV2.validate_ni_sha512(uri)
  end

  def verify_digest_v2(digest) do
    AshGraphLaw.DigestV2.validate_sha512_prefixed(digest)
  end

  # ---------------------------------------------------------------------------
  # 3. cgap-gate (128 B CgapFrameHeader + 80 B P28LicenseAttestation)
  # ---------------------------------------------------------------------------

  @gate_header_len 128
  @gate_magic "CGAP"
  @gate_version 1
  @gate_flags_reserved_mask 0xF0

  @p28_magic "P28S"
  @p28_version 1
  @p28_safe_harbor_ceiling_cents 5_000_000_000
  @p28_flag_root 0x0001
  @p28_flag_derivative 0x0002
  @p28_flag_transpiled 0x0004
  @p28_flags_reserved_mask 0xFFF8
  @p28_lineage_mask 0x0007
  @p28_license_urn "urn:avec:license:p28-sil:v2.1.0-sovereign"

  @cgap_ok 0x0000_0000
  @cgap_err_invalid_magic 0x4347_0001
  @cgap_err_oabi_mismatch 0x4347_0002
  @cgap_err_p28_spoliation 0x5032_38FF

  @doc "Frozen A19 `CgapStatus` register map."
  @spec cgap_status_codes() :: map()
  def cgap_status_codes do
    %{
      ok: @cgap_ok,
      invalid_magic: @cgap_err_invalid_magic,
      oabi_mismatch: @cgap_err_oabi_mismatch,
      p28_spoliation: @cgap_err_p28_spoliation
    }
  end

  @doc "Canonical P28 license instrument URN."
  @spec p28_license_urn() :: String.t()
  def p28_license_urn, do: @p28_license_urn

  @doc """
  Encodes a 128-byte `CgapFrameHeader` + payload binary for `cgap-gate` ingress.
  """
  @spec encode_gate_frame(binary(), keyword()) :: binary()
  def encode_gate_frame(payload, opts \\ []) when is_binary(payload) do
    flags = Keyword.get(opts, :flags, 0x04)
    digest = Keyword.get(opts, :oabi_digest, :crypto.hash(:sha256, payload))
    att_flags = Keyword.get(opts, :attestation_flags, @p28_flag_root)
    ceiling = Keyword.get(opts, :safe_harbor_ceiling_cents, @p28_safe_harbor_ceiling_cents)
    att_digest = Keyword.get(opts, :attestation_digest, digest)
    upstream = Keyword.get(opts, :upstream_receipt, <<0::256>>)

    <<@gate_magic::binary, @gate_version::unsigned-size(8), flags::unsigned-size(8), 0::16,
      byte_size(payload)::unsigned-little-size(64), digest::binary-size(32), @p28_magic::binary,
      @p28_version::unsigned-little-size(16), att_flags::unsigned-little-size(16), ceiling::unsigned-little-size(64),
      att_digest::binary-size(32), upstream::binary-size(32), payload::binary>>
  end

  @doc """
  Runs the normative `cgap-gate` penstock ingress check chain on a raw frame.

  Returns `{:ok, frame_view}` with `status: 0x0000_0000` (`CGAP_OK`) or
  `{:error, {status_code, reason}}` using the exact A19 `CgapStatus` codes.
  """
  @spec admit_gate_frame(binary()) :: {:ok, map()} | {:error, {non_neg_integer(), atom()}}
  def admit_gate_frame(frame) when is_binary(frame) and byte_size(frame) < @gate_header_len do
    {:error, {@cgap_err_invalid_magic, :truncated_header}}
  end

  def admit_gate_frame(
        <<magic::binary-size(4), version::unsigned-size(8), flags::unsigned-size(8), _reserved::binary-size(2),
          payload_len::unsigned-little-size(64), oabi_digest::binary-size(32), p28_magic::binary-size(4),
          p28_version::unsigned-little-size(16), att_flags::unsigned-little-size(16),
          ceiling_cents::unsigned-little-size(64), att_digest::binary-size(32), upstream_receipt::binary-size(32),
          payload::binary>>
      ) do
    cond do
      magic != @gate_magic or version != @gate_version ->
        {:error, {@cgap_err_invalid_magic, :invalid_magic_or_version}}

      byte_size(payload) != payload_len ->
        {:error, {@cgap_err_oabi_mismatch, :payload_length_mismatch}}

      not valid_p28_attestation?(p28_magic, p28_version, att_flags, ceiling_cents, upstream_receipt) ->
        {:error, {@cgap_err_p28_spoliation, :p28_spoliation}}

      not :crypto.hash_equals(:crypto.hash(:sha256, payload), oabi_digest) ->
        {:error, {@cgap_err_oabi_mismatch, :oabi_digest_mismatch}}

      true ->
        {:ok,
         %{
           status: @cgap_ok,
           flags: flags,
           escalated: (flags &&& @gate_flags_reserved_mask) != 0,
           payload_byte_len: payload_len,
           oabi_digest: oabi_digest,
           attestation: %{
             version: p28_version,
             flags: att_flags,
             safe_harbor_ceiling_cents: ceiling_cents,
             digest: att_digest,
             upstream_receipt: upstream_receipt,
             urn: @p28_license_urn
           },
           payload: payload
         }}
    end
  end

  defp valid_p28_attestation?(magic, version, att_flags, ceiling_cents, upstream_receipt) do
    lineage_bits = att_flags &&& @p28_lineage_mask
    one_lineage_bit? = lineage_bits in [@p28_flag_root, @p28_flag_derivative, @p28_flag_transpiled]
    zero_upstream? = upstream_receipt == <<0::256>>

    lineage_receipt_ok? =
      cond do
        lineage_bits == @p28_flag_root -> zero_upstream?
        lineage_bits == @p28_flag_derivative -> not zero_upstream?
        true -> true
      end

    magic == @p28_magic and
      version == @p28_version and
      (att_flags &&& @p28_flags_reserved_mask) == 0 and
      one_lineage_bit? and
      ceiling_cents <= @p28_safe_harbor_ceiling_cents and
      lineage_receipt_ok?
  end

  # ---------------------------------------------------------------------------
  # 4. cgap-bn3 (Sigil term-word ABI + 24 B BN3Statement)
  # ---------------------------------------------------------------------------

  @bn3_sigil_shift 56
  @bn3_payload_mask 0x00FF_FFFF_FFFF_FFFF
  @bn3_statement_size 24
  @bn3_register_count 256

  @sigil_to_code %{
    slot_const: 0x00,
    var_uni: 0x01,
    var_exi: 0x02,
    formula_ref: 0x03,
    builtin_op: 0x04
  }

  @code_to_sigil %{
    0x00 => :slot_const,
    0x01 => :var_uni,
    0x02 => :var_exi,
    0x03 => :formula_ref,
    0x04 => :builtin_op
  }

  @doc "Frozen `BN3Statement` size in bytes (24)."
  @spec bn3_statement_size() :: pos_integer()
  def bn3_statement_size, do: @bn3_statement_size

  @doc "Encodes a `{sigil, payload}` pair into a 64-bit BN3 term word."
  @spec encode_bn3_term(atom(), non_neg_integer()) :: {:ok, non_neg_integer()} | {:error, term()}
  def encode_bn3_term(sigil, payload) when is_integer(payload) and payload >= 0 do
    case Map.fetch(@sigil_to_code, sigil) do
      :error ->
        {:error, {:unknown_sigil, sigil}}

      {:ok, _code} when payload > @bn3_payload_mask ->
        {:error, :payload_overflow}

      {:ok, _code} when sigil in [:var_uni, :var_exi] and payload >= @bn3_register_count ->
        {:error, {:register_overflow, payload}}

      {:ok, code} ->
        {:ok, code <<< @bn3_sigil_shift ||| payload}
    end
  end

  @doc "Decodes a 64-bit BN3 term word, refusing reserved sigil codes `0x05..=0xFF`."
  @spec decode_bn3_term(non_neg_integer()) ::
          {:ok, {atom(), non_neg_integer()}} | {:error, {:unknown_sigil, non_neg_integer()}}
  def decode_bn3_term(word) when is_integer(word) and word >= 0 and word <= 0xFFFF_FFFF_FFFF_FFFF do
    code = word >>> @bn3_sigil_shift
    payload = word &&& @bn3_payload_mask

    case Map.fetch(@code_to_sigil, code) do
      {:ok, sigil} -> {:ok, {sigil, payload}}
      :error -> {:error, {:unknown_sigil, code}}
    end
  end

  @doc "Encodes a 3-term `BN3Statement` into 24 little-endian bytes, banning `formula_ref` in `p`."
  @spec encode_bn3_statement({atom(), non_neg_integer()}, {atom(), non_neg_integer()}, {atom(), non_neg_integer()}) ::
          {:ok, <<_::192>>} | {:error, term()}
  def encode_bn3_statement(_s, {:formula_ref, _}, _o), do: {:error, :formula_in_predicate}

  def encode_bn3_statement({s_sig, s_pay}, {p_sig, p_pay}, {o_sig, o_pay}) do
    with {:ok, sw} <- encode_bn3_term(s_sig, s_pay),
         {:ok, pw} <- encode_bn3_term(p_sig, p_pay),
         {:ok, ow} <- encode_bn3_term(o_sig, o_pay) do
      {:ok, <<sw::unsigned-little-size(64), pw::unsigned-little-size(64), ow::unsigned-little-size(64)>>}
    end
  end

  @doc "Decodes a 24-byte little-endian `BN3Statement`, refusing reserved sigils and `formula_ref` in `p`."
  @spec decode_bn3_statement(binary()) :: {:ok, map()} | {:error, term()}
  def decode_bn3_statement(<<sw::unsigned-little-size(64), pw::unsigned-little-size(64), ow::unsigned-little-size(64)>>) do
    with {:ok, s} <- decode_bn3_term(sw),
         {:ok, p} <- decode_bn3_term(pw),
         {:ok, o} <- decode_bn3_term(ow) do
      if elem(p, 0) == :formula_ref do
        {:error, :formula_in_predicate}
      else
        {:ok, %{s: s, p: p, o: o}}
      end
    end
  end

  def decode_bn3_statement(bytes) when is_binary(bytes) do
    {:error, {:bad_length, byte_size(bytes), @bn3_statement_size}}
  end

  # ---------------------------------------------------------------------------
  # 5. cgap-bont (.oabi v1 pack container: 64 B header + N * 48 B records)
  # ---------------------------------------------------------------------------

  @oabi_magic <<"OABIv1", 0, 0>>
  @oabi_header_len 64
  @oabi_record_size 48
  @oabi_version_major 1
  @oabi_version_minor 0
  @oabi_flag_le 0x0000_0001
  @oabi_flag_lexhash 0x0000_0002
  @oabi_known_flags_mask 0x0000_0003

  @doc "Encodes a `.oabi` v1 pack (64-byte header + N × 48-byte records)."
  @spec encode_oabi_pack(map(), [map()]) :: binary()
  def encode_oabi_pack(header_opts, records) when is_map(header_opts) and is_list(records) do
    flags = Map.get(header_opts, :flags, @oabi_flag_le ||| @oabi_flag_lexhash)
    class_count = Map.fetch!(header_opts, :class_count)
    enum_count = Map.fetch!(header_opts, :enum_count)
    slot_count = length(records)

    header =
      <<@oabi_magic::binary, @oabi_header_len::unsigned-little-size(32), @oabi_version_major::unsigned-little-size(16),
        @oabi_version_minor::unsigned-little-size(16), flags::unsigned-little-size(32),
        class_count::unsigned-little-size(32), enum_count::unsigned-little-size(32),
        slot_count::unsigned-little-size(32), @oabi_record_size::unsigned-little-size(32), 0::224>>

    body =
      IO.iodata_to_binary(
        Enum.map(records, fn %{slot: slot, class: class_id, enum: enum_id, lex: <<_::binary-size(32)>> = lex} ->
          <<slot::unsigned-little-size(64), class_id::unsigned-little-size(32), enum_id::unsigned-little-size(16),
            0::16, lex::binary-size(32)>>
        end)
      )

    header <> body
  end

  @doc """
  Decodes and validates a `.oabi` v1 pack container using `cgap-bont`'s fail-closed loader rules.
  """
  @spec decode_oabi_pack(binary()) :: {:ok, map()} | {:error, term()}
  def decode_oabi_pack(bytes) when is_binary(bytes) and byte_size(bytes) < @oabi_header_len do
    {:error, {:bad_length, byte_size(bytes), @oabi_header_len}}
  end

  def decode_oabi_pack(
        <<magic::binary-size(8), header_len::unsigned-little-size(32), version_major::unsigned-little-size(16),
          version_minor::unsigned-little-size(16), flags::unsigned-little-size(32),
          class_count::unsigned-little-size(32), enum_count::unsigned-little-size(32),
          slot_count::unsigned-little-size(32), record_size::unsigned-little-size(32), reserved::binary-size(28),
          rest::binary>>
      ) do
    expected_rest = slot_count * @oabi_record_size

    cond do
      magic != @oabi_magic ->
        {:error, {:bad_magic, magic}}

      header_len != @oabi_header_len ->
        {:error, {:bad_header_len, header_len}}

      version_major != @oabi_version_major ->
        {:error, {:unsupported_version, version_major}}

      (flags &&& @oabi_flag_le) == 0 ->
        {:error, :missing_little_endian_flag}

      (flags &&& bnot(@oabi_known_flags_mask)) != 0 ->
        {:error, {:unknown_flags, flags}}

      record_size != @oabi_record_size ->
        {:error, {:bad_record_size, record_size}}

      reserved != <<0::224>> ->
        {:error, :nonzero_reserved}

      byte_size(rest) != expected_rest ->
        {:error, {:bad_length, @oabi_header_len + byte_size(rest), @oabi_header_len + expected_rest}}

      true ->
        decode_oabi_records(rest, class_count, enum_count, [], %{
          version_major: version_major,
          version_minor: version_minor,
          flags: flags,
          class_count: class_count,
          enum_count: enum_count,
          slot_count: slot_count
        })
    end
  end

  defp decode_oabi_records(<<>>, _class_count, _enum_count, acc, header) do
    {:ok, %{header: header, records: Enum.reverse(acc)}}
  end

  defp decode_oabi_records(
         <<slot::unsigned-little-size(64), class_id::unsigned-little-size(32), enum_id::unsigned-little-size(16),
           _pad::binary-size(2), lex::binary-size(32), rest::binary>>,
         class_count,
         enum_count,
         acc,
         header
       ) do
    cond do
      class_id >= class_count ->
        {:error, {:class_out_of_range, class_id, class_count}}

      enum_id >= enum_count ->
        {:error, {:enum_out_of_range, enum_id, enum_count}}

      true ->
        record = %{slot: slot, class: class_id, enum: enum_id, lex: lex}
        decode_oabi_records(rest, class_count, enum_count, [record | acc], header)
    end
  end
end
