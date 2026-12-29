# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.SqlRdfGate do
  @moduledoc """
  SQLRDF-17 structural admission gate for SQL-over-RDF queries.

  Structurally refuses raw SQL strings (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `DROP`, `WITH`,
  `CREATE`, `ALTER`, `TRUNCATE`, `ATTACH`, `DETACH`, `COPY`, `PRAGMA`, `EXPORT`, `IMPORT`,
  `REPLACE`, `MERGE`, `CALL`, `EXEC`, `LOAD`, `INSTALL`, `SHOW`, `DESCRIBE`, `VALUES`,
  `EXPLAIN`)
  with `{:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}}` and admits only structured
  `sql-ast.ttl` RDF AST query maps, sealing accepted queries with a deterministic SHA-512 digest
  and receipt metadata.

  When `graphlaw.wasm` is available, admitted queries can route execution through
  `AshGraphLaw.Capability.DuckDB` (`AshGraphLaw.Capability.DuckDB.run/2`); otherwise the gate
  records deterministic local SHA-512 receipt metadata (`algorithm: "sha512"`,
  `digest: "sha512:<hex>"`), matching the exact `:crypto.hash(:sha512, ...)` bytes computed.
  """

  alias AshGraphLaw.Capability.DuckDB
  alias AshGraphLaw.DigestV2

  @code "SQLRDF-17"
  @required_schema "sql-ast.ttl"
  @local_digest_algorithm "sha512"
  @sql_comment_regex ~r/\/\*.*?\*\/|--[^\r\n]*(?:\r?\n|$)/s
  @raw_sql_regex ~r/(?:\b|\/\*!\d*)(SELECT|INSERT|UPDATE|DELETE|DROP|WITH|CREATE|ALTER|TRUNCATE|ATTACH|DETACH|COPY|PRAGMA|EXPORT|IMPORT|REPLACE|MERGE|CALL|EXEC|LOAD|INSTALL|SHOW|DESCRIBE|VALUES|EXPLAIN)\b/i

  @type refusal :: %{
          required(:standing) => String.t(),
          required(:code) => String.t(),
          optional(:reason) => String.t(),
          optional(:broken_term) => atom()
        }

  @type receipt_metadata :: %{
          algorithm: String.t(),
          digest: String.t(),
          standing: String.t(),
          code: String.t(),
          capability: module(),
          engine: :graphlaw_wasm | :local
        }

  @type sealed_query :: %{
          standing: String.t(),
          code: String.t(),
          schema: String.t(),
          digest: String.t(),
          sha512: String.t(),
          route: :graphlaw_wasm | :local,
          receipt: receipt_metadata(),
          query: map()
        }

  @doc """
  Admits a structured `sql-ast.ttl` RDF AST query map and seals it with a deterministic SHA-512
  digest and receipt metadata.

  When `:route_duckdb` is enabled (or `:duckdb_rows` are provided), routes through
  `AshGraphLaw.Capability.DuckDB.run/2` and fails closed with `SQLRDF-17` if `graphlaw.wasm`
  is unavailable (no `:local` fail-open fallback).

  Raw SQL strings (including nested inside maps or lists) and malformed or non-`sql-ast.ttl`
  inputs are structurally refused with `{:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", ...}}`.
  """
  @spec admit(term(), keyword()) :: {:ok, sealed_query()} | {:error, refusal()}
  def admit(input, opts \\ [])

  def admit(input, _opts) when is_binary(input) do
    if raw_sql?(input) do
      refuse("raw SQL string is structurally refused by #{@code}")
    else
      refuse("raw string input is not a structured #{@required_schema} RDF AST query map")
    end
  end

  def admit(input, opts) when is_map(input) and not is_struct(input) do
    cond do
      has_raw_sql_field?(input) ->
        refuse("raw SQL field is structurally refused by #{@code}")

      not valid_schema?(input) ->
        refuse("query map must declare schema #{@required_schema}")

      not has_ast_payload?(input) ->
        refuse("query map must include a non-empty RDF AST payload (ast, triples, or nodes)")

      true ->
        hex = sha512_hex(input)

        case build_receipt(input, hex, opts) do
          {:ok, engine, receipt} ->
            {:ok,
             %{
               standing: "ADMITTED",
               code: @code,
               schema: @required_schema,
               digest: "sha512:#{hex}",
               sha512: hex,
               route: engine,
               receipt: receipt,
               query: input
             }}

          {:error, _refusal} = error ->
            error
        end
    end
  end

  def admit(_other, _opts) do
    refuse("input must be a structured #{@required_schema} RDF AST query map")
  end

  @doc """
  Returns `true` if `value` is a binary containing a raw SQL statement keyword
  (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `DROP`, `WITH`, `CREATE`, `ALTER`, `TRUNCATE`,
  `ATTACH`, `DETACH`, `COPY`, `PRAGMA`, `EXPORT`, `IMPORT`, `REPLACE`, `MERGE`, `CALL`, `EXEC`,
  `LOAD`, `INSTALL`, `SHOW`, `DESCRIBE`, `VALUES`, `EXPLAIN`).

  Strips SQL block comments (`/*...*/`) and line comments (`--...\n`) before matching so
  comment-obfuscated SQL cannot bypass the gate.
  """
  @spec raw_sql?(term()) :: boolean()
  def raw_sql?(value) when is_binary(value) do
    stripped = String.replace(value, @sql_comment_regex, "")
    Regex.match?(@raw_sql_regex, value) or Regex.match?(@raw_sql_regex, stripped)
  end

  def raw_sql?(_other), do: false

  @doc """
  Computes a deterministic `"sha512:<hex>"` digest for a structured RDF AST query map.
  """
  @spec seal(map()) :: String.t()
  def seal(query) when is_map(query) do
    "sha512:#{sha512_hex(query)}"
  end

  @doc """
  Verifies that a sealed query map's digest matches its query payload.
  """
  @spec verify_seal(sealed_query()) :: :ok | {:error, refusal()}
  def verify_seal(%{query: query, digest: digest})
      when is_map(query) and not is_struct(query) and is_binary(digest) do
    cond do
      has_raw_sql_field?(query) ->
        refuse("raw SQL field is structurally refused by #{@code}")

      seal(query) != digest ->
        refuse("sealed query digest mismatch")

      true ->
        :ok
    end
  end

  def verify_seal(_other) do
    refuse("invalid sealed query envelope")
  end

  defp refuse(reason) do
    {:error,
     %{
       standing: "REFUSED[#{@code}]",
       code: @code,
       reason: reason,
       broken_term: :mu_on_O
     }}
  end

  defp has_raw_sql_field?(map) when is_struct(map) do
    map |> Map.from_struct() |> has_raw_sql_field?()
  end

  defp has_raw_sql_field?(map) when is_map(map) do
    Enum.any?(map, fn {key, val} ->
      (sql_key?(key) and
         (is_binary(val) or (is_atom(val) and not is_nil(val) and not is_boolean(val)))) or
        has_raw_sql_field?(val)
    end)
  end

  defp has_raw_sql_field?(list) when is_list(list) do
    Enum.any?(list, &has_raw_sql_field?/1)
  end

  defp has_raw_sql_field?(tuple) when is_tuple(tuple) do
    tuple |> Tuple.to_list() |> has_raw_sql_field?()
  end

  defp has_raw_sql_field?(val) when is_binary(val) do
    raw_sql?(val)
  end

  defp has_raw_sql_field?(val) when is_atom(val) do
    val |> Atom.to_string() |> raw_sql?()
  end

  defp has_raw_sql_field?(_other), do: false

  defp sql_key?(key) when is_binary(key), do: key |> String.trim() |> String.downcase() == "sql"
  defp sql_key?(key) when is_atom(key), do: key |> Atom.to_string() |> sql_key?()
  defp sql_key?(_other), do: false

  defp valid_schema?(map) do
    schemas =
      for key <- [:schema, "schema", :format, "format", :ast_format, "ast_format"],
          Map.has_key?(map, key),
          do: Map.get(map, key)

    schemas != [] and Enum.all?(schemas, &(&1 == @required_schema))
  end

  defp has_ast_payload?(map) do
    triples = Map.get(map, :triples) || Map.get(map, "triples")
    ast = Map.get(map, :ast) || Map.get(map, "ast")
    nodes = Map.get(map, :nodes) || Map.get(map, "nodes")

    (is_list(triples) and triples != []) or
      (is_map(ast) and not is_struct(ast) and map_size(ast) > 0) or
      (is_list(nodes) and nodes != [])
  end

  defp sha512_hex(term) do
    term
    |> canonicalize()
    |> Jason.encode!()
    |> then(&:crypto.hash(:sha512, &1))
    |> Base.encode16(case: :lower)
  end

  defp canonicalize(map) when is_map(map) do
    map
    |> Enum.map(fn {k, v} -> {to_string(k), canonicalize(v)} end)
    |> Enum.sort_by(fn {k, _v} -> k end)
    |> Jason.OrderedObject.new()
  end

  defp canonicalize(list) when is_list(list), do: Enum.map(list, &canonicalize/1)
  defp canonicalize(other), do: other

  defp build_receipt(input, hex, opts) do
    rows = Keyword.get(opts, :duckdb_rows)
    route_duckdb? = Keyword.get(opts, :route_duckdb, is_list(rows))

    if route_duckdb? do
      if Code.ensure_loaded?(DuckDB) and function_exported?(DuckDB, :run, 2) do
        duckdb_args = %{
          rows: rows || [%{"schema" => @required_schema, "query_digest" => hex}],
          digest_algorithm: @local_digest_algorithm
        }

        case safe_duckdb_run(duckdb_args, Keyword.get(opts, :engine_opts, [])) do
          {:ok, %DuckDB.Result{receipt: wasm_receipt}} when is_map(wasm_receipt) ->
            algorithm = Map.get(wasm_receipt, "algorithm", @local_digest_algorithm)
            digest = wasm_receipt["digest"]

            case DigestV2.validate_sha512_prefixed(digest) do
              :ok ->
                {:ok, :graphlaw_wasm,
                 %{
                   algorithm: algorithm,
                   digest: digest,
                   standing: "ADMITTED",
                   code: @code,
                   capability: DuckDB,
                   engine: :graphlaw_wasm
                 }}

              {:error, {:refusal, _refusal_code, reason}} ->
                refuse("DuckDB WASM receipt digest invalid (#{reason}); fail closed by #{@code}")
            end

          failure ->
            refuse(
              "DuckDB WASM engine unavailable (#{format_duckdb_failure(failure)}); fail-open :local fallback is refused by #{@code}"
            )
        end
      else
        refuse("DuckDB capability unavailable; fail-open :local fallback is refused by #{@code}")
      end
    else
      local_receipt(input, hex)
    end
  end

  defp safe_duckdb_run(args, engine_opts) do
    DuckDB.run(args, engine_opts)
  rescue
    exception -> {:error, {:exception, exception}}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp format_duckdb_failure({:error, {:exception, exception}}) do
    "#{inspect(exception.__struct__)}: #{Exception.message(exception)}"
  end

  defp format_duckdb_failure({:error, {:exit, reason}}) do
    "exit: #{inspect(reason)}"
  end

  defp format_duckdb_failure({:error, reason}) do
    inspect(reason)
  end

  defp format_duckdb_failure(unexpected) do
    "unexpected: #{inspect(unexpected)}"
  end

  defp local_receipt(_input, hex) do
    {:ok, :local,
     %{
       algorithm: @local_digest_algorithm,
       digest: "#{@local_digest_algorithm}:#{hex}",
       standing: "ADMITTED",
       code: @code,
       capability: DuckDB,
       engine: :local
     }}
  end
end
