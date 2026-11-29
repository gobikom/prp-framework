---
status: pending
runner: bash + bats (no package manager), python3 stdlib (`python3 -I`)
mode: full
issue: gobikom/agent-devops#1456
tier: gate
replaces: gobikom/prp-framework#286 (closed at cap: R2 0C/7I, all repeated families)
parent-plan: .prp-output/plans/interrogate-advisory-pre-r1-20261129-1905.plan.md (T5-T8)
written: 2026-11-30 by psak (/prp-core:prp-plan --no-interact)
---

# Plan: interrogate guard (default-deny allowlist) and validator (positive evidence), PR-B2 v2 + PR-B3

> The orchestrator (psak) writes plans. The implementer (pane `dev-claude-opus`, นุด exception ก 2026-11-29, this task only) runs `/prp-core:prp-implement <this plan>`.
> This plan supersedes tasks T5–T8 of the parent plan. Nothing else in the parent plan changes, except the PR-C preconditions added below.

## Summary

#286 modelled a shell with a deny-list over free text, and every new shell form became a bypass: 6 of its 7 R2 Importants were the same family. v2 inverts the model:
- The **guard** parses each Bash command into simple commands and allows only an exact, small grammar. Anything it cannot classify is denied.
- The **validator** counts a model as run only when it finds positive evidence. A line it cannot parse voids the run.
- The guard is a **tripwire**, not the security boundary. The boundary is PR-C's isolation, and this plan lists PR-C's preconditions explicitly, so reviewers judge the guard against the threat model it actually has.

**Split.** v1 was one PR of 501 lines. v2 is two PRs, each forecast under 400 lines:
- **B2:** the guard and its tests.
- **B3:** the validator and its tests.

The same pane implements both, one after the other.

## User Story

As the review-agents maintainer
I want the interrogate adversaries' side effects to be limited by an allowlist that fails closed, and run validity to require positive evidence
So that a cooperative adversary drifting off-task gets stopped and logged, and a broken run is never reported as valid.

## Problem / Solution

- **Problem (measured):** #286 R1 had 3 Importants and R2 had 7; R2 repeated R1's families F1 and F2 (local record `~/repos/agents/prp-framework-wt-interrogate-b2/.prp-output/reviews/pr-286-agents-review.md`).
  - **F1, guard shell-modelling (6 findings):** `cd` inside a pipe, a background job or a skipped `&&` branch; unplaced `cd` forms; `git -c alias.x=push x`; `GIT_CONFIG_COUNT/KEY/VALUE`; the dashed binary `git-push`; `git send-pack`; an empty subcommand through `xargs`; a shlex failure that fell back to allow.
  - **F2, validator (1 finding):** unparsed JSONL lines were dropped silently.
- **Solution:**
  - The guard tokenises with `shlex` (posix, punctuation_chars) and **rejects** every construct outside a fixed grammar. It never tries to interpret one.
  - The validator voids a run on any parse failure, and needs completion evidence for each expected model.

## Invariant

**Invariant (guard, B2):** A Bash command is allowed **only if** it parses, under the grammar in Technical Design §G, into simple commands joined by `&&`, `|` or `;` that are each on the allowlist. An Agent or Task call is allowed only if its `model` is in the allowed set. **Every other input, including a parse error, a malformed payload whose tool name is recoverable, an internal exception, or a guard-log write failure, produces a deny.**
- `git commit` and `git add` are allowed only as the *entire* command, when the payload `cwd` realpath is inside realpath(`$PRP_INTERROGATE_SCRATCH`).
- Every decision on Agent/Task, and every deny, is appended to `$PRP_INTERROGATE_GUARD_LOG`. A deny records `matched` and `match_context`.

**Invariant (validator, B3):** `validity.json` says `valid` **only if** all of these hold:
- every stream line parsed;
- for every expected model there is a top-level Agent/Task `tool_use` with that model, a `system/task_notification` with the same `tool_use_id` and `status: completed` (or, for a synchronous call, a matching `tool_result` that has no `is_error: true` and is not an async-launch stub), and a guard-log `allow` line for that model;
- the guard log exists and every line of it parses;
- `exit.txt` is `exit=0`;
- `interrogate-report.md` is non-empty;
- the final `result` event is not an error.

Otherwise the verdict is `void`, or `partial` when only the chela part fails. `validate.py` exits 0 in every case, including a crash, and writes `validity.json` atomically after unlinking any stale copy first.

**Verified by:**
- **B2:** `tests/scripts/interrogate-guard.bats` turns every row of the boundary table below into its own `@test`: each R1/R2 bypass is a DENY test, plus the ALLOW rows, the malformed-payload, crash and log-failure rows, and the Agent model rows. A grammar test feeds all 480 pilot commands (sample below) through the guard and asserts that **no** command containing `gh`, `curl`, `wget`, `pkill`, `killall` or `push` as a word is allowed. That assertion is a property, not a list.
- **B3:** `tests/scripts/interrogate-validate.bats` uses fixture streams built from the real event shapes cited below: valid, partial, and every void reason, each as its own `@test`. Each void test asserts the exact reason string and exit 0.

## Real-data sample (cited, "real inputs first")

