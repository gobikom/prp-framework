---
status: complete
runner: bats
mode: fast-track
---
# Plan: prp-framework release 3.0.6

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
Cut release 3.0.6 from origin/main dfb3318 (approved by นุด 2026-12-24). It mirrors the 3.0.5 release (#442, 4f8da63): the CHANGELOG release heading, the README "Latest release" line and the codex plugin manifest version. It is the first release since #448 (#362) added changelog fragments, so the CHANGELOG step runs `scripts/changelog-assemble.py 3.0.6` as `docs/CONTRIBUTING.md` § Release Process and `changelog.d/README.md` § Releasing say. It makes no code change.

## User Story
As a prp-framework consumer, I want the fixes merged since 3.0.5 released under a version number, so that `prp-install-all` and the plugin manifest report what is installed.

## Metadata
- Type: ENHANCEMENT (release). Complexity: LOW. Mode: fast-track.
- Runner: bats. Tests: `bats tests/scripts/release-versions.bats tests/scripts/changelog-assemble.bats`. Full suite: CI.
- Tier: normal. Release metadata only: no gate, parser or security path changes.

## Released content (verified on origin/main dfb3318)
- #443 (PR #444, afbc437): entry under `## [Unreleased]`.
- #433 (PR #446, 287a993): entry under `## [Unreleased]`.
- #447 (PR #449, babbdf1): CI timeout only; it added no changelog entry and none is added here.
- #362 (PR #448, dfb3318): entry in `changelog.d/362.md`.

## Files to Change
| File | Action |
|---|---|
| `CHANGELOG.md` | `scripts/changelog-assemble.py 3.0.6` (after `--dry-run`): adds `## [3.0.6] — 2026-12-24` under an empty `## [Unreleased]`, with Added (#362) then Fixed (#433, #443). |
| `changelog.d/362.md` | Removed by the fold. `changelog.d/README.md` stays. |
| `README.md` | Line 7: `v3.0.5` → `v3.0.6`. |
| `adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json` | `"version": "3.0.5"` → `"3.0.6"`. |

## NOT Building
- No git tag and no GitHub release (done after merge). No reword of any entry. No `prp-install-all` run.

## Validation
1. `scripts/changelog-assemble.py 3.0.6` prints `assembled 3.0.6: 1 fragment(s), 2 legacy line(s)`, exit 0.
2. `git grep -n '3\.0\.5' -- README.md adapters/` prints nothing; plugin.json version reads `3.0.6`.
3. `bats tests/scripts/release-versions.bats tests/scripts/changelog-assemble.bats` green.

## Acceptance Criteria
- CHANGELOG, README and plugin.json read 3.0.6, `[Unreleased]` is empty, and `changelog.d/` holds only `README.md`.
- Every entry released is byte-identical to its source line on origin/main.
