# Implementation Report — #391 part A

- **Plan:** `.prp-output/plans/completed/pf-391a-negated-grep-scanner-20261214-0900.plan.md`
- **Branch:** `fix/pf-391a-negated-grep`
- **Date:** 2026-12-14
- **Status:** COMPLETE — Tasks 4–8, with serial validation scoped to converted suites and targeted matrix checks.

## Summary

Issue `gobikom/prp-framework#391`, part A only. Replaced the 99 scanner-reported negated assertions with a helper that succeeds only on grep status 1. The scanner remains in the normal Bats tree. Parity also validates the Gemini dry-run list's presence, count, adapter text and uniqueness, and checks that the Claude Code plan contains a complete, non-blank process block without an Objective heading.

## Tasks and validation

| Task / check | Result |
|---|---|
| 1–2: helper and R1–R8 | Existing Tasks 1–2 retained; final run 8 passed |
| 3: scanner and pre-sweep inventory | Existing scanner retained; replay from `517c830` exited 1: `scanned 49 files, 99 findings` |
| 4: S1–S18 and dynamic real-tree count | RED: 18 fixtures passed, only the real-tree test failed before sweep. GREEN: all 19 passed after sweep. Independent `find` counted 50 files, minus the one excluded helper. |
| 5: sweep | All 99 reported sites converted across 14 suites; final scanner exit 0: `scanned 49 files, 0 findings` |
| 6: Gemini dry-run | Passed with the complete `parity.bats` run |
| 7: Objective P1–P5 | All five red before `process_block` existed, green in the complete parity suite |
| Static | Plan's `bash -n`, `python3 -I -m py_compile`, and `git diff --check` passed |
| Type check / build / integration / docs | N/A (test-only Bash/Bats and Python stdlib); generic `prp-validate` returned `crash` on its unsupported type/lint checks, so the plan's explicit static commands were used |

## Assessment vs reality

Medium complexity as predicted. The amended dynamic count resolved the original Task 4 blocker. The 96-site prototype missed `review-clone-wiring.bats:233`, `generate-adapters.bats:868` and `macos-portability.bats:43`. The draft's 97-site/13-suite summary and several per-file estimates were descriptive only; the scanner was authoritative. The pre-change base has 47 eligible tracked files; the implementation has 50 eligible files, of which 49 are scanned.

## Authoritative pre-sweep inventory

Totals: **99** findings (79 negated, 20 run-status); **14** suites. The plan's 97/13 estimate is descriptive; its authority rule is unaffected. Compared with the prototype, additional hits are `review-clone-wiring.bats:233`, `generate-adapters.bats:868`, and `macos-portability.bats:43`.

| File | Sites |
|---|---:|
| `tests/adapters/parity.bats` | 26 |
| `tests/bench/review-rounds.bats` | 1 |
| `tests/commands/l2-comments.bats` | 1 |
| `tests/commands/review-agents-interrogate-retired.bats` | 3 |
| `tests/commands/review-clone-wiring.bats` | 4 |
| `tests/commands/structure.bats` | 25 |
| `tests/install/gitignore-exclude.bats` | 1 |
| `tests/install/install.bats` | 2 |
| `tests/run-all/state-file.bats` | 2 |
| `tests/scripts/gen-ai-context-sandbox.bats` | 27 |
| `tests/scripts/generate-adapters.bats` | 4 |
| `tests/scripts/interrogate-validate.bats` | 1 |
| `tests/scripts/macos-portability.bats` | 1 |
| `tests/scripts/verify-map.bats` | 1 |

## Boundary evidence

| Case | Test | Result |
|---|---|---|
| B1 statement negation | S1 | pass |
| B2 grep-last pipeline | S2 | pass |
| B3 non-grep-last pipeline | S3 | pass |
| B4 nonzero status comparisons | S4 | pass |
| B5 exact status | S5 | pass |
| B6 conditional exemption | S6 | pass |
| B7 quoted text | S7 | pass |
| B8 comments | S8 | pass |
| B9 heredocs | S9 | pass |
| B10 unterminated input | S10 | pass |
| B11 invalid UTF-8 | S11 | pass |
| B12 empty scan set | S12 | pass |
| B13 continuation | S13 | pass |
| B14 `run !` | S14 | pass |
| B15 statement separators | S15 | pass |
| B16 exact helper exclusion | S16 | pass |
| B17 grep spellings | S17 | pass |
| B18 pending reset | S18 | pass |

## Task 8: mutations and coverage

All mutations ran in scratch copies, one Bats suite at a time with `nice -n 10`; the implementation files were not mutated.

| Mutation | Observed RED (Bats exit 1) | Evidence |
|---|---|---|
| M1: reintroduce `! grep -q x "$f"` in the bench suite | `negated-grep-scan: tests/ has no negated grep assertion` | `tests/bench/review-rounds.bats:193: negated`; `scanned 49 files, 1 findings` |
| M2: return 0 on grep status 2 | `R3: a missing file fails with a scan error`; `R4: a bad regex fails with a scan error` | Both failed the expected helper status 1 check |
| M3: remove the exact `</process>` line from the adapter copy | `P2: process block rejects a missing closing tag` | P2's check of the original copy failed with `expected exactly one </process> line` before it even made the missing-tag fixture |