The sample is the 9 pilot streams `~/.task-state/psak/pilot-pstack/*/*/stream.jsonl`: so-console-1/2/4 and chela-1162/1164, including the gpt-sol and r2 replays. Measured 2026-11-30 with `~/.task-state/psak/tmp/sample_cmds.py`, streamed line by line and never loaded whole.

- **Volume:** 480 Bash calls; 0 unparseable JSONL lines; 8 commands where `shlex` raises a parse error.
- **First words of the simple commands:**

| Word | Count | Word | Count | Word | Count | Word | Count |
|---|---|---|---|---|---|---|---|
| cd | 410 | git | 324 | head | 285 | grep | 261 |
| echo | 251 | tail | 170 | ls | 150 | cat | 147 |
| timeout | 73 | sed | 57 | for/do/done | ~54 each | nice | 49 |
| mkdir | 48 | `(` | 47 | rm | 47 | node | 47 |
| export | 44 | cut | 37 | date | 35 | cp | 29 |
| flock | 28 | wc | 27 | sleep | 18 | python3 | 14 |
| docker | 14 | printf | 13 | which | 12 | npm | 10 |
| tr | 9 | bash | 8 | tar | 8 | | |

  Also seen: `pkill -f "cargo test …"`, `pgrep`, `ps`.
- **Operators (commands containing each):** `;` 402, `&&` 375, `|` 349, `>` 297, newline 108, `<` 71, heredoc 61, `||` 36, `$(` 32, backtick 24.
- **git subcommands:**

| Subcommand | Count | Subcommand | Count | Subcommand | Count |
|---|---|---|---|---|---|
| status | 97 | diff | 53 | worktree | 31 |
| log | 31 | `-C` (a global option) | 22 | checkout | 14 |
| add | 9 | `-c` (a global option) | 9 | show | 8 |
| clone | 8 | rev-parse | 6 | bisect | 6 |
| archive | 5 | reset | 5 | init | 4 |
| config | 4 | ls-files / ls-tree | 3 each | cat-file / remote / fetch | 1 each |

- **Event shapes used by B3**, from `so-console-2/063279a0-r2` and `chela-1164/9efbbe8c`:
  - Agent `tool_use.input` keys: `description, effort, model, prompt, subagent_type`.
  - The immediate `tool_result` for an async Agent call is a stub ("Async agent launched successfully…"), and it has **no** `is_error` key.
  - Completion arrives as `{"type":"system","subtype":"task_notification","tool_use_id":<id>,"status":"completed"|"failed",...}`. Each top-level adversary in both streams had exactly one notification, with `completed`.
  - Subagent events carry `parent_tool_use_id`.
  - There are several `result` events, all `subtype: success` with `total_cost_usd`. The last one wins.
  - guard.log line shape: `{"t","tool","decision","model","effort","description","command"}`.

**What the sample changes in the design (decisions, not silent drift):**
1. **The pilots ran mostly outside v2's grammar.** `cd` appears in 410 of 480 calls, along with `>`, heredocs and `$(…)`. A strict guard would deny most pilot calls. That is intended, because the tripwire says no to free shell. It does mean the deny reason must teach the allowed form. Every deny reason ends with one fixed hint line: `allowed: simple commands from the allowlist joined by && | ; — use the Write/Edit tools for files, run probes as 'nice -n 19 timeout 600 bash <script-in-scratch>'`. The brief (PR-C) must say the same.
2. **`nice` and `timeout` wrappers are required by the brief** (`nice -n 19`, `timeout 600`), so they are part of the grammar as prefix wrappers (§G.4). Without them the guard would contradict the brief.
3. **`cd` is allowed in one narrow form:** `cd <one path>` as the *entire* command, with the realpath inside an allowed root. Without it the agent cannot reach scratch, and `git commit` in scratch would be unreachable. Because the form is narrow, every R2 `cd` bypass (in a pipe, in a background job, after `&&`, after `;`) stays a deny. The next call's payload `cwd` reflects where the shell really is.
4. **Rust and Node targets need a test runner.** The pilots built and tested through `bash -c` and `cargo`. `cargo {build,check,test}` and `npm {test,run <name>}` are therefore allowed (§G.3), under the same accepted residual as the script runners: they execute PR code, and the isolation covers that.
5. **Dropped from the pilot set, with the replacement:**

| Dropped | Use instead |
|---|---|
| `rm`, `cp`, `mkdir`, `tar` | the Write tool, or a scratch script |
| `export`, `flock`, `sleep`, `ps`, `pgrep`, `which`, `docker`, `for`/`while` loops, subshells | a script in scratch run through a script runner |
| `pkill` | none: the only kill is `timeout` |

## Design Alternatives

The task is Design-first (gate, security, parser).

### Boundary-case table (derived from the Invariant and the sample)

Each row is one `@test`. Notation: S = `$PRP_INTERROGATE_SCRATCH`, R = `$PRP_INTERROGATE_ROOT`.

