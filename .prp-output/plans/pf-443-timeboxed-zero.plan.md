---
status: in-progress
runner: bash/bats + python3
mode: fast-track
---

# pf#443 — reviewer passes stop voiding themselves with "Pass timeboxed: 0"

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

The Pass-budget paragraph in every reviewer prompt reads like a template ("begin the Could not verify section with a line Pass timeboxed: <n> probe(s) not completed: <names>"). So models write `Pass timeboxed: 0 probe(s) not completed` even when nothing timed out. `pass-budget.sh check-body` then voids the pass, as it should for any timebox mention. The ban sentence that follows ("Do not write time-box, timebox or time box …") also teaches the word: a re-dispatch wrote "`Pass timeboxed` does not apply here" and was voided again.

The fix is in the prompt only. The line is written only when one or more probes were cut. When none was, the report says nothing about the budget. `check-body` stays byte-identical, so the gate is neither weaker nor stricter.

## User Story

As a reviewer pass under prp-review-agents, I want instructions that never invite a zero-count timebox line, so that a pass that finished in time is posted instead of voided.

## Problem / Solution

- **Problem:** SO#1958 (run 20261222T083218Z-7b996e26) had one code-reviewer pass voided for `Pass timeboxed: 0 probe(s) not completed`. In soul-skills#472 the pass was voided twice: the first try, then the re-dispatch. That round ended incomplete and the whole run was wasted.
- **Solution:** reword the 10 `Pass budget:` paragraphs in `prompts/review-agents.md` (lines 844, 891, 930, 987, 1015, 1045, 1075, 1108, 1141, plus any tenth found by grep) and regenerate the 6 adapters.

## Invariant

Invariant: a pass body that mentions a timebox in any form is never posted (`check-body` exit 1). This includes `Pass timeboxed: 0`. `check-body` is unchanged byte for byte.

Verified by:
- `git diff origin/main -- scripts/review/pass-budget.sh` is empty;
- a new bats row in `tests/scripts/pass-budget.bats`: `Pass timeboxed: 0 probe(s) not completed`, `Pass timeboxed does not apply` and `0 probes timeboxed` each give exit 1;
- the existing check-body rows all still pass.

### Invariant coverage

| Arm | Expected | Test row | Mutation that turns it red |
|---|---|---|---|
| n≥1 timebox line | check-body exit 1 | existing "refuses a timeboxed body" | drop `timebox` match in perl |
| n==0 timebox line | check-body exit 1 (unchanged) | NEW "still voids a zero-count timebox line" | exempt `: 0` in check-body (D1) |
| negated mention | check-body exit 1 (unchanged) | NEW same row, 2nd/3rd sample | exempt negation |
| prompt invites no zero line | each Pass budget paragraph has the "only when … one or more" guard and no bare template | NEW structure row in `tests/commands/structure.bats` | restore old sentence in one paragraph |
| adapters in sync | generator --diff empty | existing adapter drift check + `generate-adapters.py --diff` | edit prompt without regen |

## Design Alternatives

Boundary cases (from the Invariant):

| # | Case |
|---|---|
| B1 | No probe cut → report contains no budget/deadline wording → posted |
| B2 | ≥1 probe cut → `Pass timeboxed: n …` line → void (unchanged) |
| B3 | Model still writes `Pass timeboxed: 0` → void (gate unchanged; the prompt makes this rarer, the gate does not relax) |
| B4 | Model writes a negated mention → void (unchanged) |
| B5 | Adapters match the prompt source |

### D1: check-body exempts n==0 and negated mentions
Invariant: as above — **fails**: it changes the parser so that `Pass timeboxed: 0` is postable. That weakens a gate path (`scripts/review/**`), which needs นุด's Telegram grant (the fast-ship constraint), and negation detection is an open-ended parser.
| B1 prompt unchanged, gate lets zero through | B2 unchanged | B3 posted (changes the invariant) | B4 needs a negation parser | B5 n/a |
Est. changed lines: ~60 · Files: pass-budget.sh, pass-budget.bats
Covers all boundary cases: no (B3/B4 change the invariant instead of holding it)
Channels trusted: reviewer body text (model output)

