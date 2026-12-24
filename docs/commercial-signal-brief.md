# AshGraphLaw — Commercial Enforcement-Signal Brief

**Package:** `ash_graphlaw` v26.12.1 (Hex, MIT) · **Engine pin:** GraphLaw `v26.11.25` (ABI 1) · **Status:** Phase 0 / Active

## 1. Target Buyer

Platform, security, and compliance engineering leads building **Elixir / Ash Framework** applications (including Reactor and A2A agent workflows) that need deterministic, fail-closed semantic admission gates before state-changing actions execute—without reimplementing RDF, SHACL, SPARQL, or policy engines in Elixir.

## 2. Live Enforcement Signals Answered

1. **Unverified or unauthorized mutations ("derive vs. authorize" confusion):** Admissions verify semantic state and signed-lease ceilings via `trusted_keys` before an Ash action commits; bare atoms never elevate beyond `:observe`.
2. **Silent policy or schema drift across services:** The vendored capability registry (`priv/graphlaw/capability-registry.json`, ABI 1) and `mix ash_graphlaw.parity` fail on drift between the live engine, registry, and Elixir surface.
3. **Opaque runtime rejections and weak audit trails:** Every outcome returns a digest-bound `AshGraphLaw.Admitted` (wrapped in `AshGraphLaw.Evidence` with lease identity and engine digest) or a closed-vocabulary `AshGraphLaw.Refusal` carrying `code`, `class`, `broken_term`, and lossless `raw`.
4. **Unpinned or widened WASM/WASI supply chain:** `graphlaw.wasm` is fetched outside Hex, pinned by SHA-256 in `priv/graphlaw/MANIFEST.json` (`9aebf9f3c99207af9cb3294aa211d68a26d95fd9f0c569a257bec80f147037b3`), and checked against a WASI import allowlist by `mix ash_graphlaw.verify`.

## 3. Verified Capabilities (Grounded in Repo)

- **Ash Framework membrane:** `AshGraphLaw.Resource` extension exposes `AshGraphLaw.Change.Admit`, `AshGraphLaw.Validation.Admissible`, `AshGraphLaw.Preparation.Admit`, `AshGraphLaw.Validation.Shacl`, `AshGraphLaw.Change.Canonicalize`, and optional `AshGraphLaw.Reactor` steps.
- **14 typed ABI 1 operations:** Root delegates (`parse`, `convert`, `canonical`, `sparql`, `shacl`, `shex`, `n3`, `entail`, `datalog`, `policy` + bang forms), plus `capabilities/1`, `sniff/3`, `law/3`, `hooks/3`, lossless `Result.*` structs, and hand-written off-table `AshGraphLaw.Capability.DuckDB`.
- **Authority boundary:** Verifies signed leases against configured `trusted_keys` and engine-side expiry (`max_skew_secs`, `timeout_ms`); never mints authority.
- **Dual build profile:** Full host via `Wasmex` (`>= 0.15.1 and < 0.19.0`) + supervised `AshGraphLaw.Pool`, or pure-Elixir `FMAM_POPCORN=1` subset (`AshGraphLaw.Engine` seam returning `:host_not_started` when unconfigured).
- **Standing discipline:** `AshGraphLaw.Standing.of/1` returns `:PARTIAL_ALIVE` on admission, `:BLOCKED` / `:UNSUPPORTED` on matching refusals, or `:UNKNOWN`—never `:ALIVE` for an admission alone.
- **Verification ladder:** `mix ci` runs format, compile (`--warnings-as-errors`), `credo --strict`, `sobelow --skip`, `dialyzer`, `test.all` (80% coverage threshold), and `hex.build`; CI also runs `ash_graphlaw.verify`, `ash_graphlaw.parity`, and `--require-killed` mutation checks.

## 4. Honest Phase 0 Limits

- **No authority issuance:** `ash_graphlaw` verifies caller-supplied signed leases; buyers must bring their own signer, key rotation, and revocation infrastructure.
- **Not a standing oracle:** Passing admissions or a green CI run is an observation on one exact input/commit, not continuous runtime assurance or `:ALIVE` standing.
- **External binary vendoring required:** `graphlaw.wasm` does not ship in the Hex package; operators must vendor and verify the pinned release asset (`mix ash_graphlaw.vendor` / `mix ash_graphlaw.verify`).
- **Narrow runtime target & toolchain:** Built for Elixir `~> 1.17` / Ash `~> 3.33 and >= 3.33.11` (CI pins Elixir `1.20.3-otp-28`, Erlang `28.3`). No non-BEAM SDKs are in this repo.
- **No production SLA, certification, or penetration-test claims:** Phase 0 MIT software—no formal FIPS/CMVP validation, no SOC 2 / ISO attestation, and no published production latency, throughput, or customer-adoption metrics in this repository.
- **Off-table extension caveat:** `AshGraphLaw.Capability.DuckDB` bypasses the hashed 14-op ABI registry table via `AshGraphLaw.call/2`.

## 5. Next Buyer Gate

Vendor `graphlaw.wasm`, run `mix ash_graphlaw.verify && mix ash_graphlaw.parity`, and wire one non-critical Ash update action through `AshGraphLaw.Change.Admit` with a test signer before expanding to production policy gates.
