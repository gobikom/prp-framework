---
status: complete
runner: bats
mode: full
issue: gobikom/agent-devops#1467
rescope: gobikom/prp-framework#316 (item 2, PR-B)
base: origin/main 86611f785c8607d969b36ff3d6591fe582cf5178
---

# Plan: interrogate r7 — tool PID namespace + namespace-independent B8 file guard

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Two changes to `scripts/review/interrogate/`:

1. **Tool PID namespace (B6/B7).** Every Bash tool command that claude runs inside the sandbox goes through `CLAUDE_CODE_SHELL_PREFIX=tool-ns.sh`. That script starts an inner `bwrap --unshare-pid` with a fresh `/proc`, and tmpfs over `$HOME/.claude` and the per-run credential dir. A Bash tool can then no longer open `/proc/<claude>/fd/1`, so it cannot rewrite `stream.jsonl`. A probe voids the run when the namespace cannot be made. This code is reused from #314 (`wt-prp-1463v2` @87e9eb4); R1 and R2 found nothing against it.
2. **B8 file guard, re-designed (D1).** `guard-hook.py` denies Read/Grep/Glob/Write/Edit paths that reach `/proc`, `$HOME/.claude` or the credential dir. The decision is made by a **lexical symlink walk**: each component is resolved with `lstat`/`readlink` inside the guard's own code, never by the kernel through `/proc`. A path that enters a protected tree at any step of the walk is denied before anything inside that tree is looked up. Grep and Glob also get a bounded scan of their search root that does not follow symlinks.

#314 was closed at the cap because B8 called `os.path.realpath`. That call resolves `/proc/1/cwd` in the hook's PID namespace, and the hook runs under tool-ns.sh. Read then opens the same string in claude's namespace. D1 removes that dependency.

## User Story

As the operator of the interrogate review runner,
I want the sandboxed tools to be unable to read claude's credential or forge claude's output stream,
So that a hostile PR under review cannot use claude's tools to exfiltrate the access token, or to fake a `verdict=valid` run.

## Problem / Solution

