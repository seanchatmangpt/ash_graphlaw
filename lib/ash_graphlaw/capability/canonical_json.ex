# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): pure helper shared by every generated capability module;
# no pack template emits canonical JSON, argument coercion or response decoding.

defmodule AshGraphLaw.Capability.CanonicalJSON do
  @moduledoc """
  Canonical JSON and the registry/surface digests (the DIGEST RULE of the capability registry).

  `encode/1` emits compact JSON with object keys sorted by byte order, arrays in order,
  RFC 8259 minimal string escaping (`"` and `\\` and control characters below 0x20; the short
  forms `\\b \\t \\n \\f \\r`, lowercase `\\u00xx` otherwise; non-ASCII stays raw UTF-8) and
  integers in decimal. The bytes are identical to `serde_json` with the default (sorted) map,
  and to Python `json.dumps(sort_keys=True, separators=(",", ":"), ensure_ascii=False)`.

  Only strings, integers, booleans, `nil`, lists and maps are accepted. Floats, and any other
  term, raise `ArgumentError`: the digest is over canonical bytes and a float has none.
  """

  @type json :: nil | boolean() | integer() | String.t() | [json()] | %{optional(term()) => json()}

  @doc "Canonical JSON bytes of `term`."
  @spec encode(json()) :: binary()
  def encode(term), do: IO.iodata_to_binary(enc(term))

  @doc ~s|`"sha256:<hex>"` of the canonical bytes of `term`.|
  @spec sha256(json()) :: String.t()
  def sha256(term) do
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, encode(term)), case: :lower)
  end

  @doc ~s|`"sha512:<hex>"` (128 lowercase hex chars) of the canonical bytes of `term` via OTP `:crypto`.|
  @spec sha512(json()) :: String.t()
  def sha512(term) do
    "sha512:" <> Base.encode16(:crypto.hash(:sha512, encode(term)), case: :lower)
  end

  @zero_sha512_hex String.duplicate("0", 128)

  @doc """
  Validates that `digest` is a full 128-char lowercase hex `sha512:` digest.
  Fails closed (raises `ArgumentError`) on disallowed non-sha512 prefixes, truncated 64-hex
  digests, all-zero digests, or any non-canonical form.
  """
  @spec validate_sha512_digest!(term()) :: String.t()
  def validate_sha512_digest!("sha512:" <> hex = digest) when byte_size(hex) == 128 do
    cond do
      hex == @zero_sha512_hex ->
        raise ArgumentError,
          message: "invalid sha512 digest #{inspect(digest)}; all-zero digest is forbidden"

      Regex.match?(~r/\A[0-9a-f]{128}\z/, hex) ->
        digest

      true ->
        raise ArgumentError,
          message: "invalid sha512 digest #{inspect(digest)}; expected 128 lowercase hex chars"
    end
  end

  def validate_sha512_digest!(other) do
    raise ArgumentError,
      message: "invalid sha512 digest #{inspect(other)}; expected \"sha512:\" followed by 128 lowercase hex chars"
  end

  @banned_digest_keys MapSet.new(["registry_blake3", "surface_blake3"])

  @doc """
  Registry digest: `sha512/1` of the registry document with the `"registry_sha512"` key removed
  (ABI v2), or `sha256/1` with `"registry_sha256"` removed. Raises `ArgumentError` (`0xE820`)
  if banned `"registry_blake3"` / `"surface_blake3"` keys (including atom, case-folded, or
  whitespace-padded variants) are present.
  """
  @spec digest(map()) :: String.t()
  def digest(%_{} = struct) do
    raise ArgumentError, "canonical JSON cannot encode #{inspect(struct)}"
  end

  def digest(registry) when is_map(registry) do
    reject_banned_digest_keys!(registry)

    cond do
      Map.has_key?(registry, "registry_sha512") or Map.has_key?(registry, :registry_sha512) ->
        registry |> Map.drop(["registry_sha512", :registry_sha512]) |> sha512()

      true ->
        registry |> Map.drop(["registry_sha256", :registry_sha256]) |> sha256()
    end
  end

  @doc """
  Surface digest: `sha512/1` of
  `%{"abi_version", "ops", "other_dialects", "rdf_dialects"}` extracted from a `capabilities`
  response or a registry document (string or atom keys). Op and dialect entries may be names
  or maps carrying a `name`. Absent members contribute `[]` (`abi_version` contributes `nil`).
  Raises `ArgumentError` (`0xE820`) if banned `"surface_blake3"` / `"registry_blake3"` keys
  (including atom, case-folded, or whitespace-padded variants) are present.
  """
  @spec surface_digest(map()) :: String.t()
  def surface_digest(%_{} = struct) do
    raise ArgumentError, "canonical JSON cannot encode #{inspect(struct)}"
  end

  def surface_digest(source) when is_map(source) do
    reject_banned_digest_keys!(source)

    surface = %{
      "abi_version" => fetch(source, "abi_version"),
      "ops" => names(fetch(source, "ops")),
      "other_dialects" => names(fetch(source, "other_dialects")),
      "rdf_dialects" => names(fetch(source, "rdf_dialects"))
    }

    has_sha512? = Map.has_key?(source, "surface_sha512") or Map.has_key?(source, :surface_sha512)
    has_sha256? = Map.has_key?(source, "surface_sha256") or Map.has_key?(source, :surface_sha256)

    cond do
      has_sha512? -> sha512(surface)
      has_sha256? -> sha256(surface)
      true -> sha512(surface)
    end
  end

  defp reject_banned_digest_keys!(map) when is_map(map) and not is_struct(map) do
    Enum.each(map, fn {key, value} ->
      normalized = normalize_banned_key(key)

      if normalized != nil and MapSet.member?(@banned_digest_keys, normalized) do
        raise ArgumentError,
          message: "0xE820: banned digest key rejected (#{inspect(key)})"
      end

      reject_banned_digest_keys!(value)
    end)
  end

  defp reject_banned_digest_keys!([head | tail]) do
    reject_banned_digest_keys!(head)
    reject_banned_digest_keys!(tail)
  end

  defp reject_banned_digest_keys!(_other), do: :ok

  defp normalize_banned_key(key) when is_binary(key) do
    if String.valid?(key) do
      key
      |> String.downcase()
      |> String.replace(~r/[\s\p{Cc}\p{Cf}]+/u, "")
    else
      nil
    end
  end

  defp normalize_banned_key(key) when is_atom(key) do
    key
    |> Atom.to_string()
    |> normalize_banned_key()
  end

  defp normalize_banned_key(_other), do: nil

  defp fetch(map, key) do
    atom = atom_key(key)
    has_str? = Map.has_key?(map, key)
    has_atom? = Map.has_key?(map, atom)

    cond do
      has_str? and has_atom? ->
        raise ArgumentError,
              "canonical JSON duplicate key after atom/string normalization: #{inspect(key)}"

      has_str? ->
        Map.fetch!(map, key)

      has_atom? ->
        Map.fetch!(map, atom)

      true ->
        nil
    end
  end

  defp atom_key("abi_version"), do: :abi_version
  defp atom_key("ops"), do: :ops
  defp atom_key("other_dialects"), do: :other_dialects
  defp atom_key("rdf_dialects"), do: :rdf_dialects

  defp names(list) when is_list(list), do: map_proper_list(list, &name/1)
  defp names(_), do: []

  defp map_proper_list([], _fun), do: []
  defp map_proper_list([head | tail], fun) when is_list(tail), do: [fun.(head) | map_proper_list(tail, fun)]

  defp map_proper_list([_head | tail], _fun) do
    raise ArgumentError, "canonical JSON cannot encode improper list tail: #{inspect(tail)}"
  end

  defp name(%{} = entry) when not is_struct(entry), do: fetch_name(entry)
  defp name(%_{} = struct), do: raise(ArgumentError, "canonical JSON cannot encode #{inspect(struct)}")
  defp name(other), do: other

  defp fetch_name(entry) do
    has_str? = Map.has_key?(entry, "name")
    has_atom? = Map.has_key?(entry, :name)

    cond do
      has_str? and has_atom? ->
        raise ArgumentError,
              "canonical JSON duplicate key after atom/string normalization: \"name\""

      has_str? ->
        Map.fetch!(entry, "name")

      has_atom? ->
        Map.fetch!(entry, :name)

      true ->
        nil
    end
  end

  defp enc(nil), do: "null"
  defp enc(true), do: "true"
  defp enc(false), do: "false"
  defp enc(int) when is_integer(int), do: Integer.to_string(int)

  defp enc(bin) when is_binary(bin) do
    if String.valid?(bin) do
      [?", escape(bin, []), ?"]
    else
      raise ArgumentError, "canonical JSON string must be valid UTF-8: #{inspect(bin)}"
    end
  end

  defp enc(float) when is_float(float) do
    raise ArgumentError, "canonical JSON has no float encoding: #{inspect(float)}"
  end

  defp enc(list) when is_list(list) do
    [?[, enc_list(list), ?]]
  end

  defp enc(%{} = map) when not is_struct(map) do
    pairs =
      map
      |> Enum.map(fn {key, value} -> {key_string(key), value} end)
      |> Enum.sort_by(&elem(&1, 0))

    check_unique_keys!(pairs)

    body =
      pairs
      |> Enum.map(fn {key, value} -> [enc(key), ?:, enc(value)] end)
      |> Enum.intersperse(?,)

    [?{, body, ?}]
  end

  defp enc(other) do
    raise ArgumentError, "canonical JSON cannot encode #{inspect(other)}"
  end

  defp enc_list([]), do: []
  defp enc_list([head]), do: [enc(head)]
  defp enc_list([head | tail]) when is_list(tail), do: [enc(head), ?, | enc_list(tail)]

  defp enc_list([_head | tail]) do
    raise ArgumentError, "canonical JSON cannot encode improper list tail: #{inspect(tail)}"
  end

  defp check_unique_keys!([{key, _}, {key, _} | _]) do
    raise ArgumentError,
          "canonical JSON duplicate key after atom/string normalization: #{inspect(key)}"
  end

  defp check_unique_keys!([_ | rest]), do: check_unique_keys!(rest)
  defp check_unique_keys!([]), do: :ok

  defp key_string(key) when is_binary(key), do: key
  defp key_string(key) when is_atom(key) and not is_nil(key), do: Atom.to_string(key)

  defp key_string(key) do
    raise ArgumentError, "canonical JSON object keys must be strings or atoms: #{inspect(key)}"
  end

  defp escape(<<>>, acc), do: Enum.reverse(acc)
  defp escape(<<?", rest::binary>>, acc), do: escape(rest, [~S(\") | acc])
  defp escape(<<?\\, rest::binary>>, acc), do: escape(rest, [~S(\\) | acc])
  defp escape(<<8, rest::binary>>, acc), do: escape(rest, [~S(\b) | acc])
  defp escape(<<9, rest::binary>>, acc), do: escape(rest, [~S(\t) | acc])
  defp escape(<<10, rest::binary>>, acc), do: escape(rest, [~S(\n) | acc])
  defp escape(<<12, rest::binary>>, acc), do: escape(rest, [~S(\f) | acc])
  defp escape(<<13, rest::binary>>, acc), do: escape(rest, [~S(\r) | acc])

  defp escape(<<char, rest::binary>>, acc) when char < 0x20 do
    hex = char |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(4, "0")
    escape(rest, ["\\u" <> hex | acc])
  end

  defp escape(<<char, rest::binary>>, acc), do: escape(rest, [char | acc])
end
