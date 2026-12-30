defmodule AshGraphLaw.GlawCli do
  @moduledoc """
  Direct BEAM membrane over `glaw` (`v26.12.28` / `graphlaw 26.12.29`, ABI v2
  `sha512:`, 39 registry ops, 17 registry commands across 11 nouns + `worker`).

  Resolves the `glaw` executable from `:bin` opt, `GLAW_BIN`, `PATH`
  (`System.find_executable("glaw")`), and last-resort `@default_bin`.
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
  def rdf_parse(input_path, dialect \\ "turtle", opts \\ []),
    do: exec_dialect("rdf", "parse", input_path, dialect, opts)

  @spec rdf_canon(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def rdf_canon(input_path, dialect \\ "turtle", opts \\ []),
    do: exec_dialect("rdf", "canon", input_path, dialect, opts)

  @spec n3_derive(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def n3_derive(input_path, opts \\ []) when is_binary(input_path),
    do: exec(["n3", "derive", "--input", input_path], opts)

  @spec n3_proof_check(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def n3_proof_check(source_path, proof_path, opts \\ [])
      when is_binary(source_path) and is_binary(proof_path),
      do: exec(["n3", "proof-check", "--source", source_path, "--proof", proof_path], opts)

  @spec law_parse(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def law_parse(input_path, dialect \\ "turtle", opts \\ []),
    do: exec_dialect("law", "parse", input_path, dialect, opts)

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

  @spec blackboard_verify(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def blackboard_verify(slab_path, opts \\ []) when is_binary(slab_path),
    do: exec(["blackboard", "verify", "--input", slab_path], opts)

  @spec ring_verify(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def ring_verify(dir_path, opts \\ []) when is_binary(dir_path),
    do: exec(["ring", "verify", "--dir", dir_path], opts)

  @spec exec([String.t()], keyword()) :: {:ok, map()} | {:error, term()}
  def exec(argv, opts \\ []) when is_list(argv) and is_list(opts) do
    with :ok <- validate_opts(opts),
         {:ok, bin} <- resolve_bin(opts),
         :ok <- validate_bin(bin),
         :ok <- validate_argv(argv) do
      try do
        case System.cmd(bin, argv, stderr_to_stdout: true) do
          {output, 0} ->
            decode_json(output)

          {output, code} when is_integer(code) and code != 0 ->
            {:error, {:glaw_refused, code, String.trim(output)}}
        end
      rescue
        e in ErlangError ->
          case e.original do
            reason when reason in [:enoent, :eacces, :enotdir] ->
              {:error, {:glaw_binary_missing, bin}}

            _ ->
              reraise e, __STACKTRACE__
          end
      end
    end
  end

  defp exec_dialect(noun, verb, input_path, dialect, opts)
       when is_binary(input_path) and dialect in @allowed_dialects do
    exec([noun, verb, "--input", input_path, "--dialect", dialect], opts)
  end

  defp exec_dialect(_noun, _verb, _input_path, dialect, _opts)
       when dialect not in @allowed_dialects do
    {:error, {:invalid_dialect, dialect}}
  end

  defp exec_dialect(_noun, _verb, input_path, _dialect, _opts) do
    validate_arg(input_path)
  end

  defp validate_opts(opts) do
    if Keyword.keyword?(opts), do: :ok, else: {:error, {:invalid_opts, :not_keyword_list}}
  end

  defp resolve_bin(opts) do
    case Keyword.fetch(opts, :bin) do
      {:ok, bin} -> {:ok, bin}
      :error -> resolve_env_or_path_bin()
    end
  end

  defp resolve_env_or_path_bin do
    case System.get_env("GLAW_BIN") do
      bin when is_binary(bin) and bin != "" ->
        {:ok, bin}

      _ ->
        case System.find_executable("glaw") do
          bin when is_binary(bin) ->
            {:ok, bin}

          nil ->
            case File.lstat(@default_bin) do
              {:ok, _} -> {:ok, @default_bin}
              {:error, _} -> {:error, {:glaw_binary_missing, :not_found_in_path}}
            end
        end
    end
  end

  defp validate_bin(bin) do
    with :ok <- validate_arg(bin),
         :ok <- require_absolute_path(bin) do
      case File.lstat(bin) do
        {:ok, %File.Stat{type: :symlink}} ->
          {:error, {:glaw_symlink_rejected, bin}}

        {:ok, %File.Stat{type: :regular, mode: mode}} when is_integer(mode) ->
          if Bitwise.band(mode, 0o111) != 0 do
            :ok
          else
            {:error, {:glaw_binary_not_executable, bin}}
          end

        {:ok, %File.Stat{type: type}} ->
          {:error, {:glaw_invalid_binary_type, type, bin}}

        {:error, reason} when reason in [:enoent, :eacces, :enotdir] ->
          {:error, {:glaw_binary_missing, bin}}

        {:error, reason} ->
          {:error, {:glaw_binary_stat_failed, reason, bin}}
      end
    end
  end

  defp require_absolute_path(path) do
    case Path.type(path) do
      :absolute -> :ok
      other -> {:error, {:invalid_bin_path, {other, path}}}
    end
  end

  defp validate_argv([]), do: {:error, {:invalid_argv, :empty}}

  defp validate_argv(argv) do
    Enum.reduce_while(argv, :ok, fn arg, :ok ->
      case validate_arg(arg) do
        :ok -> {:cont, :ok}
        {:error, _} = err -> {:halt, err}
      end
    end)
  end

  defp validate_arg(arg) when is_binary(arg) do
    cond do
      arg == "" or String.trim(arg) == "" -> {:error, {:invalid_arg, :empty}}
      String.contains?(arg, <<0>>) -> {:error, {:invalid_arg, :nul_byte}}
      String.contains?(arg, ["\r", "\n"]) -> {:error, {:invalid_arg, :newline}}
      true -> :ok
    end
  end

  defp validate_arg(arg), do: {:error, {:invalid_arg, {:not_binary, arg}}}

  defp decode_json(output) do
    case :json.decode(output) do
      decoded when is_map(decoded) -> {:ok, decoded}
      _ -> {:error, {:invalid_glaw_json, :expected_object}}
    end
  rescue
    e -> {:error, {:invalid_glaw_json, Exception.message(e)}}
  end
end