Coverage.py 7.13.4 measured the scanner with the 18 fixtures and real-tree test in an isolated copy: **66/68 branches (97.1%)**, 133/134 statements (99.3%). The unvisited arcs are the EOF buffered-line fallback and module import instead of CLI entry. For the shell helper, R1–R8 exercise all explicit decisions by inspection (supported option, `--`, unsupported option, pattern, missing pattern, and grep status 0/1/error); no Bash branch-coverage tool was installed.

## Per-suite results

All converted suites and both new suites were run individually with Bats 1.13.0 (`nice -n 10`). No recursive all-tree run was started, per implementer brief.

| Suite under `tests/` | Pass | Fail | Skip |
|---|---:|---:|---:|
| `adapters/parity.bats` | 108 | 0 | 0 |
| `bench/review-rounds.bats` | 78 | 0 | 0 |
| `commands/l2-comments.bats` | 152 | 1 | 0 |
| `commands/review-agents-interrogate-retired.bats` | 9 | 0 | 0 |
| `commands/review-clone-wiring.bats` | 14 | 0 | 0 |
| `commands/structure.bats` | 154 | 0 | 0 |
| `install/gitignore-exclude.bats` | 31 | 0 | 0 |
| `install/install.bats` | 31 | 0 | 0 |
| `run-all/state-file.bats` | 24 | 0 | 0 |
| `scripts/gen-ai-context-sandbox.bats` | 62 | 0 | 0 |
| `scripts/generate-adapters.bats` | 59 | 0 | 0 |
| `scripts/interrogate-validate.bats` | 48 | 0 | 0 |
| `scripts/macos-portability.bats` | 8 | 0 | 0 |
| `scripts/negated-grep-scan.bats` | 19 | 0 | 0 |
| `scripts/refute-match.bats` | 8 | 0 | 0 |
| `scripts/verify-map.bats` | 36 | 0 | 0 |

The only failure in the final converted-suite runs was the baseline `l2-comments.bats` test `P2-1: 2.0a forces full when git diff --numstat fails; a working numstat still gives delta (#229 a)`. The other seven baseline failures are matrix wrapper tests named `l2-comments.bats passes in full against …` (prompts, Antigravity, Claude Code, Codex, Gemini, OpenCode, and Thclaws). The unchanged matrix's two structural tests passed (2/0) and the changed `P2-9` test passed for all seven adapter inputs (7/0), each in a separate run. The seven full wrapper rows were not rerun; their historical failures are not included in the table.

The first installer-exclude run (28/2/1) used a sandbox temp directory inside the worktree. X18 and X22b failed before the converted assertions, and X21 skipped because it found an ancestor repo; pristine `cc19f7c` reproduced those same outcomes. Setting `TMPDIR=/var/tmp` gave 31/0/0 on the implementation. The first L2 attempt was stopped after fixture setup failed to find a Git identity in the isolated HOME; the final run used an explicit test-only identity and a temp directory outside the repo. No change to test logic or baseline exceptions was needed.

## Files and implementation notes

The four new files are `tests/helpers/refute-match.bash` (+33), `tests/helpers/negated-grep-scan.py` (+156), `tests/scripts/refute-match.bats` (+76), and `tests/scripts/negated-grep-scan.bats` (+209). The 14 updated suites and their site counts are listed above. No product code, workflows or user-facing docs changed.

- **Reused:** the #390 helper's grep-status mapping (reference read with `git show`, not checked out), Python stdlib, the existing root resolution and Bats helper loading, and the parity suite's `yml_cmd_count`.
- **Cut:** no planned task or fixture was cut; no extra runtime dependencies or scanner rules were added.
- **Review observations:** the scanner does not classify negation of a compound subshell (e.g. `! (cd … && grep …)` in `review-agents-interrogate-retired.bats`) as N1: the negated pipeline's command is the subshell, not grep. Separately, the prescribed `refute_match -v gemini` checks the entire dry-run row; a checkout path containing `gemini` could mask a wrong adapter component. Both are follow-ups outside the binding sweep/Task 6 algorithm rather than changes to the plan's scanner grammar or required check.
- **Review/PR split:** the test-only diff is 825 changed lines (+686/−139), above the plan's 800-line guideline; the scanner and its fixtures remain separately identifiable in local history. The orchestrator owns the PR split and official review; no publication was performed here.

## Positive-form follow-up for the PR body

There are four pre-sweep textual `if grep` hits, but only three are executable assertions. None is in N1/N2. Baseline locations (`cc19f7c`):

| File:line | Shape |
|---|---|
| `tests/commands/review-rounds.bats:182` | Comment describing the old `if grep -q` shape; not an assertion |
| `tests/scripts/generate-adapters.bats:353` | `if grep -q 'Traceback' …` |
| `tests/scripts/generate-adapters.bats:463` | `if grep -rqF 'command: [plan' …` |
| `tests/scripts/generate-adapters.bats:471` | `if grep -rqF 'adapter: claude-code' …` |

## Next steps

Orchestrator: use this report for the PR body, run the official head review, and track the positive-form follow-up. No push, PR, comments or issue closure from this worktree.
