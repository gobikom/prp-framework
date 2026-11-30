---
status: pending
issue: gobikom/agent-devops#1456 (PR-C = C1 + C2, stacked)
base: origin/main after PR-B3c (gobikom/prp-framework#293) merges; both C1 and C2 branch from origin/main
mode: fast-track (design-first: security / isolation / parser; Phase 4.1 run, 3 alternatives)
tier: gate (scripts/**, tests/**; pr-risk-tier at the head decides)
runner: bats 1.13.0 (tests/scripts/*.bats), python3 -I, bubblewrap (CI installs it: .github/workflows/ci.yml:53-60)
author: psak (plan only; implementer = dev-claude-opus via /prp-core:prp-implement)
inputs: parent plan T10-T12 (interrogate-advisory-pre-r1-20261129-1905.plan.md:359-420); b2v2 P1-P5 + r1-r5 (interrogate-b2v2-allowlist-20261130.plan.md:360-376); b2v3 P1-amended/P4/P7 (interrogate-b2v3-guard-20261130.plan.md:194-201); #1456 comments 7273785787, 7274277177; Medium F13 (issuecomment-7273245226)
---

# PR-C: guard hardening (C1) and the isolated runner (C2)

## Summary

Guard v4 (#292, main 6417b1b) is a tripwire for Agent/Task/Bash only. PR-C does two things:
- **C1** closes the guard gaps found after #292: unguarded tools, Agent isolation keys, SIGTERM/SIGHUP fail-open, the cargo `--` tail, git `%G`, and Bash allows not logged (F13).
- **C2** builds the boundary the guard header promises ("the boundary is PR-C's isolation"). It runs the `claude -p` orchestrator and the chela adversary inside a bubblewrap filesystem sandbox, with a whitelisted env, and the runner writes every piece of evidence from outside the sandbox.

`brief.md` (parent T9) moves to **PR-D**, which also teaches the hint line and "no cd, absolute paths" (b2v3 note).

## Measured inputs (2026-11-30, this session)

| Fact | Value | Source |
|---|---|---|
| Pilot tool use, 9 streams | Bash 480, Read 36, Monitor 24, Agent 23, Write 7, ScheduleWakeup 6, ListAgents 3, ToolSearch 2 | `~/.task-state/psak/pilot-pstack/*/*/stream.jsonl` |
| Pilot Agent input keys | only description, effort, model, prompt, subagent_type; subagent_type always `general-purpose` | same |
| Guard tool filter | `if tool not in ("Agent","Task","Bash"): return ... None` | guard-hook.py:260 (main 6417b1b) |
| Guard time bound | SIGALRM 10 s; no SIGTERM/SIGHUP handler (default action = die with 143/129 = non-blocking) | guard-hook.py:36, 328-331 |
| cargo tail | `pre = args[1:args.index("--")] if "--" in args else args[1:]`, so `cargo test -- --logfile PATH` is unchecked and writes PATH | guard-hook.py:221 |
| Bash allows | not logged (`if denied or tool != "Bash": record(...)`) | guard-hook.py:341 |
| bwrap spike | claude 2.1.332 `-p` under `--ro-bind / / --dev /dev --proc /proc --tmpfs $HOME` with only the npm prefix and `~/.claude/.credentials.json` bound read-only authenticated and ran Bash; /etc read-only, `~/.ssh` absent, work dir writable; without `--dev /dev`, /dev/null gives "Permission denied" | spike, this session |
| Host | `/usr/bin/bwrap`, `kernel.unprivileged_userns_clone=1`; `git` on PATH = `~/ops/bin/git-guard`; cargo not on PATH; node/npm `/usr/bin`; bats `~/.npm-global/lib/node_modules/bats` | `command -v`, sysctl |
| claude flags | `--tools <list>`, `--setting-sources ""`, `--strict-mcp-config`, `--add-dir` work; `--safe-mode` disables hooks, so it is NEVER used | spike |
| Existing pattern | `scripts/review/sandbox.sh` (#160): `--clearenv`, `/usr` ro, selected `/etc` files ro, `--dev /dev --proc /proc --tmpfs /tmp --tmpfs $HOME`, harness package root via `resolve-pkg-root.sh`, `--die-with-parent`, `ulimit -u` | sandbox.sh:43-99 |
| CI | ubuntu-24.04 installs bubblewrap and sets `apparmor_restrict_unprivileged_userns=0` | ci.yml:53-60 |

## Invariants

**C1 Invariant:** **The hook is registered with matcher `*`, so it judges every tool call. It allows a call only if:**
- **(a)** the tool is one of `Agent, Task, Bash, Read, Grep, Glob, Write, Edit`;
- **(b)** for Agent/Task, the input keys are a subset of `{description, prompt, model, effort, subagent_type}`, `model` is in the allowed set, and `subagent_type` is absent or exactly `general-purpose`;
- **(c)** for Bash, the v4 rules hold, with two changes: cargo has no `--` tail, and git FMT has no `%G`;
- **(d)** every Agent/Task/Bash allow is written to the guard log before exit 0.

**Every other outcome exits 2 with the deny JSON:** a deny, an internal error, the 10 s alarm, SIGTERM, SIGHUP or SIGINT. Read/Grep/Glob/Write/Edit are allowed and not logged; their paths are bounded by C2, not by the guard (residual r2).

Verified by: rows C1-1 to C1-14 below, one `@test` each, asserting the exit code and, for denies, the deny JSON (decision, matched) plus "never `internal-error`" unless the row says so. Also, G37 is rewritten: "tools other than Bash, Agent, Task and the read/write set deny".

**C2 Invariant:** **The `claude -p` child and the chela child both run inside bwrap. What each one can reach is limited to:**
- read-only: `/usr`, the named `/etc` files, R (the private clone), the claude/chela package roots, the bats prefix, and the credential file;
- read-write: S, `$OUT/guard` and `$OUT/cargo-target`, plus a private tmpfs `/tmp` and `$HOME`.

**The author worktree, the real `$HOME` (`.ssh`, `.config`, `.task-state`, `.git-credentials`), the rest of `$OUT`, and every other host path do not exist inside.** The env inside is exactly the whitelist below; no `*_TOKEN`/`*_KEY`/`GH_*` variable is ever passed. **If any precondition cannot be established, the run voids before the child starts (fail-closed).** Precondition failures:
- bwrap missing;
- the bwrap probe fails;
- `$OUT` is inside a git work tree;
- the credential file is missing;
- the clone fails;
- S/wt cannot be prepared.

**The runner writes all evidence outside the sandbox, and always prints exactly one final `INTERROGATE:` line and exits 0, except on bad arguments (exit 2).**

Verified by: rows R1-R20 below. R6-R9 and R18 run the real bwrap in bats, with a stub `claude` that probes from inside and writes its observations into S. The runner reads them back after exit.

## Boundary cases — C1 (one `@test` each, `tests/scripts/interrogate-guard.bats`)

| # | Input | Expect |
|---|---|---|
| C1-1 | `tool_name` Monitor, ScheduleWakeup, ToolSearch, ListAgents, WebFetch, NotebookEdit, CronCreate | DENY exit 2, matched = the tool name, reason "tool not allowed" |
| C1-2 | Read, Grep, Glob, Write, Edit with any `tool_input` dict | exit 0, empty stdout, no log line |
| C1-3 | `tool_name` "bash" / "agent" (case) and "" | DENY |
| C1-4 | Agent `{model: opus, subagent_type: "general-purpose"}`; Agent with no subagent_type | ALLOW, logged |
| C1-5 | Agent `subagent_type: "Explore"` / `"claude"` / `null` / `1` | DENY matched `subagent_type` |
| C1-6 | Agent with `isolation: "worktree"`, `run_in_background: true`, `cwd`, any unknown key | DENY matched = the first offending key (sorted) |
| C1-7 | Task with the same inputs as C1-4..C1-6 | same results as Agent |
| C1-8 | guard blocked on stdin (`sleep` holds the pipe), then SIGTERM | exit 2, one deny JSON, matched `signal` |
| C1-9 | the same with SIGHUP, and with SIGINT | exit 2 |
| C1-10 | `cargo test -- --logfile /tmp/x`, `cargo build --`, `cargo test --` | DENY ("cargo: no -- tail") |
| C1-11 | `cargo test`, `cargo test -p name`, `cargo check` | ALLOW (cargo is not on the bats PATH; the guard does not execute it) |
| C1-12 | `git log --format=%G?`, `--format=%GS`, `--pretty=format:%GK`, `%g` lowercase ALLOW only if v4 allowed it | `%G` DENY; others unchanged |
| C1-13 | an allowed Bash call | exit 0, one log line `{"tool":"Bash","decision":"allow","command":...}` |
| C1-14 | an allowed Bash call with an unwritable guard log | DENY matched `guard-log` |

**F13 in validate.py (C1 scope, about 10 lines):** F13 checks the model only on lines with `tool` in `{Agent, Task}`. A line with `tool: "Bash"` and `decision: "allow"` is valid without a model. A line with any other `tool` value voids. Rows: `interrogate-validate.bats` F13a (a Bash allow line keeps the run valid), F13b (an Agent allow line without a model still voids), F13c (`tool: "Monitor"` allow voids).

## Boundary cases — C2 (one `@test` each, `tests/scripts/interrogate-run.bats`)

Stubs go in `tests/scripts/fixtures/interrogate/`:
- `claude` (a bash stub): records its argv and env to `$S/.probe/argv` and `$S/.probe/env`; runs the probes named by `STUB_PROBES`; writes a fake stream with Agent calls for the expected models, plus the report; exits `$STUB_RC`.
- `chela` (a stub): writes `result.json`, `findings.md`, `exit.txt` and `done` in the B3c contract shapes.

| # | Case | Expect |
|---|---|---|
| R1 | `bwrap` not on PATH | `INTERROGATE: void — bwrap unavailable`, exit 0, the claude stub never ran |
| R2 | a `bwrap` stub that exits 1 on the probe (`bwrap ... -- true`) | `void — bwrap probe failed`, exit 0 |
| R3 | `--out` inside a git work tree (P1-amended) | `void — out dir inside a git work tree`, exit 0, nothing started |
| R4 | `--out` already holds `timing.json` or `stream.jsonl` | exit 2, usage |
| R5 | no `claude` on PATH | `INTERROGATE: skipped — claude CLI not found`, exit 0 |
| R6 | probe: `ls -A "$HOME"`; `test -e` of the real `$HOME/.ssh`, `.config/gh`, `.task-state`, the author worktree path (passed in by the test), and `$OUT/timing.json` | none exist (the stub records `absent` for each); `$HOME` holds only `.claude` |
| R7 | probe: write to R, `/usr`, `/etc/hosts` | each fails (read-only); write to S, `$OUT/guard/x`, `$OUT/cargo-target/x` succeeds |
| R8 | the test exports `GH_TOKEN`, `GITHUB_TOKEN`, `DECOY_SECRET_TOKEN`, `ANTHROPIC_API_KEY` and `SSH_AUTH_SOCK` | none appear in `$S/.probe/env` |
| R9 | env whitelist inside | exactly the keys of the whitelist (below), with the stated values; `GIT_OPTIONAL_LOCKS=0`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1` |
| R10 | claude argv | contains `-p`, `--tools Agent,Task,Bash,Read,Grep,Glob,Write,Edit`, `--setting-sources ""` (an empty argv element), `--strict-mcp-config`, `--settings <OUT/guard/settings.json>`, `--add-dir <S>`, `--permission-mode bypassPermissions`, `--output-format stream-json`, `--verbose`; never `--safe-mode` |
| R11 | settings.json | `hooks.PreToolUse[0].matcher == "*"`, the command is `python3 -I <abs guard-hook.py>`, `timeout` is 30 (above the guard's 10 s); no other top-level keys except `hooks` |
| R12 | P7: the stub writes `$S/wt/new.txt` | after exit, `git -C $S/wt log -1 --format=%s` is the fixed message; `evidence.json.scratch_commit` is the 40-hex SHA |
| R13 | P7 failure: the stub removes `$S/wt/.git` | `void — scratch commit failed` |
| R14 | P5: the author-tree listing changes during the run (the test-only env `PRP_INTERROGATE_RUN_TEST_TOUCH_AUTHOR=1` makes the runner touch a file in the author tree between the before and after listings, outside the sandbox) | `void — author worktree changed` |
| R15 | happy path, `--chela-model none` | `INTERROGATE: done — verdict=valid ...`; validate.py ran with `--expect-models opus,sonnet` and no `--expect-chela` |
| R16 | happy path with the chela stub | validate.py ran with `--expect-chela $OUT/chela`, verdict=valid |
| R17 | chela hook adapter missing, or codex-auth missing | `gpt-sol: skipped — <reason>` in the evidence; validate.py still gets `--expect-chela`, so the verdict is `partial` (B3c CH1) |
| R18 | the chela stub probes as in R6 and R8 | the same absence results (chela runs inside the same profile) |
| R19 | `STUB_RC=124` (the timeout path) | `void — ...exit=124...` (validate.py's reason passes through) |
| R20 | credentials file missing (`PRP_INTERROGATE_CREDENTIALS` points at a missing path) | `void — credentials file missing`, nothing started |

Each test asserts there is exactly one line matching `^INTERROGATE: ` on stdout, and that it is the last line. Each test also asserts that the clone dir is gone after the run (EXIT trap) and that `$OUT/cargo-target` was removed.

## Design Alternatives (Phase 4.1, N=3)

**D1 — strip the env only (P3 as written in b2v2).**
- Unset the token vars, use a temp HOME, use blackhole proxies, and change nothing else.
- Cost: about 60 lines.
- REJECTED:
  - Read/Grep/Glob and every runner row (`bash`/`python3 -I`/`node` scratch scripts, r1) can still open any file the user can: `~/.ssh/id_ed25519`, `~/.task-state`, the author worktree. A fake HOME does not hide the absolute paths, and Read takes absolute paths.
  - The blackhole proxy is advisory: node `fetch` and raw sockets ignore it.
  - The tripwire would stay the only boundary, which is the opposite of the guard header's own contract.

**D2 — bwrap filesystem sandbox (SELECTED).**
- What it is: a per-run bwrap profile that copies `sandbox.sh`'s mount pattern, plus a clearenv whitelist.
- Why:
  - It makes every unguarded path (Read, Write/Edit, runner-row code, cargo build scripts) structurally unable to reach the host files that matter, whatever the guard gets wrong.
  - The spike proved claude authenticates and runs Bash this way.
  - CI already ships bwrap, and the repo already carries the pattern (sandbox.sh), so it adds no new dependency or idiom.
- Sub-decision: run.sh builds its own bwrap argv (about 50 lines) instead of extending sandbox.sh.
  - sandbox.sh binds one bundle read-only at `/bundle`, and its `chela` harness exits 2 (sandbox.sh:89).
  - Changing sandbox.sh would put the #160 review pass in this PR's blast radius.
  - run.sh sources `resolve-pkg-root.sh` and copies the `_common_mounts` order (sandbox.sh:43-47).
- Residuals: r1 (now bounded by the sandbox), r6 (network open, below), and the guard log being forgeable inside (below).

**D3 — drop the runner rows and use `--restricted` without isolation.**
- Remove `bash`/`node`/`python3`/`bats`/`cargo`/`npm` from the guard, run claude with only read-only Bash, and skip the sandbox.
- REJECTED:
  - The adversaries lose proof-by-run, which is the point of interrogate (each finding must be reproduced by a command).
  - Read and read-only Bash (`cat`, `grep`, `sed -n`) still reach every host file, so the confidentiality hole stays.
- Kept as the fallback if นุด vetoes the runner rows (below).

## Runner-row veto (G27-G29, carried from v3, verbatim intent)

The runner rows (`bash`, `node`, `python3 -I`, `bats`, `cargo test|check|build`, `npm test|run NAME`) run code the guard does not inspect (r1). Under D2, that code runs inside the sandbox: no host secrets, R read-only, writes only to S and `$OUT/{guard,cargo-target}`. Its remaining power is the network (r6). นุด may veto the runner rows at any time. The fallback is then D3 for the rows only: C1 deletes them from the guard table, G27-G29 flip to DENY, and D2 stays.

## Threat model

| Actor | Can | Bounded by |
|---|---|---|
| The model (orchestrator or adversary) steered by PR content (prompt injection in the diff) | issue any tool call the harness offers | C1 tool allowlist and Bash grammar (tripwire); C2 sandbox (boundary) |
| Code the model runs via runner rows, build scripts, tests | anything the uid can do inside the sandbox, including the network | C2 mounts and clearenv; r6 accepted |
| A forged guard log written from inside (`$OUT/guard` is rw for the hook) | add fake allow lines, or truncate | consistency check only; validate.py counts on `stream.jsonl` evidence (B3), written by the runner from the child's stdout, outside the sandbox |
| A token refresh attempt | write `.credentials.json` | the credential file is read-only: the refresh fails, the run voids (accepted; a run is under 90 min) |

**Accepted residuals (in the run.sh header and the PR body):**
- **r1:** runner-row code is not inspected (sandboxed).
- **r2:** Write/Edit paths are not guarded (S is the only rw tree that matters; R is read-only).
- **r3:** an unreadable payload with no tool name is allowed.
- **r4:** repo-config execution paths are neutralised by the env (`GIT_CONFIG_NOSYSTEM`, `GIT_CONFIG_GLOBAL=/dev/null`, pagers set to `cat`) and by the R/S/wt local config `core.hooksPath=/dev/null`, `core.fsmonitor=false`.
- **r5:** guard false positives.
- **r6 (new):** the network is open inside the sandbox, because the model API needs it. Code inside can send out what it can read: R (the PR's own code, already on GitHub) and the read-only credential file. **The credential file is the one secret inside.** Mitigation: it is bound read-only at its own path only. No `gh`/`curl`/`wget` exists in the guard table. A future PR may move the credential to a per-run token. Tracked on #1456.

## C2 runner spec (`scripts/review/interrogate/run.sh`)

Usage and steps follow parent T11 (plan :386-405), with these changes and additions:

1. **Preflight, in this order, each failure voiding before anything starts:**
   1. claude is on PATH (else `skipped`, R5);
   2. `--out` checks (R4, R3);
   3. `command -v bwrap`, then the probe `bwrap --ro-bind /usr /usr --dev /dev --proc /proc -- /usr/bin/true` (R1, R2);
   4. the credential file `${PRP_INTERROGATE_CREDENTIALS:-$HOME/.claude/.credentials.json}` is a regular file (R20; never read, only `test -f`).
2. **Layout:**
   - `R` = `review-clone.sh create "$PR" "$HEAD"`;
   - `S=$OUT/scratch` (mode 700) holding `S/wt` = `git clone -q --no-hardlinks R`, checked out detached at HEAD, with local config `core.hooksPath=/dev/null` and `core.fsmonitor=false` (the same is set in R);
   - `$OUT/guard` (700) holds `guard.log` and `settings.json`;
   - `$OUT/cargo-target`.
   - Evidence (`stream.jsonl`, `stderr.log`, `evidence.json`, `timing.json`) is written by the runner into `$OUT` outside the sandbox: the child's stdout and stderr are redirected by the runner.
3. **bwrap profile** (one function `sandbox_args`, shared by claude and chela):
   - `--die-with-parent --new-session --unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try --clearenv`;
   - `--ro-bind /usr /usr`, the `/bin`, `/lib`, `/lib64` symlinks;
   - `--dev /dev --proc /proc --tmpfs /tmp --tmpfs "$HOME"`;
   - `--ro-bind` each of `/etc/resolv.conf /etc/nsswitch.conf /etc/hosts /etc/ssl /etc/passwd /etc/group` that exists, and `/run/systemd/resolve` if it exists;
   - `--ro-bind` the claude package root (via `resolve_pkg_root`) and its bin dir, the bats prefix, the credential file at the same path, and R;
   - `--bind` S, `$OUT/guard` and `$OUT/cargo-target`;
   - `--chdir "$S/wt"`.
   - No `--unshare-net` (r6).
   - The `ulimit -u` wrapper is the one from sandbox.sh:97-99.
4. **Env whitelist** (`--setenv` only, nothing else):
   - `PATH=<claude bin dir>:<bats bin>:/usr/bin`, `HOME=$HOME`, `LANG=C.UTF-8`, `TMPDIR=$S/tmp`, `USER`;
   - `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0`;
   - `GIT_OPTIONAL_LOCKS=0`, `GIT_TERMINAL_PROMPT=0`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_PAGER=cat`, `PAGER=cat`;
   - `CARGO_TARGET_DIR=$OUT/cargo-target`, `CARGO_BUILD_JOBS=2`;
   - `PRP_INTERROGATE_{ALLOWED_MODELS,GUARD_LOG,SCRATCH,ROOT}`.
   - `git` inside resolves to `/usr/bin/git` (the host's git-guard wrapper is not mounted; this is intended).
5. **claude argv:** as row R10, run under `nice -n 19 timeout "$TMO"`. The hook settings are as row R11.
6. **chela-adversary.sh** keeps parent T10 (start/wait, clone into `$DIR/wt`, tar-verify-then-rm cleanup, own `CHELA_HOME`, `fail_mode: closed`, `mcp_servers: {}`, `umask 077`, `done` always written), and adds:
   - chela runs through the same `sandbox_args`, with `--bind "$DIR"` rw and the codex-auth directory `--ro-bind` at its real path (resolved with `realpath`, never read);
   - the hook adapter is checked with `test -x` before start; if it is missing, exit 2 and chela is skipped (R17).
7. **After the child exits** (runner, outside the sandbox):
   1. `wait` chela;
   2. P7: `git --git-dir="$S/wt/.git" --work-tree="$S/wt" -c core.hooksPath=/dev/null add -A && ... commit -q -m "interrogate: scratch work"` (R12, R13);
   3. P5: diff the author-tree listings (R14);
   4. `validate.py "$OUT" --expect-models <from --reviewers> [--expect-chela "$OUT/chela"]`;
   5. timing, then cleanup (cargo-target, CACHEDIR.TAG dirs), then the clone via the EXIT trap;
   6. print the one final line.

## PR stack

| PR | Branch | Files | Size (changed lines, generated excluded) | Order |
|---|---|---|---|---|
| C1 | `feat/interrogate-c1-guard` | `scripts/review/interrogate/guard-hook.py`, `tests/scripts/interrogate-guard.bats`, `scripts/review/interrogate/validate.py` (F13 only), `tests/scripts/interrogate-validate.bats` (F13a-c) | about 140; **hard stop 250** | after #293 merges (it touches validate.py) |
| C2 | `feat/interrogate-c2-runner` | `scripts/review/interrogate/run.sh`, `scripts/review/interrogate/chela-adversary.sh`, `tests/scripts/interrogate-run.bats`, `tests/scripts/fixtures/interrogate/{claude,chela}` | about 450; **hard stop 600** | after C1 merges; **must not merge before B3c #293** (it passes `--expect-chela`) |

Each PR: label `ci-change` if pr-risk-tier says so. Then:
1. CI green;
2. R1 `/prp-core:prp-review-agents <PR> --l2-comments` FULL-DIFF;
3. if clean, the L2 recipe, then merger.

An R1 Critical/Important gets one fix commit, then R2, and only if it is a new family. The same family in R2 means `[DELEGATE-ESCALATE]`; never R3.

## Tasks

1. **C1-T1 guard:** a tool allowlist set; Agent/Task key-set, subagent_type and isolation checks (sorted first offending key); SIGTERM/SIGHUP/SIGINT handlers mapping to `deny("guard interrupted by signal", "signal")`; cargo denies any `--`; the FMT regex rejects `%G`; Bash allows are logged. Update the header's Invariant and Env lines. VALIDATE: `nice -n 19 bats tests/scripts/interrogate-guard.bats`.
2. **C1-T2 validate F13 and its rows.** VALIDATE: `nice -n 19 bats tests/scripts/interrogate-validate.bats`.
3. **C2-T1 run.sh and `sandbox_args`.** VALIDATE: `bash -n` + R1-R15, R19, R20.
4. **C2-T2 chela-adversary.sh.** VALIDATE: `bash -n` + R16-R18.
5. **C2-T3 one live smoke (manual, goko, not CI; evidence pasted into the PR body):**
   - Run `run.sh` on a tiny real PR with `--chela-model none --reviewers "sonnet low"`. Confirm that claude authenticated inside the sandbox, that the hook fired (guard.log has an Agent allow line), and that the run gave the final `done`/`void` line.
   - Also run a deliberate `cat ~/.ssh/id_ed25519` by the adversary. The expected result is DENY by the guard; even without the guard, the file does not exist inside.
   - This proves `--settings` hooks load under `--setting-sources ""`. That has not been measured yet; if it fails, the implementer stops and reports.

## Gate Compliance

- E2E: N/A. This is a CLI script library with no deploy target. bats is the test surface, and CI runs every `*.bats`.
- Vera QA: N/A. Nothing is user-facing; the interrogate output is advisory and never posted (ops#144).
- Docs: the run.sh header documents the usage, the residuals and the veto. The user docs for `/prp-review-agents --interrogate` land with PR-D.
- Deploy: none. Repo scripts only; the version bump and M8 happen at the release after PR-D.

## NOT Building

- `brief.md` and the wiring into `prp-review-agents` (PR-D).
- Network isolation (r6, a follow-up).
- Per-run credential tokens (a follow-up).
- Changes to `scripts/review/sandbox.sh`.

## Confidence

7/10. One risk is unmeasured: whether `--settings` hooks load with `--setting-sources ""`; C2-T3 measures it and is a stop-and-report point. The bwrap behaviour on the hosted runner is covered by the CI install step and by the bats R6-R9 real-bwrap rows.
