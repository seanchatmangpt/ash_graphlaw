defmodule AshGraphLaw.DigestV2 do
  @moduledoc """
  ABI v2 SHA-512 digest helpers aligned with `/Users/sac/glaw` (`ni:///sha-512;`
  and full 64-byte / 128 lowercase hex `sha512:` digests).

  Fail-closed: rejects truncated digests, uppercase hex, and non-SHA-512 prefixes
  with `{:error, {:refusal, 0xE820, reason}}`.
  """

  @sha512_hex_regex ~r/\A[0-9a-f]{128}\z/
  @ni_sha512_regex ~r/\Ani:\/\/\/sha-512;[A-Za-z0-9_-]{86}\z/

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
  def validate_sha512_prefixed("sha512:" <> hex) do
    if Regex.match?(@sha512_hex_regex, hex) do
      :ok
    else
      {:error, {:refusal, 0xE820, "digest must be 128 lowercase hex characters after sha512:"}}
    end
  end

  def validate_sha512_prefixed(_other) do
    {:error, {:refusal, 0xE820, "digest must start with sha512: (ABI v2)"}}
  end

  @spec validate_ni_sha512(term()) :: :ok | {:error, {:refusal, 0xE820, String.t()}}
  def validate_ni_sha512(uri) when is_binary(uri) do
    if Regex.match?(@ni_sha512_regex, uri) do
      :ok
    else
      {:error, {:refusal, 0xE820, "invalid ni:///sha-512; canonical URI"}}
    end
  end

  def validate_ni_sha512(_other) do
    {:error, {:refusal, 0xE820, "ni:///sha-512; URI must be a binary"}}
  end

  @spec verify_digest(iodata(), String.t()) :: :ok | {:error, {:refusal, 0xE820, String.t()}}
  def verify_digest(data, "sha512:" <> _ = expected) do
    with :ok <- validate_sha512_prefixed(expected) do
      actual = sha512_prefixed(data)
      if actual == expected, do: :ok, else: {:error, {:refusal, 0xE820, "sha512 digest mismatch"}}
    end
  end

  def verify_digest(data, "ni:///sha-512;" <> _ = expected) do
    with :ok <- validate_ni_sha512(expected) do
      actual = ni_sha512(data)
      if actual == expected, do: :ok, else: {:error, {:refusal, 0xE820, "ni:///sha-512; mismatch"}}
    end
  end

  def verify_digest(_data, _other) do
    {:error, {:refusal, 0xE820, "unsupported digest prefix (ABI v2 requires sha512: or ni:///sha-512;)"}}
  end
end
