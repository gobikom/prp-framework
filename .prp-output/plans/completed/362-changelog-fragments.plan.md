---
status: complete
runner: bats + python3
mode: fast-track
issue: gobikom/prp-framework#362
---

# Plan: per-PR changelog fragments (prp-framework#362)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Every PR today inserts its entry at the same spot under `## [Unreleased]` in `CHANGELOG.md`, so two PRs in review at once conflict (2026-12-10: #355, #358 — `git merge-tree` showed CHANGELOG.md as the only conflicting file). Add a `changelog.d/` directory where each PR writes its own fragment file, and a release-time script `scripts/changelog-assemble.py <X.Y.Z>` that folds the legacy `[Unreleased]` entries plus all fragments into a new `## [X.Y.Z] — <date>` section and removes the consumed fragments. Parallel PRs then touch different files and cannot conflict on the changelog.

## User Story

As an agent opening a prp-framework PR while other PRs are in review,
I want to record my changelog entry in a file no other PR touches,
so that the first PR to merge does not make mine unmergeable and cost a close + replace + fresh review round.

## Problem / Solution

- Problem: a shared insertion point (`## [Unreleased]` → `### Fixed`) in one file; GitHub's merge cannot combine two insertions at the same spot.
- Solution: one file per PR (`changelog.d/<issue>[-slug].md`), folded into CHANGELOG.md only by the release PR, which is serialized anyway.

## Invariant

Invariant: no existing CI check, test or merger rule becomes stricter, and nothing requires a fragment — a PR that edits `[Unreleased]` the old way, adds a fragment, or adds neither is accepted exactly as today; and the assembled CHANGELOG.md keeps the shape every current reader depends on (`## [Unreleased]` stays the first `## [` heading, the new `## [X.Y.Z] — YYYY-MM-DD` heading is the first numeric one, no fragment can inject a `#`/`##` heading).

Verified by:
- `bats tests/scripts/release-versions.bats` (10/10 unchanged) and a new test that runs `release_versions_check` on an assembled fixture and gets `ok X.Y.Z`.
- New test: the install.sh version grep (`grep -oP '## \[\K[0-9]+\.[0-9]+\.[0-9]+' | head -1`) on the assembled fixture prints the new version.
- New tests: a fragment with a `#`/`##` line, an unknown `###` section, or content before a heading is refused (exit 1, CHANGELOG and fragments unchanged).
- `git diff origin/main -- .github tests/helpers tests/scripts/release-versions.bats` is empty (no check edited); no test asserts that a fragment exists.

### Invariant coverage

| Arm | Expected | Test | Mutation that turns it red |
|-----|----------|------|----------------------------|
| legacy Unreleased only | folded into release, exit 0 | A1 | drop legacy body collection |
| fragments only | folded, files removed, exit 0 | A2 | skip fragment read |
| both, section order | Added..Security order, legacy first | A3 | sort sections by first-seen |
| `## [` in fragment | exit 1, nothing written | A4 | remove heading refusal |
| unknown section / text before heading / empty | exit 1 | A5 | accept any `### ` |
| version exists / bad version / no Unreleased / nothing to release | exit 1 | A6 | drop the check |
| non-.md entry / symlink in changelog.d | exit 1 | A7 | ignore unknown entries |
| `--dry-run` | stdout = new file, disk unchanged | A8 | write in dry-run |
| readers | release_versions_check ok + install grep = new version | A9 | insert heading below old release |

## Design Alternatives

Boundary cases (from the Invariant):

| # | Boundary case |
|---|---------------|
| B1 | Two PRs each add an entry, merged in either order → no merge conflict |
| B2 | A PR with no changelog change, or with a legacy `[Unreleased]` edit → still accepted, nothing stricter |
| B3 | Release: all pending entries land under the new version heading; `[Unreleased]` stays and becomes empty |
| B4 | Readers (release-versions check, install.sh/inject-claude-md.sh grep) still find the new version |
| B5 | Malformed entry (stray `##` heading, unknown section) never reaches CHANGELOG.md silently |
| B6 | No entry lost or duplicated by the fold (consumed fragments removed only after the write) |

