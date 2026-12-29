# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.Model.EnumsTest do
  use ExUnit.Case, async: true

  alias AshGraphLaw.Model.Enums

  test "all/0 exposes every named model enum" do
    enums = Enums.all()
    assert Map.keys(enums) |> Enum.sort() == ["Ceiling", "LeaseReason", "PolicyRefusalKind", "ReceiptReason"]
  end

  test "values/1 returns ordered values for known enums and [] for unknown" do
    assert Enums.values("Ceiling") == ["observe", "select", "construct"]
    assert Enums.values("ReceiptReason") == ["unattested", "bad_signature", "untrusted_key"]
    assert Enums.values("UnknownEnum") == []
  end

  test "member?/2 checks membership without granting authority" do
    assert Enums.member?("Ceiling", "observe")
    assert Enums.member?("PolicyRefusalKind", "Malformed")
    refute Enums.member?("Ceiling", "admin")
    refute Enums.member?("UnknownEnum", "observe")
  end
end
