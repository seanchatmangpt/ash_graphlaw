# code-alignment — ash_graphlaw v26.11.17

Standing: PASS

## Identity
- Path: `/Users/sac/ash_graphlaw`
- Branch at generation: main
- HEAD: ca9b3cb7812c58a923a400dc8963db4c40c9559e
- Tracked files: 449
- Tracked docs markdown: 28

## Build manifests (tracked at the commit above)
- `mix.exs`
- `ggen.toml`
- `.tool-versions`
- `AGENTS.md`
- `README.md`

## Top-level layout (tracked file counts)
- `.`: 24
- `.github`: 13
- `.qme`: 1
- `.sa2a`: 2
- `LICENSES`: 1
- `config`: 4
- `docs`: 33
- `documentation`: 65
- `gates`: 9
- `lib`: 97
- `priv`: 23
- `queries`: 5
- `scripts`: 7
- `templates`: 15
- `test`: 133
- `usage-rules`: 17

## Prior doc waves
- `docs/jira/v26.11.10`
- `docs/jira/v26.11.12`
- `docs/jira/v26.11.16`

## Falsifiers
- Any tracked path above absent at HEAD, or a count differing from `git ls-files`.
- HEAD sha not equal to or an ancestor of the live HEAD.

## Acceptance
```bash
python3 ~/zcode-cli/scripts/docs_v261117.py validate /Users/sac/ash_graphlaw
```
Expected: exit 0 and `PASS`.

## See Also
- `~/zcode-cli/scripts/docs_v261117.py`
