# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack emits this module.
# Recorded in HANDWRITTEN.md. Do not regenerate over it.

defmodule AshGraphLaw.Host do
  @moduledoc """
  One supervised Wasmtime instance of the GraphLaw engine.
  UNSUPPORTED(generator-capability): hand-written; no pack emits a WASM host.

  GraphLaw derives and validates; it never authorizes. A `{:ok, response}`
  from `request/3` is transport success: the response map may itself say
  `"ok" => false`. Neither is authority, and neither is a receipt.

  ## ABI (GraphLaw wasm ABI version 1)

  The engine exports `gl_alloc(len) -> ptr`, `gl_call(ptr, len) -> u64` and
  `gl_free(ptr, len)`. A request is UTF-8 JSON written at a `gl_alloc` pointer;
  `gl_call` **consumes (frees) the request buffer** and returns
  `(out_ptr << 32) | out_len` (unpacked by `AshGraphLaw.ABI.unpack_result/1`);
  the host reads the UTF-8 JSON response and then `gl_free`s the response. The
  request buffer is therefore never freed after `gl_call`; it is freed only
  when the host fails between `gl_alloc` and `gl_call`. A null `gl_alloc`
  (request larger than the engine's limit) is `:resource_limit`.

  The `abi_version` reported by the `capabilities` op is checked by callers
  (`AshGraphLaw.capabilities/1`), not by the host.

  ## WASI (finding from wasmex 0.15.1 source)

  The engine imports only `wasi_snapshot_preview1`. `Wasmex.start_link/1`
  given `%{store: store, module: module}` links WASI when the store was built
  by `Wasmex.Store.new_wasi(%Wasmex.Wasi.WasiOptions{}, limits, engine)`; a
  plain `Wasmex.Store.new/2` store would leave the imports unresolved. Fuel is
  a store property (`Wasmex.StoreOrCaller.set_fuel/2`) and requires the engine
  compiled with `Wasmex.EngineConfig.consume_fuel/2`; `AshGraphLaw.EngineLoad`
  does that. The host passes no preopens, args, env or pipes: the engine gets
  no filesystem and no environment.

  ## Lifecycle

    * `init/1` never crashes. A missing or foreign engine, a digest mismatch or
      an instantiation failure leaves the server in `{:unavailable, refusal}`
      and every call returns that `AshGraphLaw.Refusal`.
    * Admission (`AshGraphLaw.EngineLoad.admit/2`) runs before
      `Wasmex.start_link/1`, so a foreign module cannot crash the caller.
    * One GenServer serializes the whole `gl_alloc` / write / `gl_call` / read /
      `gl_free` transaction; interleaving would corrupt shared instance state.
    * Every transaction starts with a fresh fuel budget.
    * Exits of the instance never kill the host; they are typed
      (`:call_exited`) and the instance is recycled from the cached module.
    * The instance is recycled after a trap, exit, timeout, fuel exhaustion or
      ABI failure, and when linear memory passes `:recycle_bytes` (linear memory
      never shrinks). The caller is answered BEFORE the recycle starts
      (`GenServer.reply/2`, then recycle), so a slow `_initialize` can never turn a
      typed refusal into a `:call_timeout`.
    * A host whose load or recycle failed is `{:unavailable, refusal}`, not dead:
      it retries the load with capped exponential backoff (`:retry_base_ms`,
      `:retry_max_ms`) and leaves the pool's `:members` registration while it is
      unavailable (see `AshGraphLaw.Pool`).
    * Requests are refused `:saturated` at two points. The caller checks the
      target mailbox against ITS OWN `:max_queue` before enqueueing (a fast path,
      best-effort: N concurrent callers can all pass it and briefly exceed the
      bound). The host then checks the queue behind each request it dequeues
      against ITS configured `:max_queue` and, when that many callers are already
      waiting, refuses the request without running it. So a host started with
      `max_queue: 1` really sheds under overload even when callers never pass
      `:max_queue`, and a shed request costs almost nothing, which drains a burst
      quickly. The hard bounds remain the per-call deadlines.
    * A response larger than `:max_response_bytes` is refused `:resource_limit`
      before it is copied out of engine memory; the engine buffer is still freed.
    * A request containing text that is not valid UTF-8 is refused
      (`:invalid_encoding`) by `AshGraphLaw.ABI.encode_request/1` before any byte
      reaches the engine.

  ## Usage

      {:ok, _pid} = AshGraphLaw.Host.start_link(name: MyApp.Host)
      true = AshGraphLaw.Host.available?(MyApp.Host)
      {:ok, response} = AshGraphLaw.Host.request(MyApp.Host, %{"op" => "capabilities"})

  ## Options

  See `t:opts/0` and `start_link/1`.

  ## Failure modes

  Transport and host failures are `{:error, %AshGraphLaw.Refusal{}}` with one of
  `:host_not_started`, `:saturated`, `:resource_limit`, `:call_timeout`,
  `:call_exited`, `:call_trapped`, `:fuel_exhausted`, `:abi_failure`,
  `:malformed_response`, `:invalid_encoding`, `:instantiation_failed`,
  `:wasm_not_vendored`, `:wasm_unreadable` or a `:wasm_*` admission code from
  `AshGraphLaw.EngineLoad`.

  ## See Also

  `AshGraphLaw.Pool`, `AshGraphLaw.EngineLoad`, `AshGraphLaw.WasmConfig`,
  `AshGraphLaw.ABI`.

  ## Timeouts, nested

  native call deadline (`timeout`) < per-step `GenServer.call` (`timeout` +
  1 s) < outer caller deadline (the sum of every step's bound + margins). The
  recycle runs after the reply, so it is outside every caller deadline.

  ## Telemetry

    * `[:ash_graphlaw, :host, :call, :stop]` `%{duration}`,
      metadata `%{op, outcome, code}`
    * `[:ash_graphlaw, :host, :recycle]` `%{count}`,
      metadata `%{reason, wasm_sha256}`
  """

  use GenServer

  alias AshGraphLaw.ABI
  alias AshGraphLaw.EngineLoad
  alias AshGraphLaw.Refusal
  alias AshGraphLaw.WasmConfig

  require Logger

  # Bound for the small ABI helper calls (gl_alloc, gl_free, _initialize probe).
  @abi_timeout 1_000
  @margin 1_000
  @recycle_codes [:abi_failure, :call_exited, :call_trapped, :call_timeout, :fuel_exhausted]
  @retry_base_ms 500
  @retry_max_ms 30_000

  @typedoc "Server reference accepted by every function in this module."
  @type server :: GenServer.server()

  @typedoc "Options for `start_link/1`."
  @type opts :: [
          name: GenServer.name() | nil,
          wasm_path: String.t(),
          bytes: binary(),
          expected_sha256: String.t() | :unpinned,
          expected_sha512: String.t() | :unpinned,
          fuel: pos_integer(),
          memory_limit_bytes: pos_integer(),
          recycle_bytes: pos_integer(),
          max_queue: pos_integer(),
          max_response_bytes: pos_integer(),
          timeout_ms: pos_integer(),
          registry: atom(),
          retry_base_ms: pos_integer(),
          retry_max_ms: pos_integer()
        ]

  @typedoc "Options for `request/3`."
  @type request_opts :: [timeout_ms: pos_integer(), max_queue: pos_integer()]

  # ---------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------

  @doc """
  Starts a host.

  Options: `:name` (default `#{inspect(__MODULE__)}`; `nil` for an unnamed pool
  member), `:wasm_path`, `:bytes` (engine bytes instead of a file),
  `:expected_sha256` (`:unpinned` opts out of the pin), `:expected_sha512` (`:unpinned` opts out of the SHA-512 pin), `:fuel`,
  `:memory_limit_bytes`, `:recycle_bytes`, `:max_queue`, `:timeout_ms`, and
  `:registry` (a duplicate-key `Registry` the host joins under `:members` while
  available and under `:unavailable` otherwise), `:max_response_bytes`,
  `:retry_base_ms`, `:retry_max_ms`.
  A missing or unloadable engine never fails the start; it becomes a typed
  refusal on every call.
  """
  @spec start_link(opts()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    case Keyword.pop(opts, :name, __MODULE__) do
      {nil, rest} -> GenServer.start_link(__MODULE__, rest)
      {name, rest} -> GenServer.start_link(__MODULE__, [{:registered_as, name} | rest], name: name)
    end
  end

  @doc """
  Runs one GraphLaw request (a string-keyed map such as `%{"op" => "law", ...}`).

  Returns the decoded response map whether the engine answered `"ok" => true`
  or `"ok" => false`; only transport and host failures are `{:error, refusal}`.
  Options: `:timeout_ms` (native call deadline in ms; see `t:request_opts/0`). Note the arity-2 form is
  `request(server, map)`; use `AshGraphLaw.Pool.request/2` to route by pool.
  """
  @spec request(server(), map(), request_opts()) :: {:ok, map()} | {:error, Refusal.t()}
  def request(server \\ __MODULE__, request, opts \\ []) when is_map(request) and is_list(opts) do
    limits = WasmConfig.limits(opts)
    timeout = limits.timeout_ms

    with {:ok, body} <- ABI.encode_request(request),
         {:ok, target} <- shed(server, limits.max_queue) do
      GenServer.call(target, {:request, body, op_of(request), timeout}, call_timeout(timeout))
    end
  catch
    :exit, {:noproc, _} ->
      {:error, Refusal.new(:host_not_started, "no host is registered as #{inspect(server)}")}

    :exit, {:timeout, _} ->
      {:error, Refusal.new(:call_timeout, "host call exceeded its outer deadline", %{op: op_of(request)})}

    :exit, reason ->
      {:error, Refusal.new(:call_exited, "host exited during the call", %{reason: inspect(reason, limit: 5)})}
  end

  @doc "Whether the host has a live, admitted engine instance."
  @spec available?(server(), timeout()) :: boolean()
  def available?(server \\ __MODULE__, timeout \\ 5_000) do
    match?({:ok, :loaded}, GenServer.call(server, :status, timeout))
  catch
    :exit, _ -> false
  end

  @doc "`%{wasm_sha256, wasm_sha512, path, recycles}` for a loaded host, or the typed refusal."
  @spec info(server(), timeout()) :: {:ok, map()} | {:error, Refusal.t()}
  def info(server \\ __MODULE__, timeout \\ 5_000), do: call_simple(server, :info, timeout)

  @doc "Current size in bytes of the engine's linear memory."
  @spec memory_size(server(), timeout()) :: {:ok, non_neg_integer()} | {:error, Refusal.t()}
  def memory_size(server \\ __MODULE__, timeout \\ 5_000), do: call_simple(server, :memory_size, timeout)

  @doc """
  SHA-512 hex digest (128 lowercase hex chars) of `data` via OTP built-in `:crypto`.
  """
  @spec sha512_digest(binary()) :: String.t()
  def sha512_digest(data) when is_binary(data) do
    :crypto.hash(:sha512, data) |> Base.encode16(case: :lower)
  end

  @doc """
  Deprecated compatibility alias for `sha512_digest/1`.
  """
  @deprecated "Use sha512_digest/1 (ABI v2 full 128-hex lowercase sha512:)"
  @spec b3sum_digest(binary()) :: String.t()
  def b3sum_digest(data) when is_binary(data), do: sha512_digest(data)

  defp call_simple(server, message, timeout) do
    GenServer.call(server, message, timeout)
  catch
    :exit, {:noproc, _} ->
      {:error, Refusal.new(:host_not_started, "no host is registered as #{inspect(server)}")}

    :exit, {:timeout, _} ->
      {:error, Refusal.new(:call_timeout, "host did not answer #{message} in time")}
  end

  defp op_of(request), do: Map.get(request, "op") || Map.get(request, :op)

  defp shed(server, max_queue) do
    case GenServer.whereis(server) do
      pid when is_pid(pid) ->
        case Process.info(pid, :message_queue_len) do
          {:message_queue_len, len} when len >= max_queue ->
            {:error, Refusal.new(:saturated, "host mailbox holds #{len} messages", %{queue: len, max_queue: max_queue})}

          {:message_queue_len, _len} ->
            {:ok, server}

          nil ->
            {:ok, server}
        end

      nil ->
        {:ok, server}

      {_name, _node} ->
        {:ok, server}
    end
  end

  # The caller outlives every inner step: alloc + call + free, each with its
  # own margin, plus the recycle window.
  defp call_timeout(timeout), do: timeout + @margin + 2 * (@abi_timeout + @margin) + @margin

  # ---------------------------------------------------------------------
  # GenServer
  # ---------------------------------------------------------------------

  @impl GenServer
  def init(opts) do
    Process.flag(:trap_exit, true)
    default? = Keyword.get(opts, :registered_as) == __MODULE__
    context = %{default?: default?, opts: opts, registry: Keyword.get(opts, :registry), retries: 0}

    case load(opts) do
      {:ok, state} ->
        {:ok, state |> Map.merge(context) |> announce(:available)}

      {:error, %Refusal{} = refusal} ->
        Logger.warning("AshGraphLaw.Host: engine unavailable (#{refusal.code}: #{refusal.message}).")
        {:ok, context |> Map.put(:status, {:unavailable, refusal}) |> announce(:unavailable) |> schedule_retry()}
    end
  end

  @impl GenServer
  def handle_call(:status, _from, %{status: :loaded} = state), do: {:reply, {:ok, :loaded}, state}
  def handle_call(_message, _from, %{status: {:unavailable, refusal}} = state), do: {:reply, {:error, refusal}, state}

  def handle_call(:info, _from, state) do
    {:reply, {:ok, Map.take(state, [:wasm_sha256, :wasm_sha512, :path, :recycles])}, state}
  end

  def handle_call(:memory_size, _from, %{store: store, memory: memory} = state) do
    {:reply, {:ok, Wasmex.Memory.size(store, memory)}, state}
  end

  def handle_call({:request, body, op, timeout}, from, state) do
    case saturated(state) do
      nil -> run_request(body, op, timeout, from, state)
      refusal -> {:reply, {:error, refusal}, state}
    end
  end

  # Server-side shedding with the host's own configured bound.
  defp saturated(%{limits: %{max_queue: max_queue}}) do
    {:message_queue_len, waiting} = Process.info(self(), :message_queue_len)

    if waiting >= max_queue,
      do:
        Refusal.new(:saturated, "host has #{waiting} requests waiting behind this one", %{
          queue: waiting,
          max_queue: max_queue
        })
  end

  defp run_request(body, op, timeout, from, state) do
    started = System.monotonic_time()

    :telemetry.execute(
      [:ash_graphlaw, :host, :call, :start],
      %{system_time: System.system_time()},
      %{op: op, server: self()}
    )

    :ok = Wasmex.StoreOrCaller.set_fuel(state.store, state.limits.fuel)
    result = transact(state, body, timeout)
    emit_call(started, op, result)
    # Answer first: a recycle can take seconds (`_initialize`), and the caller's deadline
    # covers the transaction, not the housekeeping after it.
    GenServer.reply(from, result)
    {:noreply, maybe_recycle(state, result)}
  end

  @impl GenServer
  # The instance is linked and this host traps exits: replace it, do not die.
  def handle_info({:EXIT, pid, reason}, %{status: :loaded, pid: pid} = state) do
    {:noreply, recycle(state, {:instance_exit, inspect(reason, limit: 5)})}
  end

  def handle_info(:retry_load, %{status: {:unavailable, _}} = state) do
    case load(state.opts) do
      {:ok, loaded} ->
        Logger.info("AshGraphLaw.Host: engine available again after #{state.retries + 1} retry(ies).")

        live =
          state
          |> Map.take([:default?, :opts, :registry])
          |> Map.merge(loaded)
          |> Map.put(:retries, 0)

        {:noreply, announce(live, :available)}

      {:error, %Refusal{} = refusal} ->
        {:noreply, %{state | status: {:unavailable, refusal}, retries: state.retries + 1} |> schedule_retry()}
    end
  end

  def handle_info(:retry_load, state), do: {:noreply, state}

  def handle_info(_message, state), do: {:noreply, state}

  # ---------------------------------------------------------------------
  # Loading and instantiation
  # ---------------------------------------------------------------------

  # Registry membership mirrors availability: a routable host is under `:members`, an
  # unavailable one under `:unavailable` (so the pool never routes to it while it heals).
  defp announce(%{registry: nil} = state, _availability), do: state

  defp announce(%{registry: registry} = state, availability) do
    {join, leave} = if availability == :available, do: {:members, :unavailable}, else: {:unavailable, :members}
    Registry.unregister(registry, leave)
    Registry.unregister(registry, join)
    {:ok, _} = Registry.register(registry, join, nil)
    state
  end

  defp schedule_retry(%{opts: opts, retries: retries} = state) do
    base = Keyword.get(opts, :retry_base_ms, @retry_base_ms)
    cap = Keyword.get(opts, :retry_max_ms, @retry_max_ms)
    delay = min(cap, base * Integer.pow(2, min(retries, 16)))
    Process.send_after(self(), :retry_load, delay)
    state
  end

  defp load(opts) do
    path = WasmConfig.wasm_path(opts)
    expected_256 = WasmConfig.expected_sha256(opts)
    expected_512 = resolve_expected_sha512(opts, expected_256)

    with {:ok, bytes} <- read_bytes(path, opts),
         :ok <- require_pin(expected_256),
         :ok <- require_pin(expected_512),
         {:ok, admitted} <-
           EngineLoad.admit(bytes,
             expected_sha256: expected_256,
             expected_sha512: expected_512,
             fuel?: true
           ) do
      state = %{
        status: :loaded,
        path: path,
        opts: opts,
        wasm_sha256: admitted.wasm_sha256,
        wasm_sha512: admitted.wasm_sha512,
        engine: admitted.engine,
        module: admitted.module,
        initialize?: Map.has_key?(admitted.exports, "_initialize"),
        limits: WasmConfig.limits(opts),
        recycles: 0
      }

      instantiate(state)
    end
  end

  defp resolve_expected_sha512(opts, expected_256) do
    cond do
      Keyword.has_key?(opts, :expected_sha512) ->
        Keyword.fetch!(opts, :expected_sha512)

      Keyword.has_key?(opts, :expected_sha256) or expected_256 == :unpinned ->
        :unpinned

      true ->
        WasmConfig.expected_sha512(opts)
    end
  end

  # A nil pin means the manifest is unusable; that is a refusal, never "unpinned".
  defp require_pin(nil),
    do: {:error, Refusal.new(:wasm_digest_mismatch, "no engine pin is available (MANIFEST.json unusable)")}

  defp require_pin(_expected), do: :ok

  defp read_bytes(path, opts) do
    case Keyword.fetch(opts, :bytes) do
      {:ok, bytes} when is_binary(bytes) -> {:ok, bytes}
      _ -> read_file(path)
    end
  end

  defp read_file(path) do
    with {:ok, %File.Stat{type: :regular}} <- File.lstat(path),
         {:ok, bytes} <- File.read(path) do
      {:ok, bytes}
    else
      {:ok, %File.Stat{type: type}} ->
        {:error,
         Refusal.new(:wasm_unreadable, "cannot read #{path}: non-regular file (#{type})", %{path: path, type: type})}

      {:error, :enoent} ->
        {:error, Refusal.new(:wasm_not_vendored, "no engine at #{path}; run `mix ash_graphlaw.vendor`", %{path: path})}

      {:error, reason} ->
        {:error, Refusal.new(:wasm_unreadable, "cannot read #{path}: #{:file.format_error(reason)}", %{path: path})}
    end
  end

  # One fresh WASI store + instance over the cached compiled module.
  defp instantiate(%{engine: engine, module: module, limits: limits} = state) do
    memory_limits = %Wasmex.StoreLimits{
      memory_size: limits.memory_limit_bytes,
      table_elements: limits.table_elements,
      instances: limits.instances,
      tables: limits.tables,
      memories: limits.memories
    }

    with {:ok, store} <- new_store(memory_limits, engine),
         :ok <- Wasmex.StoreOrCaller.set_fuel(store, max(limits.fuel, limits.instantiate_fuel)),
         {:ok, pid} <- start_instance(store, module) do
      try do
        with {:ok, store} <- Wasmex.store(pid),
             {:ok, memory} <- Wasmex.memory(pid),
             live = Map.merge(state, %{pid: pid, store: store, memory: memory}),
             :ok <- run_initialize(live) do
          {:ok, live}
        else
          {:error, %Refusal{}} = refusal ->
            cleanup_instance(pid)
            refusal

          other ->
            cleanup_instance(pid)
            {:error, failed_instantiation(other)}
        end
      rescue
        error ->
          cleanup_instance(pid)
          {:error, failed_instantiation(error)}
      end
    else
      {:error, %Refusal{}} = refusal -> refusal
      other -> {:error, failed_instantiation(other)}
    end
  end

  defp cleanup_instance(pid) when is_pid(pid) do
    Process.unlink(pid)
    Process.exit(pid, :kill)
  end

  defp new_store(memory_limits, engine) do
    Wasmex.Store.new_wasi(%Wasmex.Wasi.WasiOptions{}, memory_limits, engine)
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp start_instance(store, module) do
    Wasmex.start_link(%{store: store, module: module})
  rescue
    error -> {:error, Exception.message(error)}
  catch
    :exit, reason -> {:error, reason}
  end

  defp failed_instantiation(reason) do
    Refusal.new(:instantiation_failed, "engine instantiation failed", %{reason: inspect(reason, limit: 5)})
  end

  # Reactor-style modules export `_initialize`; call it exactly once per instance.
  defp run_initialize(%{initialize?: false}), do: :ok

  defp run_initialize(state) do
    case call_raw(state, "_initialize", [], @abi_timeout * 10) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, classify(reason)}
    end
  end

  defp recycle(%{pid: old} = state, reason) do
    Process.unlink(old)
    Process.exit(old, :kill)
    :erlang.garbage_collect(self())
    count = state.recycles + 1

    :telemetry.execute([:ash_graphlaw, :host, :recycle], %{count: count}, %{
      reason: reason,
      wasm_sha256: state.wasm_sha256
    })

    case instantiate(state) do
      {:ok, fresh} ->
        %{fresh | recycles: count}

      {:error, refusal} ->
        Logger.warning("AshGraphLaw.Host: recycle failed (#{refusal.code}); host is unavailable, retrying.")

        state
        |> Map.take([:default?, :opts, :registry])
        |> Map.merge(%{status: {:unavailable, refusal}, retries: 0})
        |> announce(:unavailable)
        |> schedule_retry()
    end
  end

  defp maybe_recycle(state, {:error, %Refusal{code: code}}) when code in @recycle_codes, do: recycle(state, code)

  defp maybe_recycle(%{store: store, memory: memory, limits: limits} = state, _result) do
    if Wasmex.Memory.size(store, memory) > limits.recycle_bytes,
      do: recycle(state, :memory_high_water),
      else: state
  end

  # ---------------------------------------------------------------------
  # The ABI transaction
  # ---------------------------------------------------------------------

  defp transact(state, body, timeout) do
    len = byte_size(body)

    with {:ok, ptr} <- alloc(state, len),
         :ok <- write_request(state, ptr, body),
         {:ok, packed} <- call_engine(state, ptr, len, timeout) do
      read_response(state, packed)
    end
  end

  defp alloc(state, len) do
    case call_raw(state, "gl_alloc", [len], @abi_timeout) do
      {:ok, [ptr]} when is_integer(ptr) and ptr > 0 ->
        {:ok, ptr}

      {:ok, [0]} ->
        {:error, Refusal.new(:resource_limit, "gl_alloc refused a #{len}-byte request", %{bytes: len})}

      {:ok, other} ->
        {:error,
         Refusal.new(:abi_failure, "gl_alloc returned an unexpected value", %{step: :gl_alloc, detail: inspect(other)})}

      {:error, reason} ->
        {:error, classify(reason)}
    end
  end

  # gl_call has not consumed the buffer yet, so a failed write must free it.
  defp write_request(%{store: store, memory: memory} = state, ptr, body) do
    # write_binary/4 returns :ok or raises; anything raised takes the rescue below, which frees
    # the request buffer that gl_call has not consumed yet.
    :ok = Wasmex.Memory.write_binary(store, memory, ptr, body)
  rescue
    error ->
      _ = call_raw(state, "gl_free", [ptr, byte_size(body)], @abi_timeout)

      {:error,
       Refusal.new(:abi_failure, "writing the request failed", %{step: :write_binary, detail: Exception.message(error)})}
  end

  # gl_call consumes (frees) the request buffer: no gl_free for it after this.
  defp call_engine(state, ptr, len, timeout) do
    case call_raw(state, "gl_call", [ptr, len], timeout) do
      {:ok, [packed]} when is_integer(packed) ->
        {:ok, packed}

      {:ok, other} ->
        {:error,
         Refusal.new(:abi_failure, "gl_call returned an unexpected value", %{step: :gl_call, detail: inspect(other)})}

      {:error, reason} ->
        {:error, classify(reason)}
    end
  end

  defp read_response(state, packed) do
    case ABI.unpack_result(packed) do
      {0, 0} ->
        {:error, Refusal.new(:abi_failure, "gl_call returned an empty result slot", %{step: :read_result})}

      {out_ptr, out_len} ->
        try do
          if out_len > state.limits.max_response_bytes do
            {:error,
             Refusal.new(:resource_limit, "engine response of #{out_len} bytes exceeds the response cap", %{
               bytes: out_len,
               max_response_bytes: state.limits.max_response_bytes
             })}
          else
            state |> read_memory(out_ptr, out_len) |> decode()
          end
        after
          # Runs even when the read raises, so a failed read cannot leak memory.
          _ = call_raw(state, "gl_free", [out_ptr, out_len], @abi_timeout)
        end
    end
  end

  defp read_memory(%{store: store, memory: memory}, ptr, len) do
    {:ok, Wasmex.Memory.read_binary(store, memory, ptr, len)}
  rescue
    error ->
      {:error,
       Refusal.new(:abi_failure, "reading the response failed", %{step: :read_result, detail: Exception.message(error)})}
  end

  defp decode({:ok, bytes}) when is_binary(bytes) do
    case ABI.decode_response(bytes) do
      {:ok, response} ->
        {:ok, response}

      {:error, %Refusal{code: :invalid_json}} = error ->
        if String.valid?(bytes),
          do: error,
          else: {:error, Refusal.new(:malformed_response, "engine response is not valid UTF-8")}

      {:error, %Refusal{}} = refusal ->
        refusal
    end
  end

  defp decode({:error, %Refusal{}} = error), do: error

  # Direct call into the Wasmex GenServer so the native deadline (`timeout`)
  # and the caller deadline (`timeout` + 1 s) differ: the native interrupt fires
  # first and returns `{:error, _}`. Any exit is caught and typed; it must never
  # propagate into this host's handle_call/3.
  defp call_raw(%{pid: pid}, fun, params, timeout) do
    GenServer.call(pid, {:call_function, fun, params, timeout}, timeout + @margin)
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp classify({:exit, reason}) do
    Refusal.new(:call_exited, "engine instance exited during the call", %{reason: inspect(reason, limit: 5)})
  end

  defp classify(reason) when is_binary(reason) do
    down = String.downcase(reason)

    cond do
      String.contains?(down, "fuel") ->
        Refusal.new(:fuel_exhausted, "engine exhausted its fuel budget", %{reason: reason})

      String.contains?(down, ["interrupt", "timeout", "deadline", "epoch"]) ->
        Refusal.new(:call_timeout, "engine call exceeded its deadline", %{reason: reason})

      true ->
        Refusal.new(:call_trapped, "engine call trapped", %{reason: reason})
    end
  end

  defp classify(reason) do
    Refusal.new(:abi_failure, "engine call failed in an unclassified way", %{reason: inspect(reason, limit: 5)})
  end

  defp emit_call(started, op, result) do
    {outcome, code} =
      case result do
        {:ok, %{"ok" => true}} -> {:ok, nil}
        {:ok, _} -> {:refused, nil}
        {:error, %Refusal{code: code}} -> {:error, code}
      end

    :telemetry.execute(
      [:ash_graphlaw, :host, :call, :stop],
      %{duration: System.monotonic_time() - started},
      %{op: op, outcome: outcome, code: code, server: self()}
    )
  end
end
