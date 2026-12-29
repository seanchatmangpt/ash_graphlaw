# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw do
  @moduledoc """
  Ash/BEAM membrane over GraphLaw's WASI ABI 1 (release v26.12.29).

  GraphLaw derives and validates; it never authorizes. This library transports requests
  to the pinned `graphlaw.wasm` engine and projects the outcome as typed values:

    * `{:ok, map}` / `{:ok, %AshGraphLaw.Admitted{}}` is an observation bound to the exact
      input that was sent. It grants no authority and does not execute any consequence.
    * `{:error, %AshGraphLaw.Refusal{}}` is a closed, typed refusal carrying a `:code`,
      a `:class`, and a Chatman `:broken_term`.

  RDF, SPARQL, SHACL, N3, Datalog, entailment, hooks, plan admission, leases and receipt
  verification stay inside the engine; nothing here reimplements them.

  ## Options

  Every function takes an `opts` keyword list:

    * `:server` - host or pool to call (default `AshGraphLaw.Pool`)
    * `:timeout` - per-call timeout in milliseconds
    * `:signed_lease`, `:trusted_keys`, `:max_skew_secs`, `:lease`, `:unverified_lease`,
      `:now_unix` - authority material copied into `law/3` requests

  Every call is dispatched through the `AshGraphLaw.Engine` seam: a configured engine
  (`config :ash_graphlaw, :engine`) answers first; the host build defaults to the Wasmex
  pool; under the Popcorn profile (`FMAM_POPCORN=1`) with no engine configured, calls
  return the typed `:host_not_started` refusal instead of crashing on a missing host.

  Request maps use string keys, e.g. `%{"op" => "law"}`.
  """

  alias AshGraphLaw.{Admitted, Engine, Refusal}

  @abi_version 1
  @graphlaw_release "26.12.29"
  @auth_keys [:signed_lease, :trusted_keys, :max_skew_secs, :lease, :unverified_lease, :now_unix]

  @typedoc "Data payload: a bare text string or an engine data spec map (`text`, `dialect`)."
  @type data :: String.t() | map()

  @typedoc "Options accepted by every public function."
  @type opts :: keyword()

  @doc "ABI version this build speaks."
  @spec abi_version() :: pos_integer()
  def abi_version, do: @abi_version

  @doc "Pinned GraphLaw release tag."
  @spec graphlaw_release() :: String.t()
  def graphlaw_release, do: @graphlaw_release

  @doc """
  Sends a raw request map to the engine.

  A response with `"ok": true` becomes `{:ok, response}`; `"ok": false` becomes
  `{:error, %AshGraphLaw.Refusal{}}` mapped from the engine error. Transport and host
  failures pass through as their own typed refusals.
  """
  @spec call(map(), opts()) :: {:ok, map()} | {:error, Refusal.t()}
  def call(request, opts \\ []) when is_map(request) and is_list(opts) do
    request
    |> dispatch(opts)
    |> classify()
  end

  @doc """
  The SHA-256 of the engine bytes behind the server named in `opts` (`:server`), or `nil`
  when no live host can report it. Evidence records this so an admission names the exact
  engine that produced it.
  """
  @spec engine_sha256(opts()) :: String.t() | nil
  def engine_sha256(opts \\ []) when is_list(opts) do
    case Engine.info(opts) do
      {:ok, %{wasm_sha256: sha}} -> sha
      _ -> nil
    end
  end

  @doc "Asks the engine which operations and dialects it supports."
  @spec capabilities(opts()) :: {:ok, map()} | {:error, Refusal.t()}
  def capabilities(opts \\ []), do: call(%{"op" => "capabilities"}, opts)

  @doc "Detects the RDF dialect of `text`, optionally guided by `hint`."
  @spec sniff(String.t(), String.t() | nil, opts()) :: {:ok, map()} | {:error, Refusal.t()}
  def sniff(text, hint \\ nil, opts \\ []) when is_binary(text) do
    request = %{"op" => "sniff", "text" => text}
    request = if hint, do: Map.put(request, "hint", hint), else: request
    call(request, opts)
  end

  @doc """
  Runs the `law` operation: an ordered list of admission `steps` over `data`.

  Success is wrapped in `AshGraphLaw.Admitted`. Authority options (`:signed_lease`,
  `:trusted_keys`, `:max_skew_secs`, `:lease`, `:unverified_lease`, `:now_unix`) are
  copied into the request when present.
  """
  @spec law(data(), [map()], opts()) :: {:ok, Admitted.t()} | {:error, Refusal.t()}
  def law(data, steps, opts \\ []) when is_list(steps) and is_list(opts) do
    request =
      %{"op" => "law", "data" => data_spec(data), "steps" => steps}
      |> put_auth(opts)

    case call(request, opts) do
      {:ok, response} -> {:ok, Admitted.from_map(response)}
      {:error, %Refusal{} = refusal} -> {:error, refusal}
    end
  end

  @doc "Runs a hook `pack` over `data` (both accept text or an engine data spec)."
  @spec hooks(data(), data(), opts()) :: {:ok, map()} | {:error, Refusal.t()}
  def hooks(data, pack, opts \\ []) when is_list(opts) do
    call(%{"op" => "hooks", "data" => data_spec(data), "pack" => data_spec(pack)}, opts)
  end

  @doc """
  Typed `parse` capability: Parse text with the owning engine; counts quads or validates syntax.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Parse`.
  """
  @spec parse(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate parse(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `parse/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec parse!(keyword() | map(), opts()) :: term()
  defdelegate parse!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `convert` capability: Serialize parsed RDF text into another RDF dialect.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Convert`.
  """
  @spec convert(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate convert(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `convert/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec convert!(keyword() | map(), opts()) :: term()
  defdelegate convert!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `canonical` capability: Canonicalize a dataset to N-Quads and return its content-addressed id.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Canonical`.
  """
  @spec canonical(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate canonical(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `canonical/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec canonical!(keyword() | map(), opts()) :: term()
  defdelegate canonical!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `sparql` capability: Evaluate a SPARQL query over a dataset.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Sparql`.
  """
  @spec sparql(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate sparql(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `sparql/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec sparql!(keyword() | map(), opts()) :: term()
  defdelegate sparql!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shacl` capability: Validate a dataset against SHACL shapes.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shacl`.
  """
  @spec shacl(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shacl(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shacl/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shacl!(keyword() | map(), opts()) :: term()
  defdelegate shacl!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shex` capability: Validate a dataset against a ShEx schema and shape map.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shex`.
  """
  @spec shex(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shex(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shex/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shex!(keyword() | map(), opts()) :: term()
  defdelegate shex!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `n3` capability: Run bounded Notation3 forward reasoning over a document.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.N3`.
  """
  @spec n3(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate n3(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `n3/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec n3!(keyword() | map(), opts()) :: term()
  defdelegate n3!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `entail` capability: Materialize an entailment regime over a dataset.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Entail`.
  """
  @spec entail(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate entail(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `entail/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec entail!(keyword() | map(), opts()) :: term()
  defdelegate entail!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `datalog` capability: Evaluate Datalog rules over triple facts to a fixpoint.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Datalog`.
  """
  @spec datalog(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate datalog(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `datalog/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec datalog!(keyword() | map(), opts()) :: term()
  defdelegate datalog!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `policy` capability: Admit a FOND policy as strong-cyclic against a planning problem.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Policy`.
  """
  @spec policy(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate policy(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `policy/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec policy!(keyword() | map(), opts()) :: term()
  defdelegate policy!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `carrier_project` capability: Project YAML/JSON/TOML/Markdown source into a lossless RDF byte cover and prove the round trip.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Carrier_project`.
  """
  @spec carrier_project(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate carrier_project(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `carrier_project/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec carrier_project!(keyword() | map(), opts()) :: term()
  defdelegate carrier_project!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `carrier_decode` capability: Reconstruct source bytes from a carrier cover.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Carrier_decode`.
  """
  @spec carrier_decode(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate carrier_decode(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `carrier_decode/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec carrier_decode!(keyword() | map(), opts()) :: term()
  defdelegate carrier_decode!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `columnar_project` capability: Write a dataset as five in-memory Parquet tables plus a source manifest.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Columnar_project`.
  """
  @spec columnar_project(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate columnar_project(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `columnar_project/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec columnar_project!(keyword() | map(), opts()) :: term()
  defdelegate columnar_project!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `columnar_read` capability: Read five base64 Parquet tables back to N-Quads.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Columnar_read`.
  """
  @spec columnar_read(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate columnar_read(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `columnar_read/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec columnar_read!(keyword() | map(), opts()) :: term()
  defdelegate columnar_read!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `describe` capability: Symmetric concise bounded description of a subject.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Describe`.
  """
  @spec describe(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate describe(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `describe/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec describe!(keyword() | map(), opts()) :: term()
  defdelegate describe!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `dataset_statistics` capability: Term, subject, predicate, object and graph statistics of a dataset.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Dataset_statistics`.
  """
  @spec dataset_statistics(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate dataset_statistics(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `dataset_statistics/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec dataset_statistics!(keyword() | map(), opts()) :: term()
  defdelegate dataset_statistics!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `sssom_parse` capability: Parse SSSOM TSV into a mapping set with validation diagnostics.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Sssom_parse`.
  """
  @spec sssom_parse(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate sssom_parse(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `sssom_parse/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec sssom_parse!(keyword() | map(), opts()) :: term()
  defdelegate sssom_parse!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `sssom_serialize` capability: Serialize a mapping set to SSSOM TSV.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Sssom_serialize`.
  """
  @spec sssom_serialize(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate sssom_serialize(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `sssom_serialize/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec sssom_serialize!(keyword() | map(), opts()) :: term()
  defdelegate sssom_serialize!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `imports_closure` capability: Compute the owl:imports closure over caller-supplied documents (offline only).

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Imports_closure`.
  """
  @spec imports_closure(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate imports_closure(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `imports_closure/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec imports_closure!(keyword() | map(), opts()) :: term()
  defdelegate imports_closure!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `iri` capability: RFC 3986/3987 parse, normalize, resolve, CURIE expand/compact, host and BCP 47 langtag batch actions.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Iri`.
  """
  @spec iri(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate iri(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `iri/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec iri!(keyword() | map(), opts()) :: term()
  defdelegate iri!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `datalog_evidence` capability: Semi-naive Datalog with per-row search-completeness evidence.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Datalog_evidence`.
  """
  @spec datalog_evidence(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate datalog_evidence(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `datalog_evidence/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec datalog_evidence!(keyword() | map(), opts()) :: term()
  defdelegate datalog_evidence!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `datalog_check` capability: SLG-tabled backward resolution of a goal; every answer proof is re-checked.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Datalog_check`.
  """
  @spec datalog_check(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate datalog_check(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `datalog_check/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec datalog_check!(keyword() | map(), opts()) :: term()
  defdelegate datalog_check!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `datalog_strata` capability: Predicate stratification of a Datalog rule program.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Datalog_strata`.
  """
  @spec datalog_strata(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate datalog_strata(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `datalog_strata/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec datalog_strata!(keyword() | map(), opts()) :: term()
  defdelegate datalog_strata!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `n3_prove` capability: Run bounded N3 reasoning and return the proof as N3 text in the pe: vocabulary.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.N3_prove`.
  """
  @spec n3_prove(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate n3_prove(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `n3_prove/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec n3_prove!(keyword() | map(), opts()) :: term()
  defdelegate n3_prove!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `n3_check` capability: Re-perform every step of an N3 proof against its source under the hardened CheckPolicy.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.N3_check`.
  """
  @spec n3_check(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate n3_check(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `n3_check/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec n3_check!(keyword() | map(), opts()) :: term()
  defdelegate n3_check!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `entail_report` capability: Materialize an entailment regime and return the full ReasoningReport.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Entail_report`.
  """
  @spec entail_report(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate entail_report(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `entail_report/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec entail_report!(keyword() | map(), opts()) :: term()
  defdelegate entail_report!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `reason_check` capability: Description-Logic reasoner services, each with its DlCertificate.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Reason_check`.
  """
  @spec reason_check(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate reason_check(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `reason_check/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec reason_check!(keyword() | map(), opts()) :: term()
  defdelegate reason_check!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `entail_explain` capability: A re-checked ChaseProof for one conclusion triple.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Entail_explain`.
  """
  @spec entail_explain(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate entail_explain(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `entail_explain/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec entail_explain!(keyword() | map(), opts()) :: term()
  defdelegate entail_explain!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shapes_lint` capability: Cold certify report for a SHACL shapes graph.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shapes_lint`.
  """
  @spec shapes_lint(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shapes_lint(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shapes_lint/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shapes_lint!(keyword() | map(), opts()) :: term()
  defdelegate shapes_lint!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shapes_profile` capability: Dated SHACL law identities and optional SPARQL query admission under a law.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shapes_profile`.
  """
  @spec shapes_profile(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shapes_profile(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shapes_profile/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shapes_profile!(keyword() | map(), opts()) :: term()
  defdelegate shapes_profile!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shapes_rules` capability: Run the SHACL-AF rule processor under explicit resource limits.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shapes_rules`.
  """
  @spec shapes_rules(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shapes_rules(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shapes_rules/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shapes_rules!(keyword() | map(), opts()) :: term()
  defdelegate shapes_rules!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shapes_compile` capability: Ontology-aware SHACL to JSON Schema/OpenAPI compilation with coverage manifest.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shapes_compile`.
  """
  @spec shapes_compile(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shapes_compile(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shapes_compile/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shapes_compile!(keyword() | map(), opts()) :: term()
  defdelegate shapes_compile!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shapes_emit` capability: Compile shapes then project to LinkML, TypeScript, GraphQL or Pydantic.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shapes_emit`.
  """
  @spec shapes_emit(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shapes_emit(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shapes_emit/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shapes_emit!(keyword() | map(), opts()) :: term()
  defdelegate shapes_emit!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `shapes_import` capability: Import JSON Schema or LinkML back to SHACL shapes.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Shapes_import`.
  """
  @spec shapes_import(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate shapes_import(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `shapes_import/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec shapes_import!(keyword() | map(), opts()) :: term()
  defdelegate shapes_import!(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc """
  Typed `sparql_update` capability: Atomic SPARQL 1.1 Update over the in-memory dataset; LOAD and SERVICE are refused.

  `args` is a keyword list or map of the registry request fields; `opts` are the same
  options `call/2` takes. See `AshGraphLaw.Capability.Sparql_update`.
  """
  @spec sparql_update(keyword() | map(), opts()) :: {:ok, term()} | {:error, Refusal.t()}
  defdelegate sparql_update(args, opts \\ []), to: AshGraphLaw.Capability.API

  @doc "Like `sparql_update/2` but raises `AshGraphLaw.Error.Refused` on refusal."
  @spec sparql_update!(keyword() | map(), opts()) :: term()
  defdelegate sparql_update!(args, opts \\ []), to: AshGraphLaw.Capability.API

  # The engine seam: on the host build this is the Wasmex pool/host exactly as before; under
  # the Popcorn profile (FMAM_POPCORN=1) with no engine configured it returns the typed
  # `:host_not_started` refusal instead of reaching for a host that cannot exist there.
  defp dispatch(request, opts) do
    Engine.evaluate(request, opts)
  end

  defp classify({:ok, %{"ok" => true} = response}), do: {:ok, response}

  defp classify({:ok, %{"ok" => false, "error" => error} = response}) when is_map(error) do
    {:error, Refusal.from_engine(error, details_of(response))}
  end

  defp classify({:ok, other}) do
    {:error, Refusal.new(:malformed_response, "GraphLaw response lacks a boolean ok", %{response: other})}
  end

  defp classify({:error, %Refusal{} = refusal}), do: {:error, refusal}

  defp details_of(%{"details" => %{} = details}), do: details
  defp details_of(_response), do: %{}

  defp data_spec(%{} = spec), do: spec
  defp data_spec(text) when is_binary(text), do: %{"text" => text}

  defp put_auth(request, opts) do
    Enum.reduce(@auth_keys, request, fn key, acc ->
      case Keyword.fetch(opts, key) do
        {:ok, value} -> Map.put(acc, Atom.to_string(key), value)
        :error -> acc
      end
    end)
  end
end
