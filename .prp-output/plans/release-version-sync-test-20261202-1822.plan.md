---
status: pending
runner: bats
mode: fast-track
issue: gobikom/prp-framework#306
---

# Plan: release version-carrier sync test (prp-framework#306)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Add a bats suite that reads the three release version carriers and fails, naming the disagreeing file, unless all three are equal:

| Carrier | Path | Real line on main @ee003a1 |
|---|---|---|
| CHANGELOG top released heading | `CHANGELOG.md` | `## [2.15.2] — 2026-12-02` (line 36; line 34 is `## [Unreleased]`, which is skipped) |
| README latest-release line | `README.md` | `**Latest release:** v2.15.2 — see [CHANGELOG](CHANGELOG.md)` (line 7) |
| Codex plugin manifest | `adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json` | `"version": "2.15.2",` |

Note: the issue says `.codex-plugin/plugin.json`. The real path is the adapter path above. It is the same file `scripts/package-codex-plugin.py` reads, and the same one `tests/install/codex-plugin-package.bats:7` reads.

The suite runs in the existing `bats tests` CI job (`.github/workflows/ci.yml:91`, which runs `bats -r tests`). No workflow change is needed.

## User Story

As the release author, I want a partial version bump to turn CI red, so that a stale manifest never ships under the wrong version.

## Invariant

Invariant: the suite passes only when every carrier yields exactly one value that matches `^[0-9]+\.[0-9]+\.[0-9]+$`, and all three values are equal. A carrier that is missing, unparseable, ambiguous or different fails the suite, and the failure message names that carrier's file.

Verified by: the per-carrier mismatch cases (B1–B3) and the missing/empty cases (B4–B6) below, each run on a temp copy of the three files, plus the main-passes case (B0).

## Design Alternatives

Boundary cases (coverage is judged against this table):

| # | Boundary case | Expected |
|---|---|---|
| B0 | All three equal (current main) | pass |
| B1 | CHANGELOG differs (e.g. `## [2.15.3]`) | fail, message names `CHANGELOG.md` |
| B2 | README differs | fail, message names `README.md` |
| B3 | Manifest differs | fail, message names `plugin.json` |
| B4 | CHANGELOG has only `## [Unreleased]` and no released heading | fail, not pass on empty == empty |
| B5 | README has no `**Latest release:**` line, or two of them | fail |
| B6 | Manifest has no `version`, or invalid JSON | fail |
| B7 | `## [Unreleased]` sits above the top release | skipped; the first `## [X.Y.Z]` wins |

### D1: extractor helper under tests/ (test-infra only)
Invariant: as above.
- One function in `tests/helpers/release-versions.bash`, `release_versions_check <root>`. It prints `ok <ver>` and returns 0, or prints `MISMATCH <file>: <value>` (or `MISSING <file>`) and returns 1.
- The suite `tests/scripts/release-versions.bats` runs it on the repo root (B0), then on `$BATS_TEST_TMPDIR` copies with one carrier edited per case (B1–B7).
- Est. changed lines: ~110 · Files: 2 new
- Covers all boundary cases: yes
- Channels trusted: none. It reads only the three repo files; the bats name and paths are fixed.

### D2: standalone checker in `scripts/check-release-versions.py`, plus a bats wrapper
Same coverage. It could later run as a separate release-workflow step.
- Est. changed lines: ~150 · Files: 2 new (script + bats)
- It adds a `scripts/**` path, which makes it a gate-integrity class PR under merger policy, and it adds a second entry point to maintain.
- Covers all boundary cases: yes
- Channels trusted: none

SELECTED: D1. Rule step 3 decided it: both designs cover all cases and trust no channel, and D1 has fewer lines.
REJECTED: D2. Rule step 3: it is larger, and its extra entry point is unused today. YAGNI.

## Metadata

- Type: ENHANCEMENT (CI test) · Complexity: LOW · Tasks: 3
- Runner: bats 1.13.0 (CI pins it at `.github/workflows/ci.yml:63`), python3 for JSON
- Type Check: N/A (bash/bats) · Lint: `bash -n tests/helpers/release-versions.bash`
- Test: `bats tests/scripts/release-versions.bats` · Full: `nice -n 19 bats -r tests`
- Build: N/A
- Tier: normal. Only test-infra paths change (`tests/**`). No adapter regeneration is needed, because nothing under `prompts/` or `adapters/` changes.

## Patterns to Mirror

| What | Source | Snippet |
|---|---|---|
| Repo root from test file | `tests/install/codex-plugin-package.bats:4` | `framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)` |
| Manifest version read | `tests/install/codex-plugin-package.bats:8` | `python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$manifest"` |
| Version shape | `scripts/package-codex-plugin.py:26` | `VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")` |
| Shared helper sourced by suites | `tests/helpers/fence.bash:1-15` | header comment naming the issue, plus small functions |
| run + status asserts | `tests/install/codex-plugin-package.bats:14-15` | `run python3 ...; [ "$status" -eq 0 ]` |

## Files to Change

