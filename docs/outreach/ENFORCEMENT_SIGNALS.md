# Enforcement Signals — `ash_graphlaw`

- **Repository:** `/Users/sac/ash_graphlaw`
- **Observed HEAD:** `39e2571798340f325e803e9c400dc7f81b603c19`
- **Package / Engine Pin:** `ash_graphlaw` `26.12.1` (MIT) / GraphLaw `v26.11.25` (ABI 1, `priv/graphlaw/MANIFEST.json`)
- **Pinned `graphlaw.wasm` SHA-256:** `9aebf9f3c99207af9cb3294aa211d68a26d95fd9f0c569a257bec80f147037b3`
- **Standing:** `UNKNOWN` (no compile, test, `verify`, `parity`, or mutation receipt was executed on HEAD `39e2571` in this review; working tree is dirty with unstaged edits in `test/unit/standing_test.exs` and untracked `docs/commercial-signal-brief.md`)
- **Machine-readable companion:** [signals.json](file:///Users/sac/ash_graphlaw/docs/outreach/signals.json)

## Scope and Grounding

This brief summarizes enforcement mechanisms inspected directly in source files, manifests, and tests inside `/Users/sac/ash_graphlaw`. It describes **what the code enforces on disk**, not an executed runtime certification. Per [standing.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/standing.ex), `ALIVE` requires an exact-SHA execution receipt on the admitted subject; this review did not compile, test, commit, or run CI.

## Enforcement Signals Matrix

| ID | Enforcement Signal | Primary Module / Artifact | Key Refusal Codes | Standing |
|---|---|---|---|---|
| `GL-SIG-001` | Digest-pinned WASM supply chain & closed 28-function `wasi_snapshot_preview1` allowlist | [engine_load.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/engine_load.ex), [MANIFEST.json](file:///Users/sac/ash_graphlaw/priv/graphlaw/MANIFEST.json) | `wasm_digest_mismatch`, `wasm_import_surface_mismatch`, `wasm_missing_export`, `wasm_invalid` | `UNKNOWN` |
| `GL-SIG-002` | Fail-closed signed-lease authority boundary (`:observe < :select < :construct`) | [authority.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/authority.ex), [forged_lease_engine_test.exs](file:///Users/sac/ash_graphlaw/test/adversarial/forged_lease_engine_test.exs) | `ceiling_unmet`, `lease_refused`, `invalid_trusted_key`, `capability_not_declared` | `UNKNOWN` |
| `GL-SIG-003` | Closed 40-code typed refusal table, lossless `:raw`, and canonical evidence digests | [refusal.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/refusal.ex), [evidence.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/evidence.ex) | `not_admitted`, `plan_refused`, `receipt_required`, `policy_refused`, `engine_unclassified` | `UNKNOWN` |
| `GL-SIG-004` | 16 MiB & UTF-8 ABI pre-gate, fuel/memory limits, queue shedding, and host recycling | [abi.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/abi.ex), [host.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/host.ex), [pool.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/pool.ex) | `resource_limit`, `invalid_encoding`, `fuel_exhausted`, `call_timeout`, `saturated`, `call_trapped` | `UNKNOWN` |
| `GL-SIG-005` | Sensitive-attribute/argument omission and deterministic N-Triples / canonical JSON / pure-Elixir BLAKE3 | [default.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/projection/default.ex), [canonical_json.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/capability/canonical_json.ex), [blake3.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/blake3.ex) | `projection_failed` | `UNKNOWN` |
| `GL-SIG-006` | Compile-time DSL legality contract and 12-check parity court (`P1`-`P9`, `R1`-`R3`) | [contract.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/contract.ex), [parity.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/parity.ex) | `capability_parity_drift`, `duplicate_admission`, `missing_law_module`, `invalid_runtime_option` | `UNKNOWN` |
| `GL-SIG-007` | `SQLRDF-17` raw SQL refusal gate and dual-digest bounded lake slicing | [sql_rdf_gate.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/sql_rdf_gate.ex), [two_stage_lake.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/two_stage_lake.ex) | `SQLRDF-17` (map envelope) | `UNKNOWN` |
| `GL-SIG-008` | Contained mutation court (`AGL-MUT-001..016`) refusing symlinks and non-`test/` module conflicts | [catalog.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/mutation/catalog.ex), [runner.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/mutation/runner.ex) | `path_outside_test_root`, `module_conflict` | `UNKNOWN` |
| `GL-SIG-009` | Pure-Elixir `FMAM_POPCORN=1` engine seam and capability telemetry spans | [engine.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/engine.ex), [telemetry.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/telemetry.ex) | `host_not_started` | `UNKNOWN` |
| `GL-SIG-010` | Non-atomic Ash bulk-update refusal and `law.data/2` failure containment | [admit.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/change/admit.ex), [admissible.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/validation/admissible.ex), [lifecycle.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/lifecycle.ex) | `law_module_failed`, `missing_law_module`, `projection_failed`, `unknown_admission` | `UNKNOWN` |

## Signal Details & Buyer Mapping

### 1. Supply Chain & Sandbox (`GL-SIG-001`)
- **Signal:** Teams shipping WebAssembly policy engines risk unverified binaries, broadened WASI imports, or environment-driven binary swaps.
- **What the code does:** `AshGraphLaw.EngineLoad.admit/2` checks SHA-256 before compiling with Wasmtime, enforces the 28-function `wasi_snapshot_preview1` allowlist from [MANIFEST.json](file:///Users/sac/ash_graphlaw/priv/graphlaw/MANIFEST.json) (failing closed if unavailable), and checks exports (`gl_alloc`, `gl_call`, `gl_free`, `memory`). [wasm_config.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/wasm_config.ex) keeps env and app-config paths pinned. Tests live in [engine_load_test.exs](file:///Users/sac/ash_graphlaw/test/unit/engine_load_test.exs) and [engine_load_negative_test.exs](file:///Users/sac/ash_graphlaw/test/negative/engine_load_negative_test.exs).
- **Boundary:** Passing `expected_sha256: :unpinned` or a custom `opts[:wasm_path]` explicitly opts out of the digest pin in code.

### 2. Authority & Lease Verification (`GL-SIG-002`)
- **Signal:** Caller-supplied ceiling atoms, unsigned maps, wrong context keys, or caller-controlled clocks/trust anchors can blur validation and authorization.
- **What the code does:** [authority.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/authority.ex) requires a `:signed_lease` container for ceilings above `:observe`, rejects unmet ceilings before calling WASM, takes `trusted_keys` and `max_skew_secs` solely from resource `runtime` config, and drops caller `now_unix`, `lease`, and `unverified_lease`. Engine-side signature, signer, and expiry tests are in [forged_lease_engine_test.exs](file:///Users/sac/ash_graphlaw/test/adversarial/forged_lease_engine_test.exs) (`:wasm`-tagged) and pre-check tests in [lease_ceiling_test.exs](file:///Users/sac/ash_graphlaw/test/adversarial/lease_ceiling_test.exs).
- **Boundary:** `ash_graphlaw` never mints, signs, rotates, or revokes leases.

### 3. Typed Refusals & Audit Evidence (`GL-SIG-003`)
- **Signal:** Untyped errors and non-canonical payloads make compliance reviews and incident triage slow and brittle.
- **What the code does:** [refusal.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/refusal.ex) generates a closed 40-code table across 6 classes and 6 `broken_term`s, mapping unknown engine error variants to `:engine_unclassified` with lossless `:raw`. [evidence.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/evidence.ex) seals sorted-key JSON SHA-256 digests binding `input_digest`, `wasm_sha256`, `graphlaw_release`, lease identity, and optional `origin`. [standing.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/standing.ex) never yields `:ALIVE` from admission or refusal alone.
- **Boundary:** Evidence is placed in changeset context (`:graphlaw`); this library ships no persistence store.

### 4. Runtime Limits & Host Isolation (`GL-SIG-004`)
- **Signal:** Malformed UTF-8, oversized inputs, traps, linear-memory growth, or bursts can disrupt BEAM nodes.
- **What the code does:** [abi.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/abi.ex) rejects payloads > 16 MiB (`:resource_limit`) and invalid UTF-8 (`:invalid_encoding`, without echoing raw text). [wasm_config.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/wasm_config.ex) configures fuel, memory, response, table, instance, queue, and timeout defaults. [host.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/host.ex) serializes calls, sheds `:saturated` at caller and dequeue checks, replies before recycling on failure, and uses capped backoff. [pool.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/pool.ex) removes unavailable members from `:members`.
- **Boundary:** Mailbox-length routing and caller-side shedding are best-effort under concurrent bursts.

### 5. Redaction & Deterministic Replay (`GL-SIG-005`)
- **Signal:** Exporting sensitive fields to a policy engine or hashing non-canonical JSON breaks privacy expectations and replayability.
- **What the code does:** [default.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/projection/default.ex) omits `sensitive?: true` attributes and arguments, escapes control/non-ASCII characters, and sorts/deduplicates N-Triples lines. [canonical_json.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/capability/canonical_json.ex) rejects floats and emits byte-sorted compact JSON; [blake3.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/blake3.ex) provides pure-Elixir BLAKE3-256 (replacing default `b3sum` shell-outs per commit `494ae16`).
- **Boundary:** Custom projections and `law.data/2` implementations must enforce their own redaction; `AshGraphLaw.Host.b3sum_digest/1` is a deprecated alias delegating to `sha512_digest/1` (full 128-hex lowercase `sha512:`).

### 6. Schema / Surface Parity & DSL Contract (`GL-SIG-006`)
- **Signal:** Silent drift between engine binaries, capability registries, and typed SDKs breaks fail-closed assumptions.
- **What the code does:** [contract.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/contract.ex) rejects duplicate admissions, payload steps missing a law module, bad runtime options, and malformed trusted keys at compile time. [admissions.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/admissions.ex) and [authority.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/authority.ex) refuse undeclared ops when a resource declares any capability. [parity.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/parity.ex) checks `P1`-`P9` and `R1`-`R3` against a live `Host` and refuses drift with `:capability_parity_drift`.
- **Boundary:** Resources declaring zero capabilities allow all 14 registry ops; `DuckDB` is intentionally off-table for digest stability.

### 7. Query Gate & Lake Slicing (`GL-SIG-007`)
- **Signal:** Unstructured raw SQL or fail-open fallbacks bypass semantic AST governance.
- **What the code does:** [sql_rdf_gate.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/sql_rdf_gate.ex) refuses raw SQL keywords (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `DROP`, `WITH`, including nested values) and non-`sql-ast.ttl` maps with `REFUSED[SQLRDF-17]`, seals accepted maps with SHA-512 (`sha512:`), and refuses `:local` fallback when `:route_duckdb` or `:duckdb_rows` is requested without `graphlaw.wasm`. [two_stage_lake.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/two_stage_lake.ex) bounds slice IDs/bytes, refuses vacuous projections, and seals working sets and flush batches with SHA-512 ABI v2 (`sha512:`) receipts.
- **Boundary:** `SQLRDF-17` returns a plain map envelope rather than `%AshGraphLaw.Refusal{}`; raw SQL detection uses a keyword regex heuristic.

### 8. Non-Vacuous Guard Testing (`GL-SIG-008`)
- **Signal:** Security/policy guards can decay silently without mutation testing, while unsafe mutation runners can tamper with live VM modules.
- **What the code does:** [catalog.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/mutation/catalog.ex) tracks 16 append-only mutations (`AGL-MUT-001`..`AGL-MUT-016`) across core guards. [runner.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/mutation/runner.ex) blocks paths outside `test/`, blocks symlinks, and blocks files defining modules loaded outside `test/` before compilation.
- **Boundary:** Existing untracked `tmp/mutation-final/mutation_report.json` covers only 14 earlier mutants with `:wasm` killers excluded and does not bind to HEAD `39e2571`.

### 9. Pure-Elixir Seam & Telemetry (`GL-SIG-009`)
- **Signal:** Hostless builds mocking policy gates or lacking structured refusal telemetry.
- **What the code does:** `FMAM_POPCORN=1` in [mix.exs](file:///Users/sac/ash_graphlaw/mix.exs) compiles a pure-Elixir subset where [engine.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/engine.ex) routes to an injected engine or returns typed `:host_not_started`. [telemetry.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/telemetry.ex) emits `:start`, `:stop`, and `:exception` spans with `outcome` and `refusal_code`.
- **Boundary:** Telemetry is observational only and does not persist logs or authorize execution.

### 10. Ash Bulk-Update & Law Failure Containment (`GL-SIG-010`)
- **Signal:** Bulk atomic updates bypassing per-record gates or law-module exceptions escaping untyped.
- **What the code does:** [admit.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/change/admit.ex) and [admissible.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/validation/admissible.ex) return `{:not_atomic, "GraphLaw admission requires a WASM call"}` from `atomic/3`, forcing per-record streaming instead of atomic bypass. [preparation/admit.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/preparation/admit.ex) gates reads and generic action inputs; [lifecycle.ex](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/lifecycle.ex) gates typed lifecycle modules through `Authority.check_op/3`. Commit `c72e9fe` rescues/rejects bad `law.data/2` returns as `:law_module_failed`.
- **Boundary:** No atomic bulk updates; Reactor integration offers steps only, not middleware.

## Known Limits & Stale Artifacts Observed

- **No exact-SHA receipt at `39e2571`:** This review did not run compilation, tests, `mix ash_graphlaw.verify`, `mix ash_graphlaw.parity`, or mutation testing; standing remains `UNKNOWN`.
- **Dirty working tree:** `test/unit/standing_test.exs` is modified (unstaged) and `docs/commercial-signal-brief.md` is untracked.
- **Older snapshots in repo docs:** [README.md](file:///Users/sac/ash_graphlaw/README.md) status table cites commit `494ae16`; [claims_and_evidence.md](file:///Users/sac/ash_graphlaw/documentation/reference/claims_and_evidence.md) documents `26.11.10` / `v26.9.28-29`; [RECEIPTS.md](file:///Users/sac/ash_graphlaw/docs/jira/v26.11.10/RECEIPTS.md) is a pinned-window artifact for `26.11.10` (`f190113`); [SECURITY.md](file:///Users/sac/ash_graphlaw/SECURITY.md) lists `latest 26.9.x`.
- **Untracked local `tmp/` outputs:** `tmp/parity-evidence/parity_report.json` targets `26.10.28` (`34fd4ada...`) and `tmp/mutation-final/mutation_report.json` covers 14 of 16 catalog entries.
- **Installer & deprecated alias residue:** [HANDWRITTEN.md](file:///Users/sac/ash_graphlaw/HANDWRITTEN.md) notes a pack-template `SyntaxError` in `ash_graphlaw.install --target` patched by `scripts/ggen_sync.sh`; `Host.b3sum_digest/1` is a deprecated alias delegating to `sha512_digest/1` (full 128-hex lowercase `sha512:`).
- **No external certifications or benchmarks:** MIT library for Elixir/Ash only; no SOC 2 / ISO / FIPS / CMVP attestations, no non-BEAM SDKs, and no published production latency, SLA, or customer-adoption metrics in this repo.
- **External binary vendoring required:** `graphlaw.wasm` does not ship in Hex and must be fetched and verified separately.

## Outbound Framing (Factual, Non-Hype)

- **Target buyer:** Platform, security, and compliance engineering leads operating Elixir / Ash Framework services (including Reactor and agent workflows).
- **Positioning:** Delegate RDF, SHACL, SPARQL, N3, Datalog, and signed-lease checks to a pinned `graphlaw.wasm` module behind fail-closed Ash hooks that emit typed refusals and canonical evidence digests—keeping semantic engines out of Elixir application code.
- **Anti-hype guardrails:** Do not claim complete breach prevention or that this replaces red teams, security audits, or forensics. Never label code inspection or passing admissions as `ALIVE` standing without an exact-SHA execution receipt. Do not imply key custody, lease issuance, or formal certifications.
- **First proof step:** Fetch and verify `graphlaw.wasm` (`v26.11.25`, ABI 1), run `mix ash_graphlaw.verify`, `mix ash_graphlaw.parity`, and `mix ci` on a pinned commit SHA, then wire one non-critical Ash update action through `AshGraphLaw.Change.Admit` with a test signer.
