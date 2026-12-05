# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

# UNSUPPORTED(generator-capability): hand-written adversarial court over the typed capability ops.

defmodule AshGraphLaw.Adversarial.CapabilityOpsAdversarialTest do
  @moduledoc """
  Hostile input for the typed capability surface, against the real engine (`:wasm`): a request
  over 16 MiB, JSON nested deeper than 64, plan/atom counts over their limits, and non-UTF-8 bytes
  are each refused with a TYPED refusal and leave the host usable.
  """
  use AshGraphLaw.Test.CapabilityCase

  alias AshGraphLaw.Result.Sniff

  @mib 1_048_576

  defp nested(0), do: %{"leaf" => true}
  defp nested(n), do: %{"k" => nested(n - 1)}

  describe "real engine: limits" do
    @describetag :wasm
    @describetag :slow

    setup do
      {:ok, opts: engine_opts!()}
    end

    test "positive control: a 1 MiB comment-padded document is parsed", %{opts: opts} do
      text = sample_turtle() <> "\n" <> String.duplicate("# padding padding padding\n", div(@mib, 26) + 1)
      assert byte_size(text) > @mib
      assert {:ok, %{quads: 4}} = API.parse(%{text: text, dialect: "turtle"}, opts)
    end

    test "a request over 16 MiB is a typed :resource_limit for every text-taking op", %{opts: opts} do
      big = String.duplicate("a", 16 * @mib + 1)

      cases = [
        {"parse", %{text: big, dialect: "turtle"}},
        {"canonical", %{data: %{text: big}}},
        {"sparql", %{data: %{text: sample_turtle()}, query: big}},
        {"shacl", %{data: %{text: sample_turtle()}, shapes: big}},
        {"n3", %{text: big}},
        {"sniff", %{text: big}}
      ]

      for {op, args} <- cases do
        refusal = assert_refusal(typed(op, args, opts), :resource_limit)
        assert refusal.class == :blocked_resource, op
        assert byte_size(inspect(refusal)) < 20_000, "#{op}: refusal echoes the payload"
      end

      assert {:ok, _} = API.sniff(%{text: sample_turtle()}, opts), "host unusable after refusals"
    end

    test "JSON nested deeper than 64 is :resource_limit naming json_depth; 20 deep is not", %{opts: opts} do
      deep = %{rules: [nested(100)], facts: []}
      refusal = assert_refusal(API.datalog(deep, opts), :resource_limit)
      assert refusal.details["limit"] == "json_depth"
      assert refusal.details["max"] == 64
      assert refusal.details["observed"] > 64

      shallow = %{rules: [nested(20)], facts: []}
      assert {:error, refusal} = API.datalog(shallow, opts)
      refute refusal.code == :resource_limit

      assert_refusal(API.law(%{data: %{text: sample_turtle()}, steps: [nested(100)]}, opts), :resource_limit)
    end

    test "more than 1000 plan actions is :resource_limit naming plan_actions", %{opts: opts} do
      actions = for i <- 1..1001, do: %{"name" => "a#{i}"}
      step = %{"step" => "plan", "plan" => %{"actions" => actions, "goal" => ""}}

      refusal =
        assert_refusal(API.law(%{data: %{text: "<urn:a> <urn:b> <urn:c> .\n"}, steps: [step]}, opts), :resource_limit)

      assert refusal.details["limit"] == "plan_actions"
      assert refusal.details["max"] == 1000
    end

    test "more than 10000 atoms in one plan field is :resource_limit naming atoms_per_field", %{opts: opts} do
      goal = Enum.map_join(1..10_001, "", fn i -> "<urn:s#{i}> <urn:p> <urn:o> .\n" end)
      step = %{"step" => "plan", "plan" => %{"actions" => [], "goal" => goal}}

      refusal =
        assert_refusal(API.law(%{data: %{text: "<urn:a> <urn:b> <urn:c> .\n"}, steps: [step]}, opts), :resource_limit)

      assert refusal.details["limit"] == "atoms_per_field"
    end
  end

  describe "real engine: non-UTF-8 bytes" do
    @describetag :wasm
    @describetag :slow

    setup do
      {:ok, opts: engine_opts!()}
    end

    test "invalid UTF-8 in any text-taking op is :invalid_encoding before the engine, at any depth", %{opts: opts} do
      bad = "ok" <> <<0xFF, 0xC0, 0x80>> <> "secret-marker"

      cases = [
        {"sniff", %{text: bad}},
        {"parse", %{text: bad, dialect: "turtle"}},
        {"convert", %{text: bad, dialect: "turtle", to: "turtle"}},
        {"canonical", %{data: %{text: bad}}},
        {"sparql", %{data: %{text: sample_turtle()}, query: bad}},
        {"shex", %{data: %{text: sample_turtle()}, schema: bad, map: "<urn:a>@<urn:b>"}},
        {"datalog", %{rules: [], facts: [["a", "b", bad]]}},
        {"law", %{data: %{text: sample_turtle()}, steps: [%{"step" => "shacl", "shapes" => bad}]}}
      ]

      for {op, args} <- cases do
        refusal = assert_refusal(typed(op, args, opts), :invalid_encoding)
        assert refusal.class == :refused_structure, op
        refute inspect(refusal) =~ "secret-marker", "#{op}: refusal echoes the bytes"
      end

      assert {:ok, _} = API.sniff(%{text: sample_turtle()}, opts)
    end

    test "valid multibyte text next to nothing invalid is not over-blocked", %{opts: opts} do
      text = ~S(@prefix ex: <https://e/> . ex:s ex:p "héllo ✓ 😀 日本語" .)
      assert {:ok, %{quads: 1}} = API.parse(%{text: text, dialect: "turtle"}, opts)
    end

    test "a control character and NUL inside text are answered or refused, never raised", %{opts: opts} do
      for text <- ["\0", "<urn:a> <urn:b> \"\u0001\" .", "\r\n\t\e"] do
        case API.sniff(%{text: text}, opts) do
          {:ok, %Sniff{}} -> :ok
          {:error, %Refusal{code: code}} -> assert code in Refusal.codes()
        end
      end
    end
  end
end