### D1: per-PR fragment files + release-time assembler
Invariant: (as above, verbatim)
| Boundary case | Handled how | Test |
| B1 | each PR adds its own new file; distinct names → no textual overlap | A2 (folding several fragments); naming rule in changelog.d/README.md |
| B2 | no CI/test reads changelog.d; legacy Unreleased entries are folded too | A1, Invariant diff check |
| B3 | assembler rewrites Unreleased → empty + new heading | A1–A3 |
| B4 | new heading inserted directly after `## [Unreleased]` | A9 |
| B5 | release-time refusal, exit 1, nothing written | A4, A5, A7 |
| B6 | atomic replace, then delete exactly the consumed files | A2, A8 |
Est. changed lines: ~340 · Files: scripts/changelog-assemble.py, tests/scripts/changelog-assemble.bats, changelog.d/README.md, changelog.d/362.md, docs/CONTRIBUTING.md, CHANGELOG.md (1 preamble line)
Covers all boundary cases: yes
Channels trusted: file on disk (fragments, CHANGELOG.md), CLI arg (version, date)

### D2: `.gitattributes` `CHANGELOG.md merge=union`
Invariant: (as above, verbatim)
| Boundary case | Handled how | Test |
| B1 | union driver keeps both sides' lines — but only in a local `git merge`; GitHub's server-side mergeability check and merge button do not run `.gitattributes` merge drivers, so the PR still shows "cannot be cleanly created" | none possible in CI |
| B2 | unchanged | — |
| B3 | unchanged manual release | — |
| B4 | unchanged | — |
| B5 | union can interleave or duplicate lines silently on overlapping hunks | — |
| B6 | not handled (interleaving) | — |
Est. changed lines: ~3 · Files: .gitattributes
Covers all boundary cases: no (missing: B1 on GitHub, B5, B6)
Channels trusted: git's local merge configuration

