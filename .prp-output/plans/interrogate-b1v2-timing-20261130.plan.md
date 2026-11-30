---
status: pending
runner: bats + python3 (no package manager)
mode: full (--no-interact)
issue: gobikom/agent-devops#1456 (fixes gobikom/prp-framework#284)
replaces: gobikom/prp-framework#285 (closed at cap 2/2)
---

# Plan: interrogate `timing.sh` exit-code contract (PR-B1 v2)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

`scripts/review/interrogate/timing.sh` (PR-A #283, on main at 659d5f4) merges review timing stamps into one JSON file. Issue #284 asks for three things: a durable atomic write (fsync the temp file, `os.replace`, fsync the directory), a bounded lock wait so the helper never blocks a review, and a CHANGELOG entry for the interrogate stack.

PR #285 implemented these and was closed at the review cap. R1 and R2 found the same family: error handling on the write path was judged case by case, because nobody had written down what each exit code means.
- R1: a failing cleanup `unlink` in `finally` masked the real fsync error.
- R2: a directory fsync that fails after `os.replace` exited 2, although the new file was already in place.

This plan states the exit-code contract first, as the Invariant, and derives one boundary test per arm from it.

## User Story

As the interrogate runner (PR-C) and any reviewer reading `timing.json`,
I want `timing.sh`'s exit code to say exactly whether the file changed,
so that a caller can trust "exit 2" to mean "nothing was written", and a lock or disk problem never stalls or corrupts a review.

## Problem / Solution

- **Problem:** at 659d5f4, `merge()` does no fsync, so a crash can leave the file empty or lost after rename. `flock(LOCK_EX)` blocks forever. And the meaning of the exit codes on partial failure is undefined; #285 failed twice on this.
- **Solution:** split `merge()` into two phases around `os.replace`.
  - **Pre-commit phase:** lock, read, build, write the temp file, fsync it, replace. Any failure here exits 2 and leaves the target untouched. Cleanup is best-effort and never replaces the primary error.
  - **Post-commit phase:** fsync the directory and close the lock fd. A failure here exits 0 and prints exactly one warning line.

## Invariant

Invariant: **exit 2 ⇔ `timing.json` is byte-identical to before the call (or still absent); exit 0 ⇔ the requested content is in place.** On exit 0 the file is either newly written (stdout empty) or already held the stamp (stdout `kept`).
- A post-replace durability failure (directory fsync, lock fd close) is exit 0, plus exactly one stderr line: `warning: written, durability unconfirmed: <first post-commit error>`.
- A best-effort cleanup failure (temp unlink, temp fd close, lock fd close on an error path) never replaces the primary error. The single `error: <primary>` stderr line names the first exception raised.
- Carried over from PR-A: the helper never blocks a review longer than the lock bound (5 s, plus a few ms), and never leaves a partial `timing.json`. A temp file that cleanup could not remove may remain; it is a uniquely named `tmp*` sibling, never the target.

Verified by:
- the boundary tests T2-B1…B10 below, each asserting exit code, stdout/stderr and `cmp before "$FILE"` (unchanged) or the parsed new content;
- the existing nine `interrogate-timing.bats` tests, which stay green unchanged;
- the full suite and CI green at the PR head.

### Boundary-case table (one `@test` each, in `tests/scripts/interrogate-timing.bats`)

| # | Arm | Fault injected | Expected |
|---|-----|----------------|----------|
| B1 | happy path, ordering | none (spy only) | exit 0; call order `file sync` → `replace` → `directory sync`; file fsynced only after the JSON is flushed (mirror #285's spy test) |
| B2 | temp fsync fails | `os.fsync` on a non-directory fd raises `OSError('primary sync failure')` | exit 2; stderr is exactly `error: primary sync failure`; `cmp before "$FILE"`; no `tmp*` left |
| B3 | temp fsync fails **and** cleanup fails | B2 plus `os.unlink` raising `OSError('secondary unlink failure')` and the temp fd close raising | exit 2; stderr names `primary sync failure` and not `secondary`; file unchanged |
| B4 | `os.replace` fails | `os.replace` raises `OSError('primary replace failure')` | exit 2; stderr `error: primary replace failure`; unchanged; no `tmp*` left |
| B5 | temp write fails (disk full) | `os.write` (or the file write) raises `OSError(errno.ENOSPC, …)` | exit 2; unchanged; no `tmp*` left |
| B6 | directory fsync fails after replace | `os.fsync` on a directory fd raises `OSError('dir sync failure')` | **exit 0**; stdout empty; stderr exactly `warning: written, durability unconfirmed: dir sync failure`; the file parses and holds the new key |
| B7 | directory fsync **and** lock fd close fail after replace | B6 plus `os.close` on the directory fd raising after the real close | exit 0; exactly ONE stderr line, naming `dir sync failure`; new content in place |
| B8 | lock held by another process past the bound | `flock -x` on the parent dir from the test shell, then `timeout 12 bash timing.sh …` | exit 2 within the bound; stderr `error: …lock…`; unchanged; the test asserts elapsed time < 10 s |
| B9 | lock released inside the bound | hold the lock in the background for about 1 s, then release | exit 0; new content in place (bounded wait, not try-once) |
| B10 | kept / idempotent | the stamp already present (existing test 2) **plus** a fault on `os.fsync`/`os.replace` | exit 0, `kept`; the fault is never hit (no write path on kept); bytes unchanged |

Out of table (already covered by existing tests, unchanged): unknown key, missing parent, invalid cost/billing, malformed JSON, deep nesting, concurrent stamps.

Design alternatives: skipped. The design is fixed by the R1/R2 findings and the exit-code contract; this is a small re-scope of one 85-line helper.

## Metadata

- Type: BUG_FIX. Complexity: LOW–MEDIUM (one file of logic, boundary-heavy tests).
- Systems: `scripts/review/interrogate/timing.sh`, `tests/scripts/interrogate-timing.bats`, `CHANGELOG.md`.
- Runner: none (shell + python3 stdlib only).
- Type Check: `python3 -I -c 'import ast,sys; src=open(sys.argv[1]).read().split("<<'"'"'PY'"'"'",1)[1].split("\n",1)[1].rsplit("\nPY",1)[0]; ast.parse(src)' scripts/review/interrogate/timing.sh`
- Lint: `bash -n scripts/review/interrogate/timing.sh`
- Test: `nice -n 19 bats tests/scripts/interrogate-timing.bats`
- Full suite: `nice -n 19 timeout 7200 bats -r tests` (it does not fit in 1800 s on this host; see the B2 v2 plan Baseline).
- Build: N/A (no build step).
- Tier: gate (`scripts/**`, so label `ci-change` by effect). Fast-ship (นุด 2026-11-30): ONE review round, full-diff.
- Size target: about 160 counted lines (timing.sh about +40/−12, bats about +110, CHANGELOG +3).

## UX Design

```
BEFORE (659d5f4)                         AFTER
lock: flock(LOCK_EX)  → may hang forever lock: LOCK_NB poll, 5 s bound → exit 2 "error: …lock…"
write: tmp → replace  (no fsync)         write: tmp → fsync → replace → fsync(dir)
error after replace → undefined          error after replace → exit 0 + one "warning:" line
cleanup error → may mask real error      cleanup error → suppressed; primary error printed
```

| Caller | Before | After |
|--------|--------|-------|
| PR-C runner (`run.sh`, future) | cannot tell "not written" from "written but unsynced" | exit 2 ⇒ untouched; exit 0 ⇒ in place (warning on stderr if durability unconfirmed) |

## Mandatory Reading

- P0 `scripts/review/interrogate/timing.sh` at origin/main (85 lines; the whole file).
- P0 `tests/scripts/interrogate-timing.bats` at origin/main (the existing nine tests; keep them).
- P1 reference only (do NOT cherry-pick): `git diff origin/main...origin/feat/interrogate-b`. This is #285 @7fff91f; reuse its spy/fault-injection test technique, not its error-path code.
- P1 #285 R1/R2 per-pass comments (the two Importants this plan's contract resolves).
- P2 Python `os.fsync`, `os.replace`, `fcntl.flock` (`LOCK_NB` raises `BlockingIOError`), and context-manager semantics: an exception raised in `__exit__` replaces the in-flight one. That is why the temp file is not written under `with NamedTemporaryFile(...)`.

## Patterns to Mirror

| Category | Source | Pattern |
|----------|--------|---------|
| ERRORS | `timing.sh:79-83` (main) | the single top-level `except (OSError, ValueError, RecursionError)` prints `error: {exc}` and exits 2. Keep it as the one place that prints errors. |
| OUTPUT | `timing.sh:62-64` | `print('kept')` on stdout, nothing on success |
| TESTS: fault injection without a production hook | `feat/interrogate-b` bats (#285): extract the heredoc source, then `patch.object(os, …)` and `exec(compile(source, script, 'exec'), {})` | `source = Path(script).read_text().split("<<'PY'", 1)[1].split('\n', 1)[1].rsplit('\nPY', 1)[0]` |
| TESTS: lock held | #285 bats | ``exec {held}<"$(dirname -- "$FILE")"; flock -x "$held"; run timeout 12 bash "$TIMING" stamp "$FILE" r1_end`` |

Note on the exec harness: under `exec`, the top-level `sys.exit(2)` raises `SystemExit`. Each fault test runs the harness with `run python3 -I - …` and checks `$status` / `$output`, so the exit code and stderr are those of the real script body. Capture `os.listdir(parent)` before and after for the "no `tmp*` left" checks.

## Files to Change

| File | Action | Insert At | Why |
|------|--------|-----------|-----|
| `scripts/review/interrogate/timing.sh` | UPDATE | header comment lines 2-5; `update()` lock block lines 44-50; `merge()` write block lines 65-76 | contract comment, bounded lock, two-phase write |
| `tests/scripts/interrogate-timing.bats` | UPDATE | append after the last test (line 60) | B1–B10 |
| `CHANGELOG.md` | UPDATE | under `## [Unreleased]`, a new `### Added` block before `### Changed` (line 35) | the #1456 stack entry |

## Integration Points

- No caller on main yet (`grep -rn timing.sh` finds only the test and the file itself). PR-C's `run.sh` will be the first caller and relies on the contract stated in the header comment.
- `merge()` gains a `parent_fd` parameter (the directory fd already opened for the lock), so the directory fsync reuses it.

## NOT Building

- No new keys, no format change to `timing.json`.
- No `PRP_TIMING_FAULT` or other test hook in production code; faults are injected by patching `os` in the test harness.
- No retry of a failed write. No change to the lock scope (the parent-directory flock stays; no sidecar file).
- The guard (PR-B2 v3) and the validator (PR-B3) are separate PRs.

## Step-by-Step Tasks

**T1. UPDATE `timing.sh`**
- IMPLEMENT:
  1. Header: replace the `# Exit 0 … 2 …` line with the Invariant in three comment lines, covering exit 2 ⇔ unchanged, exit 0 ⇔ in place (`kept` or quiet), the post-commit warning, and that cleanup never masks.
  2. Lock: `deadline = time.monotonic() + 5`, then loop on `flock(fd, LOCK_EX | LOCK_NB)`. On `BlockingIOError`, sleep `min(0.1, remaining)`; past the deadline, `raise OSError('timed out acquiring timing directory lock')`. Add `import time`.
  3. `update()` owns the directory fd:
     ```python
     fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
     try:
         acquire(fd)
         warning = merge(path, op, key, value, fd)   # returns None or the first post-commit error text
     except BaseException:
         _quiet_close(fd)                             # cleanup never replaces the primary error
         raise
     try:
         os.close(fd)
     except OSError as exc:
         warning = warning or str(exc)
     if warning:
         print(f'warning: written, durability unconfirmed: {warning}', file=sys.stderr)
     ```
     `_quiet_close(fd)` is `try: os.close(fd) except OSError: pass`.
  4. `merge()` pre-commit phase: unchanged read/validate/`kept` logic (`kept` returns `None` before any write). Then:
     ```python
     tfd, tmp = tempfile.mkstemp(dir=path.parent)
     try:
         try:
             payload = (json.dumps(data, allow_nan=False) + '\n').encode('utf-8')
             view = memoryview(payload)
             while view:
                 view = view[os.write(tfd, view):]
             os.fsync(tfd)
         finally:
             _quiet_close(tfd)     # a close error never masks a write/fsync error
         os.replace(tmp, path)
     except BaseException:
         try:
             os.unlink(tmp)
         except OSError:
             pass
         raise
     ```
     Gotcha: on the success path a failing `close(tfd)` is swallowed. That is safe, because the data is already fsynced, and the contract counts the write as committed only at `replace`.
  5. `merge()` post-commit phase: `try: os.fsync(parent_fd); except OSError as exc: return str(exc)`, then `return None`.
- MIRROR: `timing.sh:79-83` stays the only `error:` printer. `kept` stays on stdout.
- IMPORTS: add `import time`. `tempfile` is already imported (now `mkstemp`, not `NamedTemporaryFile`).
- GOTCHA:
  - Do not write the temp file under `with NamedTemporaryFile(...)`: `__exit__`'s close can replace the fsync error. That is #285's R1 family.
  - Do not let any code after `os.replace` raise into the top-level handler. That is #285's R2 family.
  - `mkstemp` creates the file with mode 0600 (the umask is already 077); keep `umask 077`.
- VALIDATE: `bash -n scripts/review/interrogate/timing.sh && nice -n 19 bats tests/scripts/interrogate-timing.bats`. The existing nine tests must pass before T2.

**T2. UPDATE `tests/scripts/interrogate-timing.bats`**: append B1–B10 exactly as in the boundary table, one `@test` per row, with titles naming the arm.
- Faults are injected by type: `stat.S_ISDIR(os.fstat(fd).st_mode)` tells the directory fsync from the file fsync (the #285 technique).
- B5: patch `os.write` to raise `OSError(errno.ENOSPC, 'No space left on device')`.
- B8: `SECONDS` before and after; assert `(( SECONDS - start < 10 ))`.
- B9: `( flock -x 9; sleep 1 ) 9<"$dir" &`, then wait about 0.2 s before running the helper, so the lock is held at start.
- B10: under a `kept` stamp, patch `os.replace` to raise; assert exit 0, `kept`, and `cmp`.
- VALIDATE: `nice -n 19 bats tests/scripts/interrogate-timing.bats` (19 tests, 0 `not ok`).

**T3. UPDATE `CHANGELOG.md`**: under `## [Unreleased]`, insert before `### Changed`:
```
### Added
- Advisory interrogate pass, first parts (agent-devops#1456): the selector and timing helpers (#283), and `timing.sh` now fsyncs its atomic write, bounds its lock wait to 5 s, and states its exit-code contract (exit 2 means the timing file is unchanged; a durability failure after the write exits 0 with one warning) (#284).
```
- VALIDATE: `git diff --stat origin/main -- CHANGELOG.md` shows +3 only.

**T4. Validate, PR, review**
- `nice -n 19 timeout 7200 bats -r tests`, expecting 0 `not ok`. One heavy job at a time; logs go in `~/.task-state/dev-claude/tmp`.
- Commit with the attribution trailers. Push with `git push origin HEAD:refs/heads/feat/interrogate-b1v2`. Open the PR against main.
  - Title: `fix(review): interrogate timing.sh exit-code contract, durable write, bounded lock (#284)`.
  - Body: this plan path, `Invariant:` + `Verified by:` from above, "Replaces #285", "Fixes #284", "Part 2a of the agent-devops#1456 stack (PR-B1 v2)".
  - Label `ci-change`.
- `/prp-core:prp-review-agents <PR> --l2-comments`, full-diff, gate tier. Record r1_start. Fast-ship rules: one clean round (0C/0I) ⇒ L2 marker, then CI green, then a merger ping.
  - At R1 with C/I: if two findings share a family, re-plan first. Otherwise make one fix commit via `/prp-core:prp-review-fix <PR> --severity critical,high`, and R2 is final.
  - A finding outside the boundary table is a missing row: add the row and its test in the same fix commit.
  - The same family at R2 ⇒ stop and send `[DELEGATE-ESCALATE]`.
- Do not merge; psak merges via safe-merge.

## Testing Strategy

The unit tests are the boundary table above. There are no integration tests, because there is no caller on main. Edge cases: a lock held by the current shell (B8), lock contention released within the bound (B9), ENOSPC (B5), cleanup failures (B3), and post-commit failures (B6, B7).

## Docs Impact

N/A. Checked: no `packages/docs/` in this repo, and no user-facing command, flag or skill text changes; `timing.sh` is an internal helper. The CHANGELOG entry (T3) is the only doc change.

## Gate Compliance

Gate Compliance: N/A. Checked: no web pages, no API routes, no schema/entities, no feature flags/billing, and no workflow or deploy change. The tier is gate only because of `scripts/**` (label `ci-change`). CI (bats workflow) green at the head is required.

## Validation Commands

1. Static: `bash -n scripts/review/interrogate/timing.sh`, plus the ast parse from Metadata.
2. Unit: `nice -n 19 bats tests/scripts/interrogate-timing.bats`.
3. Full suite: `nice -n 19 timeout 7200 bats -r tests` (0 `not ok`).
4. Database: N/A.
5. Browser: N/A.
6. Manual: `d=$(mktemp -d ~/.task-state/dev-claude/tmp/t.XXXX); bash scripts/review/interrogate/timing.sh stamp "$d/t.json" r1_start; echo "exit=$?"; bash scripts/review/interrogate/timing.sh stamp "$d/t.json" r1_start` (expect `exit=0`, then `kept`).

## Confidence Score

8/10 (Patterns 2, Gotchas 2, Integration 2, Validation 1, Testing 1).
- Validation: the full suite takes over an hour on this host.
- Testing: the timing of the B9 lock release could be flaky on a loaded runner; mitigated by a 5 s bound vs a 1 s hold.

## Acceptance Criteria

- AC1: every row B1–B10 has its own passing `@test`, and the existing nine tests are unchanged and passing.
- AC2: the header comment states the exit-code contract verbatim from the Invariant.
- AC3: no code path after `os.replace` can produce exit 2 (B6, B7).
- AC4: no cleanup failure changes the printed primary error (B3).
- AC5: a held lock returns within 10 s with exit 2 and the file unchanged (B8).
- AC6: CHANGELOG `[Unreleased] ### Added` carries the #283 + #284 entry.
- AC7: CI green at the PR head; one clean full-diff review round at the merge head.

## Completion Checklist

- [ ] Static, unit and full-suite levels pass (DB/Browser N/A).
- [ ] PR body has the Invariant and Verified-by lines.
- [ ] Label `ci-change`.
- [ ] L2 marker; merger pinged.

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| A test harness `exec` differs from the real `python3 -I -` run | M | M | B1 also asserts the real script path through `run bash "$TIMING"` for the happy and lock cases; faults only use the harness |
| A third family appears at R1 (e.g. signal during replace) | L | M | the contract covers it: anything before `replace` exits 2 unchanged, anything after exits 0 with a warning. A reviewer case that fits neither is a missing row |
| B9 flaky under load | L | L | a 1 s hold vs a 5 s bound |

## Threat model / Out of scope

- **Inputs:** argv (from the PR-C runner, which is trusted), and the parent directory and file contents. These are written by this helper or by the same-user runner in a private scratch dir.
- **Not defended:** a hostile same-user process racing the parent directory (it can already write the file), and filesystems whose `fsync` lies, such as some network FS. CI and self-hosted runners stay in scope.

## Baseline

- `timing.sh` callers: `grep -rn timing.sh` on origin/main 659d5f4 lists only `tests/scripts/interrogate-timing.bats:3` and the file's own usage line.
- Existing tests: 9 in `interrogate-timing.bats`.
- Full suite: the B2 v2 Baseline (measured 2026-11-30 at 659d5f4) gives `nice -n 19 timeout 7200 bats -r tests`. #287's run on a later head gave 1225 ok / 0 not ok. Re-run it before the change and record the counts in the PR body.

## Assumptions (`--no-interact`)

- The 5 s lock bound from #285 is kept. A runner that sees exit 2 on a lock timeout records the timing as missing; the review itself never waits.
- One warning line, even when both post-commit steps fail, because the contract says "exactly one line".
