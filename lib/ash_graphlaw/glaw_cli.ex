defmodule AshGraphLaw.GlawCli do
  @moduledoc """
  Direct BEAM membrane over `/Users/sac/.local/bin/glaw` (`v26.12.18`, ABI v2
  `ni:///sha-512;`, 39 registry ops, 15 `clap-noun-verb` commands).

  Zero shell interpolation (invokes `System.cmd/3` with explicit argv list).
  Zero new dependencies (uses OTP 29 `:json`).
  """

  @default_bin "/Users/sac/.local/bin/glaw"
  @allowed_dialects ~w(turtle ntriples nquads trig)

  @spec version(keyword()) :: {:ok, map()} | {:error, term()}
  def version(opts \\ []), do: exec(["cli", "version"], opts)

  @spec registry_list(keyword()) :: {:ok, map()} | {:error, term()}
  def registry_list(opts \\ []), do: exec(["registry", "list"], opts)

  @spec registry_describe(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def registry_describe(op, opts \\ []) when is_binary(op),
    do: exec(["registry", "describe", "--op", op], opts)

  @spec registry_schema(keyword()) :: {:ok, map()} | {:error, term()}
  def registry_schema(opts \\ []), do: exec(["registry", "schema"], opts)

  @spec rdf_parse(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def rdf_parse(input_path, dialect \\ "turtle", opts \\ [])
      when is_binary(input_path) and dialect in @allowed_dialects do
    exec(["rdf", "parse", "--input", input_path, "--dialect", dialect], opts)
  end

  @spec rdf_canon(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def rdf_canon(input_path, dialect \\ "turtle", opts \\ [])
      when is_binary(input_path) and dialect in @allowed_dialects do
    exec(["rdf", "canon", "--input", input_path, "--dialect", dialect], opts)
  end

  @spec n3_derive(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def n3_derive(input_path, opts \\ []) when is_binary(input_path),
    do: exec(["n3", "derive", "--input", input_path], opts)

  @spec n3_proof_check(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def n3_proof_check(source_path, proof_path, opts \\ [])
      when is_binary(source_path) and is_binary(proof_path),
      do: exec(["n3", "proof-check", "--source", source_path, "--proof", proof_path], opts)

  @spec law_parse(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def law_parse(input_path, dialect \\ "turtle", opts \\ [])
      when is_binary(input_path) and dialect in @allowed_dialects do
    exec(["law", "parse", "--input", input_path, "--dialect", dialect], opts)
  end

  @spec policy_check(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def policy_check(ttl_path, rules_path, opts \\ [])
      when is_binary(ttl_path) and is_binary(rules_path),
      do: exec(["policy", "check", "--ttl", ttl_path, "--rules", rules_path], opts)

  @spec seal_digest(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def seal_digest(input_path, opts \\ []) when is_binary(input_path),
    do: exec(["seal", "digest", "--input", input_path], opts)

  @spec sql_compile(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def sql_compile(turtle_path, opts \\ []) when is_binary(turtle_path),
    do: exec(["sql", "compile", "--turtle", turtle_path], opts)

  @spec sql_eval(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def sql_eval(turtle_path, setup_sql, opts \\ [])
      when is_binary(turtle_path) and is_binary(setup_sql),
      do: exec(["sql", "eval", "--turtle", turtle_path, "--setup", setup_sql], opts)

  @spec ring_verify(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def ring_verify(dir_path, opts \\ []) when is_binary(dir_path),
    do: exec(["ring", "verify", "--dir", dir_path], opts)

  @spec exec([String.t()], keyword()) :: {:ok, map()} | {:error, term()}
  def exec(argv, opts \\ []) when is_list(argv) do
    bin = Keyword.get(opts, :bin, @default_bin)

    if File.exists?(bin) do
      case System.cmd(bin, argv, stderr_to_stdout: true) do
        {output, 0} ->
          decode_json(output)

        {output, code} ->
          {:error, {:glaw_refused, code, String.trim(output)}}
      end
    else
      {:error, {:glaw_binary_missing, bin}}
    end
  end

  defp decode_json(output) do
    trimmed = String.trim(output)
    {:ok, :json.decode(trimmed)}
  rescue
    e -> {:error, {:invalid_glaw_json, Exception.message(e)}}
  end
end
