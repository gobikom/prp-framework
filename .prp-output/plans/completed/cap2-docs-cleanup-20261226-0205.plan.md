---
status: in-progress
runner: bats (goko) — none on the Mac
mode: fast-track
---

# Round cap 2 in every text, corrected adapter docs, orphan adapter file removed

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Four small cleanups after 4.0.0, owner-decided 2026-12-25/26:

1. The review round cap is 2 — `scripts/review/round-guard.sh:32,40-41` already enforces it and clamps a higher `--cap`. Texts that still say 6 or 5 are brought in line.
2. The feature table in `AGENTS.md` / `adapters/generic/AGENTS.md` and the adapter count in `README.md` are wrong and are corrected.
3. The stray file `adapters/codex/prp-plan.md` (not a generator output) is deleted, and a test keeps such files from coming back.
4. `scripts/generate-adapters.py` gets `from __future__ import annotations` so it runs on Python 3.9 (it fails today at `:302` on `str | None`; recon measured 0 output drift with the import).

Facts: `~/.task-state/psak/recon/prp-lane3-20261226.md` sections B and C; `~/.task-state/psak/recon/prp-lane2-20261226.md`. Read both first.

Dropped from the request: a new CI drift step. Drift between `prompts/` and the committed adapters is already tested in CI by `tests/commands/structure.bats:826-839` and `tests/adapters/parity.bats:629-640` (`bats -r tests`, `.github/workflows/ci.yml:88-95`). No `.github/**` change is needed.

## User Story

As someone reading the docs or a prompt, I want the round cap and the adapter facts to match what the scripts enforce, so that I do not plan for 6 review rounds that the round guard will refuse.

## Approach

APPROACH_CHOSEN: text edits to match enforced behaviour, one deletion, one test, one compatibility import.
ALTERNATIVES_REJECTED: raising the guard to 6 (against the owner decision); a CI drift workflow step (duplicates two existing tests); a generator `--check` flag (nothing would call it).

## Metadata

- Type: REFACTOR (docs + cleanup) · Complexity: LOW–MEDIUM · Tasks: 5
- Worktree: `/Users/620655/Documents/GitHub/prp-framework-l3b`, branch `chore/cap2-docs-cleanup` (from `origin/main` `96b2f81`)
- Test: `bats tests/commands/structure.bats tests/adapters/parity.bats tests/scripts/generate-adapters.bats tests/scripts/round-guard.bats` (goko, orchestrator); full `bats -r tests` in GitHub CI
- Adapters: `prompts/run-all.md` changes, so the orchestrator regenerates adapters on goko after the implementer pushes
- Type Check / Lint / Build: none
- Tier: normal — texts, one test, one import; touches `scripts/**` (gate-integrity label by path)

## Files to Change

| File | Action | Detail |
|---|---|---|
| `prompts/run-all.md` | UPDATE | `:42 :75 :441 :804` "default 6" → 2; the `--max-review-rounds 3` example at `:845` → 2; state that values above 2 are clamped by the round guard |
| `docs/WORKFLOWS.md` | UPDATE | `:531 :554` 5 → 2; example `:499` |
| `README.md` | UPDATE | example `:148`; adapter count `:24 :25 :253` 6 → 5 (five generated adapters; Antigravity reads the Codex skills; `generic/AGENTS.md` is a hand-written file, not a generated adapter) |
| `docs/USER-GUIDE.md` | UPDATE | example `:334` |
| `scripts/prp-state.sh` | UPDATE | `:113` `max_review_rounds: 5` → 2 |
| `AGENTS.md`, `adapters/generic/AGENTS.md` | UPDATE | feature table rewritten per recon section B |
| `adapters/codex/prp-plan.md` | DELETE | orphan |
| `tests/adapters/parity.bats` | UPDATE | one new test: no stray file in a generated adapter directory |
| `scripts/generate-adapters.py` | UPDATE | `from __future__ import annotations` as the first import |
| `changelog.d/cap2-docs-cleanup.md` | CREATE | `### Fixed` |

Line numbers are from `96b2f81`; re-locate by content.

## NOT Building

- No change to `scripts/review/round-guard.sh`, `prompts/review-agents.md`, `prompts/review-fix.md` (already 2).
- No agent-count edits (`31 agents` lines, README `:28 :29 :241 :344`, `AGENTS.md:424`) — another open PR changes those lines; do not touch them.
- No `.github/**` change. No generator behaviour change beyond the import. No regenerated adapters in the implementer's commits.
- The fleet rule text "Hard cap of 6 rounds" lives in another repo — not here.
- The existing test title "cap of 6 refuses a third round" in `tests/scripts/round-guard.bats` stays (renaming a test is a separate name-reconciliation matter).

## Step-by-Step Tasks

