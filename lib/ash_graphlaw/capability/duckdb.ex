# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

# UNSUPPORTED(generator-capability): hand-written; the ggen capability projection does not yet emit
# the `duckdb` op, and registry.ex does not list it (V2611-569).
defmodule AshGraphLaw.Capability.DuckDB do
  @moduledoc ~S"""
  Typed `duckdb` capability.

  Compacts tabular rows (optionally filtered/projected via DuckDB SQL) into deterministic,
  digest-receipted RDF triple facts (`[subject, predicate, object]`).

  `run/2` builds the wire request, calls the GraphLaw engine through `AshGraphLaw.call/2`
  (same options as `call/2`: server, timeouts, fuel) inside a
  `[:ash_graphlaw, :capability, ...]` telemetry span, and decodes the response.

  `compact_rows/2` provides deterministic in-process compaction and receipt generation
  (SHA-512 canonical digest) for offline/unit verification.
  """

  @behaviour AshGraphLaw.Capability

  alias AshGraphLaw.Capability.Coerce
  alias AshGraphLaw.Capability.Decode
  alias AshGraphLaw.Refusal
  alias AshGraphLaw.Telemetry

  @op "duckdb"
  @default_namespace "urn:graphlaw:duckdb:"

  @request_fields [
    %{
      name: "rows",
      order: 1,
      type: "list<object>",
      required: true,
      nullable: false,
      doc: "Tabular rows to compact into canonical RDF triple facts.",
      enum: nil,
      default: nil
    },
    %{
      name: "namespace",
      order: 2,
      type: "string",
      required: false,
      nullable: false,
      doc: "Base IRI namespace for compacted subject and predicate terms.",
      enum: nil,
      default: @default_namespace
    },
    %{
      name: "sql",
      order: 3,
      type: "string",
      required: false,
      nullable: true,
      doc: "Optional DuckDB SQL projection/filter expression.",
      enum: nil,
      default: nil
    },
    %{
      name: "digest_algorithm",
      order: 4,
      type: "string",
      required: false,
      nullable: false,
      doc: "Digest algorithm for the compaction receipt (\"sha256\" or \"sha512\").",
      enum: ["sha256", "sha512"],
      default: "sha512"
    }
  ]

  @response_fields [
    %{
      name: "facts",
      order: 1,
      type: "list<list<string>>",
      required: true,
      nullable: false,
      doc: "Sorted compacted RDF facts as [subject, predicate, object] strings.",
      enum: nil,
      default: nil
    },
    %{
      name: "row_count",
      order: 2,
      type: "integer",
      required: true,
      nullable: false,
      doc: "Number of input rows compacted.",
      enum: nil,
      default: nil
    },
    %{
      name: "fact_count",
      order: 3,
      type: "integer",
      required: true,
      nullable: false,
      doc: "Number of compacted RDF facts emitted.",
      enum: nil,
      default: nil
    },
    %{
      name: "receipt",
      order: 4,
      type: "object",
      required: true,
      nullable: false,
      doc: "Receipt map with algorithm, digest, standing, row_count, and fact_count.",
      enum: nil,
      default: nil
    }
  ]

  defmodule Result do
    @moduledoc "Decoded result of a `duckdb` capability call."

    @enforce_keys [:facts, :row_count, :fact_count, :receipt]
    defstruct [:facts, :row_count, :fact_count, :receipt]

    @type t :: %__MODULE__{
            facts: [[String.t()]],
            row_count: non_neg_integer(),
            fact_count: non_neg_integer(),
            receipt: map()
          }

    @doc "Constructs a result struct from a decoded engine response map."
    @spec from_map(map()) :: t()
    def from_map(map) when is_map(map) do
      facts = Map.get(map, "facts", [])

      %__MODULE__{
        facts: facts,
        row_count: Map.get(map, "row_count", 0),
        fact_count: Map.get(map, "fact_count", length(facts)),
        receipt: Map.get(map, "receipt", %{})
      }
    end
  end

  @typedoc "The decoded result of a successful `duckdb` call."
  @type t :: Result.t()

  @doc "The wire name of the operation."
  @impl true
  @spec op() :: String.t()
  def op, do: @op

  @doc "The registry fields of this operation (`:request` or `:response`)."
  @spec fields(:request | :response) :: [map()]
  def fields(:request), do: @request_fields
  def fields(:response), do: @response_fields

  @doc """
  Builds the engine request for `duckdb` from `args` (a keyword list or map).

  Refuses with `:invalid_capability_request` on unknown keys, missing required fields,
  or type mismatches. Injects `"op" => "duckdb"`.
  """
  @impl true
  @spec build_request(AshGraphLaw.Capability.args()) :: {:ok, map()} | {:error, Refusal.t()}
  def build_request(args) do
    with {:ok, request} <- Coerce.request(@op, @request_fields, args) do
      {:ok, Map.put(request, "op", @op)}
    end
  end

  @doc """
  Decodes an engine response for `duckdb` into `AshGraphLaw.Capability.DuckDB.Result`.
  Never raises on unexpected shapes; a non-map response refuses with
  `:capability_response_undecodable`.
  """
  @impl true
  @spec decode(term()) :: {:ok, t()} | {:error, Refusal.t()}
  def decode(response) do
    with {:ok, map} <- Decode.ensure_map(response) do
      {:ok, Result.from_map(map)}
    end
  end

  @doc """
  Builds the request, runs it on the GraphLaw engine via `AshGraphLaw.call/2`, and decodes
  the response inside a `[:ash_graphlaw, :capability, ...]` telemetry span.
  """
  @impl true
  @spec run(AshGraphLaw.Capability.args(), keyword()) :: {:ok, t()} | {:error, Refusal.t()}
  def run(args, opts \\ []) do
    Telemetry.capability(@op, opts, fn ->
      with {:ok, request} <- build_request(args),
           {:ok, response} <- AshGraphLaw.call(request, opts) do
        decode(response)
      end
    end)
  end

  @doc """
  Deterministically compacts a list of row maps into sorted `[subject, predicate, object]`
  RDF facts with a SHA-512 receipt.

  Options:
  - `:namespace` — base IRI prefix (default `"urn:graphlaw:duckdb:"`)
  - `:digest_algorithm` — `"sha512"` (default)
  """
  @spec compact_rows([map()], keyword()) :: {:ok, t()} | {:error, Refusal.t()}
  def compact_rows(rows, opts \\ [])

  def compact_rows(rows, opts) when is_list(rows) do
    namespace = Keyword.get(opts, :namespace, @default_namespace)

    if Enum.all?(rows, &is_map/1) do
      facts =
        rows
        |> Enum.with_index()
        |> Enum.flat_map(fn {row, idx} ->
          subject = row_subject(row, idx, namespace)

          row
          |> Enum.map(fn {k, v} -> [subject, "#{namespace}#{k}", to_string(v)] end)
        end)
        |> Enum.sort()

      canonical_payload = Jason.encode!(facts)
      digest_hex = :crypto.hash(:sha512, canonical_payload) |> Base.encode16(case: :lower)

      receipt = %{
        "algorithm" => "sha512",
        "digest" => "sha512:#{digest_hex}",
        "standing" => "PHASE0_COMPACTED",
        "row_count" => length(rows),
        "fact_count" => length(facts)
      }

      {:ok,
       %Result{
         facts: facts,
         row_count: length(rows),
         fact_count: length(facts),
         receipt: receipt
       }}
    else
      {:error, Refusal.new(:invalid_capability_request, "all rows must be maps", %{op: @op})}
    end
  end

  def compact_rows(_other, _opts) do
    {:error, Refusal.new(:invalid_capability_request, "rows must be a list of maps", %{op: @op})}
  end

  defp row_subject(row, idx, namespace) do
    case Map.get(row, "id") || Map.get(row, :id) do
      nil -> "#{namespace}row/#{idx}"
      id -> "#{namespace}row/#{id}"
    end
  end
end
