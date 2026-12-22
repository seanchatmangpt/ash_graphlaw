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

  @doc """
  Validates that `digest` is a full 128-char lowercase hex `sha512:` digest.
  Fails closed (raises `ArgumentError`) on disallowed non-sha512 prefixes, truncated 64-hex
  digests, or any non-canonical form.
  """
  @spec validate_sha512_digest!(term()) :: String.t()
  def validate_sha512_digest!("sha512:" <> hex = digest) when byte_size(hex) == 128 do
    if Regex.match?(~r/\A[0-9a-f]{128}\z/, hex) do
      digest
    else
      raise ArgumentError,
        message: "invalid sha512 digest #{inspect(digest)}; expected 128 lowercase hex chars"
    end
  end

  def validate_sha512_digest!(other) do
    raise ArgumentError,
      message: "invalid sha512 digest #{inspect(other)}; expected \"sha512:\" followed by 128 lowercase hex chars"
  end

  # Default digest helper uses OTP `:crypto.hash(:sha512, ...)` (128 lowercase hex chars, ABI v2).
  # `config :ash_graphlaw, :blake3_hasher` may override it with `nil`, a 1-arity fun, or `{m, f, a}`
  # returning 128 lowercase hex chars.

  @doc ~s|Legacy compatibility entrypoint returning `"sha512:<128-hex>"` of the canonical bytes of `term` via OTP `:crypto.hash(:sha512, ...)`.|
  @spec blake3(json()) :: String.t()
  def blake3(term) do
    bytes = encode(term)

    case Application.get_env(:ash_graphlaw, :blake3_hasher, :default) do
      :default ->
        "sha512:" <> Base.encode16(:crypto.hash(:sha512, bytes), case: :lower)

      nil ->
        raise ArgumentError, message: no_hasher_message()

      fun when is_function(fun, 1) ->
        wrap_digest(fun.(bytes))

      {m, f, a} when is_atom(m) and is_atom(f) and is_list(a) ->
        wrap_digest(apply(m, f, [bytes | a]))
    end
  end

  # A hasher result that is not the canonical 128-char lowercase hex form is a loud error, never
  # a silently wrapped fake digest.
  defp wrap_digest(digest) when is_binary(digest) do
    if Regex.match?(~r/\A[0-9a-f]{128}\z/, digest) do
      "sha512:" <> digest
    else
      raise ArgumentError,
        message: "the injected hasher returned #{inspect(digest)}; expected 128 lowercase hex chars"
    end
  end

  defp wrap_digest(other) do
    raise ArgumentError,
      message: "the injected hasher returned #{inspect(other)}; expected a 128-char lowercase hex string"
  end

  defp no_hasher_message do
    "no hasher is available: none is " <>
      "injected; set config :ash_graphlaw, :blake3_hasher to a 1-arity fun or {m, f, a} " <>
      "taking the canonical bytes and returning the 128-char lowercase hex sha512 digest"
  end

  @doc """
  Registry digest: `sha512/1` of the registry document with the `"registry_sha512"` key removed
  (ABI v2); falls back to `blake3/1` for legacy `"registry_blake3"` or `sha256/1` for
  `"registry_sha256"`.
  """
  @spec digest(map()) :: String.t()
  def digest(registry) when is_map(registry) do
    cond do
      Map.has_key?(registry, "registry_sha512") or Map.has_key?(registry, :registry_sha512) ->
        registry |> Map.drop(["registry_sha512", :registry_sha512]) |> sha512()

      Map.has_key?(registry, "registry_blake3") or Map.has_key?(registry, :registry_blake3) ->
        registry |> Map.drop(["registry_blake3", :registry_blake3]) |> blake3()

      true ->
        registry |> Map.drop(["registry_sha256", :registry_sha256]) |> sha256()
    end
  end

  @doc """
  Surface digest: `sha512/1` of
  `%{"abi_version", "ops", "other_dialects", "rdf_dialects"}` extracted from a `capabilities`
  response or a registry document (string or atom keys). Op and dialect entries may be names
  or maps carrying a `name`. Absent members contribute `[]` (`abi_version` contributes `nil`).
  """
  @spec surface_digest(map()) :: String.t()
  def surface_digest(source) when is_map(source) do
    surface = %{
      "abi_version" => fetch(source, "abi_version"),
      "ops" => names(fetch(source, "ops")),
      "other_dialects" => names(fetch(source, "other_dialects")),
      "rdf_dialects" => names(fetch(source, "rdf_dialects"))
    }

    has_sha512? = Map.has_key?(source, "surface_sha512") or Map.has_key?(source, :surface_sha512)
    has_blake3? = Map.has_key?(source, "surface_blake3") or Map.has_key?(source, :surface_blake3)
    has_sha256? = Map.has_key?(source, "surface_sha256") or Map.has_key?(source, :surface_sha256)

    cond do
      has_sha512? -> sha512(surface)
      has_blake3? -> blake3(surface)
      has_sha256? -> sha256(surface)
      true -> sha512(surface)
    end
  end

  defp fetch(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, atom_key(key))
    end
  end

  defp atom_key("abi_version"), do: :abi_version
  defp atom_key("ops"), do: :ops
  defp atom_key("other_dialects"), do: :other_dialects
  defp atom_key("rdf_dialects"), do: :rdf_dialects

  defp names(list) when is_list(list), do: Enum.map(list, &name/1)
  defp names(_), do: []

  defp name(%{} = entry), do: fetch_name(entry)
  defp name(other), do: other

  defp fetch_name(entry) do
    case Map.fetch(entry, "name") do
      {:ok, value} -> value
      :error -> Map.get(entry, :name)
    end
  end

  defp enc(nil), do: "null"
  defp enc(true), do: "true"
  defp enc(false), do: "false"
  defp enc(int) when is_integer(int), do: Integer.to_string(int)
  defp enc(bin) when is_binary(bin), do: [?", escape(bin, []), ?"]

  defp enc(float) when is_float(float) do
    raise ArgumentError, "canonical JSON has no float encoding: #{inspect(float)}"
  end

  defp enc(list) when is_list(list) do
    [?[, list |> Enum.map(&enc/1) |> Enum.intersperse(?,), ?]]
  end

  defp enc(%{} = map) do
    body =
      map
      |> Enum.map(fn {key, value} -> {key_string(key), value} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {key, value} -> [enc(key), ?:, enc(value)] end)
      |> Enum.intersperse(?,)

    [?{, body, ?}]
  end

  defp enc(other) do
    raise ArgumentError, "canonical JSON cannot encode #{inspect(other)}"
  end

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
