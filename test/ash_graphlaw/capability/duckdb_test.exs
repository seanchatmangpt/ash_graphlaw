# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.Capability.DuckDBTest do
  use ExUnit.Case, async: true

  alias AshGraphLaw.Capability.DuckDB
  alias AshGraphLaw.Capability.DuckDB.Result
  alias AshGraphLaw.Refusal

  describe "op/0 and fields/1" do
    test "exposes duckdb op and request/response metadata" do
      assert DuckDB.op() == "duckdb"
      assert Enum.any?(DuckDB.fields(:request), &(&1.name == "rows" and &1.required))
      assert Enum.any?(DuckDB.fields(:response), &(&1.name == "receipt" and &1.required))
    end
  end

  describe "build_request/1" do
    test "builds a valid wire request with op injected" do
      assert {:ok, req} =
               DuckDB.build_request(
                 rows: [%{"id" => "r1", "score" => 42}],
                 namespace: "urn:example:"
               )

      assert req["op"] == "duckdb"
      assert req["rows"] == [%{"id" => "r1", "score" => 42}]
      assert req["namespace"] == "urn:example:"
    end

    test "refuses missing required rows field" do
      assert {:error, %Refusal{code: :invalid_capability_request}} =
               DuckDB.build_request(namespace: "urn:example:")
    end

    test "refuses unknown keys" do
      assert {:error, %Refusal{code: :invalid_capability_request}} =
               DuckDB.build_request(rows: [], bogus_key: true)
    end
  end

  describe "decode/1" do
    test "decodes a valid engine response map into Result struct" do
      raw = %{
        "facts" => [["urn:graphlaw:duckdb:row/1", "urn:graphlaw:duckdb:id", "1"]],
        "row_count" => 1,
        "fact_count" => 1,
        "receipt" => %{
          "algorithm" => "sha512",
          "digest" => "sha512:" <> String.duplicate("ab", 64),
          "standing" => "ALIVE"
        }
      }

      assert {:ok, %Result{} = result} = DuckDB.decode(raw)
      assert result.row_count == 1
      assert result.fact_count == 1
      assert result.receipt["standing"] == "ALIVE"
    end

    test "refuses non-map responses" do
      assert {:error, %Refusal{code: :capability_response_undecodable}} =
               DuckDB.decode("not-a-map")
    end
  end

  describe "compact_rows/2" do
    test "deterministically compacts rows into sorted RDF facts with SHA-512 receipt" do
      rows = [
        %{"id" => "b", "val" => 2},
        %{"id" => "a", "val" => 1}
      ]

      assert {:ok, %Result{} = r1} = DuckDB.compact_rows(rows)
      assert {:ok, %Result{} = r2} = DuckDB.compact_rows(Enum.reverse(rows))

      assert r1.row_count == 2
      assert r1.fact_count == 4
      assert r1.facts == r2.facts
      assert r1.receipt["standing"] == "PHASE0_COMPACTED"
      assert r1.receipt["digest"] == r2.receipt["digest"]
      assert r1.receipt["algorithm"] == "sha512"
      assert String.starts_with?(r1.receipt["digest"], "sha512:")
      assert byte_size(r1.receipt["digest"]) == 135
    end

    test "labels SHA-512 output accurately as sha512 regardless of legacy digest_algorithm option" do
      rows = [%{"id" => "a", "val" => 1}]
      assert {:ok, %Result{} = result} = DuckDB.compact_rows(rows, digest_algorithm: "sha256")
      assert result.receipt["standing"] == "PHASE0_COMPACTED"
      assert result.receipt["algorithm"] == "sha512"
      assert String.starts_with?(result.receipt["digest"], "sha512:")
      assert byte_size(result.receipt["digest"]) == 135
    end

    test "refuses non-map elements in rows" do
      assert {:error, %Refusal{code: :invalid_capability_request}} =
               DuckDB.compact_rows(["not-a-map"])
    end
  end
end
