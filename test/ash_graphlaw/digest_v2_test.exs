# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.DigestV2Test do
  use ExUnit.Case, async: true

  alias AshGraphLaw.DigestV2

  @empty_sha512_hex "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce" <>
                      "47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"

  describe "sha512_hex/1" do
    test "returns 128-char lowercase hex matching NIST SHA-512 empty vector" do
      digest = DigestV2.sha512_hex("")
      assert digest == @empty_sha512_hex
      assert byte_size(digest) == 128
      assert digest == String.downcase(digest)
    end

    test "computes deterministic SHA-512 hex for binary payloads" do
      expected = :crypto.hash(:sha512, "ash-graphlaw-v2") |> Base.encode16(case: :lower)
      assert DigestV2.sha512_hex("ash-graphlaw-v2") == expected
    end
  end

  describe "validate_sha512_prefixed/1" do
    test "accepts valid sha512: 128-char lowercase hex digest" do
      assert :ok = DigestV2.validate_sha512_prefixed(DigestV2.sha512_prefixed("valid-payload"))
    end

    test "refuses truncated sha512: digest with 0xE820" do
      truncated = "sha512:" <> String.duplicate("a", 64)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(truncated)
    end

    test "refuses uppercase hex with 0xE820" do
      upper = "sha512:" <> String.upcase(@empty_sha512_hex)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(upper)
    end

    test "refuses non-hex characters in 128-byte digest with 0xE820" do
      non_hex = "sha512:" <> String.duplicate("g", 128)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(non_hex)
    end

    test "refuses non-binary inputs with 0xE820" do
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(nil)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(12_345)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(:sha512)
    end

    test "refuses trailing or embedded newline with 0xE820" do
      trailing_nl = "sha512:" <> @empty_sha512_hex <> "\n"
      embedded_nl = "sha512:" <> String.slice(@empty_sha512_hex, 0, 127) <> "\n"
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(trailing_nl)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_sha512_prefixed(embedded_nl)
    end
  end

  describe "validate_ni_sha512/1" do
    test "accepts valid ni:///sha-512; canonical URI" do
      assert :ok = DigestV2.validate_ni_sha512(DigestV2.ni_sha512("valid-ni-payload"))
    end

    test "accepts all canonical trailing pad chars (?A, ?Q, ?g, ?w) for non-zero digests" do
      for tail <- [?A, ?Q, ?g, ?w] do
        b64 = "B" <> String.duplicate("A", 84) <> <<tail>>
        assert :ok = DigestV2.validate_ni_sha512("ni:///sha-512;" <> b64)
      end
    end

    test "refuses non-canonical trailing pad char 'Z' with 0xE820" do
      non_canonical = "ni:///sha-512;" <> String.duplicate("A", 85) <> "Z"
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_ni_sha512(non_canonical)
    end

    test "refuses all-zero 64-byte digest (86x 'A') with 0xE820" do
      all_zero = "ni:///sha-512;" <> String.duplicate("A", 86)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_ni_sha512(all_zero)
    end

    test "refuses short ni:///sha-512; URI with 0xE820" do
      short = "ni:///sha-512;" <> String.duplicate("A", 43)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_ni_sha512(short)
    end

    test "refuses non-binary ni:///sha-512; inputs with 0xE820" do
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_ni_sha512(nil)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_ni_sha512(42)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.validate_ni_sha512(:ni)
    end
  end

  describe "verify_digest/2" do
    test "accepts matching sha512: digest" do
      payload = "graphlaw-abi-v2-payload"
      expected = DigestV2.sha512_prefixed(payload)
      assert :ok = DigestV2.verify_digest(payload, expected)
    end

    test "accepts matching ni:///sha-512; digest" do
      payload = "graphlaw-abi-v2-ni-payload"
      expected = DigestV2.ni_sha512(payload)
      assert :ok = DigestV2.verify_digest(payload, expected)
    end

    test "refuses tampered payload for both sha512: and ni:///sha-512; with 0xE820" do
      payload = "authentic-payload"
      sha_expected = DigestV2.sha512_prefixed(payload)
      ni_expected = DigestV2.ni_sha512(payload)

      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.verify_digest("tampered", sha_expected)
      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.verify_digest("tampered", ni_expected)
    end

    test "refuses nil and non-binary payloads fail-closed with {:error, {:refusal, 0xE820, :invalid_payload}}" do
      sha_expected = DigestV2.sha512_prefixed("payload")
      ni_expected = DigestV2.ni_sha512("payload")

      assert {:error, {:refusal, 0xE820, :invalid_payload}} =
               DigestV2.verify_digest(nil, sha_expected)

      assert {:error, {:refusal, 0xE820, :invalid_payload}} =
               DigestV2.verify_digest(nil, ni_expected)

      assert {:error, {:refusal, 0xE820, :invalid_payload}} =
               DigestV2.verify_digest(123, sha_expected)

      assert {:error, {:refusal, 0xE820, :invalid_payload}} =
               DigestV2.verify_digest(["list", "payload"], ni_expected)
    end

    test "refuses wrong or unsupported digest prefix with 0xE820" do
      assert {:error, {:refusal, 0xE820, _reason}} =
               DigestV2.verify_digest("payload", "sha256:" <> String.duplicate("a", 64))

      assert {:error, {:refusal, 0xE820, _reason}} =
               DigestV2.verify_digest("payload", "md5:" <> String.duplicate("a", 32))

      assert {:error, {:refusal, 0xE820, _reason}} = DigestV2.verify_digest("payload", nil)
    end
  end
end
