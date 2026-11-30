---
status: pending
issue: gobikom/agent-devops#1456 (PR-C2b; the last PR before PR-D)
base: origin/main 3983aea376febde0e95fb9294c4cd2a53e7d55ed (C2a #296 merged)
mode: fast-track delta plan (design already decided in the parent plan, Phase 4.1 N=3 there: D2 bwrap SELECTED)
runner: bats 1.13.0 (tests/scripts/*.bats), python3 -I, bash
tier: gate (scripts/**, tests/**; pr-risk-tier at the head decides and can only raise this)
author: psak (plan only; implementer = dev-claude-opus via /prp-core:prp-implement)
parent: interrogate-c-runner-20261130.plan.md (same directory). It is BINDING for every C2 item; this file adds only the deltas below.
---

# PR-C2b: the bwrap runner (run.sh + chela-adversary.sh) plus four carried guard.log Mediums

> Plans are written by the orchestrator (psak). Implementers run `/prp-core:prp-implement <this plan>`; read the parent plan sections named below first.

## Summary

This builds the interrogate runner as specified in the parent plan, with no design change:
- §"Boundary cases — C2" (rows R1-R20);
- §"Design Alternatives" (D2 bwrap, selected);
- §"Threat model" and the residuals r1-r6;
- §"C2 runner spec" (steps 1-7);
- tasks C2-T1, C2-T2, C2-T3.

The parent's step 6 and step 7 cite the advisory plan's T10/T11 (`interrogate-advisory-pre-r1-20261129-1905.plan.md` :377 and :393). Read those for the usage text and the step order.

It also closes four Mediums carried from #296 R1 (psak decision, 2026-12-01: all four go into C2b, no separate issue), as rows C2b-M1..M4.

Neither `scripts/review/interrogate/run.sh` nor `chela-adversary.sh` exists on main yet; both are CREATE. On main, the directory holds the guard, validate.py, select.sh and timing.sh. CI already installs bubblewrap (`.github/workflows/ci.yml:52-57`).

## Invariant

**Invariant:** the interrogate child (claude, its adversaries, chela, and every process they start) cannot read or write any host path except the mounts listed in the parent's runner spec step 3. Every way the runner fails ends in exactly one final `INTERROGATE:` line: `skipped`, `void — <reason>` or `done — verdict=…`. The guard log the runner hands to the child is a fresh regular file with one link, inside a directory the runner created (not a link), so no file outside `$OUT/guard` can receive guard lines.

**Verified by:** rows R1-R20 (parent) and C2b-M1..M4 (below), one `@test` each in `tests/scripts/interrogate-run.bats` and `tests/scripts/interrogate-guard.bats`, plus the C2-T3 live smoke evidence in the PR body.

## Delta 1: guard.log preparation in run.sh (C2a carried requirement + M2)

- The runner creates `$OUT/guard` itself: `mkdir -m 700 "$OUT/guard"`. It must not pre-exist; R4 already refuses a non-empty `--out`. Then it checks `[ -d "$OUT/guard" ] && [ ! -L "$OUT/guard" ]`.
- It canonicalises `$OUT` once with `realpath -e`, and uses only that path from then on. This means a symlinked parent cannot redirect `$OUT/guard`, which closes M2.
- It pre-creates the log with `: > "$OUT/guard/guard.log"; chmod 600 "$OUT/guard/guard.log"`, then checks `test -f`, `! test -L` and a link count of 1 (`[ "$(stat -c %h "$OUT/guard/guard.log")" = 1 ]`). If any check fails: `void — guard log not prepared`.
- It exports `PRP_INTERROGATE_GUARD_LOG` as that canonical path inside the sandbox (whitelist, parent step 4).

## Delta 2: guard-hook.py fixes (M1, M3), about 12 lines

- **M1 hard link:** in `open_log()` (guard-hook.py:327-341 on 3983aea), after the S_ISREG check, also raise `OSError("guard log has more than one link")` when `st.st_nlink != 1`. Keep one `os.fstat` call and reuse its result for both checks.
- **M3 the deny reason is lost when the log open fails:** in `main()` (:409-417), when `denied` is set and the log open or write raises OSError, call `deny("%s; guard log unwritable: %s" % (reason, e), matched)`. That keeps the original reason and matched token, and the log failure is appended. An allow whose log fails still denies as `guard log unwritable: …` with `matched or "guard-log"`, as today.
- Update the `open_log()` docstring: "a link, a hard link, a reader-less FIFO or a directory…".

## Delta 3: torn guard line (M4), with no guard code change

A short write already denies (C2a L8). A torn line leaves a partial JSON line in guard.log, and validate.py's `read_guard` (:252-277) reports it through `reasons.line(...)`. **Decision:** this fails closed (the run voids). It needs no guard change, only a regression row that proves it, and one line in the run.sh header residuals: "a torn guard.log line voids the run (fail closed)".

## Boundary cases (delta rows, in addition to parent R1-R20)

| # | Case | Expect | File |
|---|---|---|---|
| C2b-M1 | guard.log is a hard link to a regular file `t` (`ln t guard.log`); allowed `ls -la` | exit 2 within 5 s, matched `guard-log`, reason names "more than one link"; `t` unchanged (`cmp`) | interrogate-guard.bats |
| C2b-M2 | `--out` is a path whose parent is a symlink to another directory D | happy path (stubbed) completes; the `PRP_INTERROGATE_GUARD_LOG` value recorded by the claude stub in `$S/.probe/env` equals `$(realpath -e --out)/guard/guard.log` (the canonical path, never the link spelling) | interrogate-run.bats |
| C2b-M2b | `$OUT/guard` is planted as a symlink before the run (via a test-only path that bypasses R4: create `--out` empty, then the test env `PRP_INTERROGATE_RUN_TEST_PLANT_GUARD=1` makes the runner plant `ln -s /tmp/x "$OUT/guard"` right before its own mkdir) | `void — guard log not prepared` (the mkdir fails or the `! -L` check fails), nothing started | interrogate-run.bats |
| C2b-M3 | a denied command (`rm x`) with an unwritable guard log (a missing directory) | exit 2; the deny JSON reason contains the original deny reason AND `guard log unwritable`; matched is the original token (`rm`), not `guard-log` | interrogate-guard.bats |
| C2b-M3b | an allowed command (`ls -la`) with an unwritable guard log | unchanged: `denied_as guard-log` (C1-14 regression) | interrogate-guard.bats (existing C1-14) |
| C2b-M4 | validate.py on an out dir whose guard.log ends with a torn line (`{"t": "x", "tool": "Ba`) after one valid allow line | verdict void; a reason names guard.log and that line number | interrogate-validate.bats |

If the test hook in C2b-M2b costs more than about 10 lines, drop that row. Instead, assert C2b-M2b inside R4's test, which refuses a pre-existing `$OUT/guard`. Record the choice in the PR body.

## Files to Change

| File | Action | Notes |
|---|---|---|
| `scripts/review/interrogate/run.sh` | CREATE | parent runner spec steps 1-7 + Delta 1; header: usage, r1-r6, the M4 line, the runner-row veto note |
| `scripts/review/interrogate/chela-adversary.sh` | CREATE | parent step 6 (and advisory T10) |
| `scripts/review/interrogate/guard-hook.py` | UPDATE | Delta 2 (`open_log`, `main` deny branch) |
| `tests/scripts/interrogate-run.bats` | CREATE | R1-R20, C2b-M2, C2b-M2b |
| `tests/scripts/fixtures/interrogate/claude`, `.../chela` | CREATE | parent stub spec |
| `tests/scripts/interrogate-guard.bats` | UPDATE | C2b-M1, C2b-M3 (each guard run under `timeout -k 1 5`, as C2a) |
| `tests/scripts/interrogate-validate.bats` | UPDATE | C2b-M4 |

## Tasks

1. **T0 branch:** `git worktree add -b feat/interrogate-c2b ../prp-framework-wt-interrogate-c2b origin/main`.
2. **T1 guard deltas (Delta 2) + C2b-M1, C2b-M3.** VALIDATE: `nice -n 19 timeout 900 bats -f 'C2b|C2a|C1-13|C1-14' tests/scripts/interrogate-guard.bats`.
3. **T2 C2b-M4 row.** VALIDATE: `nice -n 19 timeout 900 bats -f 'C2b' tests/scripts/interrogate-validate.bats`.
4. **T3 = parent C2-T1:** run.sh, `sandbox_args`, Delta 1, stubs. VALIDATE: `bash -n scripts/review/interrogate/run.sh`, then `nice -n 19 timeout 1800 bats tests/scripts/interrogate-run.bats` (R1-R15, R19, R20, C2b-M2, C2b-M2b).
5. **T4 = parent C2-T2:** chela-adversary.sh. VALIDATE: `bash -n` + R16-R18.
6. **T5 = parent C2-T3, the live smoke.** This is a STOP-AND-REPORT point. If `--settings` hooks do not fire under `--setting-sources ""`, stop and send `[DELEGATE-BLOCKED] phase=impl reason=hooks-not-loaded`, with the evidence. Do not work around it.
7. **T6 size and PR:** `git diff --shortstat origin/main...HEAD` ≤ **600**, generated files excluded; over that → STOP and report. The PR body carries:
   - the Invariant and Verified-by lines;
   - this plan's path and the parent plan's path;
   - the C2-T3 smoke evidence;
   - the residuals r1-r6;
   - "ก ทั้งคู่", with follow-up agent-devops#1463;
   - #296 R1 links for M1-M4.

   Then R1 `/prp-core:prp-review-agents <N> --l2-comments` full diff, in parallel with CI. Clean → the L2 recipe → merger → `[DELEGATE-DONE]`. Cap 2. The same family in R2 → `[DELEGATE-ESCALATE]`. Never R3.

## Gate Compliance

As in the parent §"Gate Compliance":
- E2E: N/A (a CLI script library; bats is the test surface).
- Vera: N/A (nothing user-facing, and the output is never posted, ops#144).
- Docs: the run.sh header; the user docs come with PR-D.
- Deploy: none.

The version bump and M8 happen at the release after PR-D.

## NOT Building

- PR-D: brief.md, the `prp-review-agents --interrogate` wiring, the README.
- Network isolation (r6, agent-devops#1463).
- Per-run credential tokens.
- Changes to `scripts/review/sandbox.sh`.

## Risks

| Risk | Mitigation |
|---|---|
| `--settings` hooks do not load under `--setting-sources ""` | T5 stop-and-report (the parent's 7/10 confidence driver) |
| The bwrap rows are flaky under host load (loadavg 24-42 on 2026-11-30) | run the full run.bats once, under nice + timeout; CI is the binding run |
| Size creeps past 600 | Delta 2 is about 12 lines and the delta rows about 40; if run.sh grows, cut C2b-M2b first (see its note), then report |

## Confidence

7/10, unchanged from the parent. The deltas are small and each has a direct row; the open item is still the hook loading measured in T5.
