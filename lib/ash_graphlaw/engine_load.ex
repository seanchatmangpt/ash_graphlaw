# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack emits this module.
# Recorded in HANDWRITTEN.md. Do not regenerate over it.

defmodule AshGraphLaw.EngineLoad do
  @moduledoc """
  The load boundary for the GraphLaw WASM engine.
  UNSUPPORTED(generator-capability): hand-written.

  `admit/2` judges the engine bytes in a fixed order before any instance
  exists, so a foreign module is refused as a typed `AshGraphLaw.Refusal` and
  never crashes a caller through `Wasmex.start_link/1`:

    1. digest pin (`:wasm_digest_mismatch`) when a hex pin is expected: a
       cheap sha256 comparison that runs BEFORE any untrusted bytes reach the
       Wasmtime compiler, so a pinned load of a foreign module costs one hash,
       not a compilation. With `expected_sha256: :unpinned` there is no pin to
       check.
    2. compile (`:wasm_invalid`)
    3. import surface: every import must be a function in the manifest's closed
       allowlist (`AshGraphLaw.WasmConfig.import_allowlist/0`), by module, name
       and type (`:wasm_import_surface_mismatch`; `details.unexpected` lists
       offending modules, `details.unexpected_functions` lists offending
       `module.name` entries)
    4. required exports `required_exports/0` (`:wasm_missing_export`)

  Only a fully admitted module is cached (`:persistent_term`, keyed by
  `{sha256, fuel?}`); `purge_cache/0` drops the cache.

  Options: `:expected_sha256` (default `AshGraphLaw.WasmConfig.expected_sha256/1`;
  `:unpinned` is the explicit opt-out), `:fuel?` (compile for a fuel-metering
  engine, default `true`).

  Telemetry: `[:ash_graphlaw, :engine, :admit]` with metadata `outcome`,
  `code`, `wasm_sha256`, `wasm_sha512`.

  ## Usage

      bytes = File.read!(AshGraphLaw.WasmConfig.vendored_path())
      {:ok, %{wasm_sha256: sha}} = AshGraphLaw.EngineLoad.admit(bytes)
      true = AshGraphLaw.EngineLoad.cached?(sha)

  ## Failure modes

  Every refusal is an `AshGraphLaw.Refusal`: `:wasm_digest_mismatch`,
  `:wasm_invalid`, `:wasm_import_surface_mismatch` (also returned when the
  manifest allowlist is unavailable) and `:wasm_missing_export`. `admit/2`
  never raises for foreign bytes.

  ## See Also

  `AshGraphLaw.WasmConfig`, `AshGraphLaw.Host`, `AshGraphLaw.Refusal`.

  GraphLaw derives and validates; nothing here authorizes or actuates.
  """

  alias AshGraphLaw.Refusal
  alias AshGraphLaw.WasmConfig

  @import_module "wasi_snapshot_preview1"
  @required_exports ["gl_alloc", "gl_call", "gl_free", "memory"]
  @event [:ash_graphlaw, :engine, :admit]

  @typedoc "An admitted engine. `engine`/`module` are handed to the host for instantiation."
  @type admitted :: %{
          wasm_sha256: String.t(),
          wasm_sha512: String.t(),
          imports: %{optional(String.t()) => term()},
          exports: %{optional(String.t()) => term()},
          engine: Wasmex.Engine.t(),
          module: Wasmex.Module.t()
        }

  @doc "Exports the engine must provide."
  @spec required_exports() :: [String.t()]
  def required_exports, do: @required_exports

  @doc "The pinned engine SHA-256 (`AshGraphLaw.WasmConfig.pinned_sha256/0`)."
  @spec pinned_sha256() :: String.t() | nil
  def pinned_sha256, do: WasmConfig.pinned_sha256()

  @doc "The pinned engine SHA-512 (`AshGraphLaw.WasmConfig.pinned_sha512/0`)."
  @spec pinned_sha512() :: String.t() | nil
  def pinned_sha512, do: WasmConfig.pinned_sha512()

  @typedoc "Options for `admit/2`."
  @type opts :: [
          expected_sha256: String.t() | :unpinned | nil,
          expected_sha512: String.t() | :unpinned | nil,
          fuel?: boolean(),
          wasm_path: String.t()
        ]

  @doc "Compiles and admits `bytes`; see the module doc for the order of checks."
  @spec admit(binary(), opts()) :: {:ok, admitted()} | {:error, Refusal.t()}
  def admit(bytes, opts \\ [])

  def admit(bytes, opts) when is_binary(bytes) and is_list(opts) do
    digest = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
    digest512 = "sha512:" <> (:crypto.hash(:sha512, bytes) |> Base.encode16(case: :lower))
    fuel? = Keyword.get(opts, :fuel?, true)
    {expected256, expected512} = expected_pins(opts)

    result =
      case :persistent_term.get(cache_key(digest, fuel?), nil) do
        %{} = entry ->
          case check_pins(digest, digest512, expected256, expected512) do
            :ok -> {:ok, entry}
            {:error, _} = err -> err
          end

        nil ->
          compile_and_admit(digest, digest512, bytes, fuel?, expected256, expected512)
      end

    emit(digest, digest512, result)
    result
  end

  def admit(_bytes, _opts) do
    refusal = Refusal.new(:wasm_invalid, "engine bytes must be a binary")
    emit(nil, nil, {:error, refusal})
    {:error, refusal}
  end

  @doc "Drops every cached compiled module."
  @spec purge_cache() :: :ok
  def purge_cache do
    for {{__MODULE__, :compiled, _, _} = key, _} <- :persistent_term.get() do
      :persistent_term.erase(key)
    end

    :ok
  end

  @doc "Whether an admitted module for `{sha256, fuel?}` is cached on this node."
  @spec cached?(String.t(), boolean()) :: boolean()
  def cached?(digest, fuel? \\ true),
    do: :persistent_term.get(cache_key(digest, fuel?), nil) != nil

  defp cache_key(digest, fuel?), do: {__MODULE__, :compiled, digest, fuel?}

  defp expected_pins(opts) do
    cond do
      Keyword.has_key?(opts, :expected_sha512) ->
        {Keyword.get(opts, :expected_sha256, :unpinned), Keyword.fetch!(opts, :expected_sha512)}

      Keyword.has_key?(opts, :expected_sha256) ->
        {Keyword.fetch!(opts, :expected_sha256), :unpinned}

      true ->
        {WasmConfig.expected_sha256(opts), WasmConfig.expected_sha512(opts)}
    end
  end

  # A hex pin is judged first: hashing is cheap, compiling untrusted bytes is not, and a
  # foreign module never needs a diagnosis when the caller already knows which bytes it
  # wants. With `:unpinned` (the caller chose the bytes) the surface diagnosis is the only
  # check that remains. Only bytes that pass every check are cached.
  defp compile_and_admit(digest, digest512, bytes, fuel?, expected256, expected512) do
    with :ok <- check_pins(digest, digest512, expected256, expected512),
         {:ok, engine, module} <- compile(bytes, fuel?),
         imports = Wasmex.Module.imports(module),
         exports = Wasmex.Module.exports(module),
         :ok <- check_imports(imports),
         :ok <- check_exports(exports) do
      entry = %{
        wasm_sha256: digest,
        wasm_sha512: digest512,
        imports: imports,
        exports: exports,
        engine: engine,
        module: module
      }

      :persistent_term.put(cache_key(digest, fuel?), entry)
      {:ok, entry}
    end
  end

  defp compile(bytes, fuel?) do
    config =
      if fuel?,
        do: Wasmex.EngineConfig.consume_fuel(%Wasmex.EngineConfig{}, true),
        else: %Wasmex.EngineConfig{}

    with {:ok, engine} <- engine_new(config),
         {:ok, store} <- store_new(engine),
         {:ok, module} <- module_compile(store, bytes) do
      {:ok, engine, module}
    end
  end

  defp engine_new(config) do
    case Wasmex.Engine.new(config) do
      {:ok, engine} -> {:ok, engine}
      {:error, reason} -> {:error, invalid(reason)}
    end
  end

  defp store_new(engine) do
    case Wasmex.Store.new(nil, engine) do
      {:ok, store} -> {:ok, store}
      {:error, reason} -> {:error, invalid(reason)}
    end
  end

  defp module_compile(store, bytes) do
    case Wasmex.Module.compile(store, bytes) do
      {:ok, module} -> {:ok, module}
      {:error, reason} -> {:error, invalid(reason)}
    end
  rescue
    error -> {:error, invalid(error)}
  end

  defp invalid(reason) do
    Refusal.new(:wasm_invalid, "engine bytes did not compile as a WebAssembly module", %{
      reason: inspect(reason, limit: 5)
    })
  end

  defp check_imports(imports) do
    case WasmConfig.import_allowlist() do
      {:ok, allow} -> judge_imports(imports, MapSet.new(allow))
      :unavailable -> {:error, allowlist_unavailable()}
    end
  end

  defp judge_imports(imports, allow) do
    unexpected_modules =
      imports |> Map.keys() |> Enum.reject(&(&1 == @import_module)) |> Enum.sort()

    unexpected_functions =
      for {module, functions} <- imports,
          module == @import_module,
          {name, type} <- functions,
          not MapSet.member?(allow, {name, type}) do
        "#{module}.#{name}"
      end
      |> Enum.sort()

    if unexpected_modules == [] and unexpected_functions == [] do
      :ok
    else
      offenders = unexpected_modules ++ unexpected_functions

      {:error,
       Refusal.new(
         :wasm_import_surface_mismatch,
         "engine imports outside the allowlist: #{Enum.join(offenders, ", ")}",
         %{
           unexpected: unexpected_modules,
           unexpected_functions: unexpected_functions,
           allowed: [@import_module],
           allowed_functions: allow |> Enum.map(&elem(&1, 0)) |> Enum.sort()
         }
       )}
    end
  end

  defp allowlist_unavailable do
    Refusal.new(
      :wasm_import_surface_mismatch,
      "no import allowlist is available (MANIFEST.json host_abi.imports unusable); refusing every engine",
      %{unexpected: [], unexpected_functions: [], allowed: [@import_module], reason: "allowlist_unavailable"}
    )
  end

  defp check_exports(exports) do
    missing = Enum.reject(@required_exports, &Map.has_key?(exports, &1))

    if missing == [] do
      :ok
    else
      {:error,
       Refusal.new(:wasm_missing_export, "engine lacks required exports: #{Enum.join(missing, ", ")}", %{
         missing: missing,
         required: @required_exports
       })}
    end
  end

  defp check_pins(digest, digest512, expected256, expected512) do
    case check_digest(digest, expected256) do
      :ok -> check_sha512_digest(digest512, expected512)
      {:error, _} = err -> err
    end
  end

  defp check_digest(_digest, :unpinned), do: :ok

  defp check_digest(digest, expected) do
    if is_binary(digest) and is_binary(expected) and byte_size(expected) == 64 and
         byte_size(digest) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, expected) and
         expected != String.duplicate("0", 64) and :crypto.hash_equals(digest, expected) do
      :ok
    else
      {:error,
       Refusal.new(:wasm_digest_mismatch, "engine sha256 does not match the pin", %{
         expected: expected,
         actual: digest
       })}
    end
  end

  defp check_sha512_digest(_digest512, :unpinned), do: :ok

  defp check_sha512_digest(digest512, expected512) do
    if valid_sha512_pin?(expected512) and is_binary(digest512) and
         byte_size(digest512) == byte_size(expected512) and
         :crypto.hash_equals(digest512, expected512) do
      :ok
    else
      {:error,
       Refusal.new(:wasm_digest_mismatch, "engine sha512 does not match the pin", %{
         expected: expected512,
         actual: digest512
       })}
    end
  end

  defp valid_sha512_pin?(pin) do
    AshGraphLaw.DigestV2.validate_sha512_prefixed(pin) == :ok
  end

  defp emit(digest, digest512, result) do
    {outcome, code} =
      case result do
        {:ok, _} -> {:admitted, nil}
        {:error, %Refusal{code: code}} -> {:refused, code}
      end

    :telemetry.execute(@event, %{}, %{
      outcome: outcome,
      code: code,
      wasm_sha256: digest,
      wasm_sha512: digest512
    })
  end
end
