---
status: complete
runner: bats
mode: fast-track
---
# Plan: prp-framework release 3.0.5 (batch P4)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
Cut release 3.0.5 from origin/main 8019f56. This mirrors the 3.0.4 release commit b1a6c39 (#431): it changes the CHANGELOG heading, the README "Latest release" line and the codex plugin manifest version. It makes no code change.

## User Story
As a prp-framework consumer, I want the fixes merged since 3.0.4 released under a version number, so that `prp-install-all` and the plugin manifest report what is installed.

## Metadata
- Type: ENHANCEMENT (release). Complexity: LOW. Mode: fast-track.
- Runner: bats. Test: `bats tests/scripts/release-versions.bats`. Full suite: `tests/run-all` (the repo's own runner; CI runs the same).
- Type Check / Lint / Build: N/A. The repo has no type-check or lint script for these files. Generated adapters are checked with `python3 scripts/generate-adapters.py --diff`.
- Tier: normal. Release metadata only: no gate, parser or security path changes.

## Released content (already under `## [Unreleased]`, verified on origin/main 8019f56)
#377 (d47fb99, PR #436), #417, #424, #415 (84454a2), #426 and #400 (b5e0648), #373 (8019f56, PR #440), #380 (8d0624e).

## Files to Change
| File | Action | Insert At |
|---|---|---|
| `CHANGELOG.md` | Insert `## [3.0.5] — 2026-12-22` plus one blank line directly under `## [Unreleased]` (line 34) and its blank line, exactly as in b1a6c39. `[Unreleased]` stays as an empty heading. | after line 35 |
| `README.md` | Line 7: `v3.0.4` → `v3.0.5` | line 7 |
| `adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json` | `"version": "3.0.4"` → `"3.0.5"` | line 3 |

## Integration Points
`tests/helpers/release-versions.bash` and `tests/scripts/release-versions.bats` take the first non-`[Unreleased]` `## [X.Y.Z]` CHANGELOG heading as the release. They require README and plugin.json to match it.

## NOT Building
- No git tag and no GitHub release. Tagging is นุด's action.
- No reword of any entry. No `prp-install-all` run (that is a deploy).

## Tasks
1. UPDATE CHANGELOG.md: insert the heading. MIRROR: `git show b1a6c39 -- CHANGELOG.md`. VALIDATE: `grep -n '^## \[3.0.5\] — 2026-12-22$' CHANGELOG.md` prints exactly line 36.
2. UPDATE README.md and plugin.json. VALIDATE: `git grep -n '3\.0\.4' -- README.md adapters/` prints nothing, and `python3 -c 'import json;print(json.load(open("adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json"))["version"])'` prints `3.0.5`.
3. VALIDATE: `bats tests/scripts/release-versions.bats` passes. Mutation check: set README to v3.0.4 → that test must go red; then restore.
4. Commit `chore(release): 3.0.5`, open the PR (no closing keyword), and run one `/prp-core:prp-review-agents <N> --l2-comments` round.

## Threat model / Out of scope
Inputs are three text files that only this PR edits. Release tooling that reads them (`release-versions.bash`) is unchanged. Nothing here runs on a host.

## Baseline
`bats tests/scripts/release-versions.bats` passes on origin/main 8019f56 at 3.0.4. The implementer records the count before the change.

## Gate Compliance
N/A. Checked: no `packages/web` pages, no `/api` routes, no schema or entities, no flags or billing. The repo ships prompts and scripts only, and this PR changes version metadata only.

## Docs Impact
The CHANGELOG and README are the docs updated. No other page names a version.

## Acceptance Criteria
- The three files read 3.0.5, and `[Unreleased]` is empty.
- `release-versions.bats` is green, and the mutation turns it red.
- The diff is exactly 3 files and 4 lines, matching the shape of b1a6c39.

## Confidence Score
10/10 (P2 G2 I2 V2 T2). This is an exact mirror of b1a6c39.
