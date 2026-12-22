# P11 Regeneration Checklist (Post-P13)

After `P13` lands, regenerate `ash_graphlaw`'s vendored registry, ontology splice, A2A capability cards, and `ggen` projections in the **exact** order below.

> **Do not reorder.** Each stage verifies the digest or pin produced by the previous stage and fails closed on mismatch or drift.

---

## Preconditions

- Run from the `ash_graphlaw` repo root (`/Users/sac/ash_graphlaw`).
- `graphlaw` sibling checkout present at `../graphlaw/registry` (or pass `--from DIR` / set `GRAPHLAW_REGISTRY_DIR`).
- Required files in the registry source directory:
  - `capability-registry.json` (`schema: "graphlaw.capability-registry/1"`, no floats, valid `registry_sha512`/`surface_sha512` or legacy `*_sha256` digests)
  - `capability-registry.ttl`
  - `op-examples.json`
- Vendored marketplace packs present at `vendor/ggen-marketplace/packs/{ash-extension-pack,graphlaw-ash-capability-pack}` matching `vendor/ggen-marketplace/.pin` (run `scripts/vendor_marketplace.sh` if missing).
- Toolchain on `PATH`: `python3`, `ggen`, and OTP 29.2.1 / Elixir 1.20.5-otp-29 (`scripts/ggen_sync.sh` prepends `/opt/homebrew/opt/erlang/bin:/opt/homebrew/opt/elixir/bin`).

---

## Step 1 — Vendor the Registry

```bash
scripts/vendor_registry.sh
# Optional override:
# scripts/vendor_registry.sh --from /path/to/graphlaw/registry
# GRAPHLAW_REGISTRY_DIR=/path/to/graphlaw/registry scripts/vendor_registry.sh
```

**What it does:**
1. Validates `capability-registry.json` schema (`graphlaw.capability-registry/1`), rejects float values, and recomputes the canonical JSON digest for both `registry_sha512`/`registry_sha256` and `surface_sha512`/`surface_sha256` (selecting the rule from the key carried by the file).
2. Copies `capability-registry.json`, `capability-registry.ttl`, and `op-examples.json` into `priv/graphlaw/`.

**Verify:**
```bash
scripts/vendor_registry.sh --check
```
Exits `0` when `priv/graphlaw/` matches the source directory; exits `1` on drift, `2` on missing source or refusal.

---

## Step 2 — Import the Registry into `ontology.ttl` and Regenerate Cards

```bash
scripts/import_registry.sh
```

**What it does:**
1. Re-verifies the canonical JSON digest of `priv/graphlaw/capability-registry.json` (`GRAPHLAW_REGISTRY_JSON`).
2. Strips `@prefix`/`@base`/`PREFIX`/`BASE` lines from `priv/graphlaw/capability-registry.ttl` (`GRAPHLAW_REGISTRY_TTL`) and splices the statements between:
   ```turtle
   # BEGIN GENERATED-REGISTRY <digest>
   # END GENERATED-REGISTRY
   ```
   in `ontology.ttl` (`ONTOLOGY_TTL`).
3. Updates the existing `glx:registrySha256` or `glx:registryBlake3` literal on `glx:AshGraphLawProject` to the same digest.
4. Runs `python3 scripts/generate_capability_cards.py` to regenerate A2A v1.0 capability cards in `priv/graphlaw/cards/`.

**Verify:**
```bash
scripts/import_registry.sh --check
```
Exits `0` when `ontology.ttl` and `priv/graphlaw/cards/` match `priv/graphlaw/capability-registry.json`; exits `1` on drift, `2` on missing input or refusal.

---

## Step 3 — Sync `ggen` Projections

```bash
scripts/ggen_sync.sh
```

**What it does:**
1. Verifies both vendored packs exist and `vendor/ggen-marketplace/.pin` matches `glx:marketplaceSha` in `ontology.ttl` (exit `2` missing, exit `3` pin mismatch).
2. Removes previous outputs declared in `PROJECTIONS` and pack templates (so `ggen` does not refuse to clobber `mix format`ted files).
3. Runs `ggen sync run --skip-ea-admission` (exit `4` on failure).
4. Prunes foreign `aex:packageName` projections (`ash_r2rml`, `audit_trail`, `notification_extension`) and `scripts/README.md`.
5. Applies `scripts/patches/ash_graphlaw.install.ex` if the pack output still carries the `add_code(zipper, "extensions:` defect.
6. Runs `mix format` (exit `5` on failure).

**Verify:**
```bash
scripts/ggen_sync.sh --check          # determinism self-check: sync twice, compare manifest (exit 6 on diff)
scripts/ggen_sync.sh --check-ledger   # every glx:residuePath in ontology.ttl is in HANDWRITTEN.md (exit 7 on gap)
scripts/ggen_sync.sh --check-versions # every glx:VersionBinding matches its file on disk (exit 8 on drift)
```

---

## One-Shot Sequence

```bash
scripts/vendor_registry.sh && \
scripts/import_registry.sh && \
scripts/ggen_sync.sh && \
scripts/vendor_registry.sh --check && \
scripts/import_registry.sh --check && \
scripts/ggen_sync.sh --check && \
scripts/ggen_sync.sh --check-ledger && \
scripts/ggen_sync.sh --check-versions
```