| Action | Path | Why |
|---|---|---|
| CREATE | `tests/helpers/release-versions.bash` | the extractor/checker (D1) |
| CREATE | `tests/scripts/release-versions.bats` | B0–B7 cases |

## NOT Building

- No workflow edit. `bats -r tests` already picks up any new `*.bats` file, and its JUnit by-name check (ci.yml:115+) enforces that every `@test` is reported.
- No check of git tags, and no check against the `PRP_VERSION` footer logic in review-agents. Tags are created after the merge, so a tag check cannot run on the PR.
- No auto-fix or bump script.

## Step-by-Step Tasks

1. **CREATE `tests/helpers/release-versions.bash`**
   - IMPLEMENT: `release_versions_check() { root=$1; ... }`
     - CHANGELOG: `grep -m1 -E '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$root/CHANGELOG.md"`, then extract the bracket contents. This skips `[Unreleased]` because its text is not numeric (B7).
     - README: `grep -E '^\*\*Latest release:\*\* v[0-9]+\.[0-9]+\.[0-9]+'`. Exactly one matching line is required; a count other than 1 is `MISSING`/`AMBIGUOUS README.md` (B5). Strip the `v`.
     - Manifest: `python3 -I -c` loads the JSON and prints `version`. A non-zero exit or empty output is `MISSING plugin.json` (B6).
     - Validate each value against `^[0-9]+\.[0-9]+\.[0-9]+$` before comparing. Empty never equals empty (B4).
     - Take CHANGELOG as the reference. For each other carrier that differs, print `MISMATCH <relative path>: <value> (CHANGELOG.md: <ref>)`. Return 1 if any line was printed. If CHANGELOG itself is missing, print `MISSING CHANGELOG.md`.
   - MIRROR: the fence.bash header style. Use `python3 -I`, as the existing helpers do.
   - GOTCHA: CHANGELOG headings use an em dash (`—`). Match only the `## [X.Y.Z]` prefix, never the date part. Use `grep -E`, not `-P` (macOS bash 3.2 compatibility; see #302).
   - VALIDATE: `bash -n tests/helpers/release-versions.bash`
2. **CREATE `tests/scripts/release-versions.bats`**
   - `setup()`: set `framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)`, `load ../helpers/release-versions` (or `source`), and a `mkcopy()` helper. `mkcopy` copies the three files into `$BATS_TEST_TMPDIR/r` at the same relative paths.
   - One `@test` per boundary case B0–B7. Each mutates its copy with `sed -i` or python, runs `run release_versions_check "$BATS_TEST_TMPDIR/r"`, and asserts the status plus the expected filename in `$output`. B0 runs on `$framework` itself.
   - Test names must be literal strings with no runtime expansion, so the ci.yml by-name report check matches them.
   - VALIDATE: `bats tests/scripts/release-versions.bats`
3. **Full suite**
   - VALIDATE: `nice -n 19 bats -r tests` matches the baseline (no new failures).

## Testing Strategy

The 8 cases B0–B7 above are the tests, one per boundary case. Mutation check: temporarily revert a carrier in the real tree (e.g. edit README to v2.15.1). B0 must then fail with a message naming `README.md`. Restore the file afterwards.

## Docs Impact

`CONTRIBUTING.md`, or the README release section if one exists: add one line under the release steps saying that `tests/scripts/release-versions.bats` enforces the three carriers. If neither file has a release-steps section, write N/A: there is no release doc to update (`git grep -n "Latest release"` finds only README:7). The CHANGELOG `[Unreleased]` entry goes under `### Added`, as one line.

## Gate Compliance

Gate Compliance: N/A. This is a test-only change. Checked: there are no `packages/web` pages (the repo has none), no API routes, no schema or entities, no feature flags or billing, and no workflow edits. The only CI-observable change is one more bats suite in the existing job.

## Validation Commands

1. Static: `bash -n tests/helpers/release-versions.bash`
2. Unit: `bats tests/scripts/release-versions.bats`
3. Full suite: `nice -n 19 bats -r tests`
4. Database: N/A
5. Browser: N/A
6. Manual: the mutation check in Testing Strategy

## Acceptance Criteria

- [ ] Each carrier, when it alone differs, makes the test fail with a message naming that file (B1–B3)
- [ ] Passes on current main (B0)
- [ ] Missing or ambiguous carrier fails, never passes on empty (B4–B6)
- [ ] Runs in the existing `bats tests` CI check (green at PR head, with the new suite in its JUnit report)

## Threat model / Out of scope

The inputs are three repo files, written by PR authors. The test defends against honest partial bumps, not against an adversary who edits the test itself; review covers that. Out of scope: hosts without python3. CI and goko both have it, and the existing suites already require it.

## Baseline

On main @ee003a1, `tests/install/codex-plugin-package.bats` gives 8/8 ok, run in the worktree 2026-12-02 18:22. The implementer records the full `bats -r tests` count before the change. There are no callers to change, because both files are new. `git grep -n "Latest release"` shows that README:7 is the only README match.

## Confidence Score

9/10 (P:2 G:2 I:2 V:2 T:1). The one unknown is the exact by-name report rules in ci.yml:115-160, which forbid expansion in test names.
