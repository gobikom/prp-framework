# Implementation Report — #391 part A

**Plan:** `.prp-output/plans/pf-391a-negated-grep-scanner-20261214-0900.plan.md`  
**Branch:** `fix/pf-391a-negated-grep`  
**Status:** PARTIAL — stopped at Task 4/8 for a verification requirement that cannot pass as written.

## Blocker

The invariant and Task 4 explicitly require a real-tree scan count N ≥ 100. `git ls-tree` independently counts 47 eligible tracked files under `tests/` at `cc19f7c`; the working tree now contains 50 eligible files, including the excluded helper. The scanner scans **49 files**, and the remaining sweep and parity tasks add no files. Neither changing the floor nor broadening the walk is a descriptive correction. The real-tree test retains the required floor; the plan has not been archived. Proposed resolution: authorize a floor of 49 for the specified walk.

## Tasks and validation

| Task / check | Result |
|---|---|
| 1–2: helper and R1–R8 | RED confirmed before implementation; 8 passed, 0 failed after |
| 3: scanner and pre-sweep inventory | Exit 1: `scanned 49 files, 99 findings` |
| 4: S1–S18 | RED confirmed before implementation; 18 passed, 0 failed with `--filter '^S'` |
| 4: real-tree Bats test | Written, not run in the fixture validation; pre-sweep manual scan returns 1 |
| 5–7: sweep, Gemini dry-run, Objective P1–P5 | Not implemented; no converted suites to compare |
| 8: M1, M2, M3 | Not run; no observed mutation results |
| Static | `bash -n`, `python3 -I -m py_compile`, `git diff --check` passed |
| Coverage | Boundary rows exercised; numeric branch coverage not measured |
| Build / integration / docs | N/A for this test-only change |

All Bats invocations used `nice -n 10`, one suite at a time. No new failures in the unit subsets run; no baseline comparison of existing suites yet.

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

## Files and implementation notes

Created `tests/helpers/refute-match.bash` (+33), `tests/helpers/negated-grep-scan.py` (+156), `tests/scripts/refute-match.bats` (+76), and `tests/scripts/negated-grep-scan.bats` (+207). Reused the #390 helper's grep-status mapping without checking out its commit; used Python stdlib only. Scanner handling for nested quotes and arithmetic shifts was needed to parse the existing `structure.bats` and `interrogate-guard.bats`. No planned feature was cut; remaining tasks are pending the count decision.

## Next steps

1. Obtain authorization for the count threshold.
2. Continue the 99-site sweep, parity changes, mutations and serial per-suite validation.
3. Archive the plan after successful validation. No push, PR or comments from this worktree.