SELECTED: D1 — rule step 1 decided
REJECTED: D2 — step 1: does not cover B1 where the conflict actually happens (GitHub's mergeability check ignores merge drivers), and union merges can silently interleave entries (B5, B6)

The issue's other option (entry in the PR body, release PR writes CHANGELOG) adds a GitHub-API channel and loses the entry text from the tree; D1 keeps it in git. Not drafted further.

## Metadata

- Type: ENHANCEMENT · Complexity: MEDIUM · Systems: release tooling, docs
- Runner: `bats` (tests), `python3` (script) · Type Check: N/A · Lint: `python3 -m py_compile scripts/changelog-assemble.py` · Test: `bats tests/scripts/changelog-assemble.bats tests/scripts/release-versions.bats tests/scripts/scripts.bats` · Build: N/A
- Mode: fast-track
- Tier: normal — release tooling under scripts/; no gate, policy or review-path change (label `ci-change` because it adds a file under `scripts/**`)

## Real inputs sampled

- `CHANGELOG.md` (origin/main 287a993): preamble, `## Breaking Change Policy` (no brackets), `## [Unreleased]` holding one `### Fixed` with 2 single-line bullets (#433, #443), then `## [3.0.5] — 2026-12-22` with `### Fixed` bullets. Headings use an em dash `—` and ISO date.
- Release PR #442 (3.0.5): files CHANGELOG.md, README.md (`**Latest release:** v3.0.5`), `adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json`, plan archive. The CHANGELOG change was: rename `[Unreleased]` content under a new `## [3.0.5] — 2026-12-22` heading and leave an empty `## [Unreleased]`.
- `tests/helpers/release-versions.bash:11-21`: release = first `## [` heading other than `[Unreleased]`; it must match `^## \[X.Y.Z\]( |$)`.
- `scripts/install.sh:55`, `scripts/inject-claude-md.sh:45`, `tests/install/fs-write.bats:10`: `grep -oP '## \[\K[0-9]+\.[0-9]+\.[0-9]+' CHANGELOG.md | head -1`.
- `.github/workflows/*.yml`: no reference to CHANGELOG (grep empty). merger-policy.yaml CHANGELOG rule is about soul-orchestra `IDENTITY-CHANGELOG.md` only.

## Patterns to Mirror

- Python script header/style: `scripts/ci/verify-bats-name-reconciliation.py:1-15` (`#!/usr/bin/env python3`, docstring, `pathlib`, `ROOT = pathlib.Path(__file__).resolve().parents[N]`).
- Bats helper-level test layout: `tests/scripts/prior-findings.bats:1-13` (`REPO_ROOT`, script var, `setup` mktemp, `teardown` rm of its own dir).
- Release fixture tests: `tests/scripts/release-versions.bats` (`load ../helpers/release-versions`, `run release_versions_check`).
- Negative greps: use `refute_match` (`tests/helpers/refute-match.bash`), never `! grep` (scan-dead-asserts advisory).

## Files to Change

| Action | File | Notes |
|--------|------|-------|
| CREATE | `scripts/changelog-assemble.py` | assembler, executable |
| CREATE | `tests/scripts/changelog-assemble.bats` | A1–A9 |
| CREATE | `changelog.d/README.md` | format + naming rule |
| CREATE | `changelog.d/362.md` | this PR's own entry (dogfood) |
| UPDATE | `docs/CONTRIBUTING.md` | "Release Process" (line ~387): fold step; add "Changelog entries" paragraph |
| UPDATE | `CHANGELOG.md` | one line in the top preamble (after the SemVer sentence, line 6) pointing to `changelog.d/`; NOT under `[Unreleased]` so open PRs editing `[Unreleased]` do not conflict with it |

## NOT Building

- No CI check or lint that requires or validates fragments at PR time (would make CI stricter — Invariant).
- No change to README/plugin.json release steps, no tagging, no change to `prompts/` (adapters regeneration out of scope; prompts never told PRs to edit `[Unreleased]`).
- No migration of the 2 existing `[Unreleased]` bullets into fragments (would conflict with open PRs; the assembler folds them).

## Script spec: `scripts/changelog-assemble.py`

```
usage: changelog-assemble.py VERSION [--date YYYY-MM-DD] [--root DIR] [--dry-run]
```
- VERSION must match `^[0-9]+\.[0-9]+\.[0-9]+$`; `--date` must be a valid ISO date (default: today, local).
- `--root` default: repo root (`parents[1]` of the script). Reads `ROOT/CHANGELOG.md` and `ROOT/changelog.d/`.
- Refuse (stderr `error: …`, exit 1, nothing written) when: CHANGELOG.md is missing, a symlink or not a regular file; there is not exactly one `[Unreleased]` heading (`## [Unreleased]` or `## [Unreleased] …`, same test as release-versions.bash); a `## [VERSION]` heading already exists; `changelog.d` is a symlink or not a directory (a missing dir = no fragments); an entry of `changelog.d` other than `README.md` is not a regular non-symlink `*.md` file; any fragment or the legacy Unreleased body breaks the grammar; nothing to release.
- Grammar (fragment and Unreleased body): blank lines are ignored between sections; a section starts with `### <Name>`, Name ∈ Added, Changed, Deprecated, Removed, Fixed, Security; every other line starting with `#` is refused; a fragment must start with a section heading and each section needs ≥1 non-blank line. In the Unreleased body only, non-blank lines before the first `###` are refused too (keeps the fold lossless).
- Output: `## [Unreleased]`, blank, `## [VERSION] — DATE`, blank, then each non-empty section in Keep-a-Changelog order (`### Name`, its lines with leading/trailing blank lines trimmed; legacy Unreleased lines first, then fragments sorted by file name), blank line between sections, then the rest of the file from the next `## ` heading unchanged. Text before `## [Unreleased]` unchanged.
- Write: temp file in ROOT + `os.replace`; then `os.remove` each consumed fragment by exact path; print `assembled VERSION: N fragment(s), M legacy line(s)` and each removed path. A failed remove → `error: CHANGELOG.md was written but <path> could not be removed: <reason>` exit 1.
- `--dry-run`: print the new CHANGELOG.md to stdout, the fragment list to stderr, write and remove nothing.

## Step-by-Step Tasks

1. CREATE `scripts/changelog-assemble.py` per spec; `chmod +x`. VALIDATE: `python3 -m py_compile scripts/changelog-assemble.py && python3 scripts/changelog-assemble.py 3.0.6 --date 2026-12-24 --dry-run | head -45`
2. CREATE `tests/scripts/changelog-assemble.bats` (A1–A9, fixtures in `$BATS_TEST_TMPDIR`, never the real repo). VALIDATE: `bats tests/scripts/changelog-assemble.bats`
3. CREATE `changelog.d/README.md` and `changelog.d/362.md`. VALIDATE: dry-run output contains the #362 bullet under `### Added`.
4. UPDATE `docs/CONTRIBUTING.md` Release Process + CHANGELOG.md preamble line. VALIDATE: `bats tests/scripts/release-versions.bats tests/scripts/scripts.bats tests/install/fs-write.bats`
5. Guard tests: `bash scripts/scan-dead-asserts.sh tests/scripts/changelog-assemble.bats` (advisory, expect no findings) and `python3 scripts/ci/verify-bats-name-reconciliation.py`.

## Testing Strategy

| Id | Test | Asserts |
|----|------|---------|
| A1 | legacy Unreleased only | new heading, bullets moved, `[Unreleased]` empty, older release untouched |
| A2 | two fragments + README.md | both folded in name order; fragments gone; README.md kept |
| A3 | Added + Fixed + Security across legacy and fragments | KaC order, legacy before fragments |
| A4 | fragment containing `## [9.9.9]` / `# x` | exit 1, CHANGELOG byte-identical, fragment kept |
| A5 | unknown `### Notes`, text before heading, empty fragment, heading without lines | exit 1 each |
| A6 | existing version, `1.2`, no Unreleased, two Unreleased, nothing to release, bad date | exit 1 each |
| A7 | `changelog.d/x.txt`, symlinked fragment, symlinked CHANGELOG.md | exit 1 each |
| A8 | `--dry-run` | stdout equals what a real run writes; disk unchanged |
| A9 | readers on assembled fixture | `release_versions_check` → `ok 9.9.0`; install grep → `9.9.0` |

## Docs Impact

- `docs/CONTRIBUTING.md` Release Process (+ fragment paragraph), `changelog.d/README.md`, one CHANGELOG preamble line. No `packages/docs/` in this repo.

## Gate Compliance

Gate Compliance: N/A — checked: no web pages, no API routes, no schema/entities, no feature flags/billing, no CI workflow, merger or safe-merge change; the change adds an opt-in release-time script and docs only.

## Validation Commands

1. Static: `python3 -m py_compile scripts/changelog-assemble.py`
2. Unit: `bats tests/scripts/changelog-assemble.bats`
3. Related suites: `bats tests/scripts/release-versions.bats tests/scripts/scripts.bats tests/install/fs-write.bats`; `python3 scripts/ci/verify-bats-name-reconciliation.py`
4. Database: N/A · 5. Browser: N/A
6. Manual: `python3 scripts/changelog-assemble.py 3.0.6 --dry-run` on the real repo shows #433, #443 and #362 under `## [3.0.6]`.

## Threat model / Out of scope

- Inputs: fragment files and CHANGELOG.md come from merged PRs (repo writers); VERSION/date from the release operator. The script runs only by hand in a release worktree; CI only runs it on temp fixtures.
- Out of scope: concurrent runs on the same worktree; filesystems without atomic `os.replace`; two PRs choosing the same fragment name (documented naming rule; that is a visible add/add conflict, not a silent loss).

## Baseline

- `bats tests/scripts/release-versions.bats tests/scripts/scripts.bats` at 287a993: 18/18 ok.
- Readers of CHANGELOG.md (`grep -rln CHANGELOG scripts tests .github`): scripts/install.sh:55, scripts/inject-claude-md.sh:45, tests/install/fs-write.bats:10, tests/helpers/release-versions.bash, tests/scripts/release-versions.bats. None edited.

## Adversary pass (on this plan) → amendments

1. A fragment line `## [9.9.9]` would become the "release" for release-versions and install.sh → refuse every `#` line that is not a known `### ` heading (A4).
2. A stray `notes.txt` or a subdirectory in changelog.d would be silently skipped → refuse any non-README, non-`*.md` entry (A7).
3. Symlinked fragment pointing outside the repo, or deleting through a symlink → refuse symlinks; delete only regular files by exact path (A7).
4. Crash between CHANGELOG write and fragment removal → re-run would duplicate entries → removal after atomic replace, loud error naming the file left over; existing-version refusal stops a blind second run (A6).
5. Legacy Unreleased text outside a `###` section (e.g. a note) would be dropped → refused, not dropped (A5 variant).
6. Preamble pointer line placed under `[Unreleased]` would itself conflict with open PRs → placed in the top preamble instead.
7. A test that greps the real `changelog.d/` for format would be a new PR-time gate → tests use temp fixtures only.

## Risks and Mitigations

| Risk | L | I | Mitigation |
|------|---|---|------------|
| Contributors keep editing `[Unreleased]` | M | L | still folded; docs point to fragments |
| Two PRs pick the same name | L | L | `<issue>[-slug].md` rule |
| Release operator forgets to run the script | L | M | CONTRIBUTING step 1; release-versions check still guards versions |

## Confidence Score

9/10 (Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1)

## Acceptance Criteria

- [ ] Two fragment files fold into one release section with no manual edits; fragments removed.
- [ ] Legacy `[Unreleased]` entries are folded too.
- [ ] Malformed input is refused with exit 1 and nothing written.
- [ ] release-versions.bats and fs-write.bats unchanged and green; no CI workflow edited.
- [ ] New tests cover every arm in the coverage table.
