---
status: pending
runner: bats + python3
mode: fast-track
---
# PR-C1b: interrogate guard, signal coverage derived from the kernel's set (re-plan of #294)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

Issue: gobikom/agent-devops#1456 · Parent plan: `interrogate-c-runner-20261130.plan.md` (C1) · Replaces: gobikom/prp-framework#294 (closed at cap).

## Summary

#294 (C1 guard hardening, head 72fd54f) hit the review cap on one defect family, **signal coverage**:
- R1 Medium: SIGQUIT/USR1/USR2 also kill the guard. This was fixed by adding the three names to the hand-written `CATCH` tuple (`guard-hook.py:56`).
- R2 silent-failure High: other catchable signals still end the guard with exit 128+n. Examples are SIGPIPE, SIGXCPU, SIGVTALRM, SIGPROF, SIGSYS and the RT signals. For a PreToolUse hook, an exit other than 2 is a non-blocking error, so the tool call proceeds: **fail-open**. SIGTSTP, SIGTTIN and SIGTTOU stop the guard instead.

Appending names to a list is the patch pattern that has now failed twice. C1b carries #294's diff unchanged (d5b3c87 + 72fd54f). It then replaces the hand list with a set derived mechanically from `signal.valid_signals()` minus an explicit, justified exclusion set, and uses that set at all three sites.

## User Story

As the interrogate runner, I want the guard hook to deny on every signal it can catch, so that a signal sent to the guard can never turn a deny-by-default hook into an allow.

## Problem / Solution

- **Problem:** `CATCH` (`guard-hook.py:56`) names 6 signals; Linux delivers 62 valid signals. Each uncaught, default-terminate signal is a fail-open path.
- **Solution:** compute `CAUGHT = frozenset(signal.valid_signals()) - EXCLUDED`, where `EXCLUDED` is a short named tuple with one reason per member. Install the deny handler, the SIG_IGN loop in `deny()` and the post-allow `pthread_sigmask` block from `CAUGHT`. That makes three uses of one value.

## Invariant

**Invariant:** the guard process never ends or stops because of a catchable signal without first writing a deny and exiting 2. The only signals outside this are:
- SIGKILL and SIGSTOP: they can't be caught, and C2's PID/UID isolation carries them;
- the non-terminating set {SIGCHLD, SIGWINCH, SIGURG, SIGCONT}: their default action neither ends nor stops the process, so the guard carries on to its normal verdict.

Once an allow is logged, no signal can turn it into a deny or a kill; every signal in CAUGHT stays blocked until exit.

**Verified by:**
- **(V1)** `tests/scripts/interrogate-guard.bats` row C1b-1. It enumerates signals 1–31 with `kill -l`, independently of the guard's code, removes the six exclusions, and requires every remaining signal to give exit 2 plus a deny JSON. SIGALRM is in the loop; its deny reports `matched: timeout`.
- **(V2)** row C1b-2 does the same for SIGRTMIN and SIGRTMAX, taken from `kill -l` (e.g. `RTMIN`, `RTMAX`).
- **(V3)** row C1b-3: SIGTSTP gives a deny with exit 2, and the guard does not stop.
- **(V4)** row C1b-4: SIGWINCH and SIGCHLD are sent while the guard is blocked on stdin. A valid `ls` Bash payload is then written, and the guard exits 0 as an allow, with the allow logged.
- **(V5)** row C1b-5, a python unit row. It imports the guard with importlib and asserts:
  - `CAUGHT == valid_signals() - {KILL, STOP, CHLD, WINCH, URG, CONT}`;
  - the source contains no other literal signal tuple: `grep -c 'signal.SIG[A-Z]*, signal.SIG'` == 0;
  - `deny()` and the mask both reference `CAUGHT`. A grep on `CAUGHT` at the two sites is acceptable here, because V1–V4 cover the behaviour.
- **(V6)** C1-8 and C1-9 from #294 stay green: TERM, HUP, INT and QUIT.

## Design Alternatives

Boundary cases (derived from the Invariant):

| # | Boundary case | Expected |
|---|---------------|----------|
| B1 | each standard signal 1–31 not in EXCLUDED, sent while blocked on stdin | exit 2, deny JSON |
| B2 | SIGRTMIN, SIGRTMAX | exit 2, deny JSON |
| B3 | SIGTSTP (default action: stop) | exit 2, not stopped |
| B4 | SIGWINCH / SIGCHLD (excluded) | guard continues; the valid payload is allowed, exit 0 |
| B5 | SIGALRM sent externally | exit 2, `matched: timeout` (its own handler) |
| B6 | a signal arriving after the allow is logged | still allow, exit 0 (blocked by the mask) |
| B7 | a second signal during deny() | exactly one deny JSON (SIG_IGN over CAUGHT) |
| B8 | a kernel with a different RT range | CAUGHT follows `valid_signals()`, with no constants |

