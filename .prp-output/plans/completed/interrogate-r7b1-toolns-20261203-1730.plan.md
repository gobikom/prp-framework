---
status: complete
runner: bats
mode: full
---

# Plan: interrogate r7b PR-B1: tool PID namespace (agent-devops#1467 re-scope)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

This plan ports only the tool-PID-namespace part of closed PR gobikom/prp-framework#319 (head 60374dd, branch `fix/interrogate-r7-1467`) onto origin/main 86611f7. The ported pieces are:
- the new `scripts/review/interrogate/tool-ns.sh`;
- the `run.sh` wiring: `CLAUDE_CODE_SHELL_PREFIX`, a pre-start probe, and a hook command that ends in `|| exit 2` with the guard path now passed through `shlex.quote`;
- the stub-claude probe;
- run.bats rows R24, R25 and R30.

The B8 guard (`guard-hook.py`) is not touched. It stays exactly as on main and moves to PR-B2, which gets its own plan.

#319 was closed at R2. Its R2 security pass found one Important in the guard: the `~user` tilde-resolution mismatch, which is in the same family as the R1 HIGH. R1 and R2 found no Critical or Important in the four files ported here. The R2 Lows that apply here:
- the unquoted guard path in the hook command, fixed here with `shlex.quote`;
- nothing else.

## User Story

As the interrogate runner owner, I want every claude Bash tool command (and the PreToolUse guard hook) to run in its own PID namespace with the per-run credential hidden, so that a sandboxed tool cannot open `/proc/<claude>/*` (fd 1 = stream.jsonl, environ, mem) or read the per-run credential through the Bash tool — and so that a guard hook that cannot start blocks instead of allowing.

## Problem / Solution

- **Problem 1:** Bash tool commands currently run in claude's PID namespace. They can open `/proc/<claude>/fd/1` and rewrite stream.jsonl in place. They can also read the access-only credential that is bind-mounted at `$HOME/.claude`.
- **Problem 2:** The hook command is `python3 -I <guard>`. claude blocks only on hook status 2, so a guard that is missing, fails to start, or is killed (status 127, 1 or 137) lets the tool call through.
- **Solution:**
  - `run.sh` sets `CLAUDE_CODE_SHELL_PREFIX=$HERE/tool-ns.sh` inside the claude sandbox.
  - `tool-ns.sh` runs its single argument under `bwrap --unshare-pid --proc /proc` with `$HOME/.claude` and `${GUARD_LOG%/*}/cred` as empty tmpfs.
  - Setup failure exits 2. The command's own status passes through unchanged.
  - Before claude starts, a probe runs `tool-ns.sh` inside the same sandbox. Unless pid 1 is bwrap and both dirs are empty, the run voids.
  - The hook command becomes `python3 -I '<guard>' || exit 2`.

## Invariant

**Invariant (tool-ns):** every claude Bash tool command, and the guard hook, runs inside a fresh PID namespace whose `/proc` shows neither claude nor the per-run credential. If that namespace cannot be set up, no command runs: tool-ns.sh exits 2 and the run voids before claude starts. A guard hook that cannot start, or that dies, returns the blocking status 2.

