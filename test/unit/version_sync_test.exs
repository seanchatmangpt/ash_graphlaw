# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.VersionSyncTest do
  @moduledoc """
  graphlaw_version must be one value across priv/graphlaw/MANIFEST.json,
  priv/graphlaw/capability-registry.json, priv/graphlaw/capability-registry.ttl, ontology.ttl
  and the fnox vendor pin table (fnox/vendor/graphlaw/PIN-TABLE.md next to the repo, or $GRAPHLAW_PIN_TABLE; ash_graphlaw row).
  The version of record is read from MANIFEST.json, not hardcoded.
  gates/070 checks package-kind and calver shape, not graphlaw_version across files; this test
  compares the values themselves. Real files, a real tmp copy for the mutation.
  """

  # UNSUPPORTED(generator-capability): hand-written Chicago test.
  use ExUnit.Case, async: true

  @manifest "priv/graphlaw/MANIFEST.json"
  @registry_json "priv/graphlaw/capability-registry.json"
  @registry_ttl "priv/graphlaw/capability-registry.ttl"
  @ontology "ontology.ttl"
  @manifest_abs Path.expand("../../priv/graphlaw/MANIFEST.json", __DIR__)
  @external_resource @manifest_abs
  @record @manifest_abs |> File.read!() |> Jason.decode!() |> Map.fetch!("graphlaw_version")
  @pin_table System.get_env(
               "GRAPHLAW_PIN_TABLE",
               Path.expand("../../../fnox/vendor/graphlaw/PIN-TABLE.md", __DIR__)
             )

  @doc false
  def find_key(%{} = map, key) do
    case Map.fetch(map, key) do
      {:ok, v} -> v
      :error -> map |> Map.values() |> Enum.find_value(&find_key(&1, key))
    end
  end

  def find_key(list, key) when is_list(list), do: Enum.find_value(list, &find_key(&1, key))
  def find_key(_, _), do: nil

  defp json_version(path), do: path |> File.read!() |> Jason.decode!() |> find_key("graphlaw_version")

  defp ttl_version(path, predicate) do
    [_, v] = Regex.run(~r/#{predicate}\s+"([^"]+)"/, File.read!(path))
    v
  end

  # The ash_graphlaw-priv row of the pin table; its version is a label of the vendored copy.
  defp pin_version(path) do
    File.exists?(path) ||
      flunk("vendor pin table missing at #{path}; set GRAPHLAW_PIN_TABLE to its location")

    case Regex.run(~r/^\| ash_graphlaw-priv \| (\d+\.\d+\.\d+)\b[^|]*\|/m, File.read!(path)) do
      [_, v] ->
        v

      nil ->
        flunk("#{path}: no `| ash_graphlaw-priv | <calver> ...|` row with a leading x.y.z version token")
    end
  end

  # Replace exactly the field each source parser reads, never a first textual occurrence.
  defp mutate_field(path, text) when path in [@manifest, @registry_json],
    do: replace_field(~r/("graphlaw_version"\s*:\s*")[^"]+(")/, text)

  defp mutate_field(@registry_ttl, text),
    do: replace_field(~r/(gac:graphlawVersion\s+")[^"]+(")/, text)

  defp mutate_field(@ontology, text),
    do: replace_field(~r/(glx:graphLawVersion\s+")[^"]+(")/, text)

  defp replace_field(regex, text) do
    mutated = Regex.replace(regex, text, "\\g{1}99.1.1\\g{2}", global: false)
    refute mutated == text, "mutation did not change the parsed field"
    mutated
  end

  defp sources(manifest_path) do
    [
      {@manifest, json_version(manifest_path)},
      {@registry_json, json_version(@registry_json)},
      {@registry_ttl, ttl_version(@registry_ttl, "gac:graphlawVersion")},
      {@ontology, ttl_version(@ontology, "glx:graphLawVersion")},
      {@pin_table, pin_version(@pin_table)}
    ]
  end

  defp check(sources) do
    case sources |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
      [_one] -> :ok
      _many -> {:error, {:version_mismatch, sources}}
    end
  end

  test "positive control: every source yields a calver string" do
    for {path, v} <- sources(@manifest) do
      assert is_binary(v) and v =~ ~r/^\d{2}\.\d{1,2}\.\d{1,2}\z/, "#{path}: #{inspect(v)}"
    end
  end

  test "graphlaw_version is one value across manifest, registries, ontology and the vendor pin" do
    assert :ok = check(sources(@manifest))
  end

  test "a mutated MANIFEST.json graphlaw_version is refused" do
    tmp = Path.join(System.tmp_dir!(), "manifest-#{System.unique_integer([:positive])}.json")
    on_exit(fn -> File.rm(tmp) end)

    original = File.read!(@manifest)
    File.write!(tmp, mutate_field(@manifest, original))
    assert {:error, {:version_mismatch, _}} = check(sources(tmp))
  end

  test "every source equals the version of record (MANIFEST.json graphlaw_version)" do
    for {path, v} <- sources(@manifest), do: assert(v == @record, path)
  end

  test "a mutated value in any single source is refused" do
    for {path, _} <- sources(@manifest), path != @pin_table do
      tmp = Path.join(System.tmp_dir!(), "vs-#{System.unique_integer([:positive])}")
      on_exit(fn -> File.rm(tmp) end)
      File.write!(tmp, mutate_field(path, File.read!(path)))

      mutated =
        Enum.map(sources(@manifest), fn
          {^path, _} -> {path, json_or_ttl(path, tmp)}
          other -> other
        end)

      assert {:error, {:version_mismatch, _}} = check(mutated), path
    end
  end

  defp json_or_ttl(@manifest, tmp), do: json_version(tmp)
  defp json_or_ttl(@registry_json, tmp), do: json_version(tmp)
  defp json_or_ttl(@registry_ttl, tmp), do: ttl_version(tmp, "gac:graphlawVersion")
  defp json_or_ttl(@ontology, tmp), do: ttl_version(tmp, "glx:graphLawVersion")

  test "gates 070 and 090 carry the version-of-record and registry-drift contracts" do
    assert File.read!("gates/070_version_sync_contract.rq") =~ "engine_version_not_of_record"
    assert File.read!("gates/090_registry_sync_contract.rq") =~ "registry_engine_version_drift"
  end
end