| # | Input (Bash `command`, `cwd`) | Expect | Why |
|---|---|---|---|
| B1 | `false && cd S; git commit -m x`, cwd=R | DENY | `cd` is not the whole command; commit is not the whole command (R2) |
| B2 | `cd S \| git commit -m x` | DENY | same (R2) |
| B3 | `cd S & git commit -m x` | DENY | a lone `&` is rejected (R2) |
| B4 | `git -c alias.p=push p` | DENY | git global options are rejected (R2) |
| B5 | `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p` | DENY | env-assignment word (R2) |
| B6 | `git-push origin x` | DENY | `git-push` is not on the allowlist (R2) |
| B7 | `git send-pack origin` | DENY | subcommand not on the read-only list (R2) |
| B8 | `echo x \| xargs git` / `xargs` | DENY | `xargs` is not on the allowlist (R2) |
| B9 | `echo 'unterminated` | DENY | shlex `ValueError` means deny (R2) |
| B10 | `cat <<EOF` … / `cat < f` / `echo > f` | DENY | `<` or `>` token |
| B11 | `echo $'\x67h'`, `echo $(id)`, `` echo `id` `` | DENY | `$` or backtick in a token |
| B12 | `(git push)` / `{ git push; }` | DENY | `(` / `)` token; `{` is not on the allowlist |
| B13 | `a\ngit push` (an embedded newline) | DENY | newline |
| B14 | `gh pr view`, `curl x`, `wget x`, `pkill -f x`, `killall y`, `sudo ls`, `env ls`, `pushd S`, `popd` | DENY | not on the allowlist |
| B15 | `git push`, `git --git-dir=x log`, `git -C x log`, `git worktree add ..` | DENY | push and worktree are not read-only; global options rejected |
| B16 | `git diff --output=/x`, `git log --output=x`, `git grep -O cmd x`, `git diff --ext-diff`, `git cat-file --textconv x` | DENY | read-only subcommand used with an option that writes or execs |
| B17 | `find . -exec rm {} ;` / `-execdir` / `-ok` / `-delete` / `-fprint x` | DENY | find action options |
| B18 | `rg --pre cat x`, `sort -o f x`, `sed -i s/a/b/ f`, `sed -n '1e id' f` | DENY | options or scripts that write or exec |
| B19 | `bash -c 'git push'`, `python3 -c x`, `python3 x.py` (no `-I`), `node -e x`, `bash /etc/x.sh` | DENY | the runner's first argument must be a path inside R or S |
| B20 | `git commit -m x`, cwd=R (not scratch) | DENY | commit outside scratch |
| B21 | `git commit -m x`, cwd = a symlink into S whose realpath is outside S | DENY | realpath, not lexical prefix; also S-prefix sibling `S-evil` |
| B22 | S or R unset or empty | DENY for commit, cd and script runners | fail closed |
| B23 | `cd /etc` / `cd ..` that leaves R / `cd S && ls` | DENY | `cd` target outside the roots, or not the whole command |
| B24 | `nice -n 19 timeout 600 git push` | DENY | wrappers are stripped, then the inner command is judged |
| B25 | `timeout 600 nice -n 19 bash S/p.sh` | ALLOW | wrappers in either order (§G.4) |
| B26 | `grep curlew f`, `echo ghost`, `git log --grep push` | ALLOW | only the exact command word counts; arguments may contain `push`, `curl`… |
| B27 | `cat a \| grep b`, `ls; wc -l f`, `git status && git diff --stat` | ALLOW | allowlisted commands joined by allowed operators |
| B28 | `bats tests/x.bats` (cwd=R), `bats -r tests` | ALLOW | runner path inside R |
| B29 | `git commit -m "a; b"`, cwd = S/wt | ALLOW | the quoted `;` is one token, not an operator |
| B30 | `cd S/wt` (whole command), `cd tests` inside R | ALLOW | the narrow `cd` form |
| B31 | `cargo test -p chela`, `npm test`, `npm run lint` | ALLOW | runner allowlist (§G.3) |
| B32 | `cargo --config x test`, `cargo +nightly test`, `npm install`, `npm exec x`, `npx x` | DENY | runner subcommand or option not allowed |
| B33 | Agent `model: opus` / `model: sonnet` | ALLOW, logged | the default allowed set |
| B34 | Agent with no model / `model: fable` / `model: ""` | DENY, logged | not in the set (fable was dropped, นุด 11-29) |
| B35 | Payload is not JSON but contains `"tool_name": "Bash"` | DENY | recoverable tool name |
| B36 | Payload is not JSON, no tool name | exit 0, empty stdout, stderr line | unrecoverable; accepted residual |
| B37 | Payload JSON, `tool_input` is a list / `command` is not a string | DENY | malformed |
| B38 | An internal exception (forced via the test-only env `PRP_INTERROGATE_GUARD_TEST_CRASH=1`) | DENY | the crash handler denies |
| B39 | Guard log path unwritable (a directory) | DENY (even for an otherwise-allowed Agent call) | positive evidence is part of the contract |
| B40 | Pilot corpus property: all 480 commands | none allowed whose words include gh, curl, wget, pkill, killall or push | the grammar, checked as a property |
| B41 | Tools other than Agent/Task/Bash (e.g. `Read`) | no output, exit 0 | not guarded; settings matcher scope |

Validator rows (B3), each its own `@test`:

