# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.TwoStageLakeTest do
  use ExUnit.Case, async: true

  alias AshGraphLaw.TwoStageLake
  alias AshGraphLaw.TwoStageLake.{FlushBatch, HydratedWorkingSet}

  describe "64-bit ID frame codec" do
    test "round-trips 64-bit interned IDs with optional 64-byte alignment" do
      ids = [1, 42, 9_007_199_254_740_993, 0xFFFF_FFFF_FFFF_FFFF]

      assert {:ok, packed} = TwoStageLake.encode_id_frame(ids, align_64: true)
      assert rem(byte_size(packed), 64) == 0

      assert {:ok, decoded} =
               TwoStageLake.decode_id_frame(packed,
                 require_64_byte_aligned: true,
                 drop_zero_padding: true
               )

      assert decoded == ids
    end

    test "refuses unaligned or out-of-range inputs fail-closed" do
      assert {:error, :empty_slice} = TwoStageLake.decode_id_frame(<<>>)
      assert {:error, {:unaligned_u64_frame, 5}} = TwoStageLake.decode_id_frame(<<1, 2, 3, 4, 5>>)

      assert {:error, {:unaligned_64_byte_frame, 16}} =
               TwoStageLake.decode_id_frame(<<1::little-64, 2::little-64>>,
                 require_64_byte_aligned: true
               )

      assert {:error, {:invalid_u64_id, -1}} = TwoStageLake.encode_id_frame([-1])

      assert {:error, {:invalid_u64_id, 0x1_0000_0000_0000_0000}} =
               TwoStageLake.encode_id_frame([0x1_0000_0000_0000_0000])
    end
  end

  describe "hydrate_slice/2 bounded hydration & O* policy projection" do
    test "hydrates a bounded list of 64-bit IDs, applies O* projection, and seals SHA-256 + SHA-512" do
      ids = [300, 100, 200, 100]

      assert {:ok, %HydratedWorkingSet{} = ws} =
               TwoStageLake.hydrate_slice(ids,
                 epoch: 7,
                 source_graph: "urn:qlever:lake:matter-42",
                 policy_name: "matter_42_o_star",
                 deny_ids: [200],
                 lease_id: "lease-001"
               )

      assert ws.input_ids == [100, 200, 300]
      assert ws.admitted_ids == [100, 300]
      assert ws.rejected_ids == [200]
      assert ws.standing == :admitted
      assert byte_size(ws.sha256_digest) == 64
      assert byte_size(ws.sha512_digest) == 135
      assert ws.receipt.step == "two_stage_lake:hydrate"
      assert ws.receipt.added == 2
      assert ws.receipt.lease_id == "lease-001"
      assert byte_size(ws.receipt.plan_sha512) == 135
      assert byte_size(ws.receipt.subject_sha512) == 135
      assert ws.nquads =~ "<urn:graphlaw:id:100>"
      assert ws.nquads =~ "<urn:graphlaw:id:300>"
      refute ws.nquads =~ "<urn:graphlaw:id:200>"

      assert :ok = TwoStageLake.verify_working_set(ws)
    end

    test "deterministic replay: reordered duplicate slices produce byte-identical seals" do
      {:ok, ws1} = TwoStageLake.hydrate_slice([5, 1, 9, 1], epoch: 3)
      {:ok, ws2} = TwoStageLake.hydrate_slice([9, 5, 1], epoch: 3)

      assert ws1.sha256_digest == ws2.sha256_digest
      assert ws1.sha512_digest == ws2.sha512_digest
      assert ws1.nquads == ws2.nquads
      assert ws1.receipt == ws2.receipt
    end

    test "hydrates directly from a 64-byte-aligned packed binary frame" do
      {:ok, frame} = TwoStageLake.encode_id_frame([10, 20, 30], align_64: true)

      assert {:ok, ws} =
               TwoStageLake.hydrate_slice(frame,
                 require_64_byte_aligned: true,
                 drop_zero_padding: true,
                 policy: fn
                   id when rem(id, 20) == 0 ->
                     {:admit, "<urn:entity:#{id}> <urn:p:ok> \"true\" <urn:g:o_star> ."}

                   _ ->
                     {:reject, :not_divisible_by_20}
                 end
               )

      assert ws.admitted_ids == [20]
      assert ws.rejected_ids == [10, 30]
      assert ws.nquads == "<urn:entity:20> <urn:p:ok> \"true\" <urn:g:o_star> .\n"
      assert :ok = TwoStageLake.verify_working_set(ws)
    end

    test "enforces max_slice_ids and hard limits fail-closed" do
      assert {:error, {:slice_bound_exceeded, %{count: 5, max_slice_ids: 3}}} =
               TwoStageLake.hydrate_slice([1, 2, 3, 4, 5], max_slice_ids: 3)

      assert {:error, {:max_slice_ids_exceeds_hard_limit, _}} =
               TwoStageLake.hydrate_slice([1], max_slice_ids: TwoStageLake.hard_max_slice_ids() + 1)

      assert {:error, :empty_slice} = TwoStageLake.hydrate_slice([])
    end

    test "refuses oversized slices across byte and ID ceilings fail-closed" do
      {:ok, packed_4} = TwoStageLake.encode_id_frame([1, 2, 3, 4])
      assert byte_size(packed_4) == 32

      assert {:error, {:slice_bytes_exceeded, %{bytes: 32, max_bytes: 24}}} =
               TwoStageLake.hydrate_slice(packed_4, max_slice_bytes: 24)

      assert {:error, {:slice_bytes_exceeded, %{bytes: 32, max_bytes: 24}}} =
               TwoStageLake.hydrate_slice(%{packed_ids: packed_4}, max_slice_bytes: 24)

      assert {:error, {:slice_bytes_exceeded, %{bytes: 32, max_bytes: 24}}} =
               TwoStageLake.hydrate_slice([1, 2, 3, 4], max_slice_bytes: 24)

      assert {:error, {:slice_bound_exceeded, %{count: 4, max_slice_ids: 2}}} =
               TwoStageLake.hydrate_slice(packed_4, max_slice_ids: 2)

      hard_bytes = TwoStageLake.default_max_slice_bytes()

      assert {:error, {:max_slice_bytes_exceeds_hard_limit, %{requested: requested, hard_limit: ^hard_bytes}}} =
               TwoStageLake.hydrate_slice([1], max_slice_bytes: hard_bytes + 1)

      assert requested == hard_bytes + 1
    end

    test "refuses vacuous O* projection when all IDs are rejected" do
      assert {:error, {:o_star_vacuous, %{input_count: 2, rejected_count: 2}}} =
               TwoStageLake.hydrate_slice([1, 2], deny_ids: [1, 2])
    end

    test "accepts Stage 2 query result maps with packed_ids and normalizes bracketed graph IRIs" do
      {:ok, packed} = TwoStageLake.encode_id_frame([42, 7])

      assert {:ok, %HydratedWorkingSet{} = ws} =
               TwoStageLake.hydrate_slice(%{packed_ids: packed},
                 epoch: 2,
                 source_graph: "<urn:smalt:lake:default>"
               )

      assert ws.source_graph == "urn:smalt:lake:default"
      assert ws.admitted_ids == [7, 42]
      assert ws.nquads =~ "<urn:smalt:lake:default> <urn:smalt:lake:default> ."
      assert :ok = TwoStageLake.verify_working_set(ws)
    end
  end

  describe "emit_flush_batch/2 sealed write-forward flush" do
    test "emits a verified FlushBatch bound to the hydrated working set" do
      {:ok, ws} =
        TwoStageLake.hydrate_slice([11, 22, 33],
          epoch: 12,
          source_graph: "urn:qlever:lake:raw",
          lease_id: "lease-flush-12"
        )

      assert {:ok, %FlushBatch{} = batch} =
               TwoStageLake.emit_flush_batch(ws,
                 target_graph: "urn:qlever:lake:admitted:12"
               )

      assert batch.epoch == 12
      assert batch.admitted_count == 3
      assert batch.target_graph == "urn:qlever:lake:admitted:12"
      assert batch.working_set_sha256 == ws.sha256_digest
      assert batch.working_set_sha512 == ws.sha512_digest
      assert batch.receipt.step == "two_stage_lake:flush"
      assert batch.receipt.parent == ws.receipt.child
      assert batch.receipt.lease_id == "lease-flush-12"
      assert batch.standing == :sealed_for_flush
      assert :ok = TwoStageLake.verify_flush_batch(batch)
    end

    test "fails closed when working set or flush batch is tampered with" do
      {:ok, ws} = TwoStageLake.hydrate_slice([7, 8], epoch: 1)
      tampered_ws = %{ws | nquads: ws.nquads <> "<urn:evil> <urn:p> <urn:o> .\n"}

      assert {:error, {:sha256_mismatch, _}} = TwoStageLake.verify_working_set(tampered_ws)
      assert {:error, {:sha256_mismatch, _}} = TwoStageLake.emit_flush_batch(tampered_ws)

      {:ok, batch} = TwoStageLake.emit_flush_batch(ws)
      tampered_batch = %{batch | sha512_digest: "sha512:" <> String.duplicate("0", 128)}
      assert {:error, {:sha512_mismatch, _}} = TwoStageLake.verify_flush_batch(tampered_batch)
    end

    test "fails closed when working set receipt fields or sha512 seal are tampered with" do
      {:ok, ws} =
        TwoStageLake.hydrate_slice([7, 8],
          epoch: 1,
          lease_id: "lease-orig",
          authority: "observe:stage1_hydrate"
        )

      tampered_lease = %{ws | receipt: %{ws.receipt | lease_id: "lease-forged"}}
      tampered_authority = %{ws | receipt: %{ws.receipt | authority: "admin:override"}}
      tampered_parent = %{ws | receipt: %{ws.receipt | parent: "stage2:forged@1:0000"}}
      tampered_plan = %{ws | receipt: %{ws.receipt | plan_sha512: "sha512:" <> String.duplicate("a", 128)}}
      tampered_sha512 = %{ws | sha512_digest: "sha512:" <> String.duplicate("f", 128)}

      for tampered <- [tampered_lease, tampered_authority, tampered_parent, tampered_plan] do
        assert {:error, {:sha256_mismatch, _}} = TwoStageLake.verify_working_set(tampered)
        assert {:error, {:sha256_mismatch, _}} = TwoStageLake.emit_flush_batch(tampered)
      end

      assert {:error, {:sha512_mismatch, _}} = TwoStageLake.verify_working_set(tampered_sha512)
      assert {:error, {:sha512_mismatch, _}} = TwoStageLake.emit_flush_batch(tampered_sha512)
    end

    test "fails closed when flush batch receipt fields or sha256 seal are tampered with" do
      {:ok, ws} = TwoStageLake.hydrate_slice([11, 22], epoch: 4, lease_id: "lease-flush-4")
      {:ok, batch} = TwoStageLake.emit_flush_batch(ws)

      tampered_lease = %{batch | receipt: %{batch.receipt | lease_id: "lease-forged"}}
      tampered_child = %{batch | receipt: %{batch.receipt | child: "stage2:evil@4:0000"}}
      tampered_extra = %{batch | receipt: %{batch.receipt | extra: %{"working_set_sha256" => "forged"}}}
      tampered_sha256 = %{batch | sha256_digest: String.duplicate("0", 64)}

      for tampered <- [tampered_lease, tampered_child, tampered_extra, tampered_sha256] do
        assert {:error, {:sha256_mismatch, _}} = TwoStageLake.verify_flush_batch(tampered)
      end
    end
  end
end
