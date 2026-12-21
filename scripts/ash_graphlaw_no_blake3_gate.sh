#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$REPO_ROOT"

# Reject any active b3sum shell-out, System.cmd("b3sum", ...), AshGraphLaw.Blake3,
# blake3_hash, or blake3: literals in lib/ and scripts/.
# Allowlist: this gate script itself, 0xE820/ban rules, and immutable archives.
HITS=$(grep -rn --include="*.ex" --include="*.exs" --include="*.sh" --include="*.py" \
  -E 'System\.cmd\("b3sum"|subprocess\.run\(\["b3sum"|\bb3sum\b|AshGraphLaw\.Blake3|\bblake3_hash\b|blake3:' \
  lib/ scripts/ 2>/dev/null \
  | grep -v 'scripts/ash_graphlaw_no_blake3_gate.sh' \
  | grep -v '0xE820' \
  | grep -v 'b3sum_digest' \
  | grep -v 'archive/' || true)

if [ -n "$HITS" ]; then
  echo "REFUSED(ash_graphlaw_no_blake3_gate): forbidden BLAKE3 reference found:" >&2
  echo "$HITS" >&2
  exit 1
fi

echo "OK(ash_graphlaw_no_blake3_gate): no active BLAKE3 invocations or literals in lib/ or scripts/"
exit 0
