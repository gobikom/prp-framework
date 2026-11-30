---
status: pending
issue: gobikom/agent-devops#1456 (PR-C2a; C2 is now split into C2a + C2b)
base: origin/main d1bd7afb4d0a512b40b7c71612fffabe4ffdd05a (C1b #295 merged)
mode: fast-track (design-first: security / parser-adjacent; Phase 4.1 run, 2 alternatives)
runner: bats 1.13.0 (tests/scripts/*.bats), python3 -I
tier: gate (scripts/**, tests/**; pr-risk-tier at the head decides and can only raise this)
author: psak (plan only; implementer = dev-claude-opus via /prp-core:prp-implement)
inputs: #295 R2 Mediums (guard-hook.py:361, :381-387, :332-336); parent C plan interrogate-c-runner-20261130.plan.md (C2 sections :87-235)
---

# PR-C2a: guard.log open hardening (and the C2 split)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

C1b (#295) blocks every caught signal, SIGALRM included, before the guard writes an allow line, so a signal can never turn a logged allow into a deny. Its R2 left two Mediums, carried here:

- **M1.** The block comes before `record()` opens the log. `log()` (guard-hook.py:324-336, main d1bd7af) opens it with `O_WRONLY|O_APPEND|O_CREAT` only. If `guard.log` is a FIFO with no reader, `open` blocks forever, and with SIGALRM blocked the 10 s bound is gone: the hook hangs until claude's hook timeout. If it is a symlink, the allow line goes wherever the link points. A directory or device is also accepted until the write. Under C2b, `$OUT/guard` is read-write inside the sandbox, so sandboxed code can plant any of these. The main() comment at :361 ("Bounds every step (a stalled log fsync, a slow read)") is no longer true for the allow path.
- **M2.** If `fsync` or `close` raises after the allow line was fully written, `log()` raises OSError, main() denies, and exit is 2. The log then holds an allow line for a call that was denied. F18 in validate.py reads that as a model call that never completed, so the run voids.

C2a opens and checks the log **before** the block, then writes after it. It is about 40 lines of product code plus tests.

**C2 split (recorded here).** C2b is the bwrap runner, as in interrogate-c-runner-20261130.plan.md §"Boundary cases — C2" (R1-R20), §"C2 runner spec" and tasks C2-T1..T3, with a hard stop of 600 lines. It branches from origin/main **after C2a merges**. One added requirement for C2b: `$OUT/guard` stays a directory (mode 700), and the runner pre-creates `$OUT/guard/guard.log` as an empty regular file with mode 0600 before the child starts (`: > "$OUT/guard/guard.log"; chmod 600`, then `test -f` and `! test -L`, else void "guard log not prepared").

## User Story

As the interrogate runner (and the reviewer who reads its verdict),
I want the guard to deny promptly when its log is anything but a regular file, and to never deny a call whose allow line it already wrote,
so that sandboxed code cannot hang the guard or redirect its log, and a valid run is never voided by a late fsync error.

## Problem / Solution

- Problem: once CAUGHT is blocked, the allow path can block forever (FIFO open) or follow a link, and a post-write fsync error flips a logged allow into a deny.
- Solution: open the log `O_WRONLY|O_APPEND|O_CREAT|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC` (mode 0600) and `fstat` it `S_ISREG` while signals and the alarm are still live; only then block CAUGHT and write. After a complete write the decision is allow, whatever `fsync`/`close` then do.

## Invariant

**Invariant:** once the guard has blocked CAUGHT, no step it then runs can wait on another process or follow a link. Specifically:
1. The log fd is opened with `O_WRONLY|O_APPEND|O_CREAT|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC`, mode 0600, and `fstat`-checked `S_ISREG` **before** the block.
2. A symlink, any non-regular file type, or any open/fstat error denies with matched `guard-log`, and no allow line is written.
3. After a **complete** write of the allow line, the decision is allow (exit 0). This holds even if `fsync` or `close` then fails; the failure is warned on stderr, never silent.
4. A short or failed write denies.
5. Deny records use the same open path, so a deny never blocks on the log either.

**Verified by:** rows L1-L10 below, one `@test` each in `tests/scripts/interrogate-guard.bats`. Each guard run is wrapped in `timeout 5`, so a hang fails as exit 124, never as a pass. Rows L1, L2 and L10 also assert elapsed time under 5 s.

## Design Alternatives (Phase 4.1, N=2)

### Boundary cases (task table; every design is judged against this)

| # | Input | Expect |
|---|---|---|
| L1 | `guard.log` is a FIFO with no reader; an allowed Bash call (`ls -la`) | exit 2 within 5 s, deny JSON, matched `guard-log` (open gives ENXIO) |
| L2 | FIFO with a reader (`cat fifo > out &`); allowed `ls -la` | exit 2, matched `guard-log`, reason names "not a regular file"; `out` is empty (nothing written to the FIFO) |
| L3 | `guard.log` is a symlink to a regular file `t`; allowed `ls -la` | exit 2, matched `guard-log`; `t` is unchanged (same bytes, checked by `cmp`) |
| L4 | `guard.log` is a directory | exit 2, matched `guard-log` |
| L5 | `guard.log` does not exist (parent exists) | exit 0; the file is created as a regular file with mode 0600 (`stat -c %a` = 600) and holds exactly one allow line |
| L6 | `guard.log` is an existing regular file (C1-13 regression) | exit 0, one allow line appended |
| L7 | `os.fsync` raises OSError after a complete write (in-process harness, below) | exit 0, empty stdout, the allow line is present, stderr contains `fsync` |
| L8 | `os.write` on the log fd returns fewer bytes than asked (in-process harness) | exit 2, matched `guard-log` |
| L9 | `guard.log` is `/dev/null` reached directly (a char device, not a link) | exit 2, matched `guard-log` |
| L10 | deny path: FIFO log with no reader, denied command `rm x` | exit 2 within 5 s with the deny JSON (the deny still reaches claude; replaces the old AM "stalled guard log" row, see Task 3) |

### D1: open and check before the block, write after (SELECTED)

Invariant: as stated above, verbatim.

| Boundary case | Handled how | Test |
|---|---|---|
| L1 | `O_NONBLOCK` makes `open` on a reader-less FIFO fail with ENXIO before the block → OSError → deny guard-log | `C2a-L1` |
| L2 | open succeeds, `fstat` shows S_IFIFO → close, deny | `C2a-L2` |
| L3 | `O_NOFOLLOW` → ELOOP → deny; nothing written | `C2a-L3` |
| L4 | `O_WRONLY` on a directory → EISDIR → deny | `C2a-L4` |
| L5 | `O_CREAT`, mode 0600, then S_ISREG passes | `C2a-L5` |
| L6 | unchanged path | `C2a-L6` (C1-13 stays) |
| L7 | write completes → `fsync`/`close` in try/except OSError → warn, exit 0 | `C2a-L7` |
| L8 | `os.write(...) != len(data)` → deny | `C2a-L8` |
| L9 | `fstat` S_IFCHR → deny | `C2a-L9` |
| L10 | deny records go through the same `open_log()`; ENXIO → `warn`, then `deny(reason, matched)` → exit 2 | `C2a-L10` |

Est. changed lines: about 40 product + about 60 test = about 100 · Files: `scripts/review/interrogate/guard-hook.py`, `tests/scripts/interrogate-guard.bats`
Covers all boundary cases: yes
Channels trusted: none (the log path comes from the runner's env, PRP_INTERROGATE_GUARD_LOG; the file at that path is treated as hostile)

### D2: keep SIGALRM live during the allow write, append a retract line on alarm (REJECTED)

Invariant: as stated above, verbatim.

| Boundary case | Handled how | Test |
|---|---|---|
| L1 | the alarm fires during the blocked open → deny | yes |
| L2 | write to a FIFO with a reader succeeds → **allow logged into a FIFO** | no: violates (1)/(2) |
| L3 | the link is followed, the target is written → violates (2) | no |
| L7 | fsync error → the retract line is appended, then deny | no: violates (3) |
| others | as D1 | |

Est. changed lines: about 70 · Files: same two
Covers all boundary cases: no (missing: L2, L3, L7)
Channels trusted: the log file type (it must trust that the path is a regular file)

Also: a live SIGALRM after the allow write starts reopens the C1b R1 Important ("allow logged, then denied"), and the retract line is a second write that can itself stall.

**SELECTED: D1 — rule step 1 decided** (D1 covers all of L1-L10).
**REJECTED: D2 — fails rule step 1** (L2, L3, L7 are not covered); it would also lose on step 2 (it trusts the file type).

## Metadata

- Type: BUG_FIX (hardening) · Complexity: LOW-MEDIUM · Mode: fast-track
- Runner: bats + python3 -I (no package manager; there is no type check, lint or build step for these scripts)
- Test (targeted): `nice -n 19 timeout 900 bats -f 'C2a|C1-13|C1-14|C1b' tests/scripts/interrogate-guard.bats`
- Test (full file): `nice -n 19 timeout 1800 bats tests/scripts/interrogate-guard.bats` (CI runs every `*.bats`; locally run the full file only when the load is below 8)
- Syntax: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
- Tier: gate (scripts/**); hard stop **150** changed lines vs origin/main

## Files to Change

| File | Action | Insert at |
|---|---|---|
| `scripts/review/interrogate/guard-hook.py` | UPDATE | replace `log()` (:324-336) with `open_log()` + `write_record(fd, rec, durable)`; `record()` (:353-358) takes the open fd; `main()` (:360-389) opens before the block; the internal-error handler (:398-402) uses `open_log()` too; fix the comment at :361; header docstring line about the log (near :10-33) gains one sentence on the open rule |
| `tests/scripts/interrogate-guard.bats` | UPDATE | append rows `C2a-L1`..`C2a-L10` after `C1-14` (end of file); rewrite the `AM a stalled guard log still denies within the time bound` row (:218-222) as L10 |

## Integration Points

- `main()` order becomes: read and decide (alarm live) → if the tool is logged (`denied` or tool in Agent/Task/Bash): `fd = open_log()` inside `try`, OSError → `deny("guard log unwritable: %s" % e, matched or "guard-log")` → only for an allow: `pthread_sigmask(SIG_BLOCK, CAUGHT)` → `write_record(fd, rec, durable=False)` → return → `os._exit(0)`.
- The deny path keeps its current order (record, then `deny()`), but `record()` now opens through `open_log()`; a failed open warns and the deny still goes out (L10).
- C2b depends on L5's behaviour: the runner pre-creates the file, so the guard never needs `O_CREAT` in production, but it stays for direct use and the bats rows.

## NOT Building

- The bwrap runner, chela-adversary.sh, R1-R20 (C2b).
- Any change to validate.py (F18 semantics stay; this PR only stops producing the allow-then-deny log state).
- Protection against a kernel-blocked `write`/`fsync` on a regular file on a hung filesystem (already out of contract, guard-hook.py:43-44).
- Hiding guard.log from sandboxed code (C2b's mounts decide that; the log stays forgeable inside, residual already in the C plan's threat model).

## Tasks

1. **T1 — `open_log()` and `write_record()`** in guard-hook.py.
   - IMPLEMENT: `open_log()` reads `PRP_INTERROGATE_GUARD_LOG` (unset → `OSError("PRP_INTERROGATE_GUARD_LOG is unset")`, as today); `fd = os.open(path, os.O_WRONLY|os.O_APPEND|os.O_CREAT|os.O_NOFOLLOW|os.O_NONBLOCK|os.O_CLOEXEC, 0o600)`; `st = os.fstat(fd)`; if `not stat.S_ISREG(st.st_mode)`: `os.close(fd)` and raise `OSError("guard log is not a regular file")`. Return fd.
   - `write_record(fd, rec, durable)`: encode one JSON line; `n = os.write(fd, data)`; `n != len(data)` → close and raise `OSError("short write")`. Then `try: os.fsync(fd); os.close(fd)` / `except OSError as e:` → if `durable`, raise; else `warn("guard log fsync/close failed after a complete allow line: %s" % e)`. Deny records use `durable=True` (a deny is denied anyway); allow records use `durable=False`.
   - IMPORTS: add `import stat` next to `import signal` (:39-41).
   - GOTCHA: `O_NONBLOCK` has no effect on regular files, so leave it set; do not `fcntl` it off. Close the fd on every error path, before raising.
   - VALIDATE: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
2. **T2 — wire `main()`, `record()` and the internal-error handler.**
   - IMPLEMENT: `record(fd, tool, decision, matched, extra)` builds the rec as today and calls `write_record(fd, rec, durable=(decision == "deny"))`. In `main()`, for a logged decision: `try: fd = open_log()` / `except OSError as e: deny("guard log unwritable: %s" % e, matched or "guard-log")` **before** the `pthread_sigmask` line; keep the existing `try/except OSError → deny` around the write for the short-write case. The malformed-payload branch and the internal-error handler call `open_log()` and `write_record(..., durable=True)` inside their existing `try` blocks. Rewrite the :361 comment to: "Bounds every step before the allow block (the read, the decision, the log open); after the block only a write to a checked regular file remains."
   - MIRROR: the current `try/except OSError → deny(..., matched or "guard-log")` at :384-387.
   - GOTCHA: a deny inside the blocked section is still fine: `deny()` sets SIG_IGN and calls `os._exit(2)`; it never waits on a signal.
   - VALIDATE: `nice -n 19 timeout 900 bats -f 'C1-13|C1-14|C1b|G1 ' tests/scripts/interrogate-guard.bats`
3. **T3 — tests L1-L10.**
   - IMPLEMENT: one `@test 'C2a-Ln …'` per row of the boundary table, each guard run as `timeout 5` (wrap `g`/`payload` in a local helper `gt() { … timeout 5 python3 -I "$GUARD" … }` or add `timeout 5` inside a copy of `payload`). L7 and L8 use the in-process harness already used by `C1b-6` (it loads guard-hook.py with importlib and replaces a function before `g.main()`): for L7 replace `g.os.fsync` with a function that raises `OSError("injected")`; for L8 wrap `g.os.write` so it returns `len(data) - 1` when the fd is not 1 or 2. No product test hook and no env var. L2 starts the reader as `cat "$F" > "$BATS_TEST_TMPDIR/out" & rp=$!`, kills it by PID after the run. L10 replaces the old AM row: it now asserts a prompt deny (exit 2 within 5 s, deny JSON on stdout) instead of `guard took too long`.
   - MIRROR: `C1-14` (`denied_as guard-log`), `C1-13` (`last '…'`), `C1b-6` (in-process harness).
   - GOTCHA: never use `pkill`; kill the reader by its PID. Assert elapsed time with `SECONDS`.
   - VALIDATE: `nice -n 19 timeout 900 bats -f 'C2a|C1-13|C1-14|C1b|stalled' tests/scripts/interrogate-guard.bats`
4. **T4 — size and PR.** `git diff --shortstat origin/main...HEAD` ≤ 150 (else STOP and report). The PR body carries the Invariant + Verified-by lines, this plan's path, the #295 R2 links for M1/M2, the C2 split note, and "ก ทั้งคู่" with follow-up agent-devops#1463. Label `ci-change` if pr-risk-tier says so. Then R1 `/prp-core:prp-review-agents <N> --l2-comments` full diff, in parallel with CI; clean → the L2 recipe → merger → `[DELEGATE-DONE]`. Cap 2; the same family in R2 → `[DELEGATE-ESCALATE]`; never R3.

## Testing Strategy

The ten boundary rows are the unit tests. Every hang-prone row runs under `timeout 5`, so the failure mode the PR fixes (a hang) shows up as a failed test, never as a slow pass. The existing C1-13, C1-14 and C1b rows are the regression set.

## Validation Commands

1. Static: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
2. Unit (targeted): `nice -n 19 timeout 900 bats -f 'C2a|C1-13|C1-14|C1b|stalled' tests/scripts/interrogate-guard.bats`
3. Full suite: CI (`.github/workflows/ci.yml` runs every `tests/scripts/*.bats`); locally `nice -n 19 timeout 1800 bats tests/scripts/interrogate-guard.bats` only at load < 8
4. Database: N/A (none)
5. Browser: N/A (no UI)
6. Manual: none; C2b's live smoke (C2-T3) exercises the real hook

## Docs Impact

N/A. Checked: guard-hook.py's own header is the only doc of the log rule and is updated in T2; there are no `packages/docs/`, no README section for the guard yet (it lands with PR-D), and no user-facing command changes.

## Gate Compliance

N/A, with reasons: no `packages/web` pages, no `/api` routes, no schema or entities, no feature flags or billing, no deploy target (repo scripts only). The version bump, M8 and post-ship happen at the release after PR-D. Vera: N/A (nothing user-facing; interrogate output is advisory and never posted, ops#144). E2E: N/A (bats is the test surface).

## Threat model / Out of scope

- Who controls which inputs: the runner sets `PRP_INTERROGATE_GUARD_LOG`; under C2b, code inside the sandbox controls the **file** at that path (`$OUT/guard` is read-write inside) and can replace it with a FIFO, symlink, directory or device between runs or between hook calls. The model controls the payload on stdin.
- Out of scope: a hung filesystem that blocks `write`/`fsync` on a regular file in the kernel (stated at guard-hook.py:43-44); a race where the file is swapped between `open` and `fstat` cannot matter, because both act on the same fd.

## Baseline

- Callers of `log()`: `record()` (:358), the malformed-payload branch via `record()` (:371-376), and the internal-error handler (:398-402). No other file imports guard-hook.py; only `interrogate-guard.bats` runs it.
- Tests that touch the log path: `C1-13`, `C1-14`, `C1b-6` (in-process), `AM a stalled guard log still denies within the time bound` (:218-222, rewritten as L10), and the `/dev/full` stdout row near :140.
- Full-suite baseline: the C1b #295 CI at merge head 27a1b3e was green; a local full run is not repeated here because of host load (loadavg ~24 at planning time).

## Acceptance Criteria

- All ten rows L1-L10 pass, each under `timeout 5`.
- C1-13, C1-14 and every C1b row still pass.
- No allow line is ever followed by a deny exit for the same call (L7).
- Changed lines ≤ 150 vs origin/main.
- CI green at the merge head; one clean `--l2-comments` round at the head; merger-bot APPROVED at the head.

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| The L2 reader process outlives the test | low | a stray `cat` | kill by the captured PID in the test; never `pkill` |
| The in-process monkeypatch of `os.write` also hits stdout | medium | a false L8 result | patch only for fds other than 1 and 2 |
| Host load makes `timeout 5` flaky | medium | a red local run | the timeout guards only the hang rows; CI runners are not loaded; on a local flake, re-run the single row once |

## Confidence

8/10 (Patterns 2, Gotchas 2, Integration 2, Validation 1, Testing 1). The design is small and every boundary row has a direct mechanism. The remaining risk is test timing under host load.
