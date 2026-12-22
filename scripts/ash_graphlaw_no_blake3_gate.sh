#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$REPO_ROOT"

# Reject any active b3sum shell-out, System.cmd("b3sum", ...), AshGraphLaw.Blake3,
# blake3_hash, or blake3: literals in lib/, scripts/, test/, priv/, and mix.exs.
# Allowlist (anchored): this gate script itself, 0xE820 ban rules, and archive/ paths.
HITS=$(grep -rniE \
  --include="*.ex" --include="*.exs" --include="*.sh" --include="*.py" \
  --include="*.toml" --include="*.ttl" --include="*.json" \
  'System\.cmd\("b3sum"|subprocess\.run\(\["b3sum"|\bb3sum\b|AshGraphLaw\.Blake3|\bblake3_hash\b|blake3:' \
  lib/ scripts/ test/ priv/ mix.exs 2>/dev/null \
  | grep -vE '^scripts/ash_graphlaw_no_blake3_gate\.sh:' \
  | grep -vE '^([^:]+/)?archive/' \
  | grep -vE '\b0xE820\b' \
  | grep -vE '\bb3sum_digest\b' || true)

if [ -n "$HITS" ]; then
  echo "REFUSED(ash_graphlaw_no_blake3_gate): forbidden BLAKE3 reference found:" >&2
  echo "$HITS" >&2
  exit 1
fi

echo "OK(ash_graphlaw_no_blake3_gate): no active BLAKE3 invocations or literals in lib/, scripts/, test/, priv/, or mix.exs"
exit 0