**Verified by:**
- R30 (tool-ns.sh contract).
- R24 (from claude's side, through the stub: pid1=bwrap, claude invisible, both dirs empty, argc≠1 → 2, while the outer namespace does see claude).
- R25 (a probe failure voids before claude starts and leaves no credential behind).
- R2 settings row (the exact hook command, including the quoting).
- R-env row (the env key list includes `CLAUDE_CODE_SHELL_PREFIX` with the exact path).

## Design Alternatives

Design-first trigger: security / sandbox behaviour.

### Boundary cases (task table)

| # | Boundary case | Expected |
|---|---|---|
| BC1 | Command exits 7 / 1 / 2 / 0 | that status passes through unchanged |
| BC2 | Command reads stdin | stdin reaches it |
| BC3 | Internal sync fd 3 | closed before the command starts (`/proc/self/fd/3` absent) |
| BC4 | Namespace setup fails (uncreatable tmpfs target) | exit 2 with "tool-ns: namespace setup failed"; the command never ran |
| BC5 | `HOME` unset | exit 2; nothing ran |
| BC6 | `PRP_INTERROGATE_GUARD_LOG` unset or relative | exit 2; nothing ran |
| BC7 | argc ≠ 1 (0 or 2 arguments) | exit 2 |
| BC8 | From claude's side: pid 1, claude visible?, `$HOME/.claude`, cred dir | pid1=bwrap, claude count 0, both dirs empty; the outer namespace still sees claude (≥1), which proves the test can tell the two apart |
| BC9 | The probe fails before claude starts | `void — tool namespace probe failed (<reason>)`; no `.probe` dir (claude never ran); no `$OUT/guard/cred` left behind |
| BC10 | Guard hook cannot start or dies (127 / 1 / 137) | the hook command maps it to 2 (`|| exit 2`) |
| BC11 | Guard path with a space or a shell metacharacter | the path is quoted (`shlex.quote`), so the guard still starts |
| BC12 | Stale `$OUT/probe.log` before the run | refused by the pre-existing-output check (usage) |

### D1: shell prefix + per-command bwrap (port of #319)
Invariant: (as above)

| Boundary case | Handled how | Test |
|---|---|---|
| BC1-BC3 | `bash -c` exec chain; status captured after the S marker | R30 lines 1-3 |
| BC4 | S marker on fd 3; no S → exit 2 | R30 `/nonexistent-tool-ns/h` |
| BC5-BC7 | pre-checks before bwrap | R30 last four `run` lines |
| BC8 | stub calls `$CLAUDE_CODE_SHELL_PREFIX` with one argument | R24 |
| BC9 | probe `timeout -k 5 30 bwrap "${SB[@]}" -- tool-ns.sh <probe>` before claude; `PRP_INTERROGATE_RUN_TEST_FAIL_TOOLNS` adds a second argument | R25 |
| BC10 | `+ " || exit 2"` in settings | R2 settings row (exact string) |
| BC11 | `shlex.quote(sys.argv[1])` | R2 settings row, exact string built with `shlex.quote` in the test's own python |
| BC12 | `probe.log` added to the pre-existing-output list | existing pre-existing-output rows loop over the list (check in T3; add `probe.log` to the row's list if the row enumerates names) |

- Est. changed lines: ~95.
- Files: tool-ns.sh (new), run.sh, fixtures/interrogate/claude, interrogate-run.bats, CHANGELOG.md.
- Covers all boundary cases: yes.
- Channels trusted: the `CLAUDE_CODE_SHELL_PREFIX` contract of claude 2.1.334 (one argument, also used for hooks), measured in plan interrogate-cred-pidns-20261202-1900 probe P3.

### D2: put claude itself in `--unshare-pid` (whole-sandbox PID namespace)
Invariant: (as above). Fails BC8. Claude and its tools would share one namespace, so a tool still sees `/proc/<claude>`. That is the r7 defect itself.
- Est. ~10 lines; Files: run.sh.
- Covers all boundary cases: no (missing: BC8; BC4/BC10 are irrelevant).
- Channels trusted: none.

### D3: mount `/proc` with `hidepid=2` in the claude sandbox
Invariant: (as above). Fails BC8. hidepid hides only processes of *other* uids. Claude and its tools share a uid, so `/proc/<claude>` stays visible. It also does not hide `$HOME/.claude`.
- Est. ~5 lines; Files: run.sh.
- Covers all boundary cases: no (missing: BC8, credential hiding).
- Channels trusted: kernel mount option semantics.

SELECTED: D1. Decided at rule step 1: it is the only design that covers every boundary case.
REJECTED: D2 at rule step 1 (fails BC8: tools still see claude). D3 at rule step 1 (fails BC8: same uid, so hidepid does not hide claude, and the credential stays visible).

## Metadata

| Field | Value |
|---|---|
| Type | BUG_FIX (security hardening) |
| Complexity | MEDIUM: 5 files; sandbox wiring, no API/DB |
| Systems | interrogate runner (run.sh), new tool-ns.sh, bats stub |
| Runner | bats (bash); no package manager |
| Type Check | `bash -n scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh tests/scripts/fixtures/interrogate/claude` |
| Lint | `shellcheck -S warning scripts/review/interrogate/tool-ns.sh` (skip if shellcheck absent; CI does not run it) |
| Test | `nice -n 19 bats tests/scripts/interrogate-run.bats` |
| Full suite | `nice -n 19 bats tests/scripts/interrogate-*.bats` |
| Build | N/A (scripts) |
| Tier | gate: `scripts/**` sandbox and security change; label `ci-change`/gate per merger.yaml after CI green |
| Task count | 5 |

## UX Design

```
BEFORE                                      AFTER
claude ─ Bash tool ─ bash -c CMD            claude ─ Bash tool ─ tool-ns.sh CMD
  (same pidns: /proc/<claude>/fd/1 open,       └ bwrap --unshare-pid --proc /proc
   $HOME/.claude cred readable)                  tmpfs $HOME/.claude, tmpfs $GD/cred
hook: python3 -I guard  (127/1/137 = allow)       └ bash -c CMD  (status passed through)
                                            hook: tool-ns.sh "python3 -I 'guard' || exit 2"
                                            pre-start probe: pid1=bwrap, dirs empty, else void
```

| Location | Before | After | Impact |
|---|---|---|---|
| run.sh final line | n/a | new void reason `void — tool namespace probe failed (<200 chars>)` | operator sees why |
| `$OUT/probe.log` | absent | probe output | debugging |

## Mandatory Reading

- P0 `scripts/review/interrogate/run.sh:36-48` (header residuals), `:68` (pre-existing-output list), `:253-262` (CSB, settings hook, SB bind).
- P0 the source diff: `git -C /home/goko/.task-state/psak/tmp/wt-prp-r7 diff origin/main...HEAD -- scripts/review/interrogate/tool-ns.sh scripts/review/interrogate/run.sh tests/scripts/fixtures/interrogate/claude tests/scripts/interrogate-run.bats`. Port it **verbatim** except for the deviations listed under each task.
- P1 `tests/scripts/interrogate-run.bats` helpers `conf`, `go`, `final`, and the R2 settings row (~line 100-108) and env-keys row (~line 86-93).
- P1 `tests/scripts/fixtures/interrogate/claude` (stub; `$P` = `$S/.probe`).

## Patterns to Mirror

| Category | Source | Pattern |
|---|---|---|
| Void funnel | `run.sh` (`final "void — settings not written"`, line 259) | `cmd \|\| final "void — <reason>"` |
| Bounded probe | `run.sh` B12 bwrap probe (row "B12 a hung bwrap probe voids within its 30 s bound") | `timeout -k 5 30 bwrap …` |
| Test-only env | header line 46-47 `PRP_INTERROGATE_RUN_TEST_*` inert unless =1 | `[ "${PRP_INTERROGATE_RUN_TEST_FAIL_TOOLNS:-}" = 1 ] && …` |
| Stub probe | fixture `claude` `STUB_LOCKCRED` | `[ -n "${STUB_X:-}" ] && … > "$P/x"` |
| Bats rows | `@test 'R22 …'` with `conf …; go --chela-model none; final '…'` | same |

## Files to Change

| Action | File | Insert At |
|---|---|---|
| CREATE | `scripts/review/interrogate/tool-ns.sh` (mode 0755) | new: copy from 60374dd verbatim |
| UPDATE | `scripts/review/interrogate/run.sh` | header :42-43 (r7 residual text), :47 (test env list), :68 (`probe.log`), :256-260 (hook command plus `shlex`), after :260 (prefix plus probe) |
| UPDATE | `tests/scripts/fixtures/interrogate/claude` | line 2 doc; after the `ulimit` line, before `STUB_LOCKCRED` |
| UPDATE | `tests/scripts/interrogate-run.bats` | env-keys row; R2 settings row; new R30/R24/R25 before `C2b-M2` |
| UPDATE | `CHANGELOG.md` | `## [Unreleased]` → `### Security` (append bullet) |

## Integration Points

- `run.sh` `SB` array: the prefix env is added with `SB+=(--setenv CLAUDE_CODE_SHELL_PREFIX "$HERE/tool-ns.sh")` after the settings bind. `$HERE` is already visible in the sandbox, because the guard runs from there.
- claude 2.1.334 runs both the Bash tool and hook commands as `$CLAUDE_CODE_SHELL_PREFIX '<cmd>'`. So the guard hook runs inside tool-ns too. It writes `guard.log` in `${L%/*}`, which is not the tmpfs'd `cred` subdir, so its logging is unaffected.
- The guard log dir variable `PRP_INTERROGATE_GUARD_LOG` is already set in the sandbox env (env-keys row).

## NOT Building

- Any change to `guard-hook.py` or `interrogate-guard.bats`: the B8 lstat/readlink walk, the D1 two readings, `~user` resolution, the malformed-payload denies, the scan lstat changes. All of these belong to PR-B2.
- Namespacing in-process tools (Read/Grep/Glob/Write/Edit run inside claude). Their `/proc` and credential reach is the B8 guard's job, PR-B2.
- The hook-time vs open-time race (residual r7′): documented in PR-B2.
- Proof beyond the probe that claude honours the prefix. A live claude smoke is optional and is not a CI row.

## Step-by-Step Tasks

### T1: CREATE tool-ns.sh
- **ACTION:** CREATE `scripts/review/interrogate/tool-ns.sh` from 60374dd verbatim: `git -C /home/goko/.task-state/psak/tmp/wt-prp-r7 show HEAD:scripts/review/interrogate/tool-ns.sh > scripts/review/interrogate/tool-ns.sh && chmod 755 …`.
- **GOTCHA:** the file must be executable in git (`git update-index --chmod=+x` if needed), because claude execs the prefix directly. Its header comment says "probe P3 of plan interrogate-cred-pidns-20261202-1900"; keep that as is.
- **VALIDATE:** `bash -n scripts/review/interrogate/tool-ns.sh && test -x scripts/review/interrogate/tool-ns.sh && git ls-files -s scripts/review/interrogate/tool-ns.sh | grep -q '^100755'` (the last check runs after `git add`).

### T2: UPDATE run.sh
- **ACTION / IMPLEMENT:**
  1. Header: replace the two lines `forgeable from inside: a consistency check. r7: stream.jsonl … (agent-devops#1467).` with: `# forgeable from inside: a consistency check.` and `# r7b (agent-devops#1467): Bash tool commands and the guard hook run under tool-ns.sh in their own PID namespace` / `# with $HOME/.claude and the credential dir hidden, so they cannot open /proc/<claude>/*. In-process tools` / `# (Read, Grep, Glob, Write, Edit) are not namespaced and stream.jsonl stays claude's stdout, so the verdict is` / `# still advisory only. Nothing at run time proves claude honours CLAUDE_CODE_SHELL_PREFIX beyond the probe of` / `# tool-ns.sh itself and the R24/R25 contract rows.`
     - **Deviation from 60374dd:** drop every B8 and "racing symlink r7′" sentence. Those belong to PR-B2.
  2. Test env list: add `, FAIL_TOOLNS (R25)` after `FAIL_CREDSUM (R22)`.
  3. Line 68: insert `probe.log` before `cred-derive.log`.
  4. Settings snippet: `python3 -I -c 'import json, shlex, sys; json.dump({… "command": "python3 -I " + shlex.quote(sys.argv[1]) + " || exit 2", "timeout": 30 …` with the two comment lines from 60374dd above it.
     - **Deviation:** `shlex.quote`, the R2 Low on #319.
  5. After `SB+=(--bind "$S" "$S" --ro-bind …)`: paste the 60374dd block verbatim (2 comment lines, the `SB+=(--setenv CLAUDE_CODE_SHELL_PREFIX …)`, the `TNP=(…)` array, the `FAIL_TOOLNS` line, and the `timeout -k 5 30 bwrap … || final "void — tool namespace probe failed (…)"`).
- **GOTCHA:**
  - The TNP probe string uses `$HOME` and `${PRP_INTERROGATE_GUARD_LOG%/*}` inside single quotes; they must expand *inside* the sandbox, so keep the single quotes.
  - `shlex.quote` of a plain path returns the path unchanged, so on CI the generated command is byte-identical to `"python3 -I " + path + " || exit 2"` unless the path has special characters.
- **VALIDATE:** `bash -n scripts/review/interrogate/run.sh`.

### T3: UPDATE stub claude
- **ACTION:** port the 60374dd fixture hunks verbatim: the line-2 doc (`STUB_TOOLNS=1 (probes the tool shell prefix)`) and the `STUB_TOOLNS` block after the `ulimit` line.
- **VALIDATE:** `bash -n tests/scripts/fixtures/interrogate/claude`.

### T4: UPDATE interrogate-run.bats (tests first: write before T1-T2 are run, expect RED)
- **ACTION:**
  1. Env-keys row: add `CLAUDE_CODE_SHELL_PREFIX` to the sorted key list and the exact-path `grep -qx` line.
  2. R2 settings row: the expected command becomes `"python3 -I "+shlex.quote(sys.argv[2])+" || exit 2"`, and `import shlex` is added to that row's python.
     - **Deviation:** the 60374dd row lacked `shlex`.
  3. Add R30, R24 and R25 verbatim from 60374dd before `@test 'C2b-M2 …'`, with the comment changed to `# agent-devops#1467 (r7b PR-B1) tool namespace rows (plan interrogate-r7b1-toolns-20261203-1730, BC1-BC9).`
  4. If a pre-existing-output row enumerates the names in run.sh:68, add `probe.log` there (BC12). `grep -n 'cred-derive.log' tests/scripts/interrogate-run.bats` tells whether it does. If it does not, the row loops over run.sh's own list and needs no change.
- **GOTCHA:** R30 needs `/usr/bin/bwrap` with unprivileged user namespaces. CI already runs bwrap rows (B12), and #319's CI was green at 60374dd with these rows.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-run.bats 2>&1 | tee ~/.task-state/psak/tmp/r7b-run.log | tail -5` → `1..61`, 0 `not ok`.

### T5: CHANGELOG
- **ACTION:** under `## [Unreleased]` → `### Security`, append:
  `- interrogate: every Bash tool command claude runs, and the PreToolUse guard hook, now runs through \`tool-ns.sh\` in its own PID namespace with \`$HOME/.claude\` and the per-run credential dir hidden, so it cannot open \`/proc/<claude>/*\` or read the credential. A namespace that cannot be set up exits 2 and runs nothing, and a probe before claude starts voids the run (\`void — tool namespace probe failed\`). A guard hook that cannot start or dies now blocks (\`|| exit 2\`), and its path is shell-quoted. In-process tools are not namespaced; their path guard is a separate change (agent-devops#1467).`
- **VALIDATE:** `grep -c 'tool-ns.sh' CHANGELOG.md` ≥ 1; the CI version-agreement check is untouched (no version bump).

## Testing Strategy

| Test | Covers |
|---|---|
| R30 | BC1-BC7 (tool-ns contract, direct) |
| R24 | BC8 (from claude's side via the stub, with the outer-namespace control) |
| R25 | BC9 |
| R2 settings (updated) | BC10, BC11 |
| env-keys (updated) | prefix set to the exact path |
| pre-existing-output rows | BC12 |

Edge cases checklist: status passthrough including 1 and 2 (so a hook's own 2 still blocks and its 1 stays non-blocking-but-wrapped); stdin; fd 3 leak; uncreatable HOME; missing env; argc. All test data is fake: temp HOME, temp guard dir, stub claude. No real credential is used.

## Docs Impact

`CHANGELOG.md` Unreleased Security bullet (T5) and the `run.sh` header residual text (T2.1). No `packages/docs/` in this repo. README is not affected (no new flag).

## Gate Compliance

Gate Compliance: N/A. This is internal review tooling. What was checked:
- no web pages, API routes, schema or entities;
- no feature flags or billing;
- no deploy (prp-framework ships via release tags, and no tag is ordered).

CI (`ci.yml`, which runs bats) must be green at the head. The change touches `scripts/**`, so it is gate tier by effect: label it after CI is green.

## Validation Commands

1. Static: `bash -n scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh tests/scripts/fixtures/interrogate/claude`
2. Unit: `nice -n 19 bats tests/scripts/interrogate-run.bats`
3. Full suite: `nice -n 19 bats tests/scripts/interrogate-*.bats > ~/.task-state/psak/tmp/r7b-full.log 2>&1; grep -c '^not ok' ~/.task-state/psak/tmp/r7b-full.log` → 0
4. Database: N/A
5. Browser: N/A
6. Manual: `git diff --stat origin/main...HEAD` lists only the 5 files plus this plan; counted lines ≤ ~250

## Baseline

- `nice -n 19 bats tests/scripts/interrogate-run.bats` on origin/main 86611f7 gave `1..58`, 58 ok, 0 not ok (log `~/.task-state/psak/tmp/r7b-baseline-run.log`, 2026-12-03).
- Changed symbols: `tool-ns.sh` is new (no callers). The `run.sh` settings snippet and `SB` array are consumed only by `run.sh` itself and are tested by interrogate-run.bats (env-keys, R2). The stub `claude` is used only by interrogate-run.bats.

## Confidence Score

9/10: Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1. The port is verbatim from a CI-green head that R1 and R2 reviewed. The one risk is the CI bwrap environment for R30, which was already green at 60374dd.

## Acceptance Criteria

- AC1: `tool-ns.sh` exists, mode 100755, R30 green.
- AC2: claude's Bash tool sees pid1=bwrap, no claude and empty credential dirs (R24 green).
- AC3: a probe failure voids before claude starts (R25 green).
- AC4: the hook command is exactly `python3 -I <shlex.quote(guard)> || exit 2` (R2 green).
- AC5: `guard-hook.py` and `interrogate-guard.bats` are byte-identical to origin/main (`git diff --quiet origin/main -- scripts/review/interrogate/guard-hook.py tests/scripts/interrogate-guard.bats`).
- AC6: the full interrogate suite has 0 `not ok`; CI is green at the head.
- AC7: the new code paths are covered by the rows above. Coverage is measured by rows, because there is no shell coverage tool.

## Completion Checklist

- [ ] Static
- [ ] Unit (61/61)
- [ ] Full interrogate suite
- [ ] Diff scope (AC5, file list)
- [ ] CHANGELOG
- [ ] CI green at head

## Risks and Mitigations

| Risk | L | I | Mitigation |
|---|---|---|---|
| claude stops honouring the prefix for hooks | L | H | The probe proves only tool-ns itself. The hook is still `\|\| exit 2` without the prefix; documented in the run.sh header |
| bwrap unavailable/userns disabled on a host | L | M | The probe voids the run (fail closed), never runs claude unnamespaced |
| Probe adds latency | L | L | One bwrap exec, bounded at 30 s |

## Threat model / Out of scope

- **Who controls which inputs:**
  - The reviewed PR's code, and claude's tool calls driven by it, are hostile.
  - They control the Bash command text, files in S, and symlinks in S.
  - `run.sh`, `tool-ns.sh` and the guard path come from the runner checkout and are trusted.
  - The env inside the sandbox is set by run.sh.
- **Not defended here:**
  - In-process tool reads of `/proc`/credential (PR-B2 guard).
  - A host without unprivileged userns (fails closed).
  - The hook-time/open-time race (PR-B2 residual).
  - SIGKILL of the runner (existing residual).
- CI and self-hosted runners are in scope.

## Assumptions (--no-interact)

- The claude 2.1.334 prefix contract measured for #319 (one argv, hooks included) still holds; claude has not changed since then.
- No R-row in the port depends on B2 guard behaviour. R24, R25 and R30 use the stub claude and tool-ns directly, and the R2 settings row checks only the command string.

## R1 re-plan (PR #320, run 20261203T090457Z-37e35293)

R1 result: 0 Critical, 2 Important (silent-failure-hunter). Both Importants are in one defect family: **a fail-closed path is claimed, but it is never exercised or is not really closed.** The other passes' Lows and Mediums in that family are folded in. The rule says to re-plan before the one R1 fix commit, and this section is that re-plan. The Invariant is unchanged; what changes is that each arm of it now gets a boundary row that is RED before the fix.

**Invariant (unchanged):** every claude Bash tool command, and the guard hook, runs in a fresh PID namespace whose `/proc` shows neither claude nor the per-run credential. If that namespace cannot be set up, nothing runs: exit 2, or the run voids before claude starts. A guard hook that cannot start, or that dies, returns 2.
**Verified by:** rows R24, R25a-d, R30, R34 and R35 below, each of which goes RED when the property it covers is removed.

### Findings → boundary rows (RED first)

| # | Finding | Boundary row (fails at 85d2be1) | Expected after fix |
|---|---|---|---|
| F1 | The probe's `pid 1 is bwrap` check is true in the outer sandbox too, so dropping `--unshare-pid` still passes it | R25a: a copied tree whose tool-ns.sh has no `--unshare-pid` | `void — tool namespace probe failed (probe: pid namespace not fresh` |
| F2 | No row makes any probe check fail | R25b: copy drops `--tmpfs "$HOME/.claude"`. R25c: copy drops the cred tmpfs | `(probe: … not empty or unreadable` for each. Claude never starts (`[ ! -e "$S/.probe" ]`) |
| F2′ | R25 used a test-only env var (`FAIL_TOOLNS`) in production code | R25d: a copied tree whose tool-ns.sh exits 1 before bwrap | void with `tool-ns`. The `FAIL_TOOLNS` line and its header entry are deleted |
| F3 | Statuses 126-255 (signal, guard killed) pass through, and claude treats them as non-blocking | R30 adds two cases: `kill -9 $$` and `exit 200`, each giving 2. R34: settings hook command run through tool-ns.sh with a guard that `sys.exit(1)`s or SIGKILLs itself gives 2, and one that `sys.exit(0)`s gives 0 | 0-125 pass through; 126-255 become 2 with the stderr line `tool-ns: status N mapped to 2` |
| F4 | `--die-with-parent` binds to the comsub subshell, so killing tool-ns.sh orphans the command | R35: start tool-ns.sh running `sleep 30` with a unique token, SIGKILL tool-ns.sh's pid, then check the token is gone from `/proc/*/cmdline` within 3 s | no orphan |
| F5 | R30's setup-failure case depends on uid and host (`/nonexistent-…`), and its sentinel is dead | R30: `HOME=$T/file/h`, where `$T/file` is a regular file; the command is `touch $T/ran0` | rc 2, `namespace setup failed`, `[ ! -e $T/ran0 ]` for any uid |
| F6 | R11 never runs the hook command, so a hook that does not block goes unnoticed | R34 (above) runs the real `settings.json` command | as in F3 |
| F7 | Docs overclaim or cite things not in the repo | text review | run.sh r6′ residual and the CHANGELOG #1463 line narrowed to: Bash tools and the hook cannot read the token; claude and its in-process tools can. tool-ns.sh:4 cites claude's measured contract, not a plan that is not in the repo. R30 header BC range fixed |
| F8 | claude's prefix composer splits at `" -"`, so a `$HERE` with spaces or ` -` breaks every hook (status 127, non-blocking) | R36: copy the tree to `$T/a -b/` and run | `void — unsafe install path` before anything starts |

### Design alternatives

**F1: how the probe proves the PID namespace is fresh**
- **D1 (SELECTED):** the outer namespace id is recorded and the probe asserts the inner one differs. The probe runs as `bwrap SB -- /usr/bin/bash -c 'PRP_INTERROGATE_OUTER_PIDNS=$(readlink /proc/self/ns/pid) exec "$1" "$2"' _ tool-ns.sh "$TNP"`. tool-ns.sh does not clear the env, so the variable reaches the probe body. The body checks that it is non-empty and differs from `readlink /proc/self/ns/pid`.
  - Why: this is the exact property the Invariant claims.
  - Boundary: an empty outer id fails the probe (fail closed).
  - Claude never sees the variable: it is set only on the probe's own command line, never through `SB --setenv`.
- **D2 (REJECTED):** require that `/proc` lists only a few pids. Pid counts depend on the host and on timing, so this would be flaky, and it proves the property only indirectly.
- **D3 (REJECTED):** match `/proc/1/cmdline` against tool-ns's bwrap argv. Fragile, and an argv pattern is not a namespace identity.
- The pid1=bwrap check stays as a second, cheap check.

**F3 + F4: tool-ns.sh shape**
- **D1 (SELECTED):** an exec'd bwrap plus an inner wrapper that reports the status itself.
  - Code: `R=$(exec /usr/bin/bwrap … -- /usr/bin/bash -c 'printf S >&3; /usr/bin/bash -c "$1" 3>&-; printf ":%s" "$?" >&3' tool-ns "$1" 3>&1 1>&4 4>&-)`.
  - Because the comsub execs bwrap, bwrap's parent is tool-ns.sh, so `--die-with-parent` binds to tool-ns.sh (F4).
  - The result is parsed strictly: `[[ $R =~ ^S:([0-9]{1,3})$ ]]`. Anything else (no S, a wrapper killed before `:rc`, forged extra bytes) exits 2.
  - rc 0-125 passes through; rc 126-255 becomes 2 (F3).
  - The command still runs with fd 3 closed, and stdin still reaches it.
- **D2 (REJECTED):** keep `printf ':%s' "$?"` in the comsub and add `trap` handlers. It cannot catch SIGKILL of tool-ns.sh, so the orphan stays.
- **D3 (REJECTED):** map statuses only on the hook path, by detecting the hook text. tool-ns.sh cannot reliably tell a hook from a Bash tool call. For a Bash tool, 2 instead of 137 is only cosmetic, and the stderr line names the real status.
- **Residual:** if tool-ns.sh itself is SIGKILLed, claude sees a signal status. That happens on claude's side, before tool-ns can act, and it is named in the run.sh header.

**F2, F6, F8: how failing-side rows reach production code without test-only env**
- **D1 (SELECTED):** a bats helper `mutant DIR SED` copies `scripts/review` to `$T/DIR/review` (`cp -a`). It applies one `sed` to the copy's tool-ns.sh or guard-hook.py, asserts that the sed changed the file (`! cmp`), then runs the copy's `run.sh` through `go`. Production files carry no test switch.
- **D2 (REJECTED):** keep test-only env switches. That is what the finding objects to (F2′).

### Tasks (one fix commit)
1. **Tests first (RED):** add the `mutant` helper; rows R25a-d (replacing R25), R30 (F3 and F5 cases), R34, R35 and R36. Run `nice -n 19 bats -f 'R2[45]|R3[0-6]|R11' tests/scripts/interrogate-run.bats` and record which rows are RED at 85d2be1.
2. **tool-ns.sh:** the D1 shape; fix the header cite (F7).
3. **run.sh:**
   - the `$HERE` guard (`^/[A-Za-z0-9._/-]+$`, else `final "void — unsafe install path"`), placed before any sandbox starts;
   - the probe's outer pidns id and its check;
   - delete `FAIL_TOOLNS` and its header entry;
   - narrow the r6′ residual and add the tool-ns.sh SIGKILL residual (F7).
4. **CHANGELOG:** narrow the #1463 line; extend the tool-ns bullet with the status mapping and the install-path void.
5. **GREEN:** the targeted rows, then the full `interrogate-*.bats` suite under `nice -n 19`, logged to `~/.task-state/psak/tmp/r7b-r1fix-full.log`, with 0 `not ok`.

**Not fixed in this PR, left in the review comments:**
- claude version pinning (Medium, a separate change);
- R24 `ls | wc -l` status (Low);
- bash rc and git-filter routes (security Low 3, PR-B2 scope);
- a comment on background processes (code-reviewer Low).

**Size:** about 140 changed lines on top of +392/-10, still under 800.

Deviation (implement): rows R31-R33 renamed R34-R36 (R31/R32 already name copy-out rows).
