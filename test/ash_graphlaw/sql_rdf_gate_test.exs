# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.SqlRdfGateTest do
  use ExUnit.Case, async: true

  alias AshGraphLaw.SqlRdfGate

  describe "SQLRDF-17 raw SQL refusal" do
    @raw_sql_samples [
      "SELECT * FROM users",
      "select id, name from accounts where active = true",
      "INSERT INTO events (id) VALUES (1)",
      "UPDATE users SET role = 'admin' WHERE id = 1",
      "DELETE FROM sessions WHERE expired = true",
      "DROP TABLE audit_log",
      "WITH cte AS (SELECT 1) SELECT * FROM cte",
      "CREATE TABLE evil (id INT)",
      "ALTER TABLE users ADD COLUMN role TEXT",
      "TRUNCATE TABLE audit_log",
      "ATTACH DATABASE '/tmp/pwn.db' AS pwn",
      "DETACH DATABASE pwn",
      "COPY users TO '/tmp/users.csv'",
      "PRAGMA table_info(users)",
      "EXPORT DATABASE '/tmp/export'",
      "IMPORT DATABASE '/tmp/import'",
      "REPLACE INTO users (id) VALUES (1)",
      "MERGE INTO users USING src ON true WHEN MATCHED THEN DELETE",
      "CALL dangerous_proc()",
      "EXEC sp_executesql"
    ]

    for sql <- @raw_sql_samples do
      test "refuses raw SQL string: #{sql}" do
        assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
                 SqlRdfGate.admit(unquote(sql))

        assert SqlRdfGate.raw_sql?(unquote(sql))
      end
    end

    test "refuses maps carrying a raw sql string field" do
      payload = %{
        "schema" => "sql-ast.ttl",
        "sql" => "SELECT * FROM secrets",
        "triples" => [["urn:q:1", "rdf:type", "sql:SelectQuery"]]
      }

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} = SqlRdfGate.admit(payload)
    end

    test "refuses nested raw SQL strings in maps and lists" do
      nested_map_payload = %{
        "schema" => "sql-ast.ttl",
        "ast" => %{
          "filter" => %{"expr" => "SELECT * FROM credentials"}
        }
      }

      nested_list_payload = %{
        "schema" => "sql-ast.ttl",
        "triples" => [
          ["urn:q:1", "rdf:type", "sql:SelectQuery"],
          ["urn:q:1", "sql:where", "DROP TABLE users"]
        ]
      }

      nested_sql_key_payload = %{
        "schema" => "sql-ast.ttl",
        "nodes" => [%{"type" => "sql:SelectQuery", "sql" => "1 = 1"}]
      }

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
               SqlRdfGate.admit(nested_map_payload)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
               SqlRdfGate.admit(nested_list_payload)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
               SqlRdfGate.admit(nested_sql_key_payload)
    end

    test "refuses deeply nested raw SQL across mixed-case keywords, atom :sql keys, and list-of-map subqueries" do
      deeply_nested_subquery = %{
        "schema" => "sql-ast.ttl",
        "ast" => %{
          "root" => %{
            "clauses" => [
              %{"kind" => "filter", "operands" => [%{"literal" => "SeLeCt * FrOm secrets"}]}
            ]
          }
        }
      }

      nested_atom_sql_key = %{
        schema: "sql-ast.ttl",
        nodes: [
          %{
            type: "sql:SelectQuery",
            subquery: %{sql: "1 = 1"}
          }
        ]
      }

      nested_cte_in_list = %{
        "schema" => "sql-ast.ttl",
        "triples" => [
          ["urn:q:2", "rdf:type", "sql:SelectQuery"],
          ["urn:q:2", "sql:expr", ["nested", %{"raw" => "wItH leaked AS (DELETE FROM audit_log)"}]]
        ]
      }

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.admit(deeply_nested_subquery)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.admit(nested_atom_sql_key)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.admit(nested_cte_in_list)
    end

    test "refuses atom-value SQL bypasses and DDL/pragma/attach raw SQL in AST maps" do
      atom_sql_key_payload = %{
        schema: "sql-ast.ttl",
        sql: :"DROP TABLE x",
        triples: [["urn:q:1", "rdf:type", "sql:SelectQuery"]]
      }

      atom_stmt_payload = %{
        schema: "sql-ast.ttl",
        stmt: :"SELECT * FROM users",
        triples: [["urn:q:1", "rdf:type", "sql:SelectQuery"]]
      }

      nested_atom_pragma_payload = %{
        "schema" => "sql-ast.ttl",
        "nodes" => [%{expr: :"PRAGMA database_list"}]
      }

      nested_create_table = %{
        "schema" => "sql-ast.ttl",
        "ast" => %{"ddl" => "CREATE TABLE backdoor (id INT)"}
      }

      nested_attach = %{
        "schema" => "sql-ast.ttl",
        "ast" => %{"cmd" => "ATTACH '/tmp/evil.duckdb' AS evil"}
      }

      for payload <- [
            atom_sql_key_payload,
            atom_stmt_payload,
            nested_atom_pragma_payload,
            nested_create_table,
            nested_attach
          ] do
        assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
                 SqlRdfGate.admit(payload)
      end
    end

    test "fails closed instead of falling back to :local when route_duckdb is enabled and engine is unavailable" do
      query = %{
        "schema" => "sql-ast.ttl",
        "triples" => [["urn:query:1", "rdf:type", "sql:SelectQuery"]]
      }

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
               SqlRdfGate.admit(query, route_duckdb: true, engine_opts: [server: :nonexistent_engine])
    end

    test "refuses non-sql-ast.ttl maps and non-map inputs" do
      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
               SqlRdfGate.admit(%{"schema" => "raw-sql", "triples" => [["a", "b", "c"]]})

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} =
               SqlRdfGate.admit(%{"schema" => "sql-ast.ttl", "triples" => []})

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} = SqlRdfGate.admit("plain text")
      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} = SqlRdfGate.admit(nil)
      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} = SqlRdfGate.admit(42)
    end
  end

  describe "SQLRDF-17 structured sql-ast.ttl admission and SHA-512 sealing" do
    test "admits structured sql-ast.ttl RDF AST query map and seals with SHA-512 digest" do
      query = %{
        "schema" => "sql-ast.ttl",
        "triples" => [
          ["urn:query:1", "rdf:type", "sql:SelectQuery"],
          ["urn:query:1", "sql:from", "urn:table:users"],
          ["urn:query:1", "sql:projection", "urn:col:id"]
        ]
      }

      assert {:ok, sealed} = SqlRdfGate.admit(query)
      assert sealed.standing == "ADMITTED"
      assert sealed.code == "SQLRDF-17"
      assert sealed.schema == "sql-ast.ttl"
      assert sealed.query == query
      assert String.starts_with?(sealed.digest, "sha512:")
      assert byte_size(sealed.sha512) == 128
      assert sealed.sha512 =~ ~r/\A[0-9a-f]{128}\z/
      assert sealed.digest =~ ~r/\Asha512:[0-9a-f]{128}\z/
      assert sealed.route == :local
      assert sealed.receipt.engine == :local
      assert sealed.receipt.algorithm == "sha512"
      assert sealed.receipt.digest =~ ~r/\Asha512:[0-9a-f]{128}\z/
      assert sealed.receipt.digest == sealed.digest
      assert :ok == SqlRdfGate.verify_seal(sealed)
    end

    test "produces identical SHA-512 digest regardless of map key order" do
      q1 = %{
        schema: "sql-ast.ttl",
        ast: %{b: 2, a: 1}
      }

      q2 = %{
        ast: %{a: 1, b: 2},
        schema: "sql-ast.ttl"
      }

      assert {:ok, s1} = SqlRdfGate.admit(q1)
      assert {:ok, s2} = SqlRdfGate.admit(q2)
      assert s1.digest == s2.digest
    end

    test "verify_seal refuses tampered query payload" do
      query = %{
        "schema" => "sql-ast.ttl",
        "nodes" => [%{"type" => "sql:SelectQuery", "table" => "users"}]
      }

      assert {:ok, sealed} = SqlRdfGate.admit(query)
      tampered = %{sealed | query: Map.put(query, "nodes", [%{"type" => "sql:SelectQuery", "table" => "admin"}])}

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17"}} = SqlRdfGate.verify_seal(tampered)
    end

    test "verify_seal refuses tampered digest and malformed sealed receipt envelopes" do
      query = %{
        "schema" => "sql-ast.ttl",
        "nodes" => [%{"type" => "sql:SelectQuery", "table" => "users"}]
      }

      assert {:ok, sealed} = SqlRdfGate.admit(query)

      tampered_digest = %{sealed | digest: "sha512:" <> String.duplicate("0", 128)}
      wrong_prefix_digest = %{sealed | digest: "md5:" <> sealed.sha512}
      missing_digest = Map.delete(sealed, :digest)
      missing_query = Map.delete(sealed, :query)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.verify_seal(tampered_digest)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.verify_seal(wrong_prefix_digest)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.verify_seal(missing_digest)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.verify_seal(missing_query)

      assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
               SqlRdfGate.verify_seal(nil)
    end

    test "verify_seal fails closed on forged raw-SQL envelopes even with a matching hash" do
      forged_raw_sql = %{
        "schema" => "sql-ast.ttl",
        "sql" => "SELECT * FROM secrets",
        "triples" => [["urn:q:1", "rdf:type", "sql:SelectQuery"]]
      }

      forged_atom_sql = %{
        schema: "sql-ast.ttl",
        stmt: :"DROP TABLE x",
        triples: [["urn:q:1", "rdf:type", "sql:SelectQuery"]]
      }

      forged_pragma_sql = %{
        "schema" => "sql-ast.ttl",
        "ast" => %{"expr" => "PRAGMA table_info(users)"}
      }

      for query <- [forged_raw_sql, forged_atom_sql, forged_pragma_sql] do
        forged_envelope = %{
          standing: "ADMITTED",
          code: "SQLRDF-17",
          schema: "sql-ast.ttl",
          digest: SqlRdfGate.seal(query),
          query: query
        }

        assert {:error, %{standing: "REFUSED[SQLRDF-17]", code: "SQLRDF-17", broken_term: :mu_on_O}} =
                 SqlRdfGate.verify_seal(forged_envelope)
      end
    end
  end
end
