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
true = ver["sha512_abi_v2"] == true
true = schema["digest_scheme"] == "sha512:"
IO.puts("PASS GlawCli.version + registry_schema (sha512_abi_v2=true)")

# 3. GlawCli live RDF parse + canon against yoga-ecosystem declarative strata
tbox = "/Users/sac/yoga-ecosystem/declarative/00_tbox_anthropometry.ttl"
{:ok, parsed} = GlawCli.rdf_parse(tbox, "turtle")
true = parsed["quad_count"] == 62
:ok = DigestV2.validate_sha512_prefixed(parsed["digest_sha512"])

{:ok, sealed} = GlawCli.seal_digest(tbox)
:ok = DigestV2.validate_sha512_prefixed(sealed["digest_sha512"])
IO.puts("PASS GlawCli.rdf_parse + seal_digest (sha512:)")

# 4. GlawCli live SQL-in-RDF compile + eval
ast = "/Users/sac/yoga-ecosystem/declarative/03_moment_sum_ast.ttl"
{:ok, compiled} = GlawCli.sql_compile(ast)
true = compiled["status"] == "compiled"
:ok = DigestV2.validate_sha512_prefixed(compiled["digest_sha512"])

setup =
  "CREATE TABLE v_distal_segment_frames (frame_id VARCHAR, joint_iri VARCHAR, moment_x_nm DOUBLE, moment_z_nm DOUBLE); INSERT INTO v_distal_segment_frames VALUES ('f1', 'UBERON_0002414', 90.0, 25.0), ('f1', 'UBERON_0002414', 40.0, 15.0);"

{:ok, evald} = GlawCli.sql_eval(ast, setup)
true = evald["status"] == "evaluated" and evald["rows_emitted"] == 1
:ok = DigestV2.validate_sha512_prefixed(evald["digest_sha512"])
IO.puts("PASS GlawCli.sql_compile + sql_eval (rows_emitted=1, sha512:)")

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

# 7. GlawCli.blackboard_verify positive (192B GLAWARRW v2) + Red Witnesses (0xE811)
bb_payload = "ash-graphlaw-blackboard-v2"
bb_payload_len = byte_size(bb_payload)
bb_total_len = 192 + bb_payload_len + 64
bb_triples_digest = :crypto.hash(:sha512, "ash-graphlaw-triples-witness")
bb_columnar_digest = :crypto.hash(:sha512, bb_payload)

bb_valid_frame =
  <<"GLAWARRW", 0x0002::little-unsigned-16, 0x0004::little-unsigned-16,
    1::little-unsigned-32, 192::little-unsigned-32,
    bb_payload_len::little-unsigned-64, bb_total_len::little-unsigned-64,
    bb_triples_digest::binary-size(64), bb_columnar_digest::binary-size(64),
    0::size(28)-unit(8), bb_payload::binary, 0::size(64)-unit(8)>>

<<bb_prefix::binary-size(16), _bb_off::binary-size(4), bb_rest::binary>> = bb_valid_frame
bb_offset_128_frame = <<bb_prefix::binary, 128::little-unsigned-32, bb_rest::binary>>
bb_short_128_slab = binary_part(bb_valid_frame, 0, 128)

<<bb_hdr::binary-size(192), bb_first_byte, bb_tail::binary>> = bb_valid_frame
bb_tampered_frame = <<bb_hdr::binary, Bitwise.bxor(bb_first_byte, 1), bb_tail::binary>>

uniq = System.unique_integer([:positive])
tmp_bb_ok = Path.join(System.tmp_dir!(), "agl_bb_ok_#{uniq}.bin")
tmp_bb_128_off = Path.join(System.tmp_dir!(), "agl_bb_128_off_#{uniq}.bin")
tmp_bb_128_short = Path.join(System.tmp_dir!(), "agl_bb_128_short_#{uniq}.bin")
tmp_bb_tampered = Path.join(System.tmp_dir!(), "agl_bb_tampered_#{uniq}.bin")

try do
  File.write!(tmp_bb_ok, bb_valid_frame)
  File.write!(tmp_bb_128_off, bb_offset_128_frame)
  File.write!(tmp_bb_128_short, bb_short_128_slab)
  File.write!(tmp_bb_tampered, bb_tampered_frame)

  {:ok, bb_ok} = GlawCli.blackboard_verify(tmp_bb_ok)
  true = bb_ok["status"] == "verified"
  true = bb_ok["schema_version"] == 2
  true = bb_ok["payload_byte_len"] == bb_payload_len
  true = bb_ok["total_byte_len"] == bb_total_len
  :ok = DigestV2.validate_sha512_prefixed(bb_ok["triples_digest_sha512"])
  :ok = DigestV2.validate_sha512_prefixed(bb_ok["columnar_digest_sha512"])

  {:error, {:glaw_refused, c1, m1}} = GlawCli.blackboard_verify(tmp_bb_128_off)
  true = is_integer(c1) and c1 != 0 and String.contains?(m1, "0xE811")

  {:error, {:glaw_refused, c2, m2}} = GlawCli.blackboard_verify(tmp_bb_128_short)
  true = is_integer(c2) and c2 != 0 and String.contains?(m2, "0xE811")

  {:error, {:glaw_refused, c3, m3}} = GlawCli.blackboard_verify(tmp_bb_tampered)
  true = is_integer(c3) and c3 != 0 and String.contains?(m3, "0xE811")
after
  File.rm(tmp_bb_ok)
  File.rm(tmp_bb_128_off)
  File.rm(tmp_bb_128_short)
  File.rm(tmp_bb_tampered)
end

IO.puts("PASS GlawCli.blackboard_verify (1 pos 192B, 3 rw: 128B offset/short + tampered)")

IO.puts("ALL_ASH_GRAPHLAW_GLAW_ABI_V2_COURTS_PASSED")