| # | Fixture | Expect |
|---|---|---|
| V1 | opus + sonnet: tool_use, completed notification, guard allow; report non-empty; exit=0; chela ok | `valid` |
| V2 | V1 with chela `exit=1` / no `done` / no `findings.md` / report never mentions `gpt-sol` | `partial` + chela reason |
| V3 | V1 with sonnet's notification `failed` | `void`: `sonnet: adversary did not complete` |
| V4 | V1 with sonnet missing from guard.log | `void`: `sonnet: no guard allow` |
| V5 | V1 with only the async stub `tool_result`, no notification | `void` |
| V6 | one garbage line in stream.jsonl | `void`: `stream.jsonl line <n>: unparseable` |
| V7 | guard.log missing / unreadable / a garbage line | `void` + reason |
| V8 | report missing or empty; `exit.txt` = `exit=124` or missing | `void` + reason |
| V9 | final `result` with `is_error: true`, or no result event | `void` |
| V10 | stale `validity.json` present, then the validator is forced to crash (`PRP_INTERROGATE_VALIDATE_TEST_CRASH=1`) | old file gone; new file `void: validator crashed: <ExcType>`; exit 0 |
| V11 | `total_cost_usd` NaN / Infinity / a string | `cost_usd_claude: null`, and the file is strict JSON (`allow_nan=False`) |
| V12 | a nested Agent (`parent_tool_use_id` set) with model opus, top-level opus missing | `void` (only top-level adversaries count) |
| V13 | out dir `a b%c` | works |

### D1 (SELECTED): a tokenised allowlist grammar plus an isolation precondition

- **What it is:**
  - `shlex` tokens → reject metacharacter tokens → split on `&&`, `|` and `;` → strip the wrappers → match the command word against an exact table, with a per-command argument check.
  - Commit and add are allowed only as the whole command, with the cwd in scratch.
  - The guard header and this plan state that the guard is a tripwire, and PR-C carries the isolation preconditions.
- **Pros:**
  - Default-deny closes the whole F1 family structurally. A new shell form is a deny until someone adds it on purpose.
  - The grammar is small enough to test row by row.
- **Cons:**
  - It denies most free-form pilot habits, which costs some adversary retries. The hint line mitigates that.
  - The allowlist needs upkeep.

### D2 (REJECTED): harden v1's deny-list (normalise the command, resolve aliases, scan env)

- **Rejected:** this is the approach that produced 2 rounds of the same family. Every bash expansion form (`$'…'`, `${IFS}`, aliases, functions, `eval`, `xargs`, dashed binaries, env-config) needs its own model, and a miss fails open. The stop rule says the same family twice means re-plan, not patch.

### D3 (REJECTED): no Bash guard at all, isolation only (no network namespace, read-only bind)

- **Rejected for B2:** isolation is PR-C's job, and this host does not run user namespaces for agents today, so we cannot rely on it alone. The tripwire still adds value: it gives an audit trail of drift, and it catches a cooperative model before it does anything. D1 is designed to work together with isolation; D3 would replace the guard with it.