### Task 1 — round cap texts
- ACTION: edit the files in the table. Where a text describes `--max-review-rounds`, say: default 2, a higher value is clamped to 2 by the round guard.
- GOTCHA: before changing `scripts/prp-state.sh:113`, `grep -rn 'max_review_rounds' tests scripts prompts` and update any test that pins 5 in the same commit; list what you found in the report. Do not change historical text in `CHANGELOG.md` or `docs/migration/`.
- VALIDATE: `grep -n -E 'default 6|default: 6|max-review-rounds [3-9]' prompts/run-all.md docs/WORKFLOWS.md README.md docs/USER-GUIDE.md` prints nothing; `grep -n 'max_review_rounds' scripts/prp-state.sh` shows 2.

### Task 2 — adapter facts
- ACTION: rewrite the feature table in `AGENTS.md` and `adapters/generic/AGENTS.md` identically: columns Claude Code, Codex, OpenCode, Gemini, Antigravity, Generic. Core workflow (9: PRD, Design, Plan, Implement, Review, Review-Fix, Commit, PR, Run-All) = Yes in all six. Review Agents; Feature Review; Debug; Issue Investigate + Fix; Verify / QA / Done / Project-Context / Rollback / Cleanup = Yes for the first five, "-" for Generic. Specialized agents = Claude Code only. Add one sentence under the table: a command being available does not mean the runtime runs sub-agents in parallel; without an agent tool the review commands run their passes in sequence. README: 6 → 5 adapters with the wording in the table above.
- GOTCHA: the two `AGENTS.md` files must stay identical except root `:439-440` (the Codex/Antigravity sentence). Check with `diff AGENTS.md adapters/generic/AGENTS.md` before and after: the set of differing lines must not grow.
- VALIDATE: `grep -c 'Claude Code only' AGENTS.md` — report the count before and after; only the Specialized agents row may keep it.

### Task 3 — orphan file and its test
- ACTION: `git rm adapters/codex/prp-plan.md`. In `tests/adapters/parity.bats`, next to the drift test at `:629-640`, add one test: every regular file directly under `adapters/codex/` is absent (the directory holds only `prp-*/` skill directories), and each generated directory (`adapters/claude-code`, `adapters/opencode`, `adapters/gemini`, `adapters/thclaws`) holds exactly one file per command in `adapters.yml` — read how the neighbouring tests list commands and reuse that helper instead of a hard-coded 20.
- GOTCHA: look at the real layout of each directory first (`ls`) and write the assertion to match it — report the layout you found. Unique `@test` name; end a mid-test negated command with `|| false`.
- VALIDATE: `test ! -e adapters/codex/prp-plan.md`; `find adapters/codex -maxdepth 1 -type f | wc -l` prints 0.

### Task 4 — Python 3.9 import
- ACTION: add `from __future__ import annotations` to `scripts/generate-adapters.py` (after the module docstring, before other imports).
- VALIDATE: `python3 scripts/generate-adapters.py --diff | tail -3` runs on this Mac (Python 3.9, PyYAML permitting) — report the output, or the import error if PyYAML is missing. Do not write generated files: use `--diff`/`--dry-run` only.

### Task 5 — changelog, commit, push
- ACTION: `changelog.d/cap2-docs-cleanup.md` under `### Fixed` (round cap texts say 2; adapter table and count corrected; stray Codex file removed; generator runs on Python 3.9). Logical commits, push. Do not open the PR.
- VALIDATE: `git status --porcelain` empty.

## Validation Commands

- Level 1: the grep checks in Tasks 1–3
- Level 2 (goko): `bats tests/adapters/parity.bats tests/scripts/round-guard.bats`
- Level 3 (goko + CI): regenerate adapters, then `bats tests/commands/structure.bats tests/scripts/generate-adapters.bats`; full `bats -r tests` in GitHub CI
- Level 4: none · Level 5: none
- Level 6: read the rendered table in `AGENTS.md`

## Acceptance Criteria

- AC1: no prompt or doc states a review round cap other than 2 (history files excluded).
- AC2: both `AGENTS.md` files carry the corrected table and differ only where they did before.
- AC3: `adapters/codex/prp-plan.md` is gone and the new test passes on goko and fails if a stray file is added.
- AC4: the generator runs under Python 3.9 with no output drift (goko: `--diff` reports 0 differing after regeneration).
- AC5: GitHub CI green at the PR head.

## Docs Impact

`README.md`, `AGENTS.md`, `adapters/generic/AGENTS.md`, `docs/WORKFLOWS.md`, `docs/USER-GUIDE.md`, changelog fragment. No `packages/docs/` in this repo.

## Gate Compliance

Gate Compliance: N/A — no new command, flag, endpoint, schema or workflow. Checked: no `.github/**` change; the round guard script is unchanged; `prp-state.sh` changes a stored default only (nothing reads it to enforce, recon section C); the generator's output is unchanged (import only).

## Threat model / Out of scope

No untrusted input is involved. Not defended: Python older than 3.9.

## Baseline

Main CI at `96b2f81`: `CI` run 51812855107 success. Generator `--diff` on goko at `96b2f81`: 100 checked, 0 differ (recon lane 2). Existing drift tests: `tests/commands/structure.bats:826-839`, `tests/adapters/parity.bats:629-640`.

## Confidence Score

8/10 (P:2 G:2 I:2 V:1 T:1) — tests cannot run on the Mac.
