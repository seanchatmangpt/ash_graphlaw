defmodule AshGraphLaw.DigestV2 do
  @moduledoc """
  ABI v2 SHA-512 digest helpers aligned with `/Users/sac/glaw` (`ni:///sha-512;`
  and full 64-byte / 128 lowercase hex `sha512:` digests).

  Fail-closed: rejects truncated digests, all-zero digests, uppercase hex,
  whitespace/newlines, and non-SHA-512 prefixes with `{:error, {:refusal, 0xE820, reason}}`.
  """

  @spec sha512_hex(iodata()) :: String.t()
  def sha512_hex(data) do
    :crypto.hash(:sha512, data) |> Base.encode16(case: :lower)
  end

  @spec sha512_prefixed(iodata()) :: String.t()
  def sha512_prefixed(data), do: "sha512:" <> sha512_hex(data)

  @spec ni_sha512(iodata()) :: String.t()
  def ni_sha512(data) do
    raw = :crypto.hash(:sha512, data)
    "ni:///sha-512;" <> Base.url_encode64(raw, padding: false)
  end

  @spec validate_sha512_prefixed(term()) :: :ok | {:error, {:refusal, 0xE820, String.t()}}
  def validate_sha512_prefixed("sha512:" <> <<hex::binary-size(128)>>) do
    case Base.decode16(hex, case: :lower) do
      {:ok, <<0::512>>} ->
        {:error, {:refusal, 0xE820, "sha512: all-zero digest is forbidden"}}

      {:ok, _} ->
        :ok

      :error ->
        {:error, {:refusal, 0xE820, "digest must be 128 lowercase hex characters after sha512:"}}
    end
  end

  def validate_sha512_prefixed("sha512:" <> _) do
    {:error, {:refusal, 0xE820, "digest must be 128 lowercase hex characters after sha512:"}}
  end

  def validate_sha512_prefixed(_other) do
    {:error, {:refusal, 0xE820, "digest must start with sha512: (ABI v2)"}}
  end

  @canonical_ni_tail [?A, ?Q, ?g, ?w]
  @zero_ni_b64 String.duplicate("A", 86)

  @spec validate_ni_sha512(term()) :: :ok | {:error, {:refusal, 0xE820, String.t()}}
  def validate_ni_sha512("ni:///sha-512;" <> <<b64::binary-size(86)>>) do
    <<_prefix::binary-size(85), tail_char>> = b64

    cond do
      not url_b64?(b64) ->
        {:error, {:refusal, 0xE820, "invalid ni:///sha-512; canonical URI"}}

      tail_char not in @canonical_ni_tail ->
        {:error, {:refusal, 0xE820, "ni:///sha-512; non-canonical trailing pad bits"}}

      b64 == @zero_ni_b64 ->
        {:error, {:refusal, 0xE820, "ni:///sha-512; all-zero digest is forbidden"}}

      true ->
        :ok
    end
  end

  def validate_ni_sha512(uri) when is_binary(uri) do
    {:error, {:refusal, 0xE820, "invalid ni:///sha-512; canonical URI"}}
  end

  def validate_ni_sha512(_other) do
    {:error, {:refusal, 0xE820, "ni:///sha-512; URI must be a binary"}}
  end

  defp url_b64?(<<>>), do: true

  defp url_b64?(<<c, rest::binary>>)
       when c in ?A..?Z or c in ?a..?z or c in ?0..?9 or c in [?_, ?-],
       do: url_b64?(rest)

  defp url_b64?(_), do: false

  @spec verify_digest(term(), term()) :: :ok | {:error, {:refusal, 0xE820, String.t() | atom()}}
  def verify_digest(data, _expected) when not is_binary(data) do
    {:error, {:refusal, 0xE820, :invalid_payload}}
  end

  def verify_digest(data, "sha512:" <> _ = expected) do
    with :ok <- validate_sha512_prefixed(expected) do
      actual = sha512_prefixed(data)

      if :crypto.hash_equals(actual, expected) do
        :ok
      else
        {:error, {:refusal, 0xE820, "sha512 digest mismatch"}}
      end
    end
  end

  def verify_digest(data, "ni:///sha-512;" <> _ = expected) do
    with :ok <- validate_ni_sha512(expected) do
      actual = ni_sha512(data)

      if :crypto.hash_equals(actual, expected) do
        :ok
      else
        {:error, {:refusal, 0xE820, "ni:///sha-512; mismatch"}}
      end
    end
  end

  def verify_digest(_data, _other) do
    {:error, {:refusal, 0xE820, "unsupported digest prefix (ABI v2 requires sha512: or ni:///sha-512;)"}}
  end
end
