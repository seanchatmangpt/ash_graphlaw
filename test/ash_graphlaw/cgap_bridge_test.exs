# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.CgapBridgeTest do
  use ExUnit.Case, async: true

  alias AshGraphLaw.CgapBridge

  describe "pccf-verifier-wasm (736 B PCCf envelope)" do
    test "round-trips an exact 736-byte PCCf envelope and exposes PccfView fields" do
      assert CgapBridge.pccf_len() == 736
      assert CgapBridge.pccf_header_len() == 64
      assert CgapBridge.pccf_bulletproof_len() == 672

      assert CgapBridge.pccf_constants() == %{
               pccf_len: 736,
               pccf_header_len: 64,
               pccf_bulletproof_len: 672,
               off_marking: 0,
               off_aid: 8,
               off_epoch_digest: 24,
               off_epoch_gamma: 56,
               off_bulletproof: 64
             }

      envelope_fields = %{
        marking_le: 0x0102_0304_0506_0708,
        aid_slot: :binary.copy(<<0xAA>>, 16),
        epoch_anchor_digest: :binary.copy(<<0x00>>, 32),
        epoch_gamma: "PCCF0001",
        bulletproof: :binary.copy(<<0xCC>>, 672)
      }

      assert {:ok, raw_frame} = CgapBridge.encode_pccf_envelope(envelope_fields)
      assert {:ok, sealed_frame} = CgapBridge.seal_pccf_envelope(raw_frame)
      assert byte_size(sealed_frame) == 736
      assert {:ok, view} = CgapBridge.verify_pccf_envelope(sealed_frame)
      assert view.marking_le == envelope_fields.marking_le
      assert view.aid_slot == envelope_fields.aid_slot
      assert view.epoch_gamma == "PCCF0001"
      assert view.bulletproof == envelope_fields.bulletproof
      assert view.epoch_anchor_digest == CgapBridge.compute_pccf_envelope_digest(sealed_frame)
    end

    test "golden-vector 736B PCCf envelope: ALIVE vs [0u8; 736] REFUSED vs 1-bit flip REFUSED" do
      # Matches Rust pccf_verifier_wasm::envelope::courts::make_sealed_frame(42)
      raw =
        <<42::unsigned-little-size(64), :binary.copy(<<0xA1>>, 16)::binary, :binary.copy(<<0>>, 32)::binary,
          :binary.copy(<<0>>, 8)::binary, :binary.copy(<<0xB3>>, 672)::binary>>

      assert {:ok, golden} = CgapBridge.seal_pccf_envelope(raw)
      assert byte_size(golden) == 736

      # 1. Valid sealed golden vector -> ALIVE
      assert {:ok, view} = CgapBridge.verify_pccf_envelope(golden)
      assert view.marking_le == 42
      assert view.epoch_gamma == "PCCF0001"

      # 2. All-zero [0u8; 736] -> REFUSED (PCCF-R02 BadMagic)
      assert {:error, {:pccf_r02_bad_magic, "PCCF-R02 BadMagic"}} =
               CgapBridge.verify_pccf_envelope(:binary.copy(<<0>>, 736))

      # 3. 1-bit flip anywhere in the 736B envelope -> REFUSED
      for byte_idx <- [0, 7, 8, 23, 24, 55, 56, 63, 64, 400, 735] do
        <<prefix::binary-size(^byte_idx), byte, suffix::binary>> = golden
        mutated = <<prefix::binary, Bitwise.bxor(byte, 0x01), suffix::binary>>

        if byte_idx in 56..63 do
          assert {:error, {:pccf_r02_bad_magic, "PCCF-R02 BadMagic"}} =
                   CgapBridge.verify_pccf_envelope(mutated)
        else
          assert {:error, {:pccf_r03_bad_digest, "PCCF-R03 BadDigest"}} =
                   CgapBridge.verify_pccf_envelope(mutated)
        end
      end
    end

    test "refuses non-736-byte frames with stable PCCF-R01 refusal" do
      assert {:error, {:pccf_r01_bad_length, 735, "PCCF-R01 BadLength got=735 want=736"}} =
               CgapBridge.verify_pccf_envelope(:binary.copy(<<0>>, 735))

      assert {:error, {:pccf_r01_bad_length, 737, "PCCF-R01 BadLength got=737 want=736"}} =
               CgapBridge.verify_pccf_envelope(:binary.copy(<<0>>, 737))
    end

    test "loads and compiles vendored pccf_verifier_wasm.wasm from :code.priv_dir(:ash_graphlaw)" do
      path = CgapBridge.pccf_verifier_wasm_path()
      assert String.ends_with?(path, "priv/pccf_verifier_wasm.wasm")
      assert File.regular?(path)

      assert {:ok, loaded} = CgapBridge.load_pccf_verifier_wasm()
      assert loaded.path == path
      assert loaded.byte_size > 0
      assert loaded.byte_size < 250_000
      assert <<0x00, "asm", _::binary>> = loaded.bytes
      assert is_map(loaded.exports)
      assert Map.has_key?(loaded.exports, "memory")
      assert Enum.any?(Map.keys(loaded.exports), &String.starts_with?(&1, "verifyPccfEnvelope"))
      assert Enum.any?(Map.keys(loaded.exports), &String.starts_with?(&1, "sealPccfEnvelope"))
      assert Enum.any?(Map.keys(loaded.exports), &String.starts_with?(&1, "pccfLen"))
    end
  end

  describe "sha512_digest (ABI v2)" do
    test "computes full 128-hex lowercase sha512: digests for empty, short, and multi-chunk inputs" do
      for input <- ["", "abc", for(i <- 0..2047, into: <<>>, do: <<rem(i, 251)>>)] do
        digest = CgapBridge.sha512_digest(input)
        expected = "sha512:" <> Base.encode16(:crypto.hash(:sha512, input), case: :lower)

        assert digest == expected
        assert String.starts_with?(digest, "sha512:")
        assert byte_size(digest) == 135
      end
    end

    test "enforces 16 MiB GPU crossover and 4..=64 chunk small-batch eligibility" do
      crossover = CgapBridge.sha512_gpu_crossover_bytes()
      assert crossover == 16 * 1024 * 1024
      refute CgapBridge.should_dispatch_gpu?(crossover - 1)
      assert CgapBridge.should_dispatch_gpu?(crossover)

      refute CgapBridge.small_batch_eligible?(3 * 1024)
      assert CgapBridge.small_batch_eligible?(4 * 1024)
      refute CgapBridge.small_batch_eligible?(5 * 1024)
      assert CgapBridge.small_batch_eligible?(64 * 1024)
      refute CgapBridge.small_batch_eligible?(68 * 1024)
    end

    test "validate_sha512_digest/1 accepts 128-hex lowercase sha512: and refuses invalid digests (0xE820)" do
      valid = CgapBridge.sha512_digest("abc")
      assert :ok == CgapBridge.validate_sha512_digest(valid)

      assert {:error, {:refusal, 0xE820, _}} =
               CgapBridge.validate_sha512_digest("sha256:" <> String.duplicate("a", 64))

      assert {:error, {:refusal, 0xE820, _}} =
               CgapBridge.validate_sha512_digest("sha512:" <> String.duplicate("a", 64))

      assert {:error, {:refusal, 0xE820, _}} =
               CgapBridge.validate_sha512_digest("sha512:" <> String.duplicate("A", 128))

      assert {:error, {:refusal, 0xE820, _}} = CgapBridge.validate_sha512_digest(nil)
    end

    test "verify_sha512_digest/2 verifies matching payload and refuses tampered payload (0xE820)" do
      digest = CgapBridge.sha512_digest("cgap-payload")
      assert :ok == CgapBridge.verify_sha512_digest("cgap-payload", digest)
      assert {:error, {:refusal, 0xE820, _}} = CgapBridge.verify_sha512_digest("tampered", digest)

      assert {:error, {:refusal, 0xE820, _}} =
               CgapBridge.verify_sha512_digest("cgap-payload", "sha512:" <> String.duplicate("0", 64))
    end
  end

  describe "cgap-gate (128 B CgapFrameHeader + 80 B P28LicenseAttestation)" do
    test "admits valid CGAP + P28S root frame and flags L1 escalation" do
      payload = <<"ash_graphlaw_bn3_payload">>
      frame = CgapBridge.encode_gate_frame(payload, flags: 0x04)
      assert byte_size(frame) == 128 + byte_size(payload)

      assert {:ok, view} = CgapBridge.admit_gate_frame(frame)
      assert view.status == CgapBridge.cgap_status_codes().ok
      assert view.escalated == false
      assert view.payload == payload
      assert view.attestation.urn == "urn:avec:license:p28-sil:v2.1.0-sovereign"

      escalated_frame = CgapBridge.encode_gate_frame(payload, flags: 0x14)
      assert {:ok, escalated_view} = CgapBridge.admit_gate_frame(escalated_frame)
      assert escalated_view.escalated == true
    end

    test "refuses invalid magic, OABI digest mismatch, and P28 spoliation with A19 status codes" do
      codes = CgapBridge.cgap_status_codes()
      payload = <<"test_payload">>
      valid = CgapBridge.encode_gate_frame(payload)

      # Bad magic
      <<_::binary-size(4), rest::binary>> = valid

      assert {:error, {codes.invalid_magic, :invalid_magic_or_version}} ==
               CgapBridge.admit_gate_frame(<<"NOPE", rest::binary>>)

      # Digest mismatch
      bad_digest = CgapBridge.encode_gate_frame(payload, oabi_digest: <<0::256>>)

      assert {:error, {codes.oabi_mismatch, :oabi_digest_mismatch}} ==
               CgapBridge.admit_gate_frame(bad_digest)

      # P28 spoliation: ceiling above $50M safe harbor
      bad_ceiling =
        CgapBridge.encode_gate_frame(payload, safe_harbor_ceiling_cents: 5_000_000_001)

      assert {:error, {codes.p28_spoliation, :p28_spoliation}} ==
               CgapBridge.admit_gate_frame(bad_ceiling)

      # P28 spoliation: FLAG_DERIVATIVE with zero upstream receipt
      bad_deriv = CgapBridge.encode_gate_frame(payload, attestation_flags: 0x0002)

      assert {:error, {codes.p28_spoliation, :p28_spoliation}} ==
               CgapBridge.admit_gate_frame(bad_deriv)
    end
  end

  describe "cgap-bn3 (Sigil term-word + 24 B BN3Statement)" do
    test "round-trips all 5 known sigils and 24-byte LE statements" do
      assert CgapBridge.bn3_statement_size() == 24

      for {sigil, payload} <- [
            {:slot_const, 42},
            {:var_uni, 0},
            {:var_exi, 255},
            {:formula_ref, 7},
            {:builtin_op, 13}
          ] do
        assert {:ok, word} = CgapBridge.encode_bn3_term(sigil, payload)
        assert {:ok, {^sigil, ^payload}} = CgapBridge.decode_bn3_term(word)
      end

      assert {:ok, stmt_bytes} =
               CgapBridge.encode_bn3_statement(
                 {:slot_const, 1},
                 {:builtin_op, 2},
                 {:var_uni, 3}
               )

      assert byte_size(stmt_bytes) == 24

      assert {:ok, %{s: {:slot_const, 1}, p: {:builtin_op, 2}, o: {:var_uni, 3}}} =
               CgapBridge.decode_bn3_statement(stmt_bytes)
    end

    test "refuses reserved sigils (0x05..=0xFF), payload overflow, and formula_ref in predicate" do
      assert {:error, {:unknown_sigil, 0x05}} = CgapBridge.decode_bn3_term(0x0500_0000_0000_0000)
      assert {:error, {:unknown_sigil, 0xFF}} = CgapBridge.decode_bn3_term(0xFF00_0000_0000_0000)

      assert {:error, :payload_overflow} =
               CgapBridge.encode_bn3_term(:slot_const, 0x0100_0000_0000_0000)

      assert {:error, :formula_in_predicate} =
               CgapBridge.encode_bn3_statement(
                 {:slot_const, 1},
                 {:formula_ref, 0},
                 {:slot_const, 2}
               )
    end
  end

  describe "cgap-bont (.oabi v1 pack container)" do
    test "round-trips 64 B header + N * 48 B records" do
      records = [
        %{slot: 100, class: 0, enum: 1, lex: binary_part(:crypto.hash(:sha512, "slot_100"), 0, 32)},
        %{slot: 200, class: 2, enum: 0, lex: binary_part(:crypto.hash(:sha512, "slot_200"), 0, 32)}
      ]

      pack = CgapBridge.encode_oabi_pack(%{class_count: 3, enum_count: 2}, records)
      assert byte_size(pack) == 64 + 2 * 48

      assert {:ok, %{header: header, records: ^records}} = CgapBridge.decode_oabi_pack(pack)
      assert header.version_major == 1
      assert header.slot_count == 2
    end

    test "refuses mutated magic, trailing bytes, and out-of-range class/enum ids" do
      records = [%{slot: 1, class: 0, enum: 0, lex: <<0::256>>}]
      pack = CgapBridge.encode_oabi_pack(%{class_count: 1, enum_count: 1}, records)

      assert {:error, {:bad_length, 113, 112}} = CgapBridge.decode_oabi_pack(pack <> <<0>>)

      <<_::binary-size(8), rest::binary>> = pack
      assert {:error, {:bad_magic, "BADMAGIC"}} = CgapBridge.decode_oabi_pack("BADMAGIC" <> rest)

      bad_class_pack =
        CgapBridge.encode_oabi_pack(
          %{class_count: 1, enum_count: 1},
          [%{slot: 1, class: 1, enum: 0, lex: <<0::256>>}]
        )

      assert {:error, {:class_out_of_range, 1, 1}} = CgapBridge.decode_oabi_pack(bad_class_pack)
    end
  end
end
