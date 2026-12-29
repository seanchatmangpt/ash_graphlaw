# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.EngineSeamTest do
  @moduledoc """
  The engine seam contract, against real collaborators only:

    * with `FMAM_POPCORN` unset, the default engine is the real Wasmex pool and it answers one
      real `capabilities` request from the vendored engine;
    * `CanonicalJSON.sha512/1` emits a full 128-char lowercase hex `sha512:` digest accepted by
      `CanonicalJSON.validate_sha512_digest!/1` (and malformed digests are refused), while the
      legacy host compat shim (`Host.b3sum_digest/1`) matches `Host.sha512_digest/1`;
    * with no engine configured (a Popcorn build, or an explicit `nil`), `evaluate/2` returns
      the existing typed refusal (`:host_not_started`), never a fake success.

  No mocks, no stubs.
  """

  # UNSUPPORTED(generator-capability): hand-written Chicago test.
  use AshGraphLaw.Test.Case, async: false

  # Under FMAM_POPCORN=1, Host is rejected from compilation; the :host test below is
  # excluded there by test_helper.exs, so suppress the compile-time undefined-module warning.
  @compile {:no_warn_undefined, AshGraphLaw.Host}

  alias AshGraphLaw.Capability.CanonicalJSON
  alias AshGraphLaw.Engine
  alias AshGraphLaw.Host

  @term %{"b" => [true, nil, "x"], "a" => 1, "nested" => %{"k" => "v"}}

  setup do
    saved = [
      popcorn: System.get_env("FMAM_POPCORN"),
      engine: app_env(:engine)
    ]

    on_exit(fn -> restore(saved) end)
    :ok
  end

  describe "the default engine on the host build" do
    @describetag :wasm

    test "with FMAM_POPCORN unset the default engine is the Wasmex pool and answers one real request" do
      System.delete_env("FMAM_POPCORN")
      Application.delete_env(:ash_graphlaw, :engine)

      # The pool opts pass through to every host. `:unpinned` is EngineLoad's caller-opted
      # bytes path (surface diagnosis only, no pin): this test owns the seam, not the pin, and
      # while MANIFEST.json and the vendored engine are mid-bump the pinned path refuses.
      start_pool!(size: 1, expected_sha256: :unpinned)

      assert {:ok, %{"ok" => true} = response} = Engine.evaluate(%{"op" => "capabilities"})
      assert is_integer(response["abi_version"])
    end
  end

  describe "the canonical SHA-512 digest seam" do
    @tag :host
    test "CanonicalJSON.sha512/1 emits a valid 128-hex sha512 digest and Host compat shim matches sha512_digest/1" do
      System.delete_env("FMAM_POPCORN")

      digest = CanonicalJSON.sha512(@term)
      assert digest =~ ~r/\Asha512:[0-9a-f]{128}\z/
      assert CanonicalJSON.validate_sha512_digest!(digest) == digest

      assert byte_size(Host.b3sum_digest("probe")) == 128
      assert Host.b3sum_digest("probe") == Host.sha512_digest("probe")
    end

    test "CanonicalJSON.validate_sha512_digest!/1 refuses malformed digests" do
      assert_raise ArgumentError, ~r/expected "sha512:"/, fn ->
        CanonicalJSON.validate_sha512_digest!("not-hex")
      end

      assert_raise ArgumentError, ~r/expected "sha512:"/, fn ->
        CanonicalJSON.validate_sha512_digest!("sha512:deadbeef")
      end

      assert_raise ArgumentError, ~r/128 lowercase hex/, fn ->
        CanonicalJSON.validate_sha512_digest!("sha512:" <> String.duplicate("A", 128))
      end

      assert_raise ArgumentError, ~r/all-zero/, fn ->
        CanonicalJSON.validate_sha512_digest!("sha512:" <> String.duplicate("0", 128))
      end
    end
  end

  describe "the facade routes through the engine seam" do
    test "under the popcorn profile a facade call with no engine configured returns the typed refusal, not a crash" do
      Application.delete_env(:ash_graphlaw, :engine)
      System.put_env("FMAM_POPCORN", "1")

      assert {:error, %Refusal{code: :host_not_started}} =
               AshGraphLaw.call(%{"op" => "capabilities"})

      assert AshGraphLaw.engine_sha256() == nil
    end

    test "with an injected engine the facade returns that engine's result" do
      System.delete_env("FMAM_POPCORN")
      Application.put_env(:ash_graphlaw, :engine, AshGraphLaw.EngineSeamTest.InjectedEngine)

      assert {:ok, %{"ok" => true, "engine" => "injected", "op" => "capabilities"}} =
               AshGraphLaw.call(%{"op" => "capabilities"})

      # The configured engine answers the identity probe through its own info/1.
      assert AshGraphLaw.engine_sha256() == "injected-digest"
    end
  end

  describe "no engine configured" do
    test "the Popcorn build refuses with the existing typed refusal" do
      Application.delete_env(:ash_graphlaw, :engine)
      System.put_env("FMAM_POPCORN", "1")

      assert {:error, %Refusal{code: :host_not_started}} =
               Engine.evaluate(%{"op" => "capabilities"})
    end

    test "an explicitly configured nil engine refuses on the host build too" do
      System.delete_env("FMAM_POPCORN")
      Application.put_env(:ash_graphlaw, :engine, nil)

      assert {:error, %Refusal{code: :host_not_started}} =
               Engine.evaluate(%{"op" => "capabilities"})
    end
  end

  describe "the facade default on the host build" do
    @describetag :wasm

    test "with FMAM_POPCORN unset the facade answers one real request through the default Pool" do
      System.delete_env("FMAM_POPCORN")
      Application.delete_env(:ash_graphlaw, :engine)
      start_pool!(size: 1, expected_sha256: :unpinned)

      assert {:ok, %{"ok" => true}} = AshGraphLaw.call(%{"op" => "capabilities"})
    end

    test "an explicit :server targets that host directly through the seam" do
      System.delete_env("FMAM_POPCORN")
      Application.delete_env(:ash_graphlaw, :engine)
      pid = start_host!(expected_sha256: :unpinned)

      assert {:ok, %{"ok" => true}} = AshGraphLaw.call(%{"op" => "capabilities"}, server: pid)
      assert is_binary(AshGraphLaw.engine_sha256(server: pid))
    end
  end

  defmodule InjectedEngine do
    @moduledoc "A real AshGraphLaw.Engine implementation injected by tests; the WASM engine is never stubbed."
    @behaviour AshGraphLaw.Engine

    @impl true
    def evaluate(request, _opts) do
      {:ok, %{"ok" => true, "engine" => "injected", "op" => request["op"]}}
    end

    @impl true
    def info(_opts), do: {:ok, %{wasm_sha256: "injected-digest"}}
  end

  defp app_env(key) do
    case Application.get_env(:ash_graphlaw, key, :__absent__) do
      :__absent__ -> :absent
      value -> {:set, value}
    end
  end

  defp restore(saved) do
    case saved[:popcorn] do
      nil -> System.delete_env("FMAM_POPCORN")
      value -> System.put_env("FMAM_POPCORN", value)
    end

    restore_env(:engine, saved[:engine])
  end

  defp restore_env(key, :absent), do: Application.delete_env(:ash_graphlaw, key)
  defp restore_env(key, {:set, value}), do: Application.put_env(:ash_graphlaw, key, value)
end
