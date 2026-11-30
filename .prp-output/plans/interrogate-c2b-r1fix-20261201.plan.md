---
status: pending
issue: gobikom/agent-devops#1456 (PR-C2b R1 fix, gobikom/prp-framework#297)
head: 00a70467eb1dacb92fabe67d20604cb598951ef1 (R1 run 20261130T190655Z-8bea86ef)
mode: fast-track delta re-plan, Design-first (security + filesystem), alternatives N=2
runner: bats 1.13.0 (tests/scripts/*.bats), python3 -I, bash
tier: gate (scripts/**, tests/**)
author: psak (plan only; implementer = dev-claude-opus via /prp-core:prp-implement)
parents: interrogate-c2b-runner-20261201.plan.md and interrogate-c-runner-20261130.plan.md (same directory) stay BINDING; this file adds and overrides only what is below.
---

# PR-C2b R1 fix: no host operation through a sandbox-writable path

> Plans are written by the orchestrator (psak). Implementers run `/prp-core:prp-implement <this plan>`, not `prp-run-all`.

## Summary

R1 on #297 found two families:
- **Family A (security: 1 Critical, 2 High, 1 Medium, one cause).** chela-adversary.sh runs host-side steps after chela exits on `$OUT/chela`, which the chela sandbox can write (run.sh `CSB+=(… --bind "$OUT/chela" …)`):
  - `cp` into `$DIR/findings.md` (:58);
  - `finish()`'s `>` writes of `exit.txt` and `done` (:36);
  - `git -C "$WT" ls-files | tar` over `wt` (:60-61);
  - `find "$IW/scratch" … | xargs rm -rf` (:59).

  A planted link turns each of these into a host overwrite, create, read or delete.
- **Family B (code: 1 High).** The guard denies the prompt's `bash $HERE/chela-adversary.sh wait …` (guard-hook.py:237, "script must be a regular file inside scratch"). With chela on, the orchestrator cannot wait for gpt-sol.

Comments:
- code: https://github.com/gobikom/prp-framework/pull/297#issuecomment-7288881149
- security: …#issuecomment-7288882000
- silent: …#issuecomment-7288882809

The dev's proposal is adopted with three psak changes: chela loses its `S` mount (D1 detail 5); the wait script is bounded below the Bash tool timeout (Family B); and the interrupt handling is specified (Mediums).

## Invariant

**Invariant (C2b invariant kept, plus this addition):**
- A host step writes, creates or deletes inside a directory a sandbox can write only:
  - (a) before any sandbox that can write that directory has started (setup), or
  - (b) as a final `rm -rf` after every sandbox has exited (`rm -rf` never follows links).
- A host step reads from such a directory only after every sandbox that can write it has exited, and only a path checked `-f && ! -L` at that time. This keeps the two existing run.sh copies of guard.log and the report.
- Every other file the host writes after a sandbox has started lives in a runner-owned directory that no sandbox mounts read-write: `$OUT`, `$OUT/chela`.
- The chela sandbox cannot see `$S` or `$OUT/chela`. The claude sandbox cannot see `$OUT/chela-work`.

**Verified by:** rows C2b-A1..A5, B1, B2, S1, S2 and E1 below (one `@test` each, in `tests/scripts/interrogate-run.bats` unless named otherwise), plus parent rows R1-R20 and C2b-M1..M4 still green.

## Design Alternatives

### Boundary cases (the task table: every design is judged against this)

| # | Case | Expect |
|---|---|---|
| C2b-A1 | chela plants `findings.md` (in the work dir and in `.interrogate`) as a symlink to a host canary file | canary unchanged (`cmp`); `$OUT/chela/findings.md` is a regular file holding only in-sandbox content (or absent) |
| C2b-A2 | chela plants `exit.txt` and `done` in the work dir as symlinks (one live, one dangling) to host paths | no host file is created or truncated; `$OUT/chela/exit.txt` and `done` are regular files the runner wrote |
| C2b-A3 | chela replaces `wt` with a symlink to a host git repo that holds an untracked `.env` canary | the canary bytes are in no file under `$OUT` (`grep -rF` over `$OUT` finds nothing, including inside the extracted leftover tgz) |
| C2b-A4 | chela replaces `.interrogate` (and `.interrogate/scratch`) with a symlink to a host canary dir that holds a `CACHEDIR.TAG` | the canary dir and its files survive |
| C2b-A5 | probes from inside: the chela stub lists `$OUT/chela` and `$S`; the claude stub lists `$OUT/chela-work` | each is absent from that sandbox's view (stub records `ENOENT`) |
| C2b-B1 | the real guard-hook.py on the exact Bash command the prompt tells claude to run | allow (exit 0) |
| C2b-B2 | the wait script: `done` appears after about 2 s / never appears | prints `DONE exit=<rc>` and exits 0 / prints `WAITING (<n>s)` within its bound and exits 0 |
| C2b-S1 | SIGTERM to run.sh while claude and chela stubs sleep | exactly one final line, `INTERROGATE: void — interrupted`, within 15 s; no stub process remains (pids recorded by the stubs are gone); `$OUT/chela-work` is removed |
| C2b-S2 | the claude stub tries to write `$OUT/settings.json` | the write fails (read-only bind); the file is unchanged |
| C2b-E1 | chela leaves no untracked files | `$OUT/chela-leftover.tgz` is a valid, empty archive (`tar -tzf` exits 0, no entries); `$OUT/chela-work` is removed; the run does not void because of it |

### D1: split directories plus extraction inside the sandbox — SELECTED

Invariant: as stated above.

1. run.sh creates two directories with `mkdir -m 700`:
   - `$OUT/chela-work`, bound read-write into the chela profile only and never into claude's profile;
   - `$OUT/chela` (RO dir), runner-owned, bound read-only into claude's profile, never into chela's.
2. chela-adversary.sh `start` takes `--work <chela-work>` and `--dir <$OUT/chela>`. These go **before** chela starts:
   - into the work dir: the setup writes (CHELA_HOME `home/`, `config.json`, the `wt` clone, `prompt.txt`, `.interrogate/scratch`);
   - into `--dir`: the `stdout.log` and `stderr.log` redirects;
   - chela's `--result` path is inside the work dir.
3. After the chela bwrap exits, one more bwrap runs in the **same chela profile** (`"$@"`, `--chdir "$WORK"`), once per artifact. Each prints to stdout, and the host redirects that output into a fresh file in a runner-owned dir:
   - `head -c 1048576 -- result.json` → `$DIR/result.json`;
   - `head -c 1048576 -- wt/.interrogate/findings.md` → `$DIR/findings.md` (a non-zero exit means no findings; remove the empty file);
   - `set -o pipefail; cd wt && git -c core.hooksPath=/dev/null -c core.fsmonitor=false ls-files -o --exclude-standard -z | tar --null -T - -czf -` → `$OUT/chela-leftover.tgz` (outside both dirs, so claude never sees it). An empty list still produces a valid archive. A non-zero rc appends `leftover tar failed rc=<n>` to `$DIR/cleanup.log` and writes it to stderr; the run goes on.

   A planted link resolves only inside the sandbox's own mount view, so the host never follows it.
4. The host does no `find`, `xargs`, `cp` or `rm` inside the work dir. The `CACHEDIR.TAG` sweep (old :59) is deleted. The final `rm -rf -- "$OUT/chela-work"` goes into run.sh's `cleanup` (EXIT trap), which runs only after both sandboxes have exited. `finish()` writes `exit.txt` and `done` into `$DIR` only.
5. The chela profile is built from a shared base, never from claude's array:
   - `BASE`: everything in today's `SB` up to the tool mounts, plus `--ro-bind $CRED`, `--ro-bind R`, `--ro-bind HERE`, `--bind GD`, `--bind cargo-target` and the env whitelist;
   - `SB` = `BASE` + `--bind S` + `--ro-bind $OUT/chela` + `--ro-bind $OUT/settings.json`;
   - `CSB` = `BASE` + `--bind $OUT/chela-work` + auth + adapter.

   chela therefore cannot rewrite claude's scratch, worktree or wait script (C2b-A5).

```
Est. changed lines: about +70 code (run.sh about 35, chela-adversary.sh about 35) and about +90 tests
Files: run.sh, chela-adversary.sh, interrogate-run.bats, fixtures/interrogate/{claude,chela}
Covers all boundary cases: yes
Channels trusted: none from the chela sandbox (its outputs come in only as bytes on a pipe, capped)
```

| Boundary case | Handled how | Test |
|---|---|---|
| A1 | the host never opens a path in the work dir; findings come in through a pipe | C2b-A1 |
| A2 | `exit.txt` and `done` live only in the runner-owned `$DIR` | C2b-A2 |
| A3 | the tar runs inside the sandbox, where host repos are not mounted | C2b-A3 |
| A4 | no host find/rm in the work dir; `rm -rf` does not follow links | C2b-A4 |
| A5 | separate binds; the chela profile has no S | C2b-A5 |
| B1, B2 | Family B fix below | C2b-B1, C2b-B2 |
| S1, S2, E1 | Mediums below | C2b-S1, C2b-S2, C2b-E1 |

### D2: keep the shared dir and harden each host operation — REJECTED

Invariant: the same.

This keeps `$OUT/chela` read-write for chela, and adds:
- python `O_CREAT|O_EXCL|O_NOFOLLOW` writes for `exit.txt`, `done` and `findings.md`;
- an `lstat` of `wt` and `.interrogate` before git, tar and find, plus `openat` chains.

```
Est. changed lines: about +60 code, the same tests · Files: the same
Covers all boundary cases: no. A3 holds only if every path component is checked. Under O_NOFOLLOW only the last component is safe, so a planted `wt/.interrogate -> /host` parent link still redirects `git -C`, and
claude's sandbox can read the dir while the host works in it.
Channels trusted: every name in the chela-writable dir, at every host step
```

### Selection

SELECTED: D1. Rule step 1 decided: D2 does not cover C2b-A3 (intermediate path components) and depends on each future host step remembering to harden itself, which risks the same family in R2.
REJECTED: D2, at rule step 1 (C2b-A3 is not covered).

## Family B fix (code High)

- Before claude starts, run.sh writes `$S/.chela-wait.sh`. It is a host write into S before any sandbox that can write S has started, so the invariant (a) allows it. The script contents:
  - one argument is accepted: `max`, default 100;
  - it loops `sleep 5` while `[ ! -e "$OUT/chela/done" ]`, up to `max` seconds;
  - it then prints `DONE <contents of exit.txt>` or `WAITING (<n>s)`, and exits 0.
- Keep the 100 s default under the claude Bash tool's 120 s default timeout.
- The prompt line becomes: `wait with 'bash $S/.chela-wait.sh' (it returns within 100 s); re-run it until it prints DONE, then verify $OUT/chela/findings.md like the others.`
- Delete `chela-adversary.sh`'s `wait` mode and its usage line. The host has no other caller.
- Claude may tamper with the script. That only hurts its own wait, and chela can no longer reach `$S` (D1 detail 5).
- **C2b-B1** runs the real guard on that exact command string, with `PRP_INTERROGATE_SCRATCH=$S`, and the file present. If the guard denies, because of the leading-dot name or anything else, **stop and report**. Do not change the guard in this commit.

## Mediums fixed in the same commit (merger policy: Medium fixed in the PR)

1. **Interrupt (C2b-S1).**
   - Launch claude in the background: `nice -n 19 timeout … bwrap … & KPID=$!; wait "$KPID"; rc=$?`. Bash runs a trap only after a foreground child returns, so a foreground claude would delay the trap up to `$TMO`.
   - Launch chela with `setsid bash "$HERE/chela-adversary.sh" start … &`. In a non-interactive script the child is not a group leader, so `setsid` does not fork and `CPID` is the new process-group id.
   - `trap interrupted INT TERM HUP`. `interrupted()` does: `kill -TERM "$KPID" 2>/dev/null` (timeout forwards it to bwrap; `--die-with-parent` covers the rest), then `[ -n "$CPID" ] && kill -TERM -- "-$CPID" 2>/dev/null`, then `wait` both, then `final "void — interrupted"`.
   - Kill by captured PID or PGID only, never by pattern.
2. **settings.json** is written to `$OUT/settings.json` (not `$GD`) and bound `--ro-bind`; `--settings` points there (C2b-S2).
3. **`finish` first.** In chela-adversary.sh, define `finish()` before argument parsing. It writes `exit.txt` and `done` only when `${DIR:-}` is a directory, and the early validation exits (the old :27, :33, :34, :35) call `finish 2`. claude's wait then never runs to its deadline because of an early exit.
4. **The leftover pipeline status is checked** (D1 detail 3) and never silent.
5. **cleanup().** A failed `review-clone.sh remove` prints `interrogate: review-clone remove failed (id=$CLONE_ID)` to stderr instead of `>/dev/null 2>&1`. Its stdout stays quiet; the final `INTERROGATE:` line is still the last stdout line. `rm -rf -- "$OUT/chela-work"` is added here as well.
6. **Header.** Update the run.sh invariant block:
   - the mount list: `$OUT/chela` read-only for claude; `$OUT/chela-work` read-write for chela only; `$OUT/settings.json` read-only;
   - the addition from this plan;
   - residuals r2, r3 and r6, worded as the security comment asks. r6 adds: "chela's findings and leftovers reach the host only as capped bytes on a pipe".

Lows stay in the review comments.

## Files to Change

| File | Action | Insert at |
|---|---|---|
| `scripts/review/interrogate/run.sh` | UPDATE | header :8-24; settings write (:109-111 on 00a7046) → `$OUT/settings.json`; SB build (:84-105) → BASE/SB/CSB; chela block (:113-130); wait-script write before the PROMPT (:133); PROMPT line :136; claude launch (:142-146) → bg + wait; `cleanup` (:67-71) |
| `scripts/review/interrogate/chela-adversary.sh` | UPDATE | usage :3-11; delete wait :15-20; `finish` before parse; `--work`; :38-62 rewritten per D1 |
| `tests/scripts/fixtures/interrogate/chela` | UPDATE | `PRP_INTERROGATE_RUN_TEST_CHELA_PLANT=<A1,A2,A3,A4,empty>` plants the links named in the rows, writes its pid to the work dir's parent-visible probe file in `$OUT/chela-work` (read by the test after exit, never by the runner), runs the A5 probe, and sleeps for S1 when `…_SLEEP=1` is set |
| `tests/scripts/fixtures/interrogate/claude` | UPDATE | the A5 probe, the S2 write attempt, and the S1 sleep and pid |
| `tests/scripts/interrogate-run.bats` | UPDATE | rows A1-A5, B2, S1, S2, E1 (A1/A2/A4 may share one setup helper; one `@test` per row) |
| `tests/scripts/interrogate-guard.bats` | UPDATE | C2b-B1 |

## Tasks

1. **T1 D1 in chela-adversary.sh plus Mediums 3/4.** VALIDATE: `bash -n scripts/review/interrogate/chela-adversary.sh`.
2. **T2 run.sh: BASE/SB/CSB, the two dirs, settings, wait script, prompt, bg claude, trap, cleanup, header.** VALIDATE: `bash -n scripts/review/interrogate/run.sh`.
3. **T3 stubs plus rows A1-A5, B2, S1, S2, E1.** VALIDATE: `nice -n 19 timeout 1800 bats tests/scripts/interrogate-run.bats` (the full file: parent R1-R20 and C2b-M2/M2b must stay green).
4. **T4 row C2b-B1.** VALIDATE: `nice -n 19 timeout 900 bats -f 'C2b|C2a|C1-13|C1-14' tests/scripts/interrogate-guard.bats`.
5. **T5 live smoke re-run** (as parent C2-T3, with chela on). The orchestrator must reach DONE through `.chela-wait.sh` with no guard deny, and `$OUT/chela/findings.md` must be a regular file. Record the evidence in the PR body.
6. **T6 size, commit, push.** Size, via `git diff --shortstat origin/main...HEAD`:
   - target ≤ 600;
   - **hard stop 650**. Over that, first fold the C2b-A5 and C2b-E1 assertions into the A1 and happy-path tests. If it is still over, STOP and report.

   Then make **one** fix commit (`fix(interrogate): C2b R1 — runner-owned chela outputs, in-sandbox extraction, scratch wait script`) and push. Update the PR body: add the new Invariant lines, this plan's path, the R1 links and the T5 evidence.

   Then R2 with `/prp-core:prp-review-agents 297 --l2-comments --since-last-review` **full-diff** (gate tier), in parallel with CI.
   - Clean → the L2 recipe → merger ping → `[DELEGATE-DONE]`.
   - Any Critical or Important in Family A or B again → `[DELEGATE-ESCALATE]`.
   - A new-family Important → `[DELEGATE-ESCALATE]` with the finding (psak decides: the merger accepted-Important route, or close and re-scope).
   - Never R3.

## NOT Building

- Network isolation (r6, agent-devops#1463).
- Guard changes (B1 failing means stop, not patch).
- PR-D wiring.
- Per-run credential tokens.
- The silent Lows (unset HOME, CLONE_ID shape, validate.py rc): they stay in the review comments.

## Threat model / Out of scope

- **Inputs:**
  - the chela process and everything it starts control the whole work dir;
  - claude and its adversaries control `$S` and `$GD`;
  - the PR author controls the diff and the commit messages (the intent text);
  - the runner controls `$OUT`, `$OUT/chela` and the bwrap argv.
- **Out of scope:**
  - kernel or bwrap escapes;
  - a hostile `/usr`;
  - hard links across bind mounts, which link(2) refuses with EXDEV.
- CI and the self-hosted runners are in scope.

## Baseline

- Head 00a70467: `git diff --shortstat origin/main...HEAD` = 8 files, +452/−5 (457).
- R1 CI at 00a7046 was green (bats tests and reconcile ci-red); the dev reported it with the T5 smoke.
- Callers: run.sh is the only caller of chela-adversary.sh (`grep -rn chela-adversary scripts/ tests/`). The `wait` mode has no caller other than the prompt.

## Gate Compliance

Unchanged from the parent:
- E2E N/A (a CLI script library; bats is the surface);
- Vera N/A (nothing user-facing; the output is never posted, ops#144);
- docs: the run.sh header now, user docs in PR-D;
- deploy: none;
- version bump and M8 at the release.

## Risks

| Risk | Mitigation |
|---|---|
| The guard denies `.chela-wait.sh` | C2b-B1 is a stop-and-report point |
| `setsid` forks (group leader), so CPID ≠ PGID | the S1 row asserts no stub pid survives; if it fails, use `setsid --wait` plus recording `$!` from inside the child (`echo $$ > $OUT/chela/pgid` before exec) |
| Size over 650 | fold order in T6 |
| bwrap rows flaky under host load | one full-file run under nice + timeout; CI is binding |

## Confidence

8/10. The design removes the cause, not the instances. The open items are B1 (guard behaviour on the dot-file) and S1 (the setsid semantics), and each has a direct row.
