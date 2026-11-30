---
status: pending
issue: gobikom/agent-devops#1456 (PR-C2b v2; replaces gobikom/prp-framework#297, closed at R2)
base: origin/main 3983aea376febde0e95fb9294c4cd2a53e7d55ed (C2a #296 merged)
start-tree: gobikom/prp-framework#297 head 0680c206278491934fb4bf49dbb6bd295a8df214 (squashed into one commit on the new branch)
mode: fast-track delta plan, Design-first (--alternatives 2)
runner: bats 1.13.0 (tests/scripts/*.bats), python3 -I, bash
tier: gate (scripts/**, tests/**; pr-risk-tier at the head decides and can only raise this)
author: psak (plan only; implementer = dev-claude-opus via /prp-core:prp-implement)
parents (BINDING, same directory): interrogate-c-runner-20261130.plan.md, interrogate-c2b-runner-20261201.plan.md, interrogate-c2b-r1fix-20261201.plan.md
---

# PR-C2b v2: one exit funnel for the interrogate runner, plus capped chela bytes and uniform limits

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

#297 reached its R2 at 0680c20 (run 20261130T193752Z-8c7ab8b6). Its R1 families A (host ops on a chela-writable dir) and B (the guard denies the wait) were confirmed fixed. R2 then found three Importants:
- code -7289716150: the leftover tar is uncapped (`chela-adversary.sh:62-63`). The file header itself promises "capped bytes on a pipe", so this is the tail of family A.
- silent -7289718069 (a): a signal during the EXIT `cleanup` runs `interrupted` again. That prints a second `INTERROGATE:` line (`done — …` then `void — interrupted`) and aborts the cleanup (`run.sh:54,72-78,123,129`). psak reproduced it.
- silent -7289718069 (b): `final "void — wait script not written"` (`run.sh:151`) fires after chela was launched (`run.sh:142-145`) with no reap, so `cleanup` runs `rm -rf "$OUT/chela-work"` under a live chela.

Security -7289717004 adds two Mediums: chela and the P7 commit run without the `ULIM` wrapper, and P7 has no time bound.

(1) is a repeated family and (2)/(3) break the PR's own core invariant, so the merger accepted-Important route does not apply. psak closed #297 and re-scoped it here (precedents: chela#964→#966, so-console#1 close+replace). The fix is **one lifecycle mechanism**, not three per-site patches.

## Invariant

**Invariant:** (a) on every path, including a signal at any point (before or after the chela launch, during the final print, during cleanup), the runner prints **exactly one** `INTERROGATE:` line, as its last stdout line. (b) The host never deletes in a sandbox-writable dir while any process it started (claude KPID, the chela process group CPID) may be alive. Every exit path reaps first: TERM, a bounded wait, then KILL, and only then any `rm`. (c) Every byte that comes from chela's work dir and reaches host disk is capped: result.json 1 MiB, findings.md 1 MiB, the leftover tgz 16 MiB. A truncation is logged to `$DIR/cleanup.log`. (d) Every sandbox run (claude, chela, each `inside` extraction, P7) goes through the same `ULIM` wrapper and a `timeout`. The R1-fix invariant (host writes into sandbox-writable dirs only before that sandbox starts, or as the final rm after every sandbox has exited) and the parent invariants stay binding.

**Verified by:** rows V2-1..V2-5 below (one `@test` each in `tests/scripts/interrogate-run.bats`), plus every existing R1-R20, C2b-M1..M4, C2b-A1..A5, B2, S1, S2 and E1 row staying green. CI (bats tests, reconcile ci-red) must be green at the head.

## Design Alternatives

### Boundary cases (task table)

| # | Case | Required outcome |
|---|---|---|
| BC1 | a signal before chela or claude starts | one `void — interrupted` line; cleanup ran |
| BC2 | a signal while claude/chela run (existing S1) | both reaped, one line |
| BC3 | a signal while `cleanup` runs, after a final message was chosen | still exactly one line (the first message chosen); cleanup completes |
| BC4 | a signal between the choice of the final message and its print | exactly one line |
| BC5 | a `final` failure after the chela launch (e.g. wait script not written, settings, scratch commit) | the chela PGID is gone before `chela-work` is removed; one line |
| BC6 | a normal `done` path | unchanged output; reap is a no-op |
| BC7 | a chela that leaves a huge untracked file | the tgz is ≤ 16 MiB; a truncation note is in cleanup.log; no void for that alone |
| BC8 | ulimit -u applied in the chela, `inside` and P7 sandboxes | each records the limit |
| BC9 | P7 hangs (stub git sleeps) | the run ends within the P7 bound with one `void — scratch commit failed` line |

### D1: single exit funnel (SELECTED)
Invariant: as above, restated verbatim.
- One function `exit_once MSG`, guarded by a `FINAL_DONE` flag. It sets `FINAL_DONE=1`, then `trap '' INT TERM HUP`, then `reap`, then `cleanup`, prints the one line, `trap - EXIT`, `exit 0`.
- `final()` becomes `exit_once "$1"`. `interrupted()` becomes `exit_once "void — interrupted"` (a second call while FINAL_DONE=1 returns at once; the traps are already ignored, so it cannot run).
- `trap 'exit_once "void — unexpected exit"' EXIT` replaces `trap cleanup EXIT`, so a `set -u` or other unexpected exit also prints one line.
- `reap()`: for KPID and the CPID group, TERM, then up to 10 s of `kill -0` polling, then KILL, then `wait`. This is a no-op when both are empty or gone.
- The wait script is written **before** the chela launch (before any sandbox starts), so the only failure that could fire there runs with nothing alive.

| Boundary case | Handled how | Test |
|---|---|---|
| BC1 | traps installed before any work; reap no-op | existing S1 (extended to assert one line) |
| BC2 | reap kills KPID + PGID | C2b-S1 |
| BC3 | traps ignored inside exit_once before cleanup | V2-1 |
| BC4 | FINAL_DONE set before trap '' (one-instruction window; a re-entry returns) | V2-1 (same stub, signal sent at the earliest marker) |
| BC5 | reap before cleanup in exit_once | V2-2 |
| BC6 | same funnel, R15/R16 unchanged | R15, R16 |
| BC7 | `head -c 16777216` on the tar pipe + cap check | V2-3 |
| BC8 | ULIM prefix on CSB runs and P7 | V2-4 |
| BC9 | `timeout -k 10 300` around P7 | V2-5 |

Est. changed lines: about +60 over 0680c20 (run.sh +35, chela-adversary.sh +8, tests +45, fixtures +5) · Files: run.sh, chela-adversary.sh, interrogate-run.bats, fixtures/interrogate/{claude,chela}
Covers all boundary cases: yes
Channels trusted: none new (test-only env hooks, which follow the existing `PRP_INTERROGATE_RUN_TEST_*` pattern, are inert unless set to 1)

### D2: patch each site (REJECTED)
Invariant: as above, restated verbatim.
- Add `trap '' INT TERM HUP` at the top of `final()` and `cleanup()`, reap at the top of `cleanup`, move the wait-script write before the launch.

| Boundary case | Handled how | Test |
|---|---|---|
| BC1-BC2, BC5-BC9 | per site | as D1 |
| BC3 | trap '' in cleanup | V2-1 |
| BC4 | **not covered**: `final` prints, then `exit 0` runs the EXIT trap → cleanup; a signal between the printf and the trap '' in cleanup can still reach `interrupted`, which prints a second line unless every site re-checks a flag, and a flag is D1 | — |

Est. changed lines: about +50 · Files: same
Covers all boundary cases: no (missing: BC4; the print-vs-cleanup order is still spread across sites, which is the family R2 found)
Channels trusted: none new

SELECTED: D1 — rule step 1 decided (D1 covers every boundary case; D2 misses BC4)
REJECTED: D2 — failed step 1: BC4, the print/cleanup ordering stays per site

## Delta (over the 0680c20 tree)

### run.sh
1. Replace `final()` (`:54`) with:
   ```bash
   FINAL_DONE=0; KPID=""; CPID=""; CLONE_ID=""
   exit_once() {
     [ "$FINAL_DONE" = 1 ] && return 0
     FINAL_DONE=1; trap '' INT TERM HUP
     reap; cleanup
     printf 'INTERROGATE: %s\n' "$1"; trap - EXIT; exit 0
   }
   final() { exit_once "$1"; }
   ```
   `cleanup` must tolerate running before `$S`, `$OUT/chela-work` or `CLONE_ID` exist (it already does: `rm -rf` on a missing path and the `[ -z "$CLONE_ID" ]` guard).
   **Order matters:** `cleanup()` and `reap()` are defined before the first `final` call. Move the `cleanup` definition (`:71-77`) above `:55` and set `trap 'exit_once "void — unexpected exit"' EXIT` and `trap 'exit_once "void — interrupted"' INT TERM HUP` right after the definitions, before line 55's first check. Delete the old `interrupted()` (`:122-128`), `trap cleanup EXIT` (`:78`) and `trap interrupted …` (`:129`).
2. `reap()`:
   ```bash
   reap() {
     local t=0
     [ -n "$KPID" ] && kill -TERM "$KPID" 2>/dev/null
     [ -n "$CPID" ] && kill -TERM -- "-$CPID" 2>/dev/null
     while [ "$t" -lt 10 ] && { { [ -n "$KPID" ] && kill -0 "$KPID" 2>/dev/null; } || { [ -n "$CPID" ] && kill -0 -- "-$CPID" 2>/dev/null; }; }; do sleep 1; t=$((t + 1)); done
     [ -n "$KPID" ] && kill -KILL "$KPID" 2>/dev/null
     [ -n "$CPID" ] && kill -KILL -- "-$CPID" 2>/dev/null
     wait 2>/dev/null; return 0
   }
   ```
   On the normal path KPID and CPID have already been waited, so `kill -0` fails at once and the loop does not sleep (R15/R16 timing unchanged).
3. Write `.chela-wait.sh` (`:150-151`) **before** the `if [ "$CHELA_MODEL" != none ]` block (`:130`). It only names `$OUT/chela/...` paths, so it needs nothing from that block. `$S` exists from `:83`.
4. P7 (`:175`): `SHA=$(timeout -k 10 "${PRP_INTERROGATE_P7_TIMEOUT:-300}" bwrap "${SB[@]}" -- "${ULIM[@]}" /usr/bin/bash -c '…' 2>/dev/null)`. The env override exists for V2-5 only; validate it with `^[0-9]+$` or fall back to 300.
5. Pass the limit to chela: append `--ulimit-nproc "$NPROC"` to the chela-adversary.sh argv (`:142-144`).
6. Test hooks (each a single line, inert unless `=1`, same pattern as `PRP_INTERROGATE_RUN_TEST_PLANT_GUARD`):
   - `PRP_INTERROGATE_RUN_TEST_FAIL_AFTER_LAUNCH=1` → `final "void — test failure after launch"` placed right after `CPID=$!` (step 3 moves the wait-script write before the launch, so a wait-script failure can no longer stand in for "a failure after launch").
   - `PRP_INTERROGATE_RUN_TEST_SLOW_CLEANUP=1` → `cleanup` writes `$OUT/cleanup.started`, sleeps 3 s, then writes `$OUT/cleanup.done` at its end.

### chela-adversary.sh
1. Accept `--ulimit-nproc N` (validated `^[1-9][0-9]*$`, otherwise usage). Build `UL=(/usr/bin/bash -c 'ulimit -u "$1" || exit 1; shift; exec "$@"' -- "$N")` and run it after `--` in both the chela bwrap (`:53-57`: `-- "${UL[@]}" chela …`) and `inside()` (`:59`: `-- "${UL[@]}" /usr/bin/bash -c "$1"`).
2. Cap the leftover (`:62-63`):
   ```bash
   CAP=16777216
   inside 'set -o pipefail; cd wt && git … ls-files -o --exclude-standard -z | tar --null -T - -czf -' \
     | head -c "$((CAP + 1))" > "$LEFT"; rcs=("${PIPESTATUS[@]}")
   if [ "$(stat -c %s -- "$LEFT" 2>/dev/null || echo 0)" -gt "$CAP" ]; then
     truncate -s 0 -- "$LEFT"; echo "leftover over ${CAP} bytes: dropped" >> "$DIR/cleanup.log"
   elif [ "${rcs[0]}" != 0 ]; then echo "leftover tar failed rc=${rcs[0]}" >> "$DIR/cleanup.log"; fi
   ```
   An over-cap archive is dropped (emptied), never kept truncated: a cut gzip is unusable and a partial file is misleading. `head` closing the pipe early gives tar a SIGPIPE; that rc is expected and is not logged as a failure when the cap branch fires. Keep the existing `tee … >&2` behaviour only for the failure message (the stderr line is what R16/E1 rely on, if any — check before changing).
3. Update the header (`:9-10`): "result.json and findings.md capped at 1 MiB, the leftover tgz at 16 MiB (over → dropped, logged)".

### Fixtures
- `fixtures/interrogate/chela`: on `CHELA_STUB_BIG_LEFTOVER=1`, write a 20 MiB file of `/dev/urandom` (incompressible) into the wt; on any run, append `ulimit -u` to `$PRP_INTERROGATE_SCRATCH/.probe/ulimit.chela` (that is the chela work dir; the test reads it before cleanup through the stub, or the stub copies it into `$DIR` via stdout — choose the simplest path that the A5 split allows and say which in the PR body).
- `fixtures/interrogate/claude`: unchanged unless V2-4 needs it.
- P7 hang for V2-5: put a `git` shim first on PATH inside the sandbox only when `PRP_INTERROGATE_RUN_TEST_P7_HANG=1` (it `sleep 600`s on `commit`). If a shim costs more than about 8 lines, instead set `PRP_INTERROGATE_P7_TIMEOUT=2` and use the existing R13 failure shape, asserting elapsed time < 30 s.

## Rows (new; one `@test` each in interrogate-run.bats)

| # | Case | Expect |
|---|---|---|
| V2-1 | `SLOW_CLEANUP=1` happy path with the claude stub; send SIGTERM to the runner once `$OUT/cleanup.started` exists | stdout has exactly one `^INTERROGATE:` line and it is the `done …` line (the message chosen first); `$OUT/cleanup.done` exists; exit 0 |
| V2-2 | chela stub on (it sleeps 60 s), `FAIL_AFTER_LAUNCH=1` | one `void — test failure after launch` line; the chela stub PID (the stub prints `STUB_PID=<pid>` first on its stdout, which lands in the runner-owned `$OUT/chela-launcher.log` / chela stdout log; chela cannot write `$OUT/chela`) is not alive (`! kill -0`); `$OUT/chela-work` does not exist; wall time < 30 s |
| V2-3 | `CHELA_STUB_BIG_LEFTOVER=1` | `$OUT/chela-leftover.tgz` size ≤ 16777216 (0 here, dropped); `$OUT/chela/cleanup.log` contains `over 16777216 bytes`; the verdict is not void for that reason |
| V2-4 | chela stub on; the claude stub's probe and the chela stub each record `ulimit -u` | every recorded value equals NPROC as computed (or is numeric and not `unlimited`); P7's limit is checked by having the P7 bash command append `ulimit -u` only under the existing test hook path, or fold into V2-5 if that costs > 6 lines |
| V2-5 | P7 hang (shim or `PRP_INTERROGATE_P7_TIMEOUT=2`) | one `void — scratch commit failed` line within 30 s |

Plus extend C2b-S1: assert exactly one `^INTERROGATE:` line (count = 1), not just its presence.

## Files to Change (vs origin/main, on top of the 0680c20 tree)

| File | Action |
|---|---|
| `scripts/review/interrogate/run.sh` | CREATE (0680c20 version + Delta run.sh 1-6) |
| `scripts/review/interrogate/chela-adversary.sh` | CREATE (0680c20 version + Delta chela 1-3) |
| `scripts/review/interrogate/guard-hook.py` | UPDATE (unchanged from 0680c20) |
| `tests/scripts/interrogate-run.bats` | CREATE (0680c20 + V2-1..V2-5, S1 count) |
| `tests/scripts/fixtures/interrogate/{claude,chela}` | CREATE (0680c20 + fixture deltas) |
| `tests/scripts/interrogate-guard.bats`, `interrogate-validate.bats` | UPDATE (unchanged from 0680c20) |

## Tasks

1. **T0 branch:** `git fetch origin && git worktree add -b feat/interrogate-c2b-v2 ~/repos/agents/prp-framework-wt-interrogate-c2b-v2 origin/main`, then `git -C <wt> checkout 0680c206278491934fb4bf49dbb6bd295a8df214 -- scripts/review/interrogate tests/scripts` and verify `git -C <wt> diff --cached --stat` lists exactly the 8 files of #297. Commit as "feat(interrogate): C2b runner from #297 @0680c20 (agent-devops#1456)". Unset upstream and push with `push origin HEAD:refs/heads/feat/interrogate-c2b-v2` (the branch-from-origin/main guard).
2. **T1 run.sh funnel** (Delta run.sh 1-3, 6). VALIDATE: `bash -n scripts/review/interrogate/run.sh`, then `nice -n 19 timeout 1800 bats -f 'R1[0-9]|R[1-9] |C2b-S1|V2-1|V2-2' tests/scripts/interrogate-run.bats`.
3. **T2 caps + ULIM** (Delta run.sh 4-5, chela 1-3, fixtures). VALIDATE: `bash -n scripts/review/interrogate/chela-adversary.sh`, then `nice -n 19 timeout 1800 bats -f 'R16|R17|R18|C2b-A|C2b-E1|V2-3|V2-4|V2-5' tests/scripts/interrogate-run.bats`.
4. **T3 full suite once:** `nice -n 19 timeout 2400 bats tests/scripts/interrogate-*.bats`. Then the T5 live smoke from the R1-fix plan again, with chela on; put its evidence in the PR body.
5. **T4 size + PR:** `git diff --shortstat origin/main...HEAD` ≤ **700** (policy max 800). Over → fold V2-4 into V2-5/R18 first, then STOP and report `[DELEGATE-BLOCKED] phase=impl reason=size`. Open the PR titled "feat(interrogate): C2b v2 — bwrap runner with a single exit funnel (agent-devops#1456)". The body carries: the Invariant + Verified-by lines; this plan's path and the three parents; "Replaces #297 (closed at R2)" with the three R2 comment links; the T5 evidence; residuals r1-r6; "ก ทั้งคู่" with follow-up agent-devops#1463. Label `ci-change` is not needed (no .github change); the gate tier comes from scripts/**.
6. **T5 review:** R1 `/prp-core:prp-review-agents <N> --l2-comments` FULL-DIFF, in parallel with CI. Clean → L2 recipe → merger ping → `[DELEGATE-DONE]`. One fix commit allowed (R2 full-diff). Any family seen in #297 (A: host ops on sandbox-writable paths / uncapped bytes; B: the guard denying the wait; L: lifecycle / one-line / reap order) again → `[DELEGATE-ESCALATE]`. A new-family Important → `[DELEGATE-ESCALATE]` with the finding. NEVER R3.

## Gate Compliance

Unchanged from the parents:
- E2E: N/A (a CLI script library; bats is the test surface).
- Vera: N/A (nothing user-facing, and the output is never posted, ops#144).
- Docs: the run.sh/chela-adversary.sh headers; the user docs come with PR-D.
- Deploy: none.
The version bump and M8 happen at the release after PR-D.

## NOT Building

- PR-D (brief.md, the `prp-review-agents --interrogate` wiring, the README).
- Network isolation (r6, agent-devops#1463).
- Any guard-hook.py change beyond the 0680c20 tree.
- Splitting the leftover archive or keeping a truncated archive.

## Threat model / Out of scope

As the parents: the reviewed code and everything chela/claude write are attacker-controlled; the host runner, bwrap and the CI runner are trusted. New here: the signal sender is the operator or the CI runner (trusted, but arbitrary timing). A host without `timeout`, `head` or `stat` from coreutils is out of scope (the CI runner has them).

## Baseline

At 0680c20 (dev's R1-fix run, recorded in #297's body): the full interrogate bats suite green, CI pending at that head. Callers: `run.sh` is not yet called by anything (PR-D wires it); `chela-adversary.sh` is called only from `run.sh:142`. `final` call sites: run.sh :55-63, :69, :80, :87, :111, :118, :132, :151, :173, :179, :193-194 (all move to `exit_once` through the `final` alias, so none change text).

## Risks

| Risk | Mitigation |
|---|---|
| `exit` inside a trap handler in bash re-runs the EXIT trap | `trap - EXIT` before `exit 0` in exit_once |
| V2-1 timing flakes under host load | wait for the `cleanup.started` marker, never a fixed sleep; 3 s cleanup sleep |
| `kill -0 -- -PGID` portability | Linux CI only; same mechanism S1 already uses |
| size past 700 | fold V2-4, then STOP |

## Confidence

8/10. The mechanism is small and each arm has a row; the risk is bats timing on V2-1/V2-2 under load.

## R1 amendment (psak, 2026-12-01, after #298 R1 run 20261130T202351Z-c93433f0 @145aebb)

R1 had one Important: silent, family L. A signal can land in the one-statement window between `cmd &` and `X=$!` (run.sh:165-166 chela, :182-186 claude). The PID variable is still empty, so `reap` signals nothing. The bare `wait` then holds the exit until the child's own timeout (up to 90 min). psak verified this against the code at 145aebb. A silent Medium (probed) found that the KILL step reaches only claude's `timeout` PID, so bwrap and claude can survive it. The D1 boundary table missed both cases. They are added here, which makes this the re-plan of the family. It is not a patch.

**Invariant addition (a'):** a child's PID or PGID is recorded before any signal can be handled after its launch, and reap signals **process groups** for both children.

| # | Case | Required outcome | Row |
|---|---|---|---|
| BC10 | a signal in the window between launch and PID record (chela or claude) | the child is reaped promptly (≤ reap bound + 5 s), one line | V2-6 |
| BC11 | reap KILL with claude ignoring TERM | the whole claude process group is gone (timeout, bwrap, claude) | V2-6 (same row, stub claude traps TERM) |

**Fix (D1, unchanged mechanism):**
1. Around each launch: `trap '' INT TERM HUP; <cmd> & X=$!; trap 'exit_once "void — interrupted"' INT TERM HUP`. A signal that arrives while the traps are ignored is lost. That is acceptable: a signal sent in that window is dropped, and the run ends normally later. Record that trade-off in a comment. If a test shows the signal must not be lost, use a `PENDING_SIG` flag set by a no-op trap and checked right after re-arming.
2. Start claude under `setsid` like chela. Then KPID is its PGID, and `reap` sends `-$KPID` for TERM, `kill -0` and KILL.
3. One fault-injection row, V2-6. A test hook (inert unless `=1`) sleeps 2 s between the launch and the PID record, and the test signals during that sleep. Assert one line, that the stub's whole group is gone, and a wall time well under the stub's own sleep.

**Security Mediums (psak decision):**
- **(1) stream.jsonl rewrite via /proc/<claude>/fd/1** becomes **residual r7**. Fix the false run.sh header claim in this PR so it says stream.jsonl is written by the sandboxed claude and can be rewritten by sandboxed tools, and that the verdict is advisory only. Design follow-up: agent-devops#1467 (nested PID namespace or a host-side recorder). Rationale: a real fix needs a second PID namespace for the tools. That is a design change outside this PR. The output is advisory and never posted (ops#144), so a forged verdict gates nothing.
- **(2) no memory cap:** bwrap 0.9.0 supports `--size`. Put `--size 268435456` (256 MiB) before each `--tmpfs` in the base profile (run.sh:118, `/tmp` and `$HOME`). Process RAM limits (a cgroup MemoryMax) stay out of scope and are noted as part of r7/r6 residuals in the PR body.

**Size:** expected about 640, HARD STOP 700. This is the one fix commit, followed by R2 FULL-DIFF (gate tier). R2 with any Critical, or any family-L or family-A Important, means close and escalate to นุด. Never R3.
