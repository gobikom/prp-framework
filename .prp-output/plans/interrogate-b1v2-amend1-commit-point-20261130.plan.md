---
status: pending
amends: interrogate-b1v2-timing-20261130.plan.md (PR gobikom/prp-framework#289)
reason: "#289 R1 silent-failure-hunter 0C/2I, one family: a post-commit failure still reaches exit 2 (issuecomment-7269793088, run 20261130T053336Z-d158d8c0 @3df872e)"
---

# Amendment 1: commit point (B1 v2, the one R1 fix commit)

> Written by psak (re-plan before the R1 fix, as the brief requires). The implementer applies it in the ONE R1 fix commit.

## Root cause

The plan's Invariant fixed what each exit code **means**, but not **who** produces the exit code after `os.replace`:
- any exception that is not an `OSError`, a failing `print` to stderr, or a signal can still leave python non-zero;
- the shell's `|| exit 2` then maps that to 2 while the new content is in place.

The plan has no phase boundary that the exit path depends on.

## Invariant (replaces the plan's Invariant line; everything else in it stands)

Invariant: **python's own exit status is the only source of the result, and it is computed from one flag, `committed`, which is set immediately after `os.replace` returns:**
- `committed is False` ⇒ exit 2, and timing.json is byte-identical;
- `committed is True` ⇒ exit 0, whatever happens afterwards, including a `BaseException`, a failing stderr write or a failing lock close.

Every post-commit diagnostic is best-effort: one `os.write(2, …)` inside `try/except BaseException: pass`.

- **Signals:**
  - SIGINT, SIGTERM and SIGHUP are blocked with `signal.pthread_sigmask(SIG_BLOCK, …)` from just before `os.replace` until the process exits. So a signal can never land between the replace returning and `committed = True`.
  - A signal that arrives before the block is the pre-commit case: exit 2, unchanged. The default handler is fine, because the shell maps the non-zero exit to 2 and the file is untouched.
- **Out of contract (state this in the timing.sh header and the PR body):** SIGKILL, and the machine losing power. Neither can be caught; after SIGKILL post-replace the wrapper reports 2 with the new content in place.
- **The shell wrapper** keeps `|| exit 2` only for the pre-python failure (python missing or crashing at start-up). It then forwards python's 0/2 unchanged.

Verified by: rows B11–B14 below, plus the existing B1–B10, each its own `@test`.

## New boundary rows

| # | Fault (injected the same way as B1–B10) | Expect |
|---|---|---|
| B11 | stderr is `/dev/full`, and the directory fsync fails after the replace | exit 0, new content (no warning can be seen; that is accepted) |
| B12 | `KeyboardInterrupt` raised inside the directory fsync | exit 0, new content |
| B13 | SIGTERM sent while the process waits inside the post-replace phase (a readiness handshake via a test-only FIFO, as in B9's) | exit 0 after the phase, new content (the signal was blocked) |
| B14 | through the real `timing.sh` wrapper: python ends with `SystemExit(3)` after the commit point | the wrapper exits 0, not 2 |
| B7b | only the lock close fails (no other fault) | exit 0, one warning line |

## Size

The amendment adds about 40–60 lines; #289 is at 228. Stay under ~300.

## Fix procedure

1. Apply this amendment in ONE fix commit; push.
2. CI green at the new head.
3. R2: `/prp-core:prp-review-agents 289 --l2-comments --since-last-review`, the delta round, three core passes, at gate tier (full-diff if `pr-risk-tier` requires it).
4. R2 clean ⇒ L2 marker ⇒ merger.
5. R2 repeats this family, or a new Important appears that needs a push ⇒ `[DELEGATE-ESCALATE]`; never an R3.
