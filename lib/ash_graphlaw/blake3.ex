# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): pure-Elixir BLAKE3-256 helper shared across host and Popcorn builds.

defmodule AshGraphLaw.Blake3 do
  @moduledoc """
  Pure-Elixir BLAKE3-256 implementation (zero NIFs, zero `File`, zero `System.cmd`).

  Extracted from `AshGraphLaw.CgapBridge` so pure-Elixir modules (`AshGraphLaw.TwoStageLake`,
  `AshGraphLaw.Capability.CanonicalJSON`) compile and run identically under both the host
  build and the Popcorn profile (`FMAM_POPCORN=1`).
  """

  import Bitwise

  @iv {
    0x6A09E667,
    0xBB67AE85,
    0x3C6EF372,
    0xA54FF53A,
    0x510E527F,
    0x9B05688C,
    0x1F83D9AB,
    0x5BE0CD19
  }
  @msg_perm {2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8}
  @chunk_start 1
  @chunk_end 2
  @parent 4
  @root 8
  @chunk_len 1024
  @u32_mask 0xFFFF_FFFF

  @doc "Computes the raw 32-byte BLAKE3-256 digest of `data`."
  @spec hash(binary()) :: <<_::256>>
  def hash(data) when is_binary(data) do
    len = byte_size(data)

    if len <= @chunk_len do
      out = hash_chunk(data, 0, true)
      words_to_digest(out)
    else
      num_chunks = div(len + @chunk_len - 1, @chunk_len)

      stack =
        Enum.reduce(0..(num_chunks - 1), [], fn chunk_idx, stack ->
          start = chunk_idx * @chunk_len
          chunk_len = min(@chunk_len, len - start)
          chunk = binary_part(data, start, chunk_len)
          chunk_out = hash_chunk(chunk, chunk_idx, false)
          cv = tuple_first8(chunk_out)
          merge_right_children(stack, cv, chunk_idx + 1, chunk_idx == num_chunks - 1)
        end)

      final_reduce_stack(stack)
    end
  end

  @doc "Computes the 64-character lowercase hex BLAKE3-256 digest of `data`."
  @spec hex_digest(binary()) :: String.t()
  def hex_digest(data) when is_binary(data) do
    data
    |> hash()
    |> Base.encode16(case: :lower)
  end

  defp merge_right_children(stack, cv, total_chunks, is_last_chunk) do
    if (total_chunks &&& 1) == 0 and not (length(stack) == 1 and is_last_chunk) do
      [left | rest] = stack
      parent_out = compress(@iv, concat8(left, cv), 0, 64, @parent)
      merge_right_children(rest, tuple_first8(parent_out), total_chunks >>> 1, is_last_chunk)
    else
      [cv | stack]
    end
  end

  defp final_reduce_stack([root_cv]), do: words_to_digest(root_cv)

  defp final_reduce_stack([right, left | rest]) do
    flags = if rest == [], do: @parent ||| @root, else: @parent
    out = compress(@iv, concat8(left, right), 0, 64, flags)

    if rest == [] do
      words_to_digest(out)
    else
      final_reduce_stack([tuple_first8(out) | rest])
    end
  end

  defp hash_chunk(chunk, chunk_counter, is_root) do
    len = byte_size(chunk)
    num_blocks = if len == 0, do: 1, else: div(len + 63, 64)

    Enum.reduce(0..(num_blocks - 1), @iv, fn b, cv ->
      start = b * 64
      block_len = if len == 0, do: 0, else: min(64, len - start)
      block = if len == 0, do: <<>>, else: binary_part(chunk, start, block_len)
      block_words = bytes_to_words16(block)

      flags =
        0
        |> bor(if(b == 0, do: @chunk_start, else: 0))
        |> bor(if(b == num_blocks - 1, do: @chunk_end, else: 0))
        |> bor(if(b == num_blocks - 1 and is_root, do: @root, else: 0))

      out = compress(cv, block_words, chunk_counter, block_len, flags)
      if b == num_blocks - 1, do: out, else: tuple_first8(out)
    end)
  end

  defp compress(cv, m, counter, block_len, flags) do
    state = {
      elem(cv, 0),
      elem(cv, 1),
      elem(cv, 2),
      elem(cv, 3),
      elem(cv, 4),
      elem(cv, 5),
      elem(cv, 6),
      elem(cv, 7),
      elem(@iv, 0),
      elem(@iv, 1),
      elem(@iv, 2),
      elem(@iv, 3),
      counter &&& @u32_mask,
      counter >>> 32 &&& @u32_mask,
      block_len,
      flags
    }

    {s, _m} =
      Enum.reduce(1..6, {state, m}, fn _, {st, msg} ->
        {round(st, msg), permute(msg)}
      end)

    s = round(s, m_after_6_perms(m))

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
    Enum.reduce(1..6, m, fn _, acc -> permute(acc) end)
  end

  defp round(s, m) do
    s
    |> g(0, 4, 8, 12, elem(m, 0), elem(m, 1))
    |> g(1, 5, 9, 13, elem(m, 2), elem(m, 3))
    |> g(2, 6, 10, 14, elem(m, 4), elem(m, 5))
    |> g(3, 7, 11, 15, elem(m, 6), elem(m, 7))
    |> g(0, 5, 10, 15, elem(m, 8), elem(m, 9))
    |> g(1, 6, 11, 12, elem(m, 10), elem(m, 11))
    |> g(2, 7, 8, 13, elem(m, 12), elem(m, 13))
    |> g(3, 4, 9, 14, elem(m, 14), elem(m, 15))
  end

  defp g(s, a, b, c, d, x, y) do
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

  defp permute(m) do
    {
      elem(m, elem(@msg_perm, 0)),
      elem(m, elem(@msg_perm, 1)),
      elem(m, elem(@msg_perm, 2)),
      elem(m, elem(@msg_perm, 3)),
      elem(m, elem(@msg_perm, 4)),
      elem(m, elem(@msg_perm, 5)),
      elem(m, elem(@msg_perm, 6)),
      elem(m, elem(@msg_perm, 7)),
      elem(m, elem(@msg_perm, 8)),
      elem(m, elem(@msg_perm, 9)),
      elem(m, elem(@msg_perm, 10)),
      elem(m, elem(@msg_perm, 11)),
      elem(m, elem(@msg_perm, 12)),
      elem(m, elem(@msg_perm, 13)),
      elem(m, elem(@msg_perm, 14)),
      elem(m, elem(@msg_perm, 15))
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
end
