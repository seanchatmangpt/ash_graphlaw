# Real live Red-Witness verification for AshGraphLaw.DigestV2 + AshGraphLaw.GlawCli.
# Run with OTP 29 + Elixir 1.20.5-otp-29 in env -i:
#   env -i PATH="/opt/homebrew/opt/erlang/bin:/Users/sac/.asdf/installs/elixir/1.20.5-otp-29/bin:/usr/bin:/bin" HOME="$HOME" \
#     elixir test/glaw_cli_red_witness.exs

Code.require_file("../lib/ash_graphlaw/digest_v2.ex", __DIR__)
Code.require_file("../lib/ash_graphlaw/glaw_cli.ex", __DIR__)

alias AshGraphLaw.{DigestV2, GlawCli}

# 1. DigestV2 positive + red witnesses (0xE820)
d_pref = DigestV2.sha512_prefixed("yoga-ecosystem")
d_ni = DigestV2.ni_sha512("yoga-ecosystem")
true = String.starts_with?(d_pref, "sha512:") and byte_size(d_pref) == 135
true = String.starts_with?(d_ni, "ni:///sha-512;") and byte_size(d_ni) == 100
:ok = DigestV2.verify_digest("yoga-ecosystem", d_pref)
:ok = DigestV2.verify_digest("yoga-ecosystem", d_ni)

# Negative controls (must refuse 0xE820)
{:error, {:refusal, 0xE820, _}} = DigestV2.verify_digest("yoga-ecosystem", "sha256:" <> String.duplicate("a", 64))
{:error, {:refusal, 0xE820, _}} = DigestV2.verify_digest("yoga-ecosystem", "sha512:" <> String.duplicate("a", 64))
{:error, {:refusal, 0xE820, _}} = DigestV2.verify_digest("yoga-ecosystem", "sha512:" <> String.duplicate("A", 128))
{:error, {:refusal, 0xE820, _}} = DigestV2.verify_digest("tampered", d_pref)
IO.puts("PASS DigestV2 (2 pos, 4 rw)")

# 2. GlawCli live version + 39-op registry schema
{:ok, ver} = GlawCli.version()
{:ok, schema} = GlawCli.registry_schema()
true = is_map(ver) and is_map(schema)
IO.puts("PASS GlawCli.version + registry_schema")

# 3. GlawCli live RDF parse + canon against yoga-ecosystem declarative strata
tbox = "/Users/sac/yoga-ecosystem/declarative/00_tbox_anthropometry.ttl"
{:ok, parsed} = GlawCli.rdf_parse(tbox, "turtle")
true = parsed["quad_count"] == 62
:ok = DigestV2.validate_ni_sha512(parsed["digest_ni_sha512"])

{:ok, sealed} = GlawCli.seal_digest(tbox)
:ok = DigestV2.validate_ni_sha512(sealed["digest_ni_sha512"])
IO.puts("PASS GlawCli.rdf_parse + seal_digest (ni:///sha-512;)")

# 4. GlawCli live SQL-in-RDF compile + eval
ast = "/Users/sac/yoga-ecosystem/declarative/03_moment_sum_ast.ttl"
{:ok, compiled} = GlawCli.sql_compile(ast)
true = compiled["status"] == "compiled"
:ok = DigestV2.validate_ni_sha512(compiled["digest_ni_sha512"])

setup =
  "CREATE TABLE v_distal_segment_frames (frame_id VARCHAR, joint_iri VARCHAR, moment_x_nm DOUBLE, moment_z_nm DOUBLE); INSERT INTO v_distal_segment_frames VALUES ('f1', 'UBERON_0002414', 90.0, 25.0), ('f1', 'UBERON_0002414', 40.0, 15.0);"

{:ok, evald} = GlawCli.sql_eval(ast, setup)
true = evald["status"] == "evaluated" and evald["rows_emitted"] == 1
IO.puts("PASS GlawCli.sql_compile + sql_eval (rows_emitted=1)")

# 5. Red witness: policy_check refuses blank node (0xE880)
tmp_bnode = "/tmp/agl_bnode_rw.ttl"
tmp_rules = "/tmp/agl_empty_rules.n3"

try do
  File.write!(tmp_bnode, "@prefix ex: <urn:uuid:00000000-0000-4000-8000-000000000001#> .\nex:a ex:p [ ex:q \"1\" ] .\n")
  File.write!(tmp_rules, "")
  {:error, {:glaw_refused, code, bnode_msg}} = GlawCli.policy_check(tmp_bnode, tmp_rules)
  true = (is_integer(code) and code != 0) or is_binary(code)
  true = is_binary(bnode_msg) and String.contains?(bnode_msg, "0xE880")
after
  File.rm(tmp_bnode)
  File.rm(tmp_rules)
end

IO.puts("PASS RW GlawCli.policy_check blank-node refusal (0xE880)")

# 6. Red witness: ring_verify refuses empty ledger dir
tmp_ring = "/tmp/agl_empty_ring_rw"

try do
  File.mkdir_p!(tmp_ring)
  {:error, {:glaw_refused, rcode, rmsg}} = GlawCli.ring_verify(tmp_ring)
  true = (is_integer(rcode) and rcode != 0) or is_binary(rcode)
  true = is_binary(rmsg) and byte_size(rmsg) > 0
after
  File.rmdir(tmp_ring)
end

IO.puts("PASS RW GlawCli.ring_verify empty ledger refusal")

IO.puts("ALL_ASH_GRAPHLAW_GLAW_ABI_V2_COURTS_PASSED")