### D2: prompt-only guard, gate byte-identical
Invariant: as above — holds; check-body untouched.
| B1 new wording "write nothing about the budget" | B2 guarded line still required when n≥1 | B3 still void (new pin row) | B4 still void (new pin row) | B5 regenerate + drift check |
Est. changed lines: ~10 prompt + ~60 adapters (generated) + ~25 tests · Files: prompts/review-agents.md, adapters/* (generated), tests/scripts/pass-budget.bats, tests/commands/structure.bats
Covers all boundary cases: yes
Channels trusted: none (no parser change)

SELECTED: D2 — rule step 1 decided (D2 covers all boundary cases while keeping the Invariant; D1 changes it)
REJECTED: D1 — step 1: it makes B3/B4 postable. That is a gate weakening and needs a grant; not needed for the fix.

## Metadata

- Type: BUG_FIX · Complexity: LOW · Mode: fast-track
- Runner: bash/bats + python3
- Test: `bats tests/scripts/pass-budget.bats tests/commands/structure.bats tests/commands/l2-comments.bats`
- Full suite: `bats -r tests` (or the repo's CI command in `.github/workflows/*.yml`; read it)
- Build: `python3 scripts/generate-adapters.py` then `python3 scripts/generate-adapters.py --diff` (must be empty)
- Lint/Type check: n/a (markdown + bats)
- Tier: gate — touches the review prompt that drives a gate (`prompts/review-agents.md`), although the gate script is unchanged.

## Files to Change

| File | Action | Insert At |
|---|---|---|
| `prompts/review-agents.md` | UPDATE all `Pass budget:` paragraphs (`grep -n '^Pass budget:' prompts/review-agents.md`); also re-read line 815 for the same template cue | in place |
| `adapters/**` | REGENERATE via `scripts/generate-adapters.py` (never hand-edit) | — |
| `tests/scripts/pass-budget.bats` | ADD one row after "check-body refuses a timeboxed body: the pass is void" (~line 186) | after line 186 |
| `tests/commands/structure.bats` | ADD one row: every `Pass budget:` paragraph contains the guard phrase and none contains the old sentence `begin the Could not verify section with a line Pass timeboxed: <n>` without the guard | end of file |
| `CHANGELOG.md` | ADD an Unreleased entry (Fixed) | top Unreleased section |

## Tasks

1. **Baseline**: run the Test command and the full suite and record the pass/fail counts in the PR body.
2. **Prompt wording** (Edit tool, `replace_all` on the exact old sentence pair; never sed). Replace
   `When it prints PASS-TIMEBOXED, or the deadline has passed, stop probing, finish from what you have read, and begin the Could not verify section with a line Pass timeboxed: <n> probe(s) not completed: <names>. An unfinished probe is never a clean result. Do not write time-box, timebox or time box anywhere in your report except on the `Pass timeboxed:` line: the posting check treats any such word as a timeboxed pass and posts nothing (the `void` row of **Pass outcome**).`
   with
   `Only if at least one probe printed PASS-TIMEBOXED or was not started because the deadline had passed: stop probing, finish from what you have read, and begin the Could not verify section with a line Pass timeboxed: <n> probe(s) not completed: <names>, where n is 1 or more. An unfinished probe is never a clean result. If no probe was cut, the report says nothing about the pass budget or the deadline: no such line, no zero count, no sentence that it does not apply. The posting check voids any report that mentions it (the `void` row of **Pass outcome**).`
   GOTCHA: check that all 10 copies are byte-identical before the edit (`grep -c` the old sentence: expect 10, and expect 0 afterwards). If any copy differs, edit it on its own.
   VALIDATE: `grep -c 'where n is 1 or more' prompts/review-agents.md` → 10.
3. **Regenerate the adapters**: run `python3 scripts/generate-adapters.py`, then `--diff` must be empty. Check that each adapter now has the new sentence: `grep -c 'where n is 1 or more'` is 10 in each of the 6 files.
4. **Tests**: add the pass-budget.bats pin row (3 samples, each `status -eq 1`) and the structure.bats row. Run the Test command.
5. **CHANGELOG**: add the entry, then run the full suite.

## Threat model / Out of scope

- Inputs: the reviewer model writes the body (untrusted); `check-body` is the control and is unchanged.
- Out of scope: any change to `pass-budget.sh`, to the void/re-run allowance, or to how many re-dispatches are allowed. Neither stricter nor weaker.

## Baseline

- Callers of the changed text: `grep -rn 'Pass timeboxed' .` shows prompts/review-agents.md (10), 6 adapters (12 each), tests/commands/l2-comments.bats:922-960 (uses its own `timeboxed()` fixture with n=1, which is unaffected), and tests/scripts/pass-budget.bats.
- The implementer records the pass/fail counts before the change.

## Gate Compliance

Gate Compliance: N/A. Checked: no `packages/web` pages, no `/api` routes, no schema or entities, no flags or billing. The change is prompt wording plus regenerated adapters, and the gate script is unchanged.

## Docs Impact

CHANGELOG entry only. The docs/ pages that describe check-body behaviour stay accurate because the behaviour is unchanged.

## Acceptance Criteria

- AC1: `git diff origin/main -- scripts/review/pass-budget.sh` is empty.
- AC2: all `Pass budget:` paragraphs carry the guard, and the old sentence count is 0, in the prompt and in all 6 adapters.
- AC3: the new pin row shows that zero-count and negated lines are still voided.
- AC4: `generate-adapters.py --diff` is empty, and the full suite count is at least the baseline plus the new rows, with 0 failures.

## Confidence Score

9/10 (P2 G2 I2 V2 T1)