### D1: derived set (`valid_signals() - EXCLUDED`)
Invariant: as above, verbatim.

| Boundary case | Handled how | Test |
|---|---|---|
| B1 | in CAUGHT → deny handler | C1b-1 |
| B2 | RT signals are in valid_signals() | C1b-2 |
| B3 | SIGTSTP is in CAUGHT → handler replaces the default stop | C1b-3 |
| B4 | excluded → default action (ignore/continue) | C1b-4 |
| B5 | SIGALRM keeps its own timeout handler, installed after the loop so it wins | C1b-1 (ALRM row) |
| B6 | `pthread_sigmask(SIG_BLOCK, CAUGHT)` after the allow is logged | C1b-5 (mask uses CAUGHT) + existing post-allow behaviour |
| B7 | `deny()` sets SIG_IGN over CAUGHT | C1b-5 + C1-8 single-JSON assertion |
| B8 | no constants | C1b-5 |

Est. changed lines: ~+20/-6 code, ~+45 tests · Files: guard-hook.py, interrogate-guard.bats
Covers all boundary cases: yes
Channels trusted: none (the kernel's signal table via `signal.valid_signals()`)

### D2: keep the hand list and add the missing names
Invariant: as above, verbatim.
B1/B2 are covered only for the names typed, and B8 is not covered. This is the patch pattern that failed twice.
Est. changed lines: ~+10 · Covers all boundary cases: **no** (missing: B8, and B2 on any kernel with a different RT range)
Channels trusted: none

SELECTED: D1 — rule step 1 decided
REJECTED: D2 — step 1: does not cover B8 (or B2 for a different RT range); it repeats the hand list that failed in #294 R1→R2

## Metadata

- Type: BUG_FIX (fail-open) · Complexity: LOW-MEDIUM · Systems: `scripts/review/interrogate/guard-hook.py`, `tests/scripts/interrogate-guard.bats`
- Runner: bats + python3 · Type Check: N/A (python, no checker configured) · Lint: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
- Test: `nice -n 19 timeout 1500 bats --filter 'C1' tests/scripts/interrogate-guard.bats` (full suite in CI) · Build: N/A
- Tier: gate (security guard) · Mode: fast-track
- Branch: `feat/interrogate-c1b` from **origin/main** (8bdd074 or later). Cherry-pick d5b3c87 and 72fd54f, then add one C1b commit.

## Files to Change

| File | Action | Insert At |
|------|--------|-----------|
| `scripts/review/interrogate/guard-hook.py` | UPDATE | `:56`: replace `CATCH = (...)` with `EXCLUDED` + `CAUGHT`; `:332` deny loop; `:353-355` handler install; `:380` mask; `:10` docstring line (lists only TERM/HUP/INT; R2 code-pass note) |
| `tests/scripts/interrogate-guard.bats` | UPDATE | the `sig_guard` helper `:284-302` (readiness waits for the bit of the signal sent); new rows C1b-1..5 after C1-9 `:346` |

## Integration Points

- `sig_guard` currently waits for `SigCgt & 0x4003` (TERM, HUP and INT bits). Make the readiness check signal-specific: compute the bit from `kill -l <NAME>` and wait for `(16#$m >> (n-1)) & 1`. Keep the TERM wait as well, so that the handler-install loop has finished.
- For B4 the helper needs a variant that writes a payload to fd 4 after the signal and before closing. Add an optional 2nd argument: a payload to write.

## Step-by-Step Tasks

1. **Branch.** ACTION: `git worktree add -b feat/interrogate-c1b ../prp-framework-wt-interrogate-c1b origin/main`, then `git cherry-pick d5b3c87 72fd54f`. VALIDATE: `git diff --stat origin/main` lists exactly the 4 files of #294.
2. **guard-hook.py.** IMPLEMENT:
   ```python
   # Default action neither ends nor stops the guard (CHLD/WINCH/URG ignore, CONT continues);
   # KILL/STOP cannot be caught (C2 keeps the guard out of reach of sandboxed code).
   EXCLUDED = frozenset((signal.SIGKILL, signal.SIGSTOP, signal.SIGCHLD, signal.SIGWINCH,
                         signal.SIGURG, signal.SIGCONT))
   CAUGHT = frozenset(signal.valid_signals()) - EXCLUDED
   ```
   - `deny()`: `for sig in CAUGHT: signal.signal(sig, signal.SIG_IGN)`. SIGALRM is in CAUGHT, so drop `+ (signal.SIGALRM,)`.
   - `main()`: install the deny handler for `CAUGHT - {SIGALRM}` first, then the SIGALRM timeout handler, then `alarm()`.
   - Mask after the allow is logged: `signal.pthread_sigmask(signal.SIG_BLOCK, CAUGHT)`.
   - Update the docstring at `:10`.

   GOTCHA:
   - `signal.signal()` on a valid but uncatchable number raises OSError. EXCLUDED removes KILL and STOP, so a raise here is a bug: let it surface through the existing top-level `except BaseException` → deny. Do not wrap it in try/except.
   - A genuine synchronous fault (SEGV/BUS/FPE/ILL raised by the interpreter itself) re-faults after Python's C-level handler returns. That is out of contract, like the kernel-blocked fsync already noted at `:42`. Say so in the comment; do not exclude those signals, because an externally sent `kill -SEGV` must deny.

   VALIDATE: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
3. **Tests C1b-1..5.** IMPLEMENT the rows per the Invariant's Verified-by. C1b-1 loops over `for n in $(seq 31)`: `name=$(kill -l $n)`, skip KILL/STOP/CHLD/WINCH/URG/CONT, then `sig_guard "$name"` and assert `[ "$status" -eq 2 ]` plus deny JSON. The matched value is `signal`, or `timeout` for ALRM. Collect failures and report all of them, rather than stopping at the first. C1b-2 does RTMIN and RTMAX. C1b-3 does TSTP; also assert `/proc/$pid/status` never showed `State: T`, or simply that the exit is 2 within the wait. C1b-4 does WINCH then CHLD with the `ls` payload → exit 0 and an allow logged. C1b-5 is the python row.
   VALIDATE: `nice -n 19 timeout 1500 bats --filter 'C1b' tests/scripts/interrogate-guard.bats`
4. **Size.** VALIDATE: `git diff --shortstat origin/main` must show ≤ 250 changed lines in total. Over 250 → STOP and report; do not trim the tests.
5. **PR.** The body carries:
   - the Invariant and Verified-by lines;
   - links to #294's R1/R2 records;
   - the "ก ทั้งคู่" decision (runner rows stay, r6 accepted, follow-up agent-devops#1463);
   - the carried-to-C2 items from #294 (SIGKILL/SIGSTOP isolation; pretty-format alias in a writable .git/config; forged guard log);
   - the PR-D note (pin `--setting-sources`);
   - this plan's path.

   Then run a fresh R1 with `/prp-core:prp-review-agents <N> --l2-comments` (full diff), in parallel with CI.

## NOT Building

- C2 isolation, so SIGKILL/SIGSTOP stay with C2.
- Any change to validate.py beyond #294's.
- A test hook inside the guard for timing a post-allow signal. B6 is verified structurally (C1b-5), and the existing mask is unchanged in kind.

## Threat model / Out of scope

- **Inputs:** the PR author controls the commands and payloads the interrogate model sends. Anything in the sandbox that can signal the guard's PID can send any catchable signal; C2 removes that reach.
- **Out of scope:**
  - a genuine interpreter fault;
  - a syscall blocked in the kernel;
  - SIGKILL/SIGSTOP (C2);
  - a host without `/proc` (the tests need it, and CI runners have it).

## Baseline

- At 72fd54f: C1-1..C1-14 pass locally (dev report, 2026-11-30) and CI is green at 72fd54f (dev report; psak re-checks at the new head).
- `CATCH` callers: `grep -n CATCH scripts/review/interrogate/guard-hook.py` → `:56` def, `:332` deny loop, `:354` install, `:380` mask. These are the only uses.

## Gate Compliance

N/A for the new_feature items. This is an internal CI review tool, and the change has:
- no `packages/web` pages;
- no API routes;
- no schema, entities, flags or billing;
- no user-facing docs, since README wiring is PR-D.

Post-ship: the version bump is deferred to the #1456 release.

## Docs Impact

N/A — the guard header docstring is updated in the PR itself. User-facing docs for interrogate land in PR-D.

## Validation Commands

1. Static: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
2. Unit: `nice -n 19 timeout 1500 bats --filter 'C1b|C1-8|C1-9' tests/scripts/interrogate-guard.bats`
3. Full suite: CI on the PR head (all check-runs, filter=all, green)
4. Database: N/A · 5. Browser: N/A
6. Manual: `git diff --shortstat origin/main` ≤ 250

## Acceptance Criteria

- AC1: every non-excluded signal 1–31, plus RTMIN and RTMAX, gives a deny with exit 2 (C1b-1, C1b-2).
- AC2: TSTP denies and does not stop (C1b-3).
- AC3: excluded signals don't change the verdict (C1b-4).
- AC4: there is no hand-written signal list, and one CAUGHT is used at all three sites (C1b-5).
- AC5: #294's rows are still green; CI is green at the head; ≤ 250 changed lines.

## Risks

- Per-signal guard spawns make the suite slow at high load → CI runs the full suite; locally only the C1b filter runs.
- Python ignores SIGPIPE and SIGXFSZ at startup. CAUGHT overrides that with the deny handler, which is intended: deny's own write handles EPIPE through the existing `except`.

## Confidence Score

8/10 (Patterns 2 + Gotchas 2 + Integration 2 + Validation 1 + Testing 1)
