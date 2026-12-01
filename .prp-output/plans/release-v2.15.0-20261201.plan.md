---
status: pending
runner: none (bash + bats repo; no package manager)
mode: fast-track
---

# Plan: Release prp-framework v2.15.0 (CHANGELOG cut)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

Issue: agent-devops#1456 (end of the interrogate stack: #283 … #299, PR-D merged as 121dba0).

## Summary

Cut 2.15.0 the same way 2.14.0 was cut (PR #244, fe33621). The change is CHANGELOG.md only and adds exactly 4 lines. Insert a `## [2.15.0] — 2026-12-01` heading and one bold summary paragraph directly under the existing `## [Unreleased]` heading. Every entry that sits under [Unreleased] today then falls under 2.15.0 without being edited or moved, and `## [Unreleased]` stays at the top, empty.

After the merge, psak creates the annotated tag `v2.15.0` on the squash commit and pushes it. The tag is not part of this PR.

## User Story

As an operator running `prp-install-all` / `install.sh`, I want the framework to report v2.15.0 and the review footer to say `prp-review-agents v2.15.0`, so that the interrogate stack is a named, installable release.

## Problem / Solution

- **Problem:**
  - `install.sh:55` reads the version from the first `## [x.y.z]` heading in CHANGELOG.md, and that is still 2.14.0.
  - `review-agents.md:1702` reads PRP_VERSION from the newest `v*` tag, and that is also v2.14.0.
  - The 8 PRs of #1456 and the other entries listed under [Unreleased] are unreleased.
- **Solution:**
  - Add the 4-line heading insert (this PR).
  - After the merge, create the annotated tag (psak).

## Invariant

Invariant: the cut moves no entry and edits no entry. Every line of CHANGELOG.md at origin/main is present, unchanged and in the same order at the head. The only diff is the 4 added lines (the heading, a blank line, the summary paragraph, and a blank line), inserted between `## [Unreleased]` + its blank line and the first `### Added — advisory interrogate pass` heading.

Verified by:
1. `git diff --numstat origin/main...HEAD` prints exactly one row, `4	0	CHANGELOG.md`.
2. `git diff -U0 origin/main...HEAD -- CHANGELOG.md | grep '^[-+]' | grep -v '^+++\|^---'` shows 4 `+` lines and 0 `-` lines.
3. `grep -oP '## \[\K[0-9]+\.[0-9]+\.[0-9]+' CHANGELOG.md | head -1` prints `2.15.0`. This is the install.sh:55 expression.
4. `grep -n '^## ' CHANGELOG.md | head -3` shows `[Unreleased]`, then `[2.15.0] — 2026-12-01`, then `[2.14.0] — 2026-11-02`, in that order.

Design alternatives: N/A. The change is docs only (CHANGELOG.md). No gate, parser, security or policy path changes, so this is not Design-first.

## Metadata

| Field | Value |
|---|---|
| Type | ENHANCEMENT (release cut) |
| Complexity | LOW |
| Mode | fast-track |
| Runner | none: bash/bats repo |
| Type Check | N/A (no TS/Python change) |
| Lint | `bash -n scripts/install.sh`, a sanity check only; the file is unchanged |
| Test | `nice -n 19 timeout 600 bats tests/install/fs-write.bats` (it reads the CHANGELOG version heading at line 10) |
| Build | N/A |
| Tier | normal: docs-only CHANGELOG.md, not a gate-integrity path |
| Est. size | +4 / -0, 1 file |
| Semver | MINOR. Every #1456 change is additive (new flags `--interrogate`/`--no-interrogate`, new scripts, an advisory-only report). Per the "Breaking Change Policy" (CHANGELOG.md:8-32), nothing removed or renamed means no major bump. |

## Files to Change

| File | Action | Insert At |
|---|---|---|
| `CHANGELOG.md` | UPDATE | After line 35 (the blank line after `## [Unreleased]` at line 34) and before line 36 (`### Added — advisory interrogate pass (agent-devops#1456)`). Re-check the line numbers at origin/main before editing. |

No other file changes. The version is NOT hardcoded anywhere else: `git grep -n '2\.14\.0' origin/main -- ':!CHANGELOG.md' ':!tests/fixtures'` returns nothing (psak checked 2026-12-01 @121dba0).

## Integration Points

- `scripts/install.sh:54-57`: `CURRENT_VERSION` = the first `## [x.y.z]` heading, which becomes `2.15.0`. `:66` prints "Upgrading from v2.14.0 → v2.15.0" on the next `prp-install-all`. That is intended.
- `tests/install/fs-write.bats:10`: reads the same heading. It must still pass.
- `prompts/review-agents.md:1702`: PRP_VERSION comes from `git describe --tags --abbrev=0 --match 'v[0-9]*'`. It is unaffected by this PR and only flips to v2.15.0 after the tag. Footers stay `v2.14.0` until then, which is expected.

## Patterns to Mirror

SOURCE: codebase (`git show fe33621 -- CHANGELOG.md`, the v2.14.0 cut):

```
 ## [Unreleased]
 
+## [2.14.0] — 2026-11-02
+
+**Review diet + per-pass L2 comments** — `prp-review-agents --l2-comments` posts one comment per core pass … Everything below was merged under [Unreleased] since 2.13.0 (2026-07-09).
+
 ### Added
```

The em dash is U+2014 `—` in both the heading and the summary, the same as in every existing heading.

## NOT Building

- No tag in this PR. psak creates it after the merge, on the squash commit.
- No edit to any existing entry, including typos and reordering. Any change to an entry breaks the Invariant.
- No version string in any other file (none exists).
- No docs/migration file: this is a minor release, and a migration file is required only for a major one (CHANGELOG.md:8).

## Step-by-Step Tasks

### Task 1: Insert the 2.15.0 heading and summary
- **ACTION**: UPDATE `CHANGELOG.md`.
- **IMPLEMENT**: Use the Edit tool, never sed or a heredoc, because the text holds backticks and an em dash. Replace the unique anchor

  ```
  ## [Unreleased]

  ### Added — advisory interrogate pass (agent-devops#1456)
  ```

  with

  ```
  ## [Unreleased]

  ## [2.15.0] — 2026-12-01

  **Advisory interrogate pass** — in round 1 only, `prp-review-agents` Phase 2.0c can run a selector-gated advisory interrogate (`--interrogate` forces it, `--no-interrogate` turns it off): a foreground pre step, the bwrap-sandboxed `scripts/review/interrogate/run.sh` in the background with the adversary brief from `brief.md`, and a foreground post step that re-hashes the round files. The report is advisory only — never posted, never part of Step C, never committed (ops#144). Also in this release: review agents read a private per-run clone (`review-clone.sh`, #252), install.sh exits 1 when a project path was not delivered and verifies every write, a timeboxed review pass is void, and install.sh adds the v3 review-scratch `.gitignore` block. Everything below was merged under [Unreleased] since 2.14.0 (2026-11-02).

  ### Added — advisory interrogate pass (agent-devops#1456)
  ```

  The summary is one physical line, no wrap, the same as the 2.14.0 one.
- **MIRROR**: fe33621 hunk above.
- **GOTCHA**:
  - The anchor must be unique. `### Added — advisory interrogate pass` appears once. If the Edit fails, re-read lines 30-40 and do not improvise.
  - Do not add a second `## [Unreleased]`. The existing one stays, and the new heading goes UNDER it.
- **VALIDATE**: Invariant checks 1-4 above.

### Task 2: Run the tests
- **ACTION**: Run the tests only. No file changes.
- **VALIDATE**:
  ```
  nice -n 19 timeout 600 bats tests/install/fs-write.bats 2>&1 | tail -5 > ~/.task-state/dev-claude/tmp/v2150-fswrite.log; tail -5 ~/.task-state/dev-claude/tmp/v2150-fswrite.log
  ```
  It must report 0 failures. Logs go in `~/.task-state/dev-claude/tmp`, never `/tmp`.

### Task 3: Commit, open the PR, review
- Commit `docs(changelog): cut v2.15.0 — advisory interrogate pass`. The body says "Moves no entry; +4/-0; tag is created by psak after merge."
- Push: `--unset-upstream`, then `git push origin HEAD:refs/heads/release/v2.15.0`.
- PR title `docs(changelog): cut v2.15.0 — advisory interrogate pass`. The body has: the Invariant + Verified by (the outputs of checks 1-4), the plan path, the size (+4/-0), `Refs agent-devops#1456`, and "tag after merge by psak". No labels: the change is not gate-integrity by effect (CHANGELOG.md only).
- R1: `/prp-core:prp-review-agents <PR> --l2-comments`, FULL-DIFF, in parallel with CI.
  - Clean → L2 recipe → merger ping → `[DELEGATE-DONE]`.
  - An Important → ONE fix commit → R2 FULL-DIFF (the last round). NEVER R3.

## Testing Strategy

The 4 Invariant checks plus `tests/install/fs-write.bats`. No new test is needed: the parsing behaviour (install.sh:55) is already covered by fs-write.bats:10, which reads the first heading.

## Docs Impact

CHANGELOG.md is the docs change. No `packages/docs/` exists in this repo. README makes no version claim (`git grep -n '2\.14' origin/main -- README.md` → none).

## Gate Compliance

Gate Compliance: N/A. What was checked:
- no `packages/web` pages or `/api` routes (the repo has none);
- no schema, entities, feature flags or billing;
- no `.github/**`, `scripts/**` or prompt change.

The only post-ship item is the version bump itself (this PR + the tag), which is psak's step after the merge.

## Threat model / Out of scope

- **Inputs:** the CHANGELOG text written by the implementer. Nothing executes it. `install.sh` reads only the `[0-9]+.[0-9]+.[0-9]+` capture from it.
- **Out of scope:** the tag. psak creates it on the squash commit after the merge and verifies it with `git describe`.

## Baseline

- origin/main @121dba0: `grep -n '^## ' CHANGELOG.md` → 8 `Breaking Change Policy`, 34 `[Unreleased]`, 110 `[2.14.0] — 2026-11-02`, 140 `[2.13.0] — 2026-07-09`.
- Callers of the version heading: `scripts/install.sh:55`, `tests/install/fs-write.bats:10` (grep at origin/main). No other consumer.

## Confidence Score

10/10 (Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 2). It is a 4-line mirror of a merged precedent.

## Acceptance Criteria

- [ ] AC1: Invariant checks 1-4 pass at the PR head (outputs pasted in the PR body).
- [ ] AC2: `tests/install/fs-write.bats` passes with 0 failures.
- [ ] AC3: R1 is clean (or R2 is clean), the L2 marker is posted, and merger-bot is APPROVED at the head.
- [ ] AC4 (psak, after the merge): the annotated tag `v2.15.0` sits on the squash commit, and `git describe --tags --abbrev=0 --match 'v[0-9]*' origin/main` prints `v2.15.0`.