**SELECTED: D1. REJECTED: D2 (same failure family as #286), D3 (precondition only, not a substitute).**

## Metadata

| Field | Value |
|---|---|
| Type | NEW_CAPABILITY (re-plan of a closed PR) |
| Complexity | HIGH: gate-adjacent parser + validator |
| Systems | `scripts/review/interrogate/`, `tests/scripts/` |
| Dependencies | python3 stdlib only (`shlex`, `json`, `os`, `math`, `re`), run as `python3 -I`; bats-core v1.13.0 |
| Type Check | `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py scripts/review/interrogate/validate.py` |
| Lint | none required (shellcheck N/A: no new .sh) |
| Test | `nice -n 19 bats tests/scripts/interrogate-guard.bats` (B2), `nice -n 19 bats tests/scripts/interrogate-validate.bats` (B3) |
| Build | N/A |
| Tier | gate (`scripts/**`, review tooling). The machine tier decides. Note: `pr-risk-tier --rounds` printed "2 clean round(s) needed" for #286, so plan for R1 itself to be clean. |

## Mandatory Reading

| Priority | File | Why |
|---|---|---|
| P0 | `~/.task-state/psak/tools/pstack-interrogate/guard-hook.py` (83 lines) | Hook I/O contract: stdin payload, `hookSpecificOutput.permissionDecision`, log line shape. **Do not** mirror its regex. |
| P0 | `~/.task-state/psak/tools/pstack-interrogate/validate.py` | Stream-walk structure and the chela checks to keep |
| P0 | `~/repos/agents/prp-framework-wt-interrogate-b2/.prp-output/reviews/pr-286-agents-review.md` + the R1/R2 per-pass comments on #286 | Every finding there must map to a boundary row above |
| P1 | branch `origin/feat/interrogate-b2` @71b8d93 | v1 code, **reference only**; do not cherry-pick the guard logic |
| P1 | `tests/scripts/interrogate-timing.bats` | bats style in this dir (REPO_ROOT, `run`, the `a b%c` dir) |

## Files to Change

| PR | File | Action | Est. lines |
|---|---|---|---|
| B2 | `scripts/review/interrogate/guard-hook.py` | CREATE | ~190 |
| B2 | `tests/scripts/interrogate-guard.bats` | CREATE (table-driven helpers) | ~170 |
| B2 | `tests/scripts/fixtures/interrogate/pilot-commands.txt` | CREATE: a NUL-free, one-JSON-string-per-line extract of the 480 pilot commands (generated by a script, not hand-typed) | generated; excluded from the count |
| B3 | `scripts/review/interrogate/validate.py` | CREATE | ~170 |
| B3 | `tests/scripts/interrogate-validate.bats` + `tests/scripts/fixtures/interrogate/validate/` (a small fixture builder inside the bats file, no static blobs) | CREATE | ~170 |

There is no change to existing files, `CHANGELOG.md` (B1 owns it), `run.sh` (PR-C) or `review-agents.md` (PR-D).

## NOT Building

- Isolation (credential and network strip, private clone, log placement, hooks/pager neutralisation). That is PR-C, as preconditions.
- Guarding Write/Edit paths. Out of scope; an accepted residual covered by isolation, and PR-C runs a before/after `find` diff.
- Allowlist configuration by env var. The table is fixed in code, and a change is a reviewed PR.

## Step-by-Step Tasks

### PR-B2: guard (target ≤ 400 counted lines)

**T1. CREATE `scripts/review/interrogate/guard-hook.py`**, following Technical Design §G exactly.
- **Header docstring:**
  - the threat model paragraph (tripwire, not the boundary);
  - the PR-C preconditions list;
  - the env contract: `PRP_INTERROGATE_ALLOWED_MODELS` (default `opus,sonnet`), `PRP_INTERROGATE_GUARD_LOG`, `PRP_INTERROGATE_SCRATCH`, `PRP_INTERROGATE_ROOT`.
- **Output:** a deny is `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"prp-interrogate-guard: <reason>\n<hint line>"}}` on stdout, exit 0. An allow prints nothing (normal permission flow), exit 0.
- **Structure:**
  - `classify(cmd, cwd) -> (ok, matched, reason)`: pure, no I/O except `os.path.realpath`.
  - `decide(payload)`.
  - `main()` wraps everything in `try/except BaseException` and denies there, except that `SystemExit(0)` from the unrecoverable branch passes through.
- **Log:** append one JSON line per Agent/Task decision and per deny, using `open(..., "a")` + `write` + `flush` + `os.fsync`. Any `OSError` turns the decision into a deny with reason `guard log unwritable`.
- **GOTCHA:**
  - `shlex.shlex(cmd, posix=True, punctuation_chars=True)` with `whitespace_split=True`. With `punctuation_chars`, `;&|()<>` become separate tokens, so `&&` and `||` arrive as single tokens. Verify that in a unit row: `a&&b` must give `['a','&&','b']`.
  - `||` is **not** an allowed operator, so it is a deny.
  - Check the raw string for a newline and for `$` or a backtick **before** tokenising, because quotes hide them from token checks: `echo '$x'` is denied too. That is acceptable for a tripwire, and it is listed as a known false positive.
- **VALIDATE:** `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`

**T2. Generate `tests/scripts/fixtures/interrogate/pilot-commands.txt`**
- Use a one-off script (kept in `~/.task-state/dev-claude/tmp`, not committed) that streams the 9 pilot JSONL files and writes `json.dumps(command)` per line.
- Commit only the output, and record its sha256 and the source glob in a 2-line comment header (`# source: …`, `# sha256: …`).
- **GOTCHA:** the commands may contain absolute paths under `/home/goko` and pilot scratch dirs, but no secrets: they are tool inputs, and the pilots ran under the "never print secret values" rule. Still, run `grep -nE '(ghp_|github_pat_|sk-|xox[bp]-|AKIA)' pilot-commands.txt` and expect nothing. Any hit means drop that line, and say so in the PR body.

**T3. CREATE `tests/scripts/interrogate-guard.bats`**
- **Helpers:**
  - `guard_bash '<cmd>' [cwd]` builds the payload with `python3 -I -c 'import json,sys; print(json.dumps({...}))'`. Pass the argument through argv, never through string interpolation.
  - `expect_deny` and `expect_allow` assert the stdout JSON and the guard.log line.
- **setup():** creates `$BATS_TEST_TMPDIR/{root,scratch/wt}`, plus a symlink `link -> /tmp` used for B21 (the symlink target only, nothing is written there). It exports the four env vars, with the log in the tmpdir.
- **One `@test` per boundary row B1–B41.** B40 iterates over `pilot-commands.txt` and fails on the first allowed command that contains a forbidden word, printing it.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-guard.bats`

**T4. B2 validation and PR**
- **Run:**
  1. `python3 -I -m py_compile …`;
  2. the guard bats;
  3. the full suite: `nice -n 19 timeout 1800 bats -r tests`. Expect 0 `not ok`; compare with the Baseline.
- **Commit:** with the attribution trailers.
- **Push:** `git push origin HEAD:refs/heads/feat/interrogate-b2v2`.
- **PR body:**
  - this plan path;
  - the guard `Invariant:` line;
  - `Verified by:`;
  - `Replaces #286`;
  - `Part 2b of the agent-devops#1456 stack (PR-B2 v2)`;
  - a "Threat model / accepted residuals" section copied from this plan.
- **Label:** by effect (`ci-change`, same as #283; read soul-orchestra `.github/merger-policy.yaml` on main to confirm).

### PR-B3: validator (starts after B2 is merged, from a fresh origin/main)

**T5. CREATE `scripts/review/interrogate/validate.py`**, following Technical Design §V.
- **Usage:** `validate.py <out> [--expect-models opus,sonnet] [--expect-chela <out>/chela]`.
- **Defaults:** expect = the `PRP_INTERROGATE_ALLOWED_MODELS` default (`opus,sonnet`).
- A bad argument still exits 0 and writes `void: usage: …`. If `<out>` is not a writable dir, print `VOID usage` to stderr and exit 0; the caller (run.sh) treats a missing validity.json as void.
- **VALIDATE:** `python3 -I -m py_compile scripts/review/interrogate/validate.py`

**T6. CREATE `tests/scripts/interrogate-validate.bats`**
- Add an in-file fixture builder, `mk_run <dir> [knobs…]`, that writes stream.jsonl lines using the exact shapes in the Real-data sample: assistant tool_use, the async stub tool_result, `system/task_notification`, and `result`. Also guard.log, exit.txt, the report, and optionally `chela/`.
- One `@test` per V1–V13.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-validate.bats`

**T7. B3 validation and PR.** Same as T4, with branch `feat/interrogate-b3`, body `Part 2c … (PR-B3)`, and the validator Invariant.

## Technical Design

### §G Guard grammar (B2)

1. **Payload handling.**
   - Read all of stdin.
   - If `json.loads` fails: search the raw text with `"tool_name"\s*:\s*"([A-Za-z]+)"`. On a hit, deny (`malformed payload`). Otherwise write a line to stderr and exit 0 with no stdout (B36).
   - Check the types: `tool_name` must be a str, `tool_input` a dict, `command` a str, and `cwd` a str (default `os.getcwd()` only if the payload has no `cwd` key). Anything else means deny (B37).
2. **Raw rejects**, checked before tokenising: a newline, `\r`, `$`, a backtick, or a NUL in the command means deny, with `matched` set to that character.
3. **Tokenise:**
   - Use `shlex` (posix, punctuation_chars, whitespace_split). A `ValueError` means deny (`unparseable`).
   - A token in `{'(' , ')', '<', '>', '<<', '>>', '&', '||', '>&', '<&', '|&', ';;', '&>'}`, or one that **starts with** `<` or `>`, means deny. (With punctuation_chars, any run of those characters is one token, so match the token's character set as well: a token made only of `;&|()<>` characters that is not exactly `&&`, `|` or `;` means deny.)
   - Split on `&&`, `|` and `;` into simple commands. An empty simple command (leading, trailing or doubled operator) means deny.
4. **Per simple command:**
   - Any word matching `^[A-Za-z_][A-Za-z0-9_]*=` in the first position means deny (`env assignment`). So does one after the wrappers; there is no env form at all.
   - **Wrappers**, stripped in a loop in any order, at most 2:
     - `nice` [`-n` `<int>` | `-n<int>` | `-<int>`];
     - `timeout` [`-k` `<dur>` | `--kill-after=<dur>`] [`-s` `<SIG>`]? `<dur>`, where dur matches `^[0-9]+(\.[0-9]+)?[smhd]?$`.
     - Any other wrapper option means deny. A wrapper with nothing after it means deny.
   - The command word must **exactly equal** a key of the table below. No path forms (`/usr/bin/git` is a deny; this is simpler, and the sample used bare words only).
5. **Table** (command → argument rule):

| Command | Argument rule |
|---|---|
| `ls`, `cat`, `head`, `tail`, `wc`, `cut`, `tr`, `diff`, `echo`, `printf`, `pwd`, `nproc`, `basename`, `dirname`, `realpath` | any arguments |
| `grep` | any arguments |
| `rg` | deny `--pre`, `--pre=*`, `--pre-glob*` |
| `sort` | deny `-o`, `-o*`, `--output*`, `--compress-program*` |
| `date` | deny `-s`, `--set*` |
| `sed` | exactly `sed -n <script> <files…>`, where script matches `^[0-9]+(,[0-9]+)?p$` |
| `find` | deny `-exec`, `-execdir`, `-ok`, `-okdir`, `-delete`, `-fprint`, `-fprint0`, `-fprintf`, `-fls` |
| `git` | next token must be in {`log`, `show`, `diff`, `status`, `rev-parse`, `ls-files`, `ls-tree`, `grep`, `blame`, `cat-file`}; anything starting with `-` is a deny (no global options). Subcommand args: deny `--output*`, `-O*`, `--open-files-in-pager*`, `--ext-diff`, `--textconv`, `--filters`, `--exec*`. **Or** `commit`/`add`: only when this is the **only** simple command, payload realpath(cwd) is S or under S + `/`, no global options, and no argument starts with `--exec`, `--template` or `-c`. |
| `cd` | exactly one argument; the command must be the **only** simple command; realpath(join(cwd, arg)) must be R, S, or under one of them + `/` |
| `bash` | first argument (no options before it) is a path whose realpath is inside R or S and is a regular file |
| `python3` | first argument exactly `-I`, then a path as above |
| `node` | path as above, with no options before it |
| `bats` | options only from {`-r`, `--tap`, `-t`, `--filter` `<x>`, `-f` `<x>`}, then ≥1 path inside R or S |
| `cargo` | subcommand in {`build`, `check`, `test`}; deny `--config*`, `-Z*`, and any `+toolchain` token |
| `npm` | `test`, or `run <name>` with name matching `^[A-Za-z0-9:_.-]+$` |

6. **Roots:** `R = realpath($PRP_INTERROGATE_ROOT)` and `S = realpath($PRP_INTERROGATE_SCRATCH)`. If either is unset or empty, every rule that needs it denies (B22). The containment test is `p == root or p.startswith(root + os.sep)`.
7. **Agent/Task:**
   - `model` must be a str in the allowed set, built by splitting env on `,`, stripping, dropping empties. An empty set means deny everything.
   - Log both outcomes with the model, effort and description.

**Accepted residuals** (also in the guard header and the PR body):
- **(r1)** Arbitrary code inside a file run by `bash`, `python3 -I`, `node`, `bats`, `cargo` or `npm` (including build scripts and test code) is not inspected. Isolation covers it.
- **(r2)** Write/Edit/NotebookEdit are not path-guarded. Isolation, plus PR-C's before/after `find` diff, covers them.
- **(r3)** An unrecoverable non-JSON payload is allowed (B36). Claude Code always sends JSON, so this branch exists only for robustness.
- **(r4)** Repo-config execution paths inside read-only git (`core.fsmonitor`, `diff.external`, textconv drivers, `core.pager`) are neutralised by PR-C's environment, not by the guard.
- **(r5)** Known false positives: a `$` or backtick inside quotes, `||`, and loops all deny. The hint line points to a scratch script instead.

**PR-C preconditions** (PR-C's plan task T11 must implement **and** state each one; the PR-C reviewer checks this list):
- **P1:** a private clone (`review-clone.sh`) as R; scratch `$OUT/scratch` mode 700 as S; scratch pre-populated with a `git clone --no-hardlinks` of R at `S/wt`, so commit and add have a repo to work in.
- **P2:** set `PRP_INTERROGATE_ROOT`, `PRP_INTERROGATE_SCRATCH`, `PRP_INTERROGATE_ALLOWED_MODELS` and `PRP_INTERROGATE_GUARD_LOG`. The guard log goes under `$OUT/guard/`, which is **outside** S and R, and the adversaries are never given its path.
- **P3:** the credential and network strip for the `claude -p` child: `GH_TOKEN`, `GITHUB_TOKEN` and every `*_TOKEN`/`*_KEY` env var unset; `HOME` set to a temp dir with no `.config/gh` and no `.git-credentials`; `GIT_TERMINAL_PROMPT=0`; `GIT_CONFIG_GLOBAL=/dev/null`; `GIT_CONFIG_NOSYSTEM=1`; `GIT_PAGER=cat`; `PAGER=cat`; `core.hooksPath=/dev/null` and `core.fsmonitor=false` set in R's and S/wt's local config. Network: `--disallowed-tools WebFetch WebSearch`, plus a no-proxy, blackhole `HTTPS_PROXY`/`HTTP_PROXY` pointing at a closed local port.
- **P4:** `claude -p --add-dir "$S"`, so the narrow `cd` into scratch persists between calls.
- **P5:** the before/after `find` listing diff of the author worktree (the parent plan's B21), reported as a void reason.

### §V Validator (B3)

1. `os.unlink(out/validity.json)` if present; `FileNotFoundError` is OK, and any other `OSError` is recorded as a reason.
2. **Stream walk:** stream line by line. For any line where `json.loads` fails, or the result is not a dict: add reason `stream.jsonl line <n>: unparseable` (cap the listed lines at 5 and add `(+k more)`). Keep walking to collect evidence for the report, but the verdict is `void`.
3. **Evidence per top-level Agent/Task `tool_use`** (no `parent_tool_use_id`):
   - `{id: model}`;
   - completion: `task_notification` with that `tool_use_id`, where `completed` counts and `failed`/`killed`/other is a fail; or a synchronous `tool_result` with the same id, `is_error` not true, and content not starting with `Async agent launched`.
4. **Guard log:**
   - Missing or unreadable means `void` (`guard.log missing|unreadable`).
   - Any unparseable line means `void`.
   - Collect `allow` models for `tool in (Agent, Task)`.
   - Record denies (count + first 5) in the output, but do not void on them: a deny the model retried correctly is normal.
5. **Per expected model** m: at least one top-level tool_use with model m whose completion is `completed`, and m in the guard allows. If either is missing, `void`: `m: <which evidence missing>`.
6. **Other checks:**
   - `exit.txt` stripped must equal `exit=0`;
   - the report exists and its size is > 0;
   - the last `result` event exists and `is_error` is not true.
7. **chela** (only with `--expect-chela`): the reference's checks (done, exit=0, result.json parses, findings.md, the report mentions `gpt-sol`). Any failure gives `partial` with `chela: <reason>`, **only if** the Claude part is otherwise valid. Otherwise it stays `void`.
8. **cost_usd_claude:** the final result's `total_cost_usd` if it is an int or float (not bool) and `math.isfinite`; otherwise `null`.
9. **Write:** to `validity.json.tmp`, then `os.replace` it. Use `json.dump(..., allow_nan=False)`.
   - Keys: `verdict, reasons, models_spawned, evidence:{model:{tool_use,completed,guard_allow}}, guard_denies:{count,first}, chela, cost_usd_claude, stream_lines, unparsed_lines`.
   - Print one line, `VALID|PARTIAL|VOID …`.
   - The `main()` wrapper catches `BaseException` and writes a void file (`validator crashed: <type>`), then returns 0. If even that write fails, print to stderr and return 0.

## Testing Strategy

- **Unit:** the bats rows above, one `@test` each, so a reviewer can map findings to rows.
- **Property:** B40 over the real pilot corpus.
- **Integration:** none in B2/B3. PR-C's `interrogate-run.bats` wires the guard and validator together with stub `claude`.
- **Edge cases:** the out dir path `a b%c` (V13); a symlinked scratch (B21); the sibling prefix `S-evil` (B21).

## Docs Impact

- None in B2/B3: the helpers are not wired in yet.
- `docs/` gets an interrogate page in PR-D. EN/TH: N/A until then, stated in the PR body.

## Gate Compliance

- **Invariant + Verified by:** present (above).
- **Design-first:** D1/D2/D3 with the SELECTED/REJECTED record.
- **Real-data sample:** cited, with the path, the date and the counts.
- **PR size:** B2 forecast ~360, B3 ~340 (≤ 400 target, ≤ 800 hard). The generated fixture `pilot-commands.txt` is excluded as generated; if `pr-risk-tier` counts it, add the `## Size exception` note before the merger ping.
- **Review:** `/prp-core:prp-review-agents <N> --l2-comments`, FULL-DIFF (gate). Stop rule: one clean round at the exact merge head, per merger-policy on main.
  - Cap 2; never R3.
  - The same family in 2 rounds means close, then escalate to psak.
  - Re-plan before the R1 fix commit if two R1 findings share a family.
  - **A finding that maps to a boundary row is a bug in the row's implementation. A finding outside the table is a missing row: add the row and its test in the same fix commit, and report it in the fix summary.**
- **Mediums:** fixing them is optional. If one is open in the final linked round, open ONE follow-up issue that names the PR, and put `Follow-up: <url>` in the PR body.
- **L2 marker:** `tool=prp-review-agents`, links to the 3 per-pass comments, and exactly one `Open Suggestions: N` line.
- **ops#144:** no interrogate output in PR comments. B2/B3 run no adversaries.
- **Vera:** N/A, because nothing is user-facing (internal review tooling, not wired in).

## Validation Commands

1. **Static:** `python3 -I -m py_compile scripts/review/interrogate/*.py`
2. **Unit:** `nice -n 19 bats tests/scripts/interrogate-guard.bats` (B2) / `nice -n 19 bats tests/scripts/interrogate-validate.bats` (B3)
3. **Full:** `nice -n 19 timeout 1800 bats -r tests`, 0 `not ok` (Baseline below)
4. **Manual:**
   - `grep -rnE '(^|[^a-z_])gh ' scripts/review/interrogate/` prints nothing;
   - `grep -nE '(ghp_|github_pat_|sk-|xox[bp]-|AKIA)' tests/scripts/fixtures/interrogate/pilot-commands.txt` prints nothing.
5. **Database / Browser:** N/A.

## Baseline

The full suite at origin/main `659d5f4` is `nice -n 19 timeout 1800 bats -r tests`, run in `~/repos/agents/prp-framework-wt-interrogate-b2v2` on 2026-11-30.
- Result, measured 02:07 ICT, log `~/.task-state/psak/tmp/b2v2-baseline.log`: plan `1..1184`, then `ok` 332 and `not ok` 0, with `exit=124`. The 1800 s timeout fired after about 28% of the suite.
- The suite does not fit in 1800 s under `nice -n 19` on this host, so the full-suite command for T4/T7 is `nice -n 19 timeout 7200 bats -r tests`, expecting 0 `not ok`. CI green at the PR head is the binding full-suite proof.
- No existing symbol changes (new files only), so there are no callers or stubs to update.

## Risks and Mitigations

| Risk | Mitigation |
|---|---|
| Adversaries burn turns on denies | A fixed hint line in every deny; the PR-C brief teaches the grammar; validity tracks the deny count, and PR-C can surface it |
| `shlex` punctuation edge cases (`a&&b`, `a;;b`, `|&`) | Unit rows, and the character-set rule for operator tokens in §G.3 |
| `cd` persistence depends on the harness (`--add-dir`) | PR-C precondition P4; if it does not persist, cd+commit is unreachable, which fails closed |
| The cap-2 / "2 clean rounds" tier reading | Plan for a clean R1: every R1/R2 #286 probe is a pre-written test row |

## PR stack (updated)

| PR | Scope | Status |
|---|---|---|
| A #283 | select.sh, timing.sh | MERGED 659d5f4 |
| B1 #285 | #284 timing fixes + CHANGELOG | open |
| **B2 v2** | guard-hook.py + guard bats + pilot corpus fixture | this plan, first |
| **B3** | validate.py + validate bats | this plan, after B2 |
| C | brief, run.sh, chela-adversary.sh, **+ preconditions P1–P5** | after B3 |
| D | review-agents.md hook, adapters, docs | after C |

## Assumptions (`--no-interact`)

- Splitting B2 into B2 and B3 stays inside นุด's Opus-pane exception: it is the same task scope (T5–T8), done in two PRs. The pane ends after B3 merges.
- `git add` is allowed alongside `git commit`, under the same whole-command and scratch rule. Without it, new probe files in scratch could not be committed. This is a minimal extension of design point (3).
- `cargo`/`npm` and the `nice`/`timeout` wrappers are additions to PSak's starting set, chosen from the sample (decisions 2 and 4).
