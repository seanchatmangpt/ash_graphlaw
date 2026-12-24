# HFP2 SHACL / IFR Map — `graphlaw.wasm` v26.11.25 (14 Ops) to `ARD-INV-12` / `ARD-INV-13`

- **Document ID:** `H037` | **Wave:** `W4` | **Mode:** `WRITER`
- **Target:** `ash_graphlaw:HFP2_SHACL_IFR_MAP.md`
- **Standing:** `PARTIAL_ALIVE`
- **GA Eligible:** `false`
- **Refusal-Code Authority:** `/Users/sac/sjira/rules/graphlaw/refusal_registry.toml` (schema `sjira-refusal-registry/26.12.12`, ruling D-i 2026-12-13). This document mints **zero** hex refusal codes.
- **Artifact Status:** Static mapping derived from pinned metadata and repository source. **No live Wasmex execution, ExUnit run, soak test, HSM custody, or FIPS validation is claimed.**

---

## 1. Honest Environment & Dependency Status

1. **Missing `deps/` and `_build/` in `/Users/sac/ash_graphlaw`:**
   - Neither `/Users/sac/ash_graphlaw/deps` nor `/Users/sac/ash_graphlaw/_build` exists on disk.
   - Offline verification cannot compile Elixir modules or invoke `Wasmex`, `mix test`, `mix ash_graphlaw.verify`, or `mix ash_graphlaw.parity`.
   - Runtime dependencies declared in [`mix.exs`](file:///Users/sac/ash_graphlaw/mix.exs) (`ash ~> 3.33 and >= 3.33.11`, `spark ~> 2.7`, `jason ~> 1.4`, `wasmex >= 0.15.1 and < 0.19.0`, `telemetry ~> 1.0`, plus optional `reactor` and `igniter`) are not fetched locally.
   - Under `FMAM_POPCORN=1`, `mix.exs` excludes host/Wasmex modules (`application.ex`, `host.ex`, `engine_load.ex`, `wasm_config.ex`, `abi.ex`, `cgap_bridge.ex`, `parity.ex`, `mutation*.ex`), leaving only pure-Elixir seams (`AshGraphLaw.Engine`, `AshGraphLaw.Standing`, `AshGraphLaw.Refusal`, `AshGraphLaw.Authority`).
2. **Missing standalone `HFP2-ARD-0001` / `HFP2-PRD-0001` specification files on disk:**
   - Searches across `/Users/sac/sjira/docs`, `/Users/sac/hfp2-lean`, `/Users/sac/ash_pplan`, `/Users/sac/ash_graphlaw`, and `/Users/sac/affidavit/specs` did not locate a standalone `HFP2-ARD-0001` or `HFP2-PRD-0001` file.
   - Existing `ARD-INV-12` / `ARD-INV-13` definitions across `~/sjira/docs/reference/` carry document-scoped numbering (detailed in §3). This map binds to those verified on-disk definitions without fabricating unverified `HFP2-ARD-0001` prose.
3. **Pre-existing dirty working tree note:**
   - `git -C /Users/sac/ash_graphlaw status` shows pre-existing modifications outside this task's scope (`authority.ex`, `lifecycle.ex`, `sql_rdf_gate.ex`, `standing_test.exs`, `docs/commercial-signal-brief.md`, `docs/outreach/`). None of those files were modified here.
4. **No `ALIVE`, soak, HSM, FIPS, or speedup claims:**
   - `standing` remains `PARTIAL_ALIVE`, `ga_eligible = false`.
   - `AshGraphLaw.Standing.of/1` ([`standing.ex`](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/standing.ex#L137-L141)) intentionally maps `{:ok, %Admitted{}}` to `:PARTIAL_ALIVE` (never `:ALIVE`).
   - Companion Lean formalization [`hfp2_lean_seal.toml`](file:///Users/sac/hfp2-lean/receipts/hfp2_lean_seal.toml) records `toolchain = "leanprover/lean4:v4.36.0"`, `module_count = 17`, `proof_module_count = 15`, `declaration_count = 1457`, `standing = "WAVE_SEALED_PASS"`, `crypto_note = "SHA-512-CHAIN-PHASE0"`, `ga_eligible = false` (Phase-0 SHA-512 chain only; no HSM custody, no FIPS 140-3 validation).

---

## 2. Pinned `graphlaw.wasm` v26.11.25 Artifact & ABI Surface

Source: [`MANIFEST.json`](file:///Users/sac/ash_graphlaw/priv/graphlaw/MANIFEST.json) and [`capability-registry.json`](file:///Users/sac/ash_graphlaw/priv/graphlaw/capability-registry.json).

| Field | Value |
| --- | --- |
| `graphlaw_version` | `26.11.25` |
| `abi_version` | `1` (pure codec in [`abi.ex`](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/abi.ex)) |
| Registry schema | `graphlaw.capability-registry/1` |
| Artifact path (repo) | `/Users/sac/ash_graphlaw/priv/graphlaw/graphlaw.wasm` (`62,909,469` bytes) |
| Artifact path (upstream) | `/Users/sac/graphlaw/priv/graphlaw.wasm` (byte-identical SHA-256) |
| Artifact SHA-256 | `9aebf9f3c99207af9cb3294aa211d68a26d95fd9f0c569a257bec80f147037b3` |
| Provenance | `release asset pinned by ontology.ttl; NOT a local build` |
| WASM exports | `gl_alloc`, `gl_call`, `gl_free`, `memory` |
| WASM imports | 28 functions from `wasi_snapshot_preview1` |
| Engines | `PurRdf`, `FrozenDuckdb` |
| RDF dialects (9) | `turtle` (`ttl`), `trig`, `ntriples` (`nt`), `nquads` (`nq`), `rdfxml` (`rdf`/`owl`), `jsonld`, `yamlld`, `trix`, `hextuples` (`hext`) |
| Non-RDF dialects (5) | `n3`, `sparql` (`rq`), `sql` (`text/turtle` — `SqlRdf`), `shexc` (`shex`), `shexj` |
| Entailment regimes (5) | `simple`, `rdf`, `rdfs`, `owl-rl`, `d` |
| `law_steps` (10) | `shacl:observe`, `n3:construct`, `rdfs:construct`, `owl-rl:construct`, `sql:observe`, `hooks:construct`, `plan:select`, `record-receipts:null`, `require-receipt:observe`, `require-signed-receipt:observe` |
| Max request bytes | `16,777,216` (16 MiB; enforced in `AshGraphLaw.ABI` and engine) |

> **Crypto-Transition Note (`BLAKE3` vs. `SHA-512`):** The pinned v26.11.25 `capability-registry.json` still publishes legacy `blake3:` digest metadata:
> - `registry_blake3`: `blake3:5a0ca3cd5f8dba59392eac9f2feed93622e99bd74bc7f97216fcfdc22fda5acc`
> - `surface_blake3`: `blake3:da96e1375a76610b5d91aedb9b01d5ac0807b0f850ce4440628c37a3b96b9ee9`
> - `receipt_surface_blake3`: `blake3:8901820e9097d8fb17afde182dc30a5ac4b597662c9853e88c4e234747d365d9`
>
> Target policy in [`PRD_ARD_RFC_RPI_0001.md`](file:///Users/sac/sjira/docs/reference/PRD_ARD_RFC_RPI_0001.md#L229-L238) bans `BLAKE3` (`0xE10D`) in favor of `SHA-512` (`FIPS 180-4`) over `RDFC-1.0`. Meanwhile, `MANIFEST.json` and `AshGraphLaw.Authority.identity/1` / `AshGraphLaw.SqlRdfGate` use `SHA-256` locally. This version gap blocks GA eligibility (`ga_eligible = false`).

---

## 3. On-Disk Definitions of `ARD-INV-12` and `ARD-INV-13` (Cross-Spec Disambiguation)

Because no standalone `HFP2-ARD-0001` file exists on disk, this map records the exact verified invariant numbering found in `/Users/sac/sjira/docs/reference/`:

| Source Spec | `ARD-INV-12` | `ARD-INV-13` |
| --- | --- | --- |
| [`PRD_ARD_SJIRA_COURTS_AND_KNOWLEDGE_HOOKS.md`](file:///Users/sac/sjira/docs/reference/PRD_ARD_SJIRA_COURTS_AND_KNOWLEDGE_HOOKS.md#L246-L247) | **Read-only ontology-projected TOML immutability & IFR completeness** (`0xE811`, `0xE812`; exits `111`, `112`). | **Sibling pin alignment, Lyapunov intake stability & off-disk preservation (`B2`)** (`0xE814`, `0xE816`, `0xE819`; exits `114`, `116`, `119`). |
| [`PRD_ARD_RFC_RPI_0001.md`](file:///Users/sac/sjira/docs/reference/PRD_ARD_RFC_RPI_0001.md#L221-L222) | Zero uncertified heuristic / LLM admission oracles (`0xE111`; exit `117`). | Read-only ontology-projected TOML immutability & IFR completeness (`0xE811`, `0xE812`; exits `111`, `112`). |
| [`ARDPRD_SOVEREIGN_CONTROL_PLANE.md`](file:///Users/sac/sjira/docs/reference/ARDPRD_SOVEREIGN_CONTROL_PLANE.md#L210) | Confidentiality & Zero-Vault-Disclosure Seam (`0xE549` / `0xE703` / `BCR-E013` / `BCR-E021` / `HWC-E015`). | *(Not mapped here; see source spec.)* |
| [`BLACK-CARD-SOVEREIGN-RFC-0001.md`](file:///Users/sac/sjira/docs/reference/BLACK-CARD-SOVEREIGN-RFC-0001.md#L79) & [`hex-refusal-registry.md`](file:///Users/sac/sjira/docs/reference/hex-refusal-registry.md#L21) | Bound to `0xE592`, `0xE593`, `0xE54B`, `0xE550`, `0xE895`. | *(Not mapped here; see source spec.)* |
| [`refusal_registry.toml`](file:///Users/sac/sjira/rules/graphlaw/refusal_registry.toml#L1376-L1394) (`cacp_binding`) | `0xE101` `ERR_WIRE_GRAMMAR_INVALID` (identity binding, RW-01). | `0xE105` `ERR_PROJECTION_DRIFT` (identity binding, RW-05). |
| [`gate.ex`](file:///Users/sac/ash_pplan/lib/ash_pplan/chronon/gate.ex#L116-L247) (`ash_pplan`) | Privacy vault stripping (`0xE549`) & GLEIF ELF bulkhead (`0xE885`). | PQC2 cryptographic agility & profile exclusivity (`0xE820`–`0xE824`). |

**Convention used in §4 below:** Columns `ARD-INV-12` and `ARD-INV-13` follow `PRD_ARD_SJIRA_COURTS_AND_KNOWLEDGE_HOOKS.md` (the primary spec coupling `graphlaw` IFR completeness with sibling pin alignment and intake stability). The `PRD_ARD_RFC_RPI_0001.md` zero-heuristic rule (`0xE111`) is noted where deterministic admission applies.

---

## 4. Complete 14-Op Mapping (`graphlaw.wasm` v26.11.25 → `ARD-INV-12` / `ARD-INV-13`)

Ceilings are from `AshGraphLaw.Authority.@op_ceilings` ([`authority.ex`](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/authority.ex#L150-L165)). Engine refusal codes and kinds are verbatim from [`capability-registry.json`](file:///Users/sac/ash_graphlaw/priv/graphlaw/capability-registry.json).

| # | Op | Request Fields (`?` optional) | Ceiling | Engine Refusal Codes | Engine Refusal Kinds | Key Registry Limits | `ARD-INV-12` (IFR / Read-Only Projection / Zero-Heuristic) | `ARD-INV-13` (Pin Alignment / Bounded Intake Stability / `B2`) | HFP2 Guard / Runtime Status |
| ---: | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `capabilities` | *(none)* | `:observe` | `ResourceLimit` | `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216`, `max_json_depth=64` | Exposes ABI version, authorities, dialects, ops, and registry digests so projection drift cannot pass silently (supports `0xE811` / `0xE812` checks). | Primary **pin-alignment probe** (`abi_version=1`, `crate=26.11.25`, `registry_blake3`, `surface_blake3`); detects drift against `MANIFEST.json` (analogous to `0xE814`). `B2` off-disk proof not performed here. | `AshGraphLaw.Capability.Capabilities`; unexecuted locally (`deps/` absent). |
| 2 | `sniff` | `text`, `hint?` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Deterministic dialect routing to `PurRdf` or `FrozenDuckdb` without heuristic guessing (`0xE111` alignment). Rejects ambiguous/non-semantic input fail-closed. | Bounded input size prevents intake blowup before parsing (supports intake stability; no Lyapunov receipt emitted). | `AshGraphLaw.Capability.Sniff`; unexecuted locally (`deps/` absent). |
| 3 | `parse` | `text`, `dialect?`, `hint?`, `base?` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Read-only syntactic admission gate across 9 RDF + 5 non-RDF dialects (incl. `SqlRdf` / `sql-ast.ttl`); emits quad count and content-addressed `id` for RDF. | Bounded parse prevents malformed/oversized intake entering graph state. Pin-alignment relies on `capabilities` + `MANIFEST.json`. | `AshGraphLaw.Capability.Parse`; `SqlRdfGate` (`SQLRDF-17`) blocks raw SQL in Elixir without WASM. |
| 4 | `convert` | `text`, `to`, `dialect?`, `hint?`, `base?` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Pure deterministic serialization between the 9 RDF dialects; preserves read-only semantics without adding ungrounded triples. | Safe projection bridge when external formats differ; subject to `max_request_bytes`. Not a `B2` off-disk preservation tool. | `AshGraphLaw.Capability.Convert`; unexecuted locally (`deps/` absent). |
| 5 | `canonical` | `data` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Canonicalizes dataset to N-Quads and yields content-addressed `id` — core primitive for detecting 1-byte projection drift (`0xE811` surface). | Enables cross-repo digest pinning once aligned to `SHA-512` over `RDFC-1.0` (current v26.11.25 surface still carries legacy `blake3:` metadata). | `AshGraphLaw.Capability.Canonical`; unexecuted locally (`deps/` absent). |
| 6 | `sparql` | `data`, `query`, `base?` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Read-only IFR query leg (`purrdf::sparql`); evaluates closed-graph SPARQL queries without mutation or heuristic inference. | Bounded by 16 MiB request cap and Wasmex host `fuel`/`timeout_ms` when wired. Unbounded without live host config (`deps/` absent). | `AshGraphLaw.Capability.Sparql`; unexecuted locally (`deps/` absent). |
| 7 | `shacl` | `data`, `shapes`, `base?` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `shacl_degree=128`, `shacl_quads=16384`, `shacl_shapes_bytes=131072`, `shacl_validation_depth=16` | **Core IFR SHACL admission gate** (`purrdf::shapes`). Refuses malformed or non-conforming RDF graphs; underpins closed-world `0xE302` / `0xE812` IFR validation (note: `shacl` op returns report/refusal; `law` step escalates to `NotAdmitted`). | Hard structural caps (`degree=128`, `quads=16384`, `shapes_bytes=131072`, `depth=16`) enforce deterministic bounded intake — zero unbounded recursion. | `AshGraphLaw.Capability.Shacl`; `hfp2_guards.ttl` is `PARKED` (not yet wired into `shapes.ttl`). |
| 8 | `shex` | `data`, `schema`, `schema_dialect?`, `map`, `base?` | `:observe` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Structural shape-map validation (`purrdf::shex`, ShExC/ShExJ) complementing SHACL in read-only IFR closure checks. | Bounded by `max_request_bytes`; rejects invalid/unsupported schema dialects fail-closed. | `AshGraphLaw.Capability.Shex`; unexecuted locally (`deps/` absent). |
| 9 | `n3` | `text` | `:construct` | `ResourceLimit` | `EngineRejected`, `Unsupported`, `ResourceLimit` | `n3_max_backward_depth=32`, `n3_max_backward_solutions_per_goal=1024`, `n3_max_derived_facts=500000`, `n3_max_iterations=4000000`, `n3_max_match_steps=200000`, `n3_max_term_bytes=65536`, `n3_max_term_depth=64`, `n3_max_total_bytes=268435456`, `n3_max_total_steps=50000000` | **Core IFR N3-fuse leg** (`purrdf::n3`). Lowers HFP2 `FuseBinding` / rule checks (parked in `hfp2_guards.ttl`) to bounded forward reasoning; requires `:construct` lease ceiling. | 9 explicit engine caps prevent runaway derivation / Busy-Beaver intake loops (`n3_max_iterations`, `n3_max_derived_facts`, `n3_max_total_bytes`). | `AshGraphLaw.Capability.N3`; unexecuted locally (`deps/` absent). |
| 10 | `entail` | `data`, `regime` | `:construct` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_request_bytes=16777216` | Deterministic entailment materialization (`simple`, `rdf`, `rdfs`, `owl-rl`, `d`) under `purrdf::entail` — zero LLM/heuristic inference (`0xE111` alignment). | Regime enum is closed (5 values); unknown regimes refuse as `Unsupported`. Requires `:construct` ceiling. | `AshGraphLaw.Capability.Entail`; unexecuted locally (`deps/` absent). |
| 11 | `datalog` | `rules`, `facts` | `:construct` | `ResourceLimit` | `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_datalog_facts=100000`, `max_datalog_rules=10000`, `datalog_derived_facts=200000`, `datalog_join_steps=50000000`, `datalog_output_bytes=8388608` | **Core IFR Datalog fixpoint leg** (`purrdf::datalog`). Computes stratified fixpoint obligations over ground triple facts (supports acyclicity / anti-vacuity courts). | 5 explicit engine caps bound fact/rule intake, join steps, derived facts, and output bytes — prevents intake divergence. | `AshGraphLaw.Capability.Datalog`; unexecuted locally (`deps/` absent). |
| 12 | `hooks` | `pack`, `data` | `:construct` | `ResourceLimit` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `hooks_max_firings=10000`, `hooks_max_rounds=64`, `hooks_max_state_quads=1000000` | Materializes `kh:` knowledge-hook packs over SPARQL (`purrdf::sparql`); enforces pre-declared pack transformations with bounded firings (IFR completeness). | 3 explicit caps (`max_firings=10000`, `max_rounds=64`, `max_state_quads=1000000`) prevent infinite hook cascades. | `AshGraphLaw.Capability.Hooks`; unexecuted locally (`deps/` absent). |
| 13 | `law` | `data`, `steps`, `signed_lease?`, `lease?`, `trusted_keys?`, `max_skew_secs?`, `unverified_lease?`, `now_unix?` | `:construct` | `Refused`, `ResourceLimit`, `PlanRefused`, `ReceiptRequired`, `ReceiptRefused`, `LeaseRefused`, `NotAdmitted`, `UnverifiedLeaseRefused` | `NotSemanticContent`, `Ambiguous`, `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_law_steps=1000`, `max_plan_actions=1000`, `max_plan_total_atoms=100000`, `max_atoms_per_field=10000`, `default_max_skew_secs=60` | **Primary ordered IFR admission chain**: chains `shacl`, `n3`, `rdfs`, `owl-rl`, `sql`, `hooks`, `plan`, `record-receipts`, `require-receipt`, `require-signed-receipt`. `AshGraphLaw.Authority.engine_opts/3` strips caller `now_unix`, `lease`, and `unverified_lease`, forwarding only runtime `trusted_keys` and `max_skew_secs`. | Enforces receipted transitions (`ReceiptRequired`/`ReceiptRefused`) and lease verification (`LeaseRefused`/`UnverifiedLeaseRefused`). Caps `max_law_steps=1000` and `max_plan_actions=1000` bound execution. Does **not** satisfy `B2` off-disk preservation (`0xE819`). | `AshGraphLaw.Capability.Law`; unexecuted locally (`deps/` absent). |
| 14 | `policy` | `problem`, `policy` | `:observe` | `ResourceLimit`, `PolicyRefused` | `EngineRejected`, `Unsupported`, `ResourceLimit` | `max_policy_entries=100000`, `max_plan_actions=1000`, `max_plan_total_atoms=100000` | Admits a FOND policy as **strong-cyclic** against a planning problem; refuses missing entries, invented outcomes, bad probability mass, dead ends, or malformed inputs (`PolicyRefused`). Maps to HFP2 `CoverageGuard` / `FallbackBinding` obligations (registry FOND re-homes: `0xE52D`, `0xE52E`). | `max_policy_entries=100000` bounds intake; cyclic dead-end policies fail closed before execution. Note: `AshGraphLaw.Authority` assigns `:observe` ceiling to `policy` (it validates without mutating state). | `AshGraphLaw.Capability.Policy`; unexecuted locally (`deps/` absent). |

---

## 5. Refusal-Code Mapping & ARD §4 Collision Flags

### 5.1 Single Authority & Closed Elixir Table

- **Single authority:** `/Users/sac/sjira/rules/graphlaw/refusal_registry.toml` (only `status = "active"` codes may be emitted by `sjira`).
- **`AshGraphLaw.Refusal`** ([`refusal.ex`](file:///Users/sac/ash_graphlaw/lib/ash_graphlaw/refusal.ex)) defines 40 closed symbolic atoms across 6 classes (`:blocked_resource` 11, `:refused_admission` 4, `:refused_authority` 4, `:refused_identity` 4, `:refused_structure` 15, `:unsupported` 2) and 6 Chatman failure-taxonomy terms (`:R_missing_authority`, `:R_missing_consequence`, `:R_missing_identity`, `:R_missing_standing`, `:admission_vacuous`, `:mu_on_O`).
- Engine-to-Elixir mapping (`@engine_codes`, lines 209–224): `NotAdmitted` → `:not_admitted`, `PlanRefused` → `:plan_refused`, `ReceiptRequired`/`ReceiptRefused` → `:receipt_required`, `LeaseRefused`/`UnverifiedLeaseRefused` → `:lease_refused`, `ResourceLimit` → `:resource_limit`, `PolicyRefused` → `:policy_refused`, `DuckDb`/`Refused` → `:engine_refused`; unknown variants → `:engine_unclassified`.
- **Host / ABI identity failures** relevant to `ARD-INV-13`: `:wasm_not_vendored`, `:wasm_digest_mismatch`, `:wasm_import_surface_mismatch`, `:wasm_missing_export`, `:abi_version_mismatch`, `:capability_parity_drift`.
- **Park-status note on `hfp2_guards.ttl`:** [`/Users/sac/ash_pplan/ontology/hfp2_guards.ttl`](file:///Users/sac/ash_pplan/ontology/hfp2_guards.ttl#L8-L21) is `PARKED` (not wired into `shapes.ttl`). It binds only already-registered codes (`0xE830`, `0xE833`–`0xE835`, `0xE52D`, `0xE52E`, `0xE890`, `0xE896`–`0xE898`, `0xE88F`) and leaves unmatched guards symbolic.

### 5.2 Explicit ARD §4 Refusal-Code Collision Flags

**DO NOT mint, emit, or rebind any of the following codes in `ash_graphlaw` or HFP2 docs/guards:**

| Code | Registry Status (`refusal_registry.toml`) | Authoritative Owner & Sense | Collision Risk / Action Required |
| --- | --- | --- | --- |
| `0xE201` | **ABSENT** (zero `0xE20x` entries in registry) | Unregistered | **COLLISION / UNREGISTERED.** Do not emit locally; requires formal registry allocation before binding any sense. |
| `0xE501` | `foreign_do_not_emit` (line 283) | `planlaw:0xE501` `UNGROUNDED_FACT` (`planlaw-abi`) | **COLLISION.** Foreign band — never emit from `sjira` or `ash_graphlaw`. Previously flagged in registry lines 1288–1294 (CACP claim collided with `planlaw`). |
| `0xE502` | `foreign_do_not_emit` (line 292) | `planlaw:0xE502` `BAD_SLICE` (`planlaw-abi`, `moved_to = "0xE51x"`) | **COLLISION.** Tombstone annotation pending X-lane move into `0xE51x`. Never emit from `sjira` or `ash_graphlaw`. |
| `0xE503` | `foreign_do_not_emit` (line 303) | `planlaw:0xE503` `BAD_OPCODE` (`planlaw-abi`) | **COLLISION.** Foreign band — never emit from `sjira` or `ash_graphlaw`. |
| `0xE893` | `active` (line 1721) | `sjira` `CHRONON_FIBO_ACTUS_DRIFT` (`CHRONON-FIBO-RFC-0001`, OID `urn:oid:1.3.6.1.4.1.0.20.2.893`) | **COLLISION.** Transcript-era HFP2 drafts misread `0xE893` as "rank inversion". Locked to FIBO/ACTUS business-day drift; also explicitly guarded against in `hfp2_guards.ttl` lines 19–21 and 417–418. |

---

## 6. Non-Fabrication & Closure Gaps (Blockers to `ALIVE` / GA)

The following gaps remain open and prevent promotion from `PARTIAL_ALIVE` (`ga_eligible = false`):

1. **Missing `deps/` and `_build/`:** No local Elixir/Wasmex build, `mix test --include wasm`, `mix ash_graphlaw.verify`, or `mix ash_graphlaw.parity` has been executed against `graphlaw.wasm` v26.11.25 in this snapshot.
2. **No `HFP2-ARD-0001` canonical file on disk:** Reconcile `ARD-INV-12` / `ARD-INV-13` numbering across `PRD_ARD_SJIRA_COURTS_AND_KNOWLEDGE_HOOKS.md`, `PRD_ARD_RFC_RPI_0001.md`, `ARDPRD_SOVEREIGN_CONTROL_PLANE.md`, and `BLACK-CARD-SOVEREIGN-RFC-0001.md`.
3. **`hfp2_guards.ttl` is `PARKED`:** Not yet wired into `ontology/shapes.ttl`, RFC text, or `bin/conform` / `bin/conform-falsify` courts.
4. **Legacy `blake3:` digest metadata in v26.11.25 `capability-registry.json`:** Re-cut/pin `graphlaw.wasm` with `SHA-512` over `RDFC-1.0` to eliminate `0xE10D` divergence.
5. **External GA gates unsatisfied:** Off-disk `B2` preservation (`0xE819`), hardware `LMS` custody (`0xE10F`), FIPS 140-3 validation, and live soak tests are **not** achieved or claimed.
