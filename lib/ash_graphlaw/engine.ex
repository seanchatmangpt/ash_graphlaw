# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack emits the engine seam.

defmodule AshGraphLaw.Engine do
  @moduledoc """
  The engine seam: the one call the pure DSL needs, dispatched to an injected engine.

  UNSUPPORTED(generator-capability): hand-written; no pack emits a host seam.

  `evaluate/2` is the single entry point pure-Elixir callers (the typed capability surface and
  the DSL changes/validations/calculations) use to reach a GraphLaw engine. This module is
  pure: no Wasmex, no file system, no shell-outs. It compiles unchanged under the Popcorn
  profile (`FMAM_POPCORN=1`).

  Resolution order:

    1. `config :ash_graphlaw, :engine` set to a module implementing this behaviour: that
       engine answers, on every build.
    2. No engine configured: the host build routes to `AshGraphLaw.Pool` (the Wasmex
       implementation, unchanged), honoring `opts[:server]` for direct host targeting; the
       Popcorn build refuses -- there is no fallback that pretends success.
    3. A configured `nil` refuses on every build, so a host application can pin "no engine"
       explicitly.

  The refusal is the existing typed `%AshGraphLaw.Refusal{}` with code `:host_not_started`.

  GraphLaw derives and validates; nothing here authorizes or actuates.
  """

  @typedoc "A request is a string-keyed map such as `%{\"op\" => \"capabilities\"}`."
  @type request :: map()

  @typedoc "Response options pass through to the engine unchanged."
  @type opts :: keyword()

  @callback evaluate(request(), opts()) :: {:ok, map()} | {:error, AshGraphLaw.Refusal.t()}
  @callback info(opts()) :: {:ok, map()} | {:error, AshGraphLaw.Refusal.t()}
  @optional_callbacks info: 1

  # Baked at compile time: a module compiled under FMAM_POPCORN=1 has no host, even when the
  # embedding shell clears the variable. The runtime check lets an embedding opt in without a
  # rebuild and is what makes the refusal branch testable on a host build.
  @popcorn_build? System.get_env("FMAM_POPCORN") == "1"

  @doc """
  Evaluates one GraphLaw request through the configured engine.

  Returns the engine's `{:ok, response}` (the response map may itself say `"ok" => false`) or
  `{:error, %AshGraphLaw.Refusal{}}`. See the resolution order in the module docs.
  """
  @spec evaluate(request(), opts()) :: {:ok, map()} | {:error, AshGraphLaw.Refusal.t()}
  def evaluate(request, opts \\ []) when is_map(request) and is_list(opts) do
    case Application.get_env(:ash_graphlaw, :engine, :default) do
      :default -> default_engine(request, opts)
      nil -> refused()
      engine -> engine.evaluate(request, opts)
    end
  end

  defp default_engine(request, opts) do
    if popcorn?() do
      refused()
    else
      case Keyword.get(opts, :server, AshGraphLaw.Pool) do
        AshGraphLaw.Pool -> AshGraphLaw.Pool.request(request, opts)
        server -> AshGraphLaw.Host.request(server, request, opts)
      end
    end
  end

  @doc """
  Engine identity probe behind `AshGraphLaw.engine_sha256/1`.

  Same resolution order as `evaluate/2`: a configured engine answers through its own
  `info/1` when it exports one (otherwise the typed refusal); the host build probes
  `AshGraphLaw.Pool.info/1` or the host named in `opts[:server]`; the Popcorn build refuses.
  """
  @spec info(opts()) :: {:ok, map()} | {:error, AshGraphLaw.Refusal.t()}
  def info(opts \\ []) when is_list(opts) do
    case Application.get_env(:ash_graphlaw, :engine, :default) do
      :default -> default_info(opts)
      nil -> refused()
      engine -> engine_info(engine, opts)
    end
  end

  defp default_info(opts) do
    if popcorn?() do
      refused()
    else
      case Keyword.get(opts, :server, AshGraphLaw.Pool) do
        AshGraphLaw.Pool -> AshGraphLaw.Pool.info()
        server -> AshGraphLaw.Host.info(server)
      end
    end
  end

  defp engine_info(engine, opts) do
    if Code.ensure_loaded?(engine) and function_exported?(engine, :info, 1) do
      engine.info(opts)
    else
      refused()
    end
  end

  defp popcorn?, do: @popcorn_build? or System.get_env("FMAM_POPCORN") == "1"

  defp refused do
    {:error,
     AshGraphLaw.Refusal.new(
       :host_not_started,
       "no engine is configured and this build has no Wasmex host; inject one with config :ash_graphlaw, :engine"
     )}
  end
end
