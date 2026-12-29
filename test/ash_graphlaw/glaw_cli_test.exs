# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.GlawCliTest do
  use ExUnit.Case, async: true

  alias AshGraphLaw.GlawCli

  describe "argument and binary validation (fail-closed)" do
    test "refuses non-keyword opts" do
      assert {:error, {:invalid_opts, :not_keyword_list}} = GlawCli.exec(["cli", "version"], [:not_a_pair])
    end

    test "refuses missing or relative binary paths" do
      assert {:error, {:glaw_binary_missing, "/nonexistent/glaw"}} =
               GlawCli.exec(["cli", "version"], bin: "/nonexistent/glaw")

      assert {:error, _} = GlawCli.exec(["cli", "version"], bin: "relative/glaw")
    end

    test "refuses invalid RDF dialects before invoking binary" do
      assert {:error, {:invalid_dialect, "jsonld"}} = GlawCli.rdf_parse("/tmp/a.ttl", "jsonld")
      assert {:error, {:invalid_dialect, "sparql"}} = GlawCli.rdf_canon("/tmp/a.ttl", "sparql")
      assert {:error, {:invalid_dialect, "bogus"}} = GlawCli.law_parse("/tmp/a.ttl", "bogus")
    end

    test "refuses non-executable regular files and directories as binary" do
      dir = Path.join(System.tmp_dir!(), "agl-glaw-cli-test-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      non_exec = Path.join(dir, "not_exec")
      File.write!(non_exec, "#!/bin/sh\necho ok\n")
      File.chmod!(non_exec, 0o644)

      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, {:glaw_invalid_binary_type, :directory, ^dir}} =
               GlawCli.exec(["cli", "version"], bin: dir)

      assert {:error, {:glaw_binary_not_executable, ^non_exec}} =
               GlawCli.exec(["cli", "version"], bin: non_exec)
    end
  end
end
