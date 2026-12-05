# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.CgapBridge do
  @moduledoc """
  Wire-contract bridge between `AshGraphLaw` and `~/cgap`.

  Implements pure, zero-process-state codecs and structural verifiers for five
  pinned `cgap` wire surfaces:

    * `pccf-verifier-wasm` — 736-byte PCCf hot-path envelope (64 B LE header +
      672 B Bulletproof) with stable `PCCF-R01` refusal on length mismatch.
    * `cgap-blake3` — BLAKE3-256 reference hash, IV/domain constants, and
      `16 MiB` GPU crossover / small-batch SIMD dispatch predicates.
    * `cgap-gate` — 128-byte `CgapFrameHeader` + embedded 80-byte
      `P28LicenseAttestation` penstock ingress verifier and A19 `CgapStatus`
      register (`CGAP_OK`, `CGAP_ERR_INVALID_MAGIC`, `CGAP_ERR_OABI_MISMATCH`,
      `CGAP_ERR_P28_SPOLIATION`).
    * `cgap-bn3` — 64-bit term-word `Sigil` codec (`0x00..=0x04`, refusing
      `0x05..=0xFF`) and 24-byte little-endian `BN3Statement` codec.
    * `cgap-bont` — `.oabi` v1 pack container (64-byte header + `slot_count` ×
      48-byte aligned records) with fail-closed loader checks.
  """

  import Bitwise

  # ---------------------------------------------------------------------------
  # 1. pccf-verifier-wasm (736 B PCCf envelope)
  # ---------------------------------------------------------------------------

  @pccf_len 736
  @pccf_header_len 64
  @pccf_bulletproof_len 672
  @pccf_off_marking 0
  @pccf_off_aid 8
  @pccf_off_epoch_digest 24
  @pccf_off_epoch_gamma 56
  @pccf_off_bulletproof 64
  @pccf_magic "PCCF0001"
  @pccf_digest_domain "pccf-envelope-v1"
  @pccf_verifier_wasm_filename "pccf_verifier_wasm.wasm"

  @doc "Absolute path to the vendored `pccf_verifier_wasm.wasm` inside `:code.priv_dir(:ash_graphlaw)`."
  @spec pccf_verifier_wasm_path() :: String.t()
  def pccf_verifier_wasm_path do
    :ash_graphlaw
    |> :code.priv_dir()
    |> to_string()
    |> Path.join(@pccf_verifier_wasm_filename)
  end

  @doc """
  Loads and compiles the vendored `pccf_verifier_wasm.wasm` from `:code.priv_dir(:ash_graphlaw)`
  using `Wasmex`.
  """
  @spec load_pccf_verifier_wasm() :: {:ok, map()} | {:error, term()}
  def load_pccf_verifier_wasm do
    path = pccf_verifier_wasm_path()

    with {:ok, bytes} <- File.read(path),
         {:ok, store} <- Wasmex.Store.new(),
         {:ok, module} <- Wasmex.Module.compile(store, bytes) do
      {:ok,
       %{
         path: path,
         bytes: bytes,
         byte_size: byte_size(bytes),
         sha256: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower),
         store: store,
         module: module,
         imports: Wasmex.Module.imports(module),
         exports: Wasmex.Module.exports(module)
       }}
    end
  end

  @doc "Exact PCCf hot-path envelope length in bytes (736)."
  @spec pccf_len() :: pos_integer()
  def pccf_len, do: @pccf_len

  @doc "PCCf header span in bytes (64)."
  @spec pccf_header_len() :: pos_integer()
  def pccf_header_len, do: @pccf_header_len

  @doc "PCCf Bulletproof span in bytes (672)."
  @spec pccf_bulletproof_len() :: pos_integer()
  def pccf_bulletproof_len, do: @pccf_bulletproof_len

  @doc "PCCf 736-byte envelope layout constants and field offsets."
  @spec pccf_constants() :: map()
  def pccf_constants do
    %{
      pccf_len: @pccf_len,
      pccf_header_len: @pccf_header_len,
      pccf_bulletproof_len: @pccf_bulletproof_len,
      off_marking: @pccf_off_marking,
      off_aid: @pccf_off_aid,
      off_epoch_digest: @pccf_off_epoch_digest,
      off_epoch_gamma: @pccf_off_epoch_gamma,
      off_bulletproof: @pccf_off_bulletproof
    }
  end

  @doc "Computes the canonical 32-byte BLAKE3 digest over a 736-byte PCCf envelope."
  @spec compute_pccf_envelope_digest(<<_::5888>>) :: <<_::256>>
  def compute_pccf_envelope_digest(<<prefix::binary-size(24), _digest::binary-size(32), suffix::binary-size(680)>>) do
    blake3_hash(@pccf_digest_domain <> prefix <> suffix)
  end

  @doc """
  Seals a 736-byte PCCf envelope by writing `PCCF0001` into `epoch_gamma` (bytes 56..64)
  and the canonical BLAKE3 digest into `epoch_anchor_digest` (bytes 24..56).
  """
  @spec seal_pccf_envelope(binary()) ::
          {:ok, <<_::5888>>} | {:error, {:pccf_r01_bad_length, non_neg_integer(), String.t()}}
  def seal_pccf_envelope(
        <<prefix::binary-size(24), _digest::binary-size(32), _gamma::binary-size(8),
          bulletproof::binary-size(@pccf_bulletproof_len)>>
      ) do
    digest = blake3_hash(@pccf_digest_domain <> prefix <> @pccf_magic <> bulletproof)
    {:ok, <<prefix::binary, digest::binary, @pccf_magic::binary, bulletproof::binary>>}
  end

  def seal_pccf_envelope(bytes) when is_binary(bytes) do
    got = byte_size(bytes)
    {:error, {:pccf_r01_bad_length, got, "PCCF-R01 BadLength got=#{got} want=#{@pccf_len}"}}
  end

  @doc """
  Verifies and parses a 736-byte PCCf hot-path envelope.

  Enforces exact 736-byte length (`PCCF-R01`), magic header `PCCF0001` at bytes
  56..64 (`PCCF-R02`), and canonical BLAKE3 digest at bytes 24..56 (`PCCF-R03`).
  """
  @spec verify_pccf_envelope(binary()) ::
          {:ok, map()}
          | {:error, {:pccf_r01_bad_length, non_neg_integer(), String.t()}}
          | {:error, {:pccf_r02_bad_magic, String.t()}}
          | {:error, {:pccf_r03_bad_digest, String.t()}}
  def verify_pccf_envelope(
        <<marking_le::unsigned-little-size(64), aid_slot::binary-size(16), epoch_anchor_digest::binary-size(32),
          epoch_gamma::binary-size(8), bulletproof::binary-size(@pccf_bulletproof_len)>> = frame
      ) do
    cond do
      epoch_gamma != @pccf_magic ->
        {:error, {:pccf_r02_bad_magic, "PCCF-R02 BadMagic"}}

      not :crypto.hash_equals(epoch_anchor_digest, compute_pccf_envelope_digest(frame)) ->
        {:error, {:pccf_r03_bad_digest, "PCCF-R03 BadDigest"}}

      true ->
        {:ok,
         %{
           marking_le: marking_le,
           aid_slot: aid_slot,
           epoch_anchor_digest: epoch_anchor_digest,
           epoch_gamma: epoch_gamma,
           bulletproof: bulletproof
         }}
    end
  end

  def verify_pccf_envelope(bytes) when is_binary(bytes) do
    got = byte_size(bytes)
    {:error, {:pccf_r01_bad_length, got, "PCCF-R01 BadLength got=#{got} want=#{@pccf_len}"}}
  end

  @doc """
  Encodes a PCCf envelope map into an exact 736-byte binary.
  """
  @spec encode_pccf_envelope(map()) :: {:ok, binary()} | {:error, term()}
  def encode_pccf_envelope(%{
        marking_le: marking_le,
        aid_slot: <<_::binary-size(16)>> = aid_slot,
        epoch_anchor_digest: <<_::binary-size(32)>> = epoch_anchor_digest,
        epoch_gamma: <<_::binary-size(8)>> = epoch_gamma,
        bulletproof: <<_::binary-size(@pccf_bulletproof_len)>> = bulletproof
      })
      when is_integer(marking_le) and marking_le >= 0 and marking_le <= 0xFFFF_FFFF_FFFF_FFFF do
    {:ok,
     <<marking_le::unsigned-little-size(64), aid_slot::binary, epoch_anchor_digest::binary, epoch_gamma::binary,
       bulletproof::binary>>}
  end

  def encode_pccf_envelope(_invalid), do: {:error, :invalid_pccf_fields}

  # ---------------------------------------------------------------------------
  # 2. cgap-blake3 (BLAKE3-256 + dispatch boundary)
  # ---------------------------------------------------------------------------

  @blake3_iv {
    0x6A09E667,
    0xBB67AE85,
    0x3C6EF372,
    0xA54FF53A,
    0x510E527F,
    0x9B05688C,
    0x1F83D9AB,
    0x5BE0CD19
  }
  @blake3_msg_perm {2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8}
  @blake3_chunk_start 1
  @blake3_chunk_end 2
  @blake3_parent 4
  @blake3_root 8
  @blake3_chunk_len 1024
  @blake3_gpu_crossover_bytes 16 * 1024 * 1024
  @u32_mask 0xFFFF_FFFF

  @doc "BLAKE3 GPU dispatch crossover threshold in bytes (16 MiB)."
  @spec blake3_gpu_crossover_bytes() :: pos_integer()
  def blake3_gpu_crossover_bytes, do: @blake3_gpu_crossover_bytes

  @doc "Returns `true` when `payload_len >= 16 MiB` (cgap-blake3 GPU crossover)."
  @spec should_dispatch_gpu?(non_neg_integer()) :: boolean()
  def should_dispatch_gpu?(payload_len) when is_integer(payload_len) and payload_len >= 0 do
    payload_len >= @blake3_gpu_crossover_bytes
  end

  @doc "Returns `true` for 4..=64 whole 1 KiB chunks with chunk count divisible by 4."
  @spec small_batch_eligible?(non_neg_integer()) :: boolean()
  def small_batch_eligible?(len) when is_integer(len) and len >= 0 do
    len >= 4 * @blake3_chunk_len and
      len <= 64 * @blake3_chunk_len and
      rem(len, @blake3_chunk_len) == 0 and
      rem(div(len, @blake3_chunk_len), 4) == 0
  end

  @doc "Computes the 32-byte BLAKE3 digest of `data` (byte-identical to `cgap_blake3::hash`)."
  @spec blake3_hash(binary()) :: <<_::256>>
  def blake3_hash(data) when is_binary(data) do
    len = byte_size(data)

    if len <= @blake3_chunk_len do
      out = blake3_hash_chunk(data, 0, true)
      words_to_digest(out)
    else
      num_chunks = div(len + @blake3_chunk_len - 1, @blake3_chunk_len)

      stack =
        Enum.reduce(0..(num_chunks - 1), [], fn chunk_idx, stack ->
          start = chunk_idx * @blake3_chunk_len
          chunk_len = min(@blake3_chunk_len, len - start)
          chunk = binary_part(data, start, chunk_len)
          chunk_out = blake3_hash_chunk(chunk, chunk_idx, false)
          cv = tuple_first8(chunk_out)
          merge_right_children(stack, cv, chunk_idx + 1, chunk_idx == num_chunks - 1)
        end)

      final_reduce_stack(stack)
    end
  end

  defp merge_right_children(stack, cv, total_chunks, is_last_chunk) do
    if (total_chunks &&& 1) == 0 and not (length(stack) == 1 and is_last_chunk) do
      [left | rest] = stack
      parent_out = blake3_compress(@blake3_iv, concat8(left, cv), 0, 64, @blake3_parent)
      merge_right_children(rest, tuple_first8(parent_out), total_chunks >>> 1, is_last_chunk)
    else
      [cv | stack]
    end
  end

  defp final_reduce_stack([root_cv]), do: words_to_digest(root_cv)

  defp final_reduce_stack([right, left | rest]) do
    flags = if rest == [], do: @blake3_parent ||| @blake3_root, else: @blake3_parent
    out = blake3_compress(@blake3_iv, concat8(left, right), 0, 64, flags)

    if rest == [] do
      words_to_digest(out)
    else
      final_reduce_stack([tuple_first8(out) | rest])
    end
  end

  defp blake3_hash_chunk(chunk, chunk_counter, is_root) do
    len = byte_size(chunk)
    num_blocks = if len == 0, do: 1, else: div(len + 63, 64)

    Enum.reduce(0..(num_blocks - 1), @blake3_iv, fn b, cv ->
      start = b * 64
      block_len = if len == 0, do: 0, else: min(64, len - start)
      block = if len == 0, do: <<>>, else: binary_part(chunk, start, block_len)
      block_words = bytes_to_words16(block)

      flags =
        0
        |> bor(if b == 0, do: @blake3_chunk_start, else: 0)
        |> bor(if b == num_blocks - 1, do: @blake3_chunk_end, else: 0)
        |> bor(if b == num_blocks - 1 and is_root, do: @blake3_root, else: 0)

      out = blake3_compress(cv, block_words, chunk_counter, block_len, flags)
      if b == num_blocks - 1, do: out, else: tuple_first8(out)
    end)
  end

  defp blake3_compress(cv, m, counter, block_len, flags) do
    state = {
      elem(cv, 0),
      elem(cv, 1),
      elem(cv, 2),
      elem(cv, 3),
      elem(cv, 4),
      elem(cv, 5),
      elem(cv, 6),
      elem(cv, 7),
      elem(@blake3_iv, 0),
      elem(@blake3_iv, 1),
      elem(@blake3_iv, 2),
      elem(@blake3_iv, 3),
      counter &&& @u32_mask,
      counter >>> 32 &&& @u32_mask,
      block_len,
      flags
    }

    {s, _m} =
      Enum.reduce(1..6, {state, m}, fn _, {st, msg} ->
        {blake3_round(st, msg), blake3_permute(msg)}
      end)

    s = blake3_round(s, m_after_6_perms(m))

    {
      bxor(elem(s, 0), elem(s, 8)),
      bxor(elem(s, 1), elem(s, 9)),
      bxor(elem(s, 2), elem(s, 10)),
      bxor(elem(s, 3), elem(s, 11)),
      bxor(elem(s, 4), elem(s, 12)),
      bxor(elem(s, 5), elem(s, 13)),
      bxor(elem(s, 6), elem(s, 14)),
      bxor(elem(s, 7), elem(s, 15)),
      bxor(elem(s, 8), elem(cv, 0)),
      bxor(elem(s, 9), elem(cv, 1)),
      bxor(elem(s, 10), elem(cv, 2)),
      bxor(elem(s, 11), elem(cv, 3)),
      bxor(elem(s, 12), elem(cv, 4)),
      bxor(elem(s, 13), elem(cv, 5)),
      bxor(elem(s, 14), elem(cv, 6)),
      bxor(elem(s, 15), elem(cv, 7))
    }
  end

  defp m_after_6_perms(m) do
    Enum.reduce(1..6, m, fn _, acc -> blake3_permute(acc) end)
  end

  defp blake3_round(s, m) do
    s
    |> blake3_g(0, 4, 8, 12, elem(m, 0), elem(m, 1))
    |> blake3_g(1, 5, 9, 13, elem(m, 2), elem(m, 3))
    |> blake3_g(2, 6, 10, 14, elem(m, 4), elem(m, 5))
    |> blake3_g(3, 7, 11, 15, elem(m, 6), elem(m, 7))
    |> blake3_g(0, 5, 10, 15, elem(m, 8), elem(m, 9))
    |> blake3_g(1, 6, 11, 12, elem(m, 10), elem(m, 11))
    |> blake3_g(2, 7, 8, 13, elem(m, 12), elem(m, 13))
    |> blake3_g(3, 4, 9, 14, elem(m, 14), elem(m, 15))
  end

  defp blake3_g(s, a, b, c, d, x, y) do
    sa = elem(s, a) + elem(s, b) + x &&& @u32_mask
    sd = rotr32(bxor(elem(s, d), sa), 16)
    sc = elem(s, c) + sd &&& @u32_mask
    sb = rotr32(bxor(elem(s, b), sc), 12)
    sa = sa + sb + y &&& @u32_mask
    sd = rotr32(bxor(sd, sa), 8)
    sc = sc + sd &&& @u32_mask
    sb = rotr32(bxor(sb, sc), 7)

    s
    |> put_elem(a, sa)
    |> put_elem(b, sb)
    |> put_elem(c, sc)
    |> put_elem(d, sd)
  end

  defp rotr32(v, n) do
    (v >>> n ||| v <<< (32 - n)) &&& @u32_mask
  end

  defp blake3_permute(m) do
    {
      elem(m, elem(@blake3_msg_perm, 0)),
      elem(m, elem(@blake3_msg_perm, 1)),
      elem(m, elem(@blake3_msg_perm, 2)),
      elem(m, elem(@blake3_msg_perm, 3)),
      elem(m, elem(@blake3_msg_perm, 4)),
      elem(m, elem(@blake3_msg_perm, 5)),
      elem(m, elem(@blake3_msg_perm, 6)),
      elem(m, elem(@blake3_msg_perm, 7)),
      elem(m, elem(@blake3_msg_perm, 8)),
      elem(m, elem(@blake3_msg_perm, 9)),
      elem(m, elem(@blake3_msg_perm, 10)),
      elem(m, elem(@blake3_msg_perm, 11)),
      elem(m, elem(@blake3_msg_perm, 12)),
      elem(m, elem(@blake3_msg_perm, 13)),
      elem(m, elem(@blake3_msg_perm, 14)),
      elem(m, elem(@blake3_msg_perm, 15))
    }
  end

  defp bytes_to_words16(block) do
    pad_len = 64 - byte_size(block)
    padded = block <> :binary.copy(<<0>>, pad_len)

    <<w0::little-size(32), w1::little-size(32), w2::little-size(32), w3::little-size(32), w4::little-size(32),
      w5::little-size(32), w6::little-size(32), w7::little-size(32), w8::little-size(32), w9::little-size(32),
      w10::little-size(32), w11::little-size(32), w12::little-size(32), w13::little-size(32), w14::little-size(32),
      w15::little-size(32)>> = padded

    {w0, w1, w2, w3, w4, w5, w6, w7, w8, w9, w10, w11, w12, w13, w14, w15}
  end

  defp tuple_first8(t) do
    {elem(t, 0), elem(t, 1), elem(t, 2), elem(t, 3), elem(t, 4), elem(t, 5), elem(t, 6), elem(t, 7)}
  end

  defp concat8(a, b) do
    {elem(a, 0), elem(a, 1), elem(a, 2), elem(a, 3), elem(a, 4), elem(a, 5), elem(a, 6), elem(a, 7), elem(b, 0),
     elem(b, 1), elem(b, 2), elem(b, 3), elem(b, 4), elem(b, 5), elem(b, 6), elem(b, 7)}
  end

  defp words_to_digest(t) do
    <<elem(t, 0)::little-size(32), elem(t, 1)::little-size(32), elem(t, 2)::little-size(32),
      elem(t, 3)::little-size(32), elem(t, 4)::little-size(32), elem(t, 5)::little-size(32),
      elem(t, 6)::little-size(32), elem(t, 7)::little-size(32)>>
  end

  # ---------------------------------------------------------------------------
  # 3. cgap-gate (128 B CgapFrameHeader + 80 B P28LicenseAttestation)
  # ---------------------------------------------------------------------------

  @gate_header_len 128
  @gate_magic "CGAP"
  @gate_version 1
  @gate_flags_reserved_mask 0xF0

  @p28_magic "P28S"
  @p28_version 1
  @p28_safe_harbor_ceiling_cents 5_000_000_000
  @p28_flag_root 0x0001
  @p28_flag_derivative 0x0002
  @p28_flag_transpiled 0x0004
  @p28_flags_reserved_mask 0xFFF8
  @p28_lineage_mask 0x0007
  @p28_license_urn "urn:avec:license:p28-sil:v2.1.0-sovereign"

  @cgap_ok 0x0000_0000
  @cgap_err_invalid_magic 0x4347_0001
  @cgap_err_oabi_mismatch 0x4347_0002
  @cgap_err_p28_spoliation 0x5032_38FF

  @doc "Frozen A19 `CgapStatus` register map."
  @spec cgap_status_codes() :: map()
  def cgap_status_codes do
    %{
      ok: @cgap_ok,
      invalid_magic: @cgap_err_invalid_magic,
      oabi_mismatch: @cgap_err_oabi_mismatch,
      p28_spoliation: @cgap_err_p28_spoliation
    }
  end

  @doc "Canonical P28 license instrument URN."
  @spec p28_license_urn() :: String.t()
  def p28_license_urn, do: @p28_license_urn

  @doc """
  Encodes a 128-byte `CgapFrameHeader` + payload binary for `cgap-gate` ingress.
  """
  @spec encode_gate_frame(binary(), keyword()) :: binary()
  def encode_gate_frame(payload, opts \\ []) when is_binary(payload) do
    flags = Keyword.get(opts, :flags, 0x04)
    digest = Keyword.get(opts, :oabi_digest, blake3_hash(payload))
    att_flags = Keyword.get(opts, :attestation_flags, @p28_flag_root)
    ceiling = Keyword.get(opts, :safe_harbor_ceiling_cents, @p28_safe_harbor_ceiling_cents)
    att_digest = Keyword.get(opts, :attestation_digest, digest)
    upstream = Keyword.get(opts, :upstream_receipt, <<0::256>>)

    <<@gate_magic::binary, @gate_version::unsigned-size(8), flags::unsigned-size(8), 0::16,
      byte_size(payload)::unsigned-little-size(64), digest::binary-size(32), @p28_magic::binary,
      @p28_version::unsigned-little-size(16), att_flags::unsigned-little-size(16), ceiling::unsigned-little-size(64),
      att_digest::binary-size(32), upstream::binary-size(32), payload::binary>>
  end

  @doc """
  Runs the normative `cgap-gate` penstock ingress check chain on a raw frame.

  Returns `{:ok, frame_view}` with `status: 0x0000_0000` (`CGAP_OK`) or
  `{:error, {status_code, reason}}` using the exact A19 `CgapStatus` codes.
  """
  @spec admit_gate_frame(binary()) :: {:ok, map()} | {:error, {non_neg_integer(), atom()}}
  def admit_gate_frame(frame) when is_binary(frame) and byte_size(frame) < @gate_header_len do
    {:error, {@cgap_err_invalid_magic, :truncated_header}}
  end

  def admit_gate_frame(
        <<magic::binary-size(4), version::unsigned-size(8), flags::unsigned-size(8), _reserved::binary-size(2),
          payload_len::unsigned-little-size(64), oabi_digest::binary-size(32), p28_magic::binary-size(4),
          p28_version::unsigned-little-size(16), att_flags::unsigned-little-size(16),
          ceiling_cents::unsigned-little-size(64), att_digest::binary-size(32), upstream_receipt::binary-size(32),
          payload::binary>>
      ) do
    cond do
      magic != @gate_magic or version != @gate_version ->
        {:error, {@cgap_err_invalid_magic, :invalid_magic_or_version}}

      byte_size(payload) != payload_len ->
        {:error, {@cgap_err_oabi_mismatch, :payload_length_mismatch}}

      not valid_p28_attestation?(p28_magic, p28_version, att_flags, ceiling_cents, upstream_receipt) ->
        {:error, {@cgap_err_p28_spoliation, :p28_spoliation}}

      blake3_hash(payload) != oabi_digest ->
        {:error, {@cgap_err_oabi_mismatch, :oabi_digest_mismatch}}

      true ->
        {:ok,
         %{
           status: @cgap_ok,
           flags: flags,
           escalated: (flags &&& @gate_flags_reserved_mask) != 0,
           payload_byte_len: payload_len,
           oabi_digest: oabi_digest,
           attestation: %{
             version: p28_version,
             flags: att_flags,
             safe_harbor_ceiling_cents: ceiling_cents,
             digest: att_digest,
             upstream_receipt: upstream_receipt,
             urn: @p28_license_urn
           },
           payload: payload
         }}
    end
  end

  defp valid_p28_attestation?(magic, version, att_flags, ceiling_cents, upstream_receipt) do
    lineage_bits = att_flags &&& @p28_lineage_mask
    one_lineage_bit? = lineage_bits in [@p28_flag_root, @p28_flag_derivative, @p28_flag_transpiled]
    zero_upstream? = upstream_receipt == <<0::256>>

    lineage_receipt_ok? =
      cond do
        lineage_bits == @p28_flag_root -> zero_upstream?
        lineage_bits == @p28_flag_derivative -> not zero_upstream?
        true -> true
      end

    magic == @p28_magic and
      version == @p28_version and
      (att_flags &&& @p28_flags_reserved_mask) == 0 and
      one_lineage_bit? and
      ceiling_cents <= @p28_safe_harbor_ceiling_cents and
      lineage_receipt_ok?
  end

  # ---------------------------------------------------------------------------
  # 4. cgap-bn3 (Sigil term-word ABI + 24 B BN3Statement)
  # ---------------------------------------------------------------------------

  @bn3_sigil_shift 56
  @bn3_payload_mask 0x00FF_FFFF_FFFF_FFFF
  @bn3_statement_size 24
  @bn3_register_count 256

  @sigil_to_code %{
    slot_const: 0x00,
    var_uni: 0x01,
    var_exi: 0x02,
    formula_ref: 0x03,
    builtin_op: 0x04
  }

  @code_to_sigil %{
    0x00 => :slot_const,
    0x01 => :var_uni,
    0x02 => :var_exi,
    0x03 => :formula_ref,
    0x04 => :builtin_op
  }

  @doc "Frozen `BN3Statement` size in bytes (24)."
  @spec bn3_statement_size() :: pos_integer()
  def bn3_statement_size, do: @bn3_statement_size

  @doc "Encodes a `{sigil, payload}` pair into a 64-bit BN3 term word."
  @spec encode_bn3_term(atom(), non_neg_integer()) :: {:ok, non_neg_integer()} | {:error, term()}
  def encode_bn3_term(sigil, payload) when is_integer(payload) and payload >= 0 do
    case Map.fetch(@sigil_to_code, sigil) do
      :error ->
        {:error, {:unknown_sigil, sigil}}

      {:ok, _code} when payload > @bn3_payload_mask ->
        {:error, :payload_overflow}

      {:ok, _code} when sigil in [:var_uni, :var_exi] and payload >= @bn3_register_count ->
        {:error, {:register_overflow, payload}}

      {:ok, code} ->
        {:ok, code <<< @bn3_sigil_shift ||| payload}
    end
  end

  @doc "Decodes a 64-bit BN3 term word, refusing reserved sigil codes `0x05..=0xFF`."
  @spec decode_bn3_term(non_neg_integer()) ::
          {:ok, {atom(), non_neg_integer()}} | {:error, {:unknown_sigil, non_neg_integer()}}
  def decode_bn3_term(word) when is_integer(word) and word >= 0 and word <= 0xFFFF_FFFF_FFFF_FFFF do
    code = word >>> @bn3_sigil_shift
    payload = word &&& @bn3_payload_mask

    case Map.fetch(@code_to_sigil, code) do
      {:ok, sigil} -> {:ok, {sigil, payload}}
      :error -> {:error, {:unknown_sigil, code}}
    end
  end

  @doc "Encodes a 3-term `BN3Statement` into 24 little-endian bytes, banning `formula_ref` in `p`."
  @spec encode_bn3_statement({atom(), non_neg_integer()}, {atom(), non_neg_integer()}, {atom(), non_neg_integer()}) ::
          {:ok, <<_::192>>} | {:error, term()}
  def encode_bn3_statement(_s, {:formula_ref, _}, _o), do: {:error, :formula_in_predicate}

  def encode_bn3_statement({s_sig, s_pay}, {p_sig, p_pay}, {o_sig, o_pay}) do
    with {:ok, sw} <- encode_bn3_term(s_sig, s_pay),
         {:ok, pw} <- encode_bn3_term(p_sig, p_pay),
         {:ok, ow} <- encode_bn3_term(o_sig, o_pay) do
      {:ok, <<sw::unsigned-little-size(64), pw::unsigned-little-size(64), ow::unsigned-little-size(64)>>}
    end
  end

  @doc "Decodes a 24-byte little-endian `BN3Statement`, refusing reserved sigils and `formula_ref` in `p`."
  @spec decode_bn3_statement(binary()) :: {:ok, map()} | {:error, term()}
  def decode_bn3_statement(<<sw::unsigned-little-size(64), pw::unsigned-little-size(64), ow::unsigned-little-size(64)>>) do
    with {:ok, s} <- decode_bn3_term(sw),
         {:ok, p} <- decode_bn3_term(pw),
         {:ok, o} <- decode_bn3_term(ow) do
      if elem(p, 0) == :formula_ref do
        {:error, :formula_in_predicate}
      else
        {:ok, %{s: s, p: p, o: o}}
      end
    end
  end

  def decode_bn3_statement(bytes) when is_binary(bytes) do
    {:error, {:bad_length, byte_size(bytes), @bn3_statement_size}}
  end

  # ---------------------------------------------------------------------------
  # 5. cgap-bont (.oabi v1 pack container: 64 B header + N * 48 B records)
  # ---------------------------------------------------------------------------

  @oabi_magic <<"OABIv1", 0, 0>>
  @oabi_header_len 64
  @oabi_record_size 48
  @oabi_version_major 1
  @oabi_version_minor 0
  @oabi_flag_le 0x0000_0001
  @oabi_flag_lexhash 0x0000_0002
  @oabi_known_flags_mask 0x0000_0003

  @doc "Encodes a `.oabi` v1 pack (64-byte header + N × 48-byte records)."
  @spec encode_oabi_pack(map(), [map()]) :: binary()
  def encode_oabi_pack(header_opts, records) when is_map(header_opts) and is_list(records) do
    flags = Map.get(header_opts, :flags, @oabi_flag_le ||| @oabi_flag_lexhash)
    class_count = Map.fetch!(header_opts, :class_count)
    enum_count = Map.fetch!(header_opts, :enum_count)
    slot_count = length(records)

    header =
      <<@oabi_magic::binary, @oabi_header_len::unsigned-little-size(32), @oabi_version_major::unsigned-little-size(16),
        @oabi_version_minor::unsigned-little-size(16), flags::unsigned-little-size(32),
        class_count::unsigned-little-size(32), enum_count::unsigned-little-size(32),
        slot_count::unsigned-little-size(32), @oabi_record_size::unsigned-little-size(32), 0::224>>

    body =
      IO.iodata_to_binary(
        Enum.map(records, fn %{slot: slot, class: class_id, enum: enum_id, lex: <<_::binary-size(32)>> = lex} ->
          <<slot::unsigned-little-size(64), class_id::unsigned-little-size(32), enum_id::unsigned-little-size(16),
            0::16, lex::binary-size(32)>>
        end)
      )

    header <> body
  end

  @doc """
  Decodes and validates a `.oabi` v1 pack container using `cgap-bont`'s fail-closed loader rules.
  """
  @spec decode_oabi_pack(binary()) :: {:ok, map()} | {:error, term()}
  def decode_oabi_pack(bytes) when is_binary(bytes) and byte_size(bytes) < @oabi_header_len do
    {:error, {:bad_length, byte_size(bytes), @oabi_header_len}}
  end

  def decode_oabi_pack(
        <<magic::binary-size(8), header_len::unsigned-little-size(32), version_major::unsigned-little-size(16),
          version_minor::unsigned-little-size(16), flags::unsigned-little-size(32),
          class_count::unsigned-little-size(32), enum_count::unsigned-little-size(32),
          slot_count::unsigned-little-size(32), record_size::unsigned-little-size(32), reserved::binary-size(28),
          rest::binary>>
      ) do
    expected_rest = slot_count * @oabi_record_size

    cond do
      magic != @oabi_magic ->
        {:error, {:bad_magic, magic}}

      header_len != @oabi_header_len ->
        {:error, {:bad_header_len, header_len}}

      version_major != @oabi_version_major ->
        {:error, {:unsupported_version, version_major}}

      (flags &&& @oabi_flag_le) == 0 ->
        {:error, :missing_little_endian_flag}

      (flags &&& bnot(@oabi_known_flags_mask)) != 0 ->
        {:error, {:unknown_flags, flags}}

      record_size != @oabi_record_size ->
        {:error, {:bad_record_size, record_size}}

      reserved != <<0::224>> ->
        {:error, :nonzero_reserved}

      byte_size(rest) != expected_rest ->
        {:error, {:bad_length, @oabi_header_len + byte_size(rest), @oabi_header_len + expected_rest}}

      true ->
        decode_oabi_records(rest, class_count, enum_count, [], %{
          version_major: version_major,
          version_minor: version_minor,
          flags: flags,
          class_count: class_count,
          enum_count: enum_count,
          slot_count: slot_count
        })
    end
  end

  defp decode_oabi_records(<<>>, _class_count, _enum_count, acc, header) do
    {:ok, %{header: header, records: Enum.reverse(acc)}}
  end

  defp decode_oabi_records(
         <<slot::unsigned-little-size(64), class_id::unsigned-little-size(32), enum_id::unsigned-little-size(16),
           _pad::binary-size(2), lex::binary-size(32), rest::binary>>,
         class_count,
         enum_count,
         acc,
         header
       ) do
    cond do
      class_id >= class_count ->
        {:error, {:class_out_of_range, class_id, class_count}}

      enum_id >= enum_count ->
        {:error, {:enum_out_of_range, enum_id, enum_count}}

      true ->
        record = %{slot: slot, class: class_id, enum: enum_id, lex: lex}
        decode_oabi_records(rest, class_count, enum_count, [record | acc], header)
    end
  end
end
