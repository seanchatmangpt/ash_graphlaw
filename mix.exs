# SPDX-FileCopyrightText: 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshGraphLaw.MixProject do
  @moduledoc false
  use Mix.Project

  # Bound to glx:packageVersion in ontology.ttl (rendered by ggen). Never edit here; edit the ontology
  # and run scripts/ggen_sync.sh. The tag pushed for a release must equal this string with a `v` prefix.
  @version "26.12.29"
  @name "AshGraphLaw"
  @description "GraphLaw WASM admission engine for Ash Framework: derives and validates, never authorizes"
  @github_url "https://github.com/seanchatmangpt/ash_graphlaw"
  @docs_url "https://hexdocs.pm/ash_graphlaw"
  @maintainer "Sean Chatman"

  def project do
    [
      app: :ash_graphlaw,
      version: @version,
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      package: package(),
      deps: deps(),
      elixirc_paths: elixirc_paths(Mix.env()),
      elixirc_options: elixirc_options(),
      docs: &docs/0,
      dialyzer: dialyzer(),
      test_coverage: test_coverage(),
      consolidate_protocols: Mix.env() == :prod,
      aliases: aliases(),
      name: @name,
      source_url: @github_url,
      homepage_url: @github_url,
      description: @description
    ]
  end

  # Dialyzer baseline. Real defects are fixed; the residual suppression lives in .dialyzer_ignore.exs with a
  # per-entry justification. `list_unused_filters` turns a stale suppression into a failure, so the ignore file
  # cannot rot. :ex_unit is in the PLT because test/support modules reference ExUnit callbacks; :mix because
  # the mix tasks call Mix.* directly; :jason because evidence is decoded with it.
  defp dialyzer do
    [
      plt_add_apps: [:jason, :mix, :ex_unit],
      plt_local_path: "priv/plts",
      plt_core_path: "priv/plts",
      ignore_warnings: ".dialyzer_ignore.exs",
      list_unused_filters: true
    ]
  end

  # Coverage gate: threshold is glx:coverageThreshold (80), pinned explicitly so a toolchain bump cannot move it
  # silently. ignore_modules covers only test scaffolding (fixtures under test/support and the Inspect
  # protocol impls for fixture structs); every module under lib/ counts toward the gate.
  defp test_coverage do
    [
      summary: [threshold: 80],
      ignore_modules: [~r/^AshGraphLaw\.Test\./, ~r/^Inspect\.AshGraphLaw\.Test\./]
    ]
  end

  # Tasks that chain "test" through an alias or run tooling needing test-only modules default to :test,
  # so no MIX_ENV export is needed locally or in CI.
  def cli do
    [
      preferred_envs: [
        credo: :dev,
        dialyzer: :dev,
        sobelow: :dev,
        "test.all": :test,
        ci: :test,
        "ash_graphlaw.test_livebooks": :test,
        "spark.formatter": :test,
        "spark.cheat_sheets": :test,
        "ash_graphlaw.parity": :test
      ]
    ]
  end

  # FMAM_POPCORN=1 selects the Popcorn profile (the mechanism ash_a2a, ash_r2rml and ash_pplan
  # already share): only pure Elixir compiles. The rejected files are every module that touches
  # the Wasmex host, the file system or a shell-out, so the compiled set holds no `Wasmex`, no
  # `File.`, no `System.cmd` and no sockets. Host builds (FMAM_POPCORN unset) are unchanged.
  @popcorn_rejected ~w(
    lib/ash_graphlaw/application.ex
    lib/ash_graphlaw/host.ex
    lib/ash_graphlaw/engine_load.ex
    lib/ash_graphlaw/wasm_config.ex
    lib/ash_graphlaw/abi.ex
    lib/ash_graphlaw/cgap_bridge.ex
    lib/ash_graphlaw/parity.ex
    lib/ash_graphlaw/glaw_cli.ex
    lib/ash_graphlaw/mutation.ex
    lib/ash_graphlaw/mutation/runner.ex
    lib/ash_graphlaw/mutation/catalog.ex
  )

  defp fmam_popcorn?, do: System.get_env("FMAM_POPCORN") == "1"

  defp elixirc_paths(env) do
    cond do
      fmam_popcorn?() ->
        rejected =
          @popcorn_rejected
          |> MapSet.new()
          |> MapSet.union(MapSet.new(Path.wildcard("lib/mix/**/*.ex")))

        paths =
          "lib/**/*.ex"
          |> Path.wildcard()
          |> Enum.reject(&MapSet.member?(rejected, &1))

        if env == :test, do: ["test/support" | paths], else: paths

      env == :test ->
        ["lib", "test/support"]

      true ->
        ["lib"]
    end
  end

  # The Popcorn build rejects the host modules above; `AshGraphLaw.Engine`'s host-branch
  # `AshGraphLaw.Host.request/info` dispatch still points at `AshGraphLaw.Host`, while
  # `TwoStageLake` now uses direct `:crypto.hash(:sha512, ...)` instead of `CgapBridge`. Those
  # references are suppressed here (not edited in files this profile does not own); at runtime
  # they die loudly with :undef -- the pure path is the engine seam (`AshGraphLaw.Engine`),
  # which refuses with a typed `%AshGraphLaw.Refusal{}` instead.
  defp elixirc_options do
    if fmam_popcorn?() do
      [
        no_warn_undefined: [
          AshGraphLaw.Application,
          AshGraphLaw.Host,
          AshGraphLaw.EngineLoad,
          AshGraphLaw.WasmConfig,
          AshGraphLaw.ABI,
          AshGraphLaw.CgapBridge,
          AshGraphLaw.Parity,
          AshGraphLaw.Mutation,
          AshGraphLaw.Mutation.Runner,
          AshGraphLaw.Mutation.Catalog
        ]
      ]
    else
      []
    end
  end

  def docs do
    [
      homepage_url: @github_url,
      source_url: @github_url,
      source_ref: "v#{@version}",
      main: "readme",
      extras: extras(),
      groups_for_extras: [
        Tutorials: ~r'documentation/tutorials',
        Livebooks: ~r'\.livemd$',
        "How To": ~r'documentation/how_to',
        Reference: ~r'documentation/reference',
        Topics: ~r'documentation/topics',
        "DSL Reference": ~r'documentation/dsls',
        Assurance: ~r'documentation/assurance',
        "About AshGraphLaw": [
          "documentation/README.md",
          "CONTRIBUTING.md",
          "SECURITY.md",
          "AGENTS.md",
          "REPRODUCE.md",
          "HANDWRITTEN.md",
          "CHANGELOG.md",
          "LICENSES/MIT.md",
          ~r'usage-rules'
        ]
      ],
      groups_for_modules: [
        AshGraphLaw: [
          AshGraphLaw,
          AshGraphLaw.Resource,
          AshGraphLaw.Resource.Info,
          AshGraphLaw.Admissions,
          AshGraphLaw.Authority,
          AshGraphLaw.Law,
          AshGraphLaw.Projection,
          AshGraphLaw.Projection.Default,
          AshGraphLaw.Evidence,
          AshGraphLaw.Standing
        ],
        "Ash integration": [
          AshGraphLaw.Change.Admit,
          AshGraphLaw.Validation.Admissible,
          AshGraphLaw.Preparation.Admit
        ],
        "WASM host": [
          AshGraphLaw.Host,
          AshGraphLaw.Pool,
          AshGraphLaw.EngineLoad,
          AshGraphLaw.WasmConfig,
          AshGraphLaw.ABI,
          AshGraphLaw.Application
        ],
        "Refusals and evidence": [
          AshGraphLaw.Refusal,
          AshGraphLaw.Error.Refused,
          AshGraphLaw.Receipt,
          AshGraphLaw.Admitted
        ],
        "Typed capabilities": [
          AshGraphLaw.Capability,
          ~r/^AshGraphLaw\.Capability\./,
          ~r/^AshGraphLaw\.Result\./
        ],
        Lifecycle: [
          ~r/^AshGraphLaw\.Calculation\./,
          AshGraphLaw.Validation.Shacl,
          AshGraphLaw.Change.Canonicalize,
          AshGraphLaw.Lifecycle
        ],
        Reactor: [AshGraphLaw.Reactor, ~r/^AshGraphLaw\.Reactor\./],
        Telemetry: [AshGraphLaw.Telemetry],
        Parity: [AshGraphLaw.Parity, Mix.Tasks.AshGraphlaw.Parity],
        Mutation: ~r/AshGraphLaw\.Mutation/,
        "Mix tasks": ~r/Mix\.Tasks\.AshGraphlaw/,
        Internals: ~r/.*/
      ]
    ]
  end

  # Extras are listed in reading order. Single files that another lane may not have produced yet are filtered
  # through File.exists?/1 so `mix docs` never fails on an absent optional page; directories use Path.wildcard/1
  # so new pages under documentation/ are picked up without editing this file. The hub gets its own :filename
  # because two README.md extras would otherwise both render to readme.html.
  defp extras do
    existing([
      {"README.md", title: "Home"},
      {"documentation/README.md", title: "Documentation Hub", filename: "documentation_hub"}
    ]) ++
      Path.wildcard("documentation/tutorials/*.md") ++
      Path.wildcard("documentation/how_to/*.md") ++
      Path.wildcard("documentation/how_to/*.livemd") ++
      existing([{"ash_graphlaw.livemd", title: "Livebook: AshGraphLaw"}]) ++
      Path.wildcard("documentation/topics/*.md") ++
      Path.wildcard("documentation/reference/*.md") ++
      Path.wildcard("documentation/reference/capabilities/*.md") ++
      Path.wildcard("documentation/dsls/*.md") ++
      Path.wildcard("documentation/assurance/*.md") ++
      existing(["usage-rules.md"]) ++
      Path.wildcard("usage-rules/*.md") ++
      existing([
        "CONTRIBUTING.md",
        "SECURITY.md",
        "AGENTS.md",
        "REPRODUCE.md",
        "HANDWRITTEN.md",
        "CHANGELOG.md",
        {"LICENSES/MIT.md", title: "License"}
      ])
  end

  defp existing(entries) do
    Enum.filter(entries, fn
      {path, _opts} -> File.exists?(path)
      path -> File.exists?(path)
    end)
  end

  defp package do
    [
      maintainers: [@maintainer],
      licenses: ["MIT"],
      # MANIFEST.json ships (it carries the wasm url + SHA-256 pin); the *.wasm engine itself never ships:
      # it is vendored and digest-verified by `mix ash_graphlaw.vendor`.
      files:
        ~w(lib priv/graphlaw/MANIFEST.json priv/graphlaw/capability-registry.json priv/graphlaw/capability-registry.ttl priv/graphlaw/op-examples.json .formatter.exs mix.exs AGENTS.md usage-rules.md usage-rules README* LICENSE* LICENSES REUSE.toml CITATION.cff REPRODUCE.md engineering-standards.json HANDWRITTEN.md ash_graphlaw.livemd CHANGELOG* SECURITY* CONTRIBUTING.md documentation),
      links: %{
        "GitHub" => @github_url,
        "Documentation" => @docs_url,
        "Changelog" => "#{@github_url}/blob/main/CHANGELOG.md"
      }
    ]
  end

  def application do
    if fmam_popcorn?() do
      # No supervisor under Popcorn: there is no Wasmex host to start.
      [extra_applications: [:logger, :crypto]]
    else
      [
        mod: {AshGraphLaw.Application, []},
        extra_applications: [:logger, :crypto]
      ]
    end
  end

  # Every constraint records why it is what it is. Runtime deps are kept to the minimum the admission host
  # needs; every tool is dev/test-only with runtime: false so nothing analytic ships in a release.
  # FMAM_POPCORN=1 resolves a pure-Elixir subset: no wasmex, so no NIF and no Wasmtime host.
  defp deps do
    if fmam_popcorn?(), do: popcorn_deps(), else: full_deps()
  end

  defp popcorn_deps do
    [
      # Floor 3.33.11 is the first release whose Ash.Resource.Info surface this extension is tested against.
      {:ash, "~> 3.33 and >= 3.33.11"},
      # Spark 2.7 introduced the entity/section options the DSL (singleton_entity_keys) relies on.
      {:spark, "~> 2.7"},
      # Evidence and receipts are JSON; ~> 1.4 is the line every ~/ash_* sibling resolves.
      {:jason, "~> 1.4"},
      # Telemetry events are emitted by the admission change; ~> 1.0 is the stable API.
      {:telemetry, "~> 1.0"},
      # Optional: AshGraphLaw.Reactor steps compile only when Reactor.Step is loadable in the consumer.
      {:reactor, "~> 1.0", optional: true},
      # Optional: only the `mix ash_graphlaw.install` task needs it, and only in the consuming project.
      {:igniter, ">= 0.6.29 and < 1.0.0-0", optional: true}
    ]
  end

  defp full_deps do
    [
      # Floor 3.33.11 is the first release whose Ash.Resource.Info surface this extension is tested against.
      {:ash, "~> 3.33 and >= 3.33.11"},
      # Spark 2.7 introduced the entity/section options the DSL (singleton_entity_keys) relies on.
      {:spark, "~> 2.7"},
      # Evidence and receipts are JSON; ~> 1.4 is the line every ~/ash_* sibling resolves.
      {:jason, "~> 1.4"},
      # The WASM host. 0.18.x matches graphlaw_ex ~> 0.18.1 (V2611-047: 0.15.x vs 0.18.x were disjoint);
      # re-run `mix ash_graphlaw.verify` against the pinned engine after the bump (needs mix deps.update wasmex).
      {:wasmex, ">= 0.15.1 and < 0.19.0"},
      # Telemetry events are emitted by the host and admission change; ~> 1.0 is the stable API.
      {:telemetry, "~> 1.0"},
      # Optional: AshGraphLaw.Reactor steps compile only when Reactor.Step is loadable in the consumer.
      {:reactor, "~> 1.0", optional: true},
      # Optional: only the `mix ash_graphlaw.install` task needs it, and only in the consuming project.
      {:igniter, ">= 0.6.29 and < 1.0.0-0", optional: true},
      # stream_data (test/property) arrives transitively through ash; declaring it here with only: :test
      # conflicts with ash's own non-test requirement and breaks dependency resolution in dev.
      {:ex_doc, "~> 0.38", only: :dev, runtime: false},
      # Static analysis and audit tooling: dev/test only, never shipped.
      {:credo, "~> 1.7", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: :dev, runtime: false},
      {:sobelow, "~> 0.13", only: :dev, runtime: false},
      {:mix_audit, "~> 2.1", only: :dev, runtime: false}
    ]
  end

  defp aliases do
    [
      sobelow: "sobelow --skip",
      credo: "credo --strict",
      # Default suite plus the tests gated behind :wasm (needs the vendored engine) and :slow.
      "test.all": ["test --include wasm --include slow"],
      # The local mirror of CI, cheapest gate first. Any failing task aborts the chain.
      ci: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "cmd MIX_ENV=dev mix credo",
        "cmd MIX_ENV=dev mix sobelow",
        "cmd MIX_ENV=dev mix dialyzer",
        "test.all",
        "hex.build"
      ],
      "spark.formatter": "spark.formatter --extensions AshGraphLaw.Resource",
      "spark.cheat_sheets": "spark.cheat_sheets --extensions AshGraphLaw.Resource"
    ]
  end
end