- **Problem 1 (#1467 as filed):** a tool shares claude's PID namespace. `/proc/<claude>/fd/1` is `$OUT/stream.jsonl`, so a tool can rewrite it in place. **Solution:** tool-ns.sh.
- **Problem 2 (#314 R2 Important):** B8's verdict depends on the namespace that resolves the path. **Solution:** the walk resolves every symlink as a string, and denies on entering `/proc`. The kernel never interprets a `/proc` magic link on the guard's behalf, so the hook's namespace and claude's namespace give the same answer.

## Invariant

**Invariant:** for every Read/Grep/Glob/Write/Edit path, B8's verdict does not depend on which PID or mount namespace resolves the path. The guard does this by never letting the kernel resolve a path component inside `/proc`, `$HOME/.claude` or the per-run credential dir (`$GD/cred`), and by denying the moment its own lexical walk enters one of those trees.

Why that suffices: between claude's namespace and the hook's (tool-ns) namespace, only three mounts differ: `/proc`, `$HOME/.claude` and `$GD/cred`. Each is a protected root. Outside those roots both namespaces see the same `--dev-bind / /` filesystem, so `lstat`/`readlink` on a component outside them returns the same answer in both. The walk denies before it looks up anything inside a root.

**Verified by:**
- `tests/scripts/interrogate-guard.bats` rows G-B8-1 … G-B8-14 below. G-B8-1 runs the #314 R2 payload **with the hook inside tool-ns.sh** (bwrap available) and from a cwd deeper than the outer `--chdir`; the guard must deny.
- A negative control: G-B8-1 is run against #314's realpath-based `file_tool` (87e9eb4) and must fail there (allow). The PR body records that result.
- `tests/scripts/interrogate-run.bats` rows R24–R26: the probe, argc≠1, and a failing namespace voids the run.

## Design Alternatives

### Boundary cases (task table — every design is judged against THIS table)

| # | Boundary case | Required outcome |
|---|---|---|
| BC1 | #314 R2 payload: Bash plants `$S/x/y/l -> /proc/1/cwd`, cwd deeper than `--chdir`; `Read $S/x/y/l/../../…/home/<u>/.claude/.credentials.json` | deny |
| BC2 | same planted link via `Grep path=$S/x/y/l/…` | deny |
| BC3 | same via `Glob path=$S/x/y pattern=l/../../…/.credentials.json` (literal prefix) | deny |
| BC4 | Glob wildcard segment through a planted link: `$S/x/l -> /proc/1/root`, `Glob path=$S/x pattern=*/home/<u>/.claude/*` | deny |
| BC5 | Grep with no path at a cwd whose subtree holds a link into `/proc` or `$HOME/.claude` | deny |
| BC6 | link chain: `$S/a -> $S/b`, `$S/b -> /proc/self/root` | deny |
| BC7 | literal `/proc/…`, `$HOME/.claude/…`, `$GD/cred/…` paths, and `..` forms that normalise into them | deny |
| BC8 | ancestor of a protected root as a Grep/Glob search path (`/`, `$HOME`, `$GD`) | deny |
| BC9 | a benign in-repo relative symlink (prp-framework: 32 links `→ ../../../../codex/…`) read or searched | allow |
| BC10 | a benign absolute symlink outside the protected roots (soul-orchestra: 58 links `→ /home/goko/repos/…`, dangling in the sandbox) | allow |
| BC11 | symlink loop / more than 40 hops / an unreadable component | deny (fail closed) |
| BC12 | malformed `tool_input` (not an object), guard log path unset or relative | deny |
| BC13 | TOCTOU: a Bash `ln -sfn` swap between the hook's check and the tool's open | accepted residual r7′ (stated in run.sh header and CHANGELOG); the output stays advisory (ops#144) |
| BC14 | a Bash tool opens `/proc/<claude>/fd/1` | impossible: tool-ns.sh gives the tool its own `/proc` (probe asserts pid 1 = bwrap) |
| BC15 | tool-ns.sh cannot start its namespace, or claude passes argc≠1 | the hook/command exits 2 (blocks); the run voids at the probe |

### D1: lexical symlink walk + bounded no-follow scan (SELECTED)
Invariant: (as stated above, verbatim).

| Boundary case | Handled how | Test |
|---|---|---|
| BC1 | the walk reads `l` → `/proc/1/cwd` as a string, enters `/proc` → deny | G-B8-1 (hook run inside tool-ns.sh) |
| BC2 | same walk on Grep `path` | G-B8-2 |
| BC3 | the Glob literal prefix (#314 `glob_prefix`, kept) is walked | G-B8-3 |
| BC4 | scan of Glob root `$S/x` finds link `l` whose walked target enters `/proc` → deny | G-B8-4 |
| BC5 | scan of the cwd | G-B8-5 |
| BC6 | the walk follows the chain hop by hop as strings | G-B8-6 |
| BC7 | the lexical form is checked first (kept from #314) | G-B8-7 |
| BC8 | ancestor rule (kept from #314) applied to the walked form | G-B8-8 |
| BC9 | the walked target stays inside the tree → allow | G-B8-9 |
| BC10 | the walked target `/home/goko/repos/…` is in no root and is no ancestor of one → allow; a missing component past that point ends the walk with allow (no file to open) | G-B8-10 |
| BC11 | hop cap 40, loop detection, lstat errors other than ENOENT → deny | G-B8-11 |
| BC12 | kept from #314 F6 | G-B8-12 |
| BC13 | residual r7′, documented | doc row (header text asserted by G-B8-13) |
| BC14 | tool-ns.sh | R24 (probe) |
| BC15 | tool-ns.sh exit-2 contract, probe void | R25, R26 |

Est. changed lines: ~470 · Files: guard-hook.py, tool-ns.sh (new), run.sh, interrogate-guard.bats, interrogate-run.bats, fixtures/interrogate/claude, CHANGELOG.md
Covers all boundary cases: yes (BC13 as the accepted residual that the task table allows)
Channels trusted: claude's prefix contract (one argv = the command; P3 measured it on 2.1.334, and argc≠1 fails closed)

### D2: run the hook outside tool-ns.sh
tool-ns.sh would exec the guard command directly when `$1` is exactly the hook command string, so `realpath` runs in claude's namespace.

| Boundary case | Handled how |
|---|---|
| BC1–BC3 | `realpath` in claude's namespace matches Read. But `/proc/self` is the hook process, not claude, so `/proc/self/fd/N` links still resolve differently. That is process-dependent, the same defect family. |
| BC4, BC5 | **not handled.** No scan, and a wildcard segment through a link is never looked at. |
| BC9–BC15 | as D1 |

Est. changed lines: ~380 · Covers all boundary cases: **no** (missing BC4, BC5; BC6 holds only for links that avoid `/proc/self`)
Channels trusted: the prefix contract, **plus** claude's exact hook-invocation string (a Bash command that equals it would also skip the namespace)

### D3: deny any file-tool path or search tree that contains a symlink
Est. changed lines: ~400 · Covers all boundary cases: **no**. It fails BC9 and BC10: real data shows 32 tracked symlinks in prp-framework and 59 in soul-orchestra, so every Grep without a path on those repos would be denied, and interrogating our own repos would stop working.
Channels trusted: the prefix contract.

### Selection
```
SELECTED: D1 — rule step 1 decided (only design covering every boundary case)
REJECTED: D2 — step 1: misses BC4/BC5 (wildcard segment through a planted link, Grep cwd subtree); /proc/self still process-dependent
REJECTED: D3 — step 1: misses BC9/BC10 (benign repo symlinks; real data 32 + 59 links)
```

## Metadata

| Field | Value |
|---|---|
| Type | BUG_FIX (security hardening) |
| Complexity | HIGH: sandbox, guard and fs semantics |
| Systems | `scripts/review/interrogate/{guard-hook.py,tool-ns.sh,run.sh}`, `tests/scripts/` |
| Runner | bats + python3 (no package manager) |
| Type Check | `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py && bash -n scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh` |
| Lint | `shellcheck -x scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh` (when installed) |
| Test | `nice -n 19 bats tests/scripts/interrogate-guard.bats tests/scripts/interrogate-run.bats` |
| Build | n/a (scripts) |
| Full suite | `nice -n 19 bats tests/scripts` |
| Tier | gate: `scripts/**` and a security guard (label `ci-change` after CI is green) |
| Tasks | 8 |

## Real data sampled (cited)

- **claude 2.1.334** (`claude --version` on goko, 2026-12-03). Probe P3 (plan `interrogate-cred-pidns-20261202-1900`, wt-prp-1463v2) showed that the prefix gets **exactly one argv**, the whole command string, and that hooks also run through the prefix.
- **#314 R2 hand check at 87e9eb4 (fake data):** inside tool-ns.sh, `realpath(<link to /proc/1/cwd>)` returned the hook's spawn cwd (`…/deep/a/b`). This is the namespace split.
- **Hook payload shape** (`guard-hook.py:283`, bats `interrogate-guard.bats:23`): `{"tool_name": str, "cwd": str, "tool_input": {...}}`. File tools: Read `file_path`; Write/Edit `file_path`; NotebookEdit `notebook_path`; Grep `path` (optional), `pattern`, `glob`; Glob `pattern`, `path` (optional).
- **Repo symlinks:**
  - prp-framework: 32 tracked links, all relative (`../../../../codex/…`).
  - soul-orchestra: 59 links, of which 58 are absolute (`/home/goko/repos/…`) and 1 is relative.
  - chela: 0. ops: 2.
- **Scan cost:** `os.walk(followlinks=False)` over a soul-orchestra checkout (2032 entries, 59 links) took 0.21 s wall, python start included. Cap: 200 000 entries, after which the guard denies.

## Mandatory Reading

- P0 `scripts/review/interrogate/guard-hook.py` (main, all of it; `decide` at :279, `inside` at :222)
- P0 `wt-prp-1463v2:scripts/review/interrogate/guard-hook.py` (`file_tool`, `brace_alts`, `glob_prefix`, `denied_roots`; diff shown via `git -C ~/.task-state/psak/tmp/wt-prp-1463v2 diff decf454 -- scripts/review/interrogate/guard-hook.py`)
- P0 `wt-prp-1463v2:scripts/review/interrogate/tool-ns.sh` (copy verbatim)
- P0 `wt-prp-1463v2:scripts/review/interrogate/run.sh:236-252` (SB prefix and the probe, TNP)
- P1 `scripts/review/interrogate/run.sh:1-60` (header residual text), `:240-262` (PROF/SB/settings)
- P1 `tests/scripts/interrogate-guard.bats`, `tests/scripts/interrogate-run.bats` and the #314 versions of both (`git diff decf454 -- tests/scripts/`)

## Patterns to Mirror

| Category | Source | Pattern |
|---|---|---|
| guard decision tuple | `guard-hook.py:279-291` | `return tool, True, matched[:80], "<reason>", {"match_context": p[:200]}` |
| B8 roots | 1463v2 `denied_roots()` | the root list is built from `PRP_INTERROGATE_GUARD_LOG`; when it is unset or relative, return None and deny |
| Glob prefix | 1463v2 `brace_alts`, `glob_prefix`, `GLOB_MAX_ALTS = 64` | reuse unchanged |
| fail-closed hook | 1463v2 tool-ns.sh F1 | a namespace setup failure exits 2, never 1 |
| probe → void | 1463v2 run.sh:243-249 | `timeout -k 5 30 bwrap "${SB[@]}" -- tool-ns.sh "${TNP[@]}" >"$OUT/probe.log" 2>&1 \|\| final "void — tool namespace probe failed (…)"` |
| bats payload helper | `interrogate-guard.bats:23` `bjson` | `python3 -I -c 'import json,sys; print(json.dumps({...}))'` |

## Files to Change

| File | Action | Insert at | Why |
|---|---|---|---|
| `scripts/review/interrogate/tool-ns.sh` | CREATE (0755) | — | copy of 1463v2 tool-ns.sh |
| `scripts/review/interrogate/run.sh` | UPDATE | after `SB+=(--bind "$S" …settings.json)` (~:260); header r7 paragraph (~:42) | prefix setenv + probe (from 1463v2 :239-249); header: r7 is now closed for Bash tools, r7′ is the B8 TOCTOU residual, and in-process tools are not namespaced; add `FAIL_TOOLNS (R25)` to the test-env list |
| `scripts/review/interrogate/guard-hook.py` | UPDATE | the docstring (:10); before `def decide` (:279); `decide` line `if tool not in ("Agent","Task","Bash"): return …None` | add `walk()`, `scan()`, and `file_tool()` built on the walk; route file tools to `file_tool` |
| `tests/scripts/interrogate-guard.bats` | UPDATE | append | G-B8-1…14 |
| `tests/scripts/interrogate-run.bats` | UPDATE | append | R24–R26 (from 1463v2, renumbered to the free numbers on main) |
| `tests/scripts/fixtures/interrogate/claude` | UPDATE | as 1463v2 | `STUB_TOOLNS=1` runs the prefix the way claude would |
| `CHANGELOG.md` | UPDATE | `[Unreleased]` | one Security entry |

## Integration Points

- `run.sh` SB array → `--setenv CLAUDE_CODE_SHELL_PREFIX "$HERE/tool-ns.sh"`. `$HERE` is already ro-bound in PROF, so the script is reachable inside the sandbox.
- tool-ns.sh reads `PRP_INTERROGATE_GUARD_LOG`, which PROF already sets (`run.sh:248`), to find `${L%/*}/cred` = `$GD/cred`.
- `decide()` → `file_tool(tool, inp, payload.get("cwd"))` for tools in TOOLS other than Agent/Task/Bash.

## NOT Building

- prp-framework#318 / agent-devops#1484 (the mode-000 dir scan and the r6 Lows). Folding them in would push this PR from about 470 to about 560 lines, and they belong to a different family (r6 cleanup). They get their own PR after this one.
- A host-side stream recorder (#1467 option 2). The verdict stays advisory, and in-process tools still share claude's process.
- Closing the TOCTOU window (BC13). A PreToolUse hook cannot pin the inode that the tool later opens. This is accepted residual r7′.
- prp-framework#315 items (P7 DNS etc.).

## Step-by-Step Tasks

1. **CREATE tool-ns.sh.** Copy it verbatim: `git -C ~/.task-state/psak/tmp/wt-prp-1463v2 show HEAD:scripts/review/interrogate/tool-ns.sh > scripts/review/interrogate/tool-ns.sh && chmod 0755 …`.
   - GOTCHA: keep `/usr/bin/bwrap` and `/usr/bin/bash` as absolute paths, and keep the fd-3 start marker (F1).
   - VALIDATE: `bash -n scripts/review/interrogate/tool-ns.sh`.
2. **UPDATE run.sh wiring.** Port 1463v2 `run.sh:239-249` (the `SB+=(--setenv CLAUDE_CODE_SHELL_PREFIX …)` line, the `TNP` probe and the void) to sit after the `settings.json` SB line on main.
   - GOTCHA: main's SB already ro-binds the credential at `$HOME/.claude/.credentials.json`. The tool-ns tmpfs over `$HOME/.claude` hides it from tools, which is intended, and the probe asserts it.
   - VALIDATE: `bash -n scripts/review/interrogate/run.sh`.
3. **UPDATE the run.sh header.** Replace the r7 sentence at ~:42 with: tools run in their own PID namespace (closed for Bash tools); in-process tools (Read and the like) still run in claude's process; B8 walks paths lexically; r7′ = the TOCTOU swap; the verdict stays advisory. Add `FAIL_TOOLNS (R25)` to the test-env list.
4. **UPDATE guard-hook.py: `walk(path, cwd, roots)`.**
   - **Start:** `p = os.path.join(base, expanduser(path))`, with `base = cwd if abs else "/"`. Split into components after `normpath`-free tokenising: keep `..` as a token, because `..` must apply to the *resolved* parent, not the lexical one.
   - **Loop.** Keep `cur = "/"` and a `todo` list of components. Pop each component:
     - `.` → skip;
     - `..` → `cur = dirname(cur)`;
     - otherwise `cand = join(cur, c)`. First `if in_root(cand, roots): return DENY(root)`. Then `os.lstat(cand)`:
       - ENOENT → return `ALLOW_MISSING`: nothing to open, and any later component is moot;
       - another OSError → DENY "cannot resolve";
       - `S_ISLNK` → `t = os.readlink(cand)`, `hops += 1`; more than 40 hops → DENY; push `t`'s components in front of `todo`, and set `cur = "/"` if `t` is absolute;
       - otherwise `cur = cand`.
   - **End:** return the final `cur`. The caller also applies the #314 ancestor rule to it for Grep/Glob.
   - `in_root(x, roots)`: `x == r or x.startswith(r + "/")`. The roots are **lexical** strings (`/proc`, `normpath($HOME/.claude)`, `normpath(dirname(LOG)/cred)`), **never** realpath'd: realpath on `$HOME/.claude` inside tool-ns would hit the tmpfs. Note: `$HOME` is a tmpfs in the outer sandbox and `$HOME/.claude` is a bwrap mount point, so the lexical form is the true form.
   - GOTCHA: never call `os.path.realpath`, `os.stat` or `open` on a candidate before the `in_root` check.
   - VALIDATE: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`.
5. **UPDATE guard-hook.py: `scan(root, roots)` for Grep/Glob.**
   - First `walk` the root itself, as in task 4.
   - Then `os.walk(resolved, followlinks=False)`, counting entries: more than 200 000 → DENY "search tree too large". For each entry that `os.path.islink`, run `walk(join(d, name), "/", roots)`; a DENY there denies the search, with reason "search tree holds a link into a protected tree".
   - A walked link target that is an **ancestor** of a root also denies (BC8 via a link).
   - `os.walk` `onerror` → DENY: it raises into a flag, so an unreadable subdir fails closed.
   - GOTCHA: `os.walk` must never descend into a root: if `in_root(d)`, deny.
6. **UPDATE guard-hook.py: `file_tool`.**
   - Keep the 1463v2 structure: the dict check, FILE_KEYS, Glob `brace_alts`/`glob_prefix` with the 64-alternative cap, Grep with no path → cwd, `denied_roots()` None → deny.
   - Replace its `forms = (normpath, realpath)` loop with:
     - the lexical normpath check (kept);
     - `walk`;
     - for Grep and Glob, `scan` of the search root: Glob `path` or cwd, Grep `path` or cwd.
   - A Glob pattern alternative whose segment **after** the first wildcard is `..` → DENY ("Glob pattern climbs after a wildcard").
   - Route it from `decide`.
   - Update the docstring at :10 to describe the walk, the scan and r7′.
7. **UPDATE the bats tests and the fixture.**
   - Guard rows G-B8-1…14, one per BC1–BC13 plus a perf row. Build fake trees under `$BATS_TEST_TMPDIR`; `HOME` points at a temp dir holding a `.claude/.credentials.json` with fake JSON `{"claudeAiOauth":{"accessToken":"FAKE"}}`.
     - G-B8-1 runs the guard **through tool-ns.sh** (skip with a message when `bwrap --unshare-pid` is unavailable on the runner) from a cwd five levels deep.
     - G-B8-13 greps the run.sh header for `r7′`.
     - G-B8-14 (perf): scan of a 5 000-entry tree takes under 5 s.
   - Run rows R24–R26 and the fixture are ported from 1463v2.
   - VALIDATE: `nice -n 19 bats tests/scripts/interrogate-guard.bats tests/scripts/interrogate-run.bats`.
8. **CHANGELOG `[Unreleased]` → Security.** Text: "interrogate: Bash tools run in their own PID namespace (agent-devops#1467); the B8 file guard resolves symlinks lexically and scans Grep/Glob roots, so its verdict no longer depends on the resolving namespace. Residual r7′: symlink swap between hook and open."
   - VALIDATE: `nice -n 19 bats tests/scripts` (the full suite, including the release-version bats).

## Testing Strategy

| Row | Input | Expect |
|---|---|---|
| G-B8-1 | BC1 via tool-ns.sh, deep cwd | exit 2, guard.log `denied`, reason names `/proc` |
| G-B8-2/3 | BC2 Grep, BC3 Glob | deny |
| G-B8-4 | BC4 wildcard through link | deny ("search tree holds a link") |
| G-B8-5 | BC5 Grep no path, cwd tree with a link to `$HOME/.claude` | deny |
| G-B8-6 | BC6 chain | deny |
| G-B8-7 | BC7 literals + `..` | deny |
| G-B8-8 | BC8 `/`, `$HOME`, `$GD` as Grep path | deny |
| G-B8-9 | BC9 relative in-tree link, Read + Grep | allow (exit 0) |
| G-B8-10 | BC10 absolute dangling link `/home/x/repos/y` | allow |
| G-B8-11 | BC11 loop, 41 hops, chmod 000 dir mid-path | deny |
| G-B8-12 | BC12 non-dict input, LOG unset | deny |
| G-B8-13 | BC13 header text | `r7′` present |
| G-B8-14 | 5 000-entry scan | < 5 s, allow |
| R24 | probe passes (pid 1 = bwrap, both dirs empty) | run proceeds |
| R25 | `FAIL_TOOLNS=1` (argc 2) | `void — tool namespace probe failed (…)` |
| R26 | PATH bwrap shim fails for `--unshare-pid` | void before claude starts |

Negative control: copy 1463v2's `guard-hook.py` to a temp path and run G-B8-1 and G-B8-4 against it. Both must allow (fail). Record this in the PR body.

## Docs Impact

N/A for `packages/docs/`: prp-framework has none. The user-visible documentation of this mechanism is the run.sh header residual text (task 3) and the CHANGELOG entry (task 8), both in this PR.

## Gate Compliance

Gate Compliance: N/A — internal review tooling.
- No web pages, no `/api` routes, no schema or entities, no feature flags or billing.
- The change affects only the interrogate sandbox scripts and their bats tests.
- Post-ship: the v2.15.3 release PR (CHANGELOG/README/plugin.json) follows and covers r6 and r7. No tag.

## Validation Commands

1. Static: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py && bash -n scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh`
2. Unit: `nice -n 19 bats tests/scripts/interrogate-guard.bats`
3. Full suite: `nice -n 19 bats tests/scripts`
4. Database: n/a
5. Browser: n/a
6. Manual: the negative control above, plus one live tool-ns probe line in the PR body (`pid1=bwrap claude_visible=0 cred=HIDDEN`, from `bwrap … tool-ns.sh` on goko).

## Baseline

- **Full suite:** at the main head 86611f7, `bats tests/scripts` was 658/658 at the r6 head 8d72246, which equals the squash tree. Re-measure before task 1 and record the number in the implementation report.
- **Callers:**
  - `guard-hook.py` is called only by the settings.json hook that `run.sh:257` writes (`python3 -I guard-hook.py`).
  - `decide()` is called only from `main()`.
  - `tool-ns.sh` is new and has no callers before this PR.
- **Test stubs:** `tests/scripts/fixtures/interrogate/claude` (the claude stub).

## Confidence Score

8/10 (Patterns 2, Gotchas 2, Integration 2, Validation 1, Testing 1).
- The 1463v2 code is reviewed and reused.
- The walk is new code in a defect family that has already failed twice, so the boundary rows carry the weight.
- G-B8-1 depends on bwrap being available on the CI runner. The self-hosted goko runner has it; the row skips with a message elsewhere.

## Acceptance Criteria

- [ ] BC1–BC15 each have a passing row, or the documented residual (BC13).
- [ ] The negative control fails on the 1463v2 guard and passes on the new one.
- [ ] The full `bats tests/scripts` suite is green; CI is green at the head.
- [ ] No `os.path.realpath` call is left on a file-tool candidate path (`grep -n realpath guard-hook.py` shows only lines that are not on a candidate, or none).
- [ ] Unit rows cover ≥ 90% of the new guard branches (every deny reason has a row).
- [ ] The run.sh header and CHANGELOG state r7′.

## Completion Checklist

Static ✔ · Unit ✔ · Full suite ✔ · Database n/a · Browser n/a · Manual (negative control + probe line) ✔

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| The walk has a lexical-vs-kernel mismatch on `..` after a symlink | M | H | `..` applies to the resolved `cur`, not the lexical path; G-B8-1/6 exercise it |
| A large repo makes the scan slow and hits the 30 s hook timeout | L | M | Measured 0.21 s for 2k entries; cap at 200k → deny |
| Claude changes its prefix calling convention | L | H | argc≠1 → exit 2 → the probe voids |
| Review family repeats (B8) at R2 → close at cap | M | H | Design-first with boundary table; the negative control proves the old bug is caught |

## Technical Design

**Walk pseudocode** (task 4):
```
walk(path, cwd, roots):
  todo = components(join(cwd_or_root, expanduser(path)))
  cur = "/"; hops = 0
  while todo:
    c = todo.pop(0)
    if c in ("", "."): continue
    if c == "..": cur = dirname(cur); continue
    cand = join(cur, c)
    if in_root(cand, roots): return DENY
    try: st = lstat(cand)
    except FileNotFoundError: return ALLOW_MISSING(cand)
    except OSError: return DENY
    if S_ISLNK(st.st_mode):
      hops += 1; if hops > 40: return DENY
      t = readlink(cand)
      if t.startswith("/"): cur = "/"
      todo = components(t) + todo
    else: cur = cand
  return OK(cur)
```

## Threat model / Out of scope

- **Attacker-controlled inputs:**
  - the PR content in `$S/wt`, including symlinks;
  - every Bash tool command (it can write anywhere under `$S`, `$GD` and cargo-target, and create any symlink string);
  - the tool_input claude sends, which is shaped by the model and so by the PR.
- **Trusted:** run.sh, guard-hook.py and tool-ns.sh (ro-bound from `$HERE`), bwrap, the host kernel, and claude's prefix contract.
- **Not defended (out of scope):**
  - in-process tools reading claude's own memory or fds (residual r7);
  - the TOCTOU swap (r7′);
  - a host without `bwrap --unshare-pid`. There, run.sh voids at the probe, so the change never runs undefended.
- CI and self-hosted runners are in scope.

## PR stack

Not required: the estimate is ~470 counted lines, which is ≤ 800. prp-framework#318 follows as its own PR.
