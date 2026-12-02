---
status: complete
runner: bats
issues: gobikom/agent-devops#1463, gobikom/agent-devops#1467
---

# Plan: interrogate runner — access-only per-run credential (r6) and tool PID namespace (r7)

> Plans are written by the orchestrator (psak). Implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.
> Fast-ship (นุด 2026-12-02): one review round; cap 2; never R3.

## Summary

There are two residuals in `scripts/review/interrogate/run.sh` (origin/main @ee003a1), and both get fixed in one PR because both change the same sandbox profile.

- **r6, agent-devops#1463.** `run.sh:142` read-only binds the host's `~/.claude/.credentials.json` (`--ro-bind "$CRED" "$CRED"`). That file holds a long-lived **refresh token**, and both claude and the tools claude runs can read it while the network is open.
  - Fix: the sandbox receives a per-run file derived from it. The derived file holds only `claudeAiOauth` minus `refreshToken`/`refreshTokenExpiresAt`, and has no `mcpOAuth`.
  - It is bound only at `$HOME/.claude/.credentials.json` inside the sandbox, and removed by cleanup.
- **r7, agent-devops#1467.** The tools run in claude's PID namespace, so a Bash child can open `/proc/<claude>/fd/1` and rewrite `$OUT/stream.jsonl`.
  - Fix: every Bash tool command runs through `CLAUDE_CODE_SHELL_PREFIX`. That prefix is a small wrapper that starts an inner `bwrap --unshare-pid` with a fresh `/proc` and a tmpfs over `$HOME/.claude`. Claude's PID, and therefore its fds, cannot be addressed from a tool, and the credential is hidden from tools as well.
  - The guard also denies in-process Read/Grep/Glob/Write/Edit on `/proc/**` and `$HOME/.claude/**`, so claude cannot be talked into doing either for a tool.

## Real-data samples (psak, 2026-12-02 ~18:50, goko, claude 2.1.334)

The shape was read with python, and no values were printed:
- `~/.claude/.credentials.json` = `{mcpOAuth: {…60 plugin entries…}, claudeAiOauth: {accessToken(108), refreshToken(108), expiresAt:int(ms), refreshTokenExpiresAt:int, scopes[7], subscriptionType, subscriptionTypeSource, rateLimitTier, accountUuid, organizationUuid}}`.
- The access token had 5.49 h left, and the file had been rewritten 0.15 h earlier, so the host refreshes it continually.

Probe script: `~/.task-state/psak/tmp/credprobe/probe.sh`, outer profile ≈ `run.sh` PROF. Results:
- **P1:** a nested `bwrap --unshare-pid --dev-bind / / --proc /proc --tmpfs $HOME/.claude` inside the outer profile works. Inside it, `pid1=bwrap` and `$HOME/.claude` is empty. In the outer sandbox the cred is readable.
- **P2:** `claude -p --model haiku` authenticated, rc=0, with the derived credential (no refresh token) ro-bound at `$HOME/.claude/.credentials.json`.
- **P3:** with `CLAUDE_CODE_SHELL_PREFIX=<wrapper>`, the Bash tool printed `pid1=bwrap claude_visible=0 cred=HIDDEN`. Claude calls the prefix with **exactly one argument**, the full command string (`argc=1`, which begins `source …/shell-snapshots/… && eval '<cmd>' … && pwd -P >| /tmp/claude-XXXX-cwd`). So the wrapper must run `bash -c "$1"`, and `/tmp` must be shared between the inner and outer sandbox, which `--dev-bind / /` gives.

## Invariant

Invariant (r6): no file or env value inside either sandbox holds a refresh token or any other host credential with a lifetime beyond the run. The only credential inside is the access-token-only per-run file, readable in claude's profile only: at `$HOME/.claude/.credentials.json` and under claude's read-write `$GD` bind (`$GD/cred`); Bash tools see neither path and B8 denies both to file tools (corrected in the R1-fix amendment below). If the host credential is missing, unparseable, has no access token, or expires before `TMO + 300 s` from now, the run voids before anything starts.

Invariant (r7): no process started by a claude tool (Bash, and every subagent's Bash) shares a PID namespace with claude. Such a process cannot open `/proc/<claude>/*` or read `$HOME/.claude/*`. If the inner namespace cannot be created, the run voids; it never falls back to the shared namespace.

Verified by: the boundary rows B1–B9 below, each a bats row in `tests/scripts/interrogate-run.bats` or `interrogate-guard.bats`, plus one live smoke run whose output goes in the PR body: the real claude, haiku, and one Bash probe printing `claude_visible=0 cred=HIDDEN`.

## Design Alternatives

Boundary cases (coverage is judged against this table):

| # | Boundary case | Expected |
|---|---|---|
| B1 | host cred valid | inside, `$HOME/.claude/.credentials.json` has only `claudeAiOauth` without `refreshToken`/`refreshTokenExpiresAt` and has no `mcpOAuth`; the host path `$CRED` is absent inside; the run is valid |
| B2 | host cred is not JSON, has no `claudeAiOauth`, or has an empty or missing `accessToken` | `void — credentials not usable`; no scratch is created |
| B3 | `expiresAt` ≤ now + TMO + 300 s | `void — credentials expire before the run ends` |
| B4 | host cred file missing | the existing R20, `void — credentials file missing` (unchanged) |
| B5 | after the run, any exit path | the derived file is gone: cleanup removes it on valid, void and interrupt |
| B6 | a Bash tool command | runs with `pid1=bwrap`, sees no claude process in `/proc`, and `$HOME/.claude` is empty |
| B7 | the inner bwrap cannot start (probe fails) | `void — tool namespace probe failed`, before claude starts |
| B8 | Read/Grep/Glob/Write/Edit on a path that realpaths under `/proc/` or `$HOME/.claude/` | guard denies with exit 2; other paths are still allowed |
| B9 | env inside | R9's whitelist plus exactly `CLAUDE_CODE_SHELL_PREFIX`; no credential value in env |

### D1: derived access-only file + inner PID-ns shell prefix + guard path deny (SELECTED)

Invariant: as above.

| Boundary case | Handled how | Test |
|---|---|---|
| B1 | `python3 -I` derives `$GD/cred/.credentials.json` (umask 077, dir 0700, regular file, not a symlink); `PROF` binds it at `$HOME/.claude/.credentials.json`; the `--ro-bind "$CRED" "$CRED"` is removed | R21 (stub records the key set of the inside file) + R6 (adds `$CRED` to STUB_PATHS as absent) |
| B2 | the derivation exits non-zero, then `final "void — credentials not usable"` | R22 (three sub-cases in one row: non-JSON, no oauth, empty token) |
| B3 | the derivation compares `expiresAt/1000` with `time.time() + TMO + 300` | R23 |
| B4 | unchanged | R20 |
| B5 | `$GD/cred` is removed in `cleanup()`, before the existing rm lines | R21 checks `[ ! -e "$OUT/guard/cred" ]` after `final` |
| B6 | new `scripts/review/interrogate/tool-ns.sh`: `exec /usr/bin/bwrap --unshare-pid --die-with-parent --dev-bind / / --proc /proc --tmpfs "$HOME/.claude" -- /usr/bin/bash -c "$1"`, which refuses argc ≠ 1; `SB` sets `--setenv CLAUDE_CODE_SHELL_PREFIX "$HERE/tool-ns.sh"`; `$HERE` is already ro-bound | R24 (the stub runs `"$CLAUDE_CODE_SHELL_PREFIX" '<probe>'` the way claude does and records pid1, claude-visible count and `.claude` listing) |
| B7 | after the outer probe (`run.sh:107`), a second probe runs `bwrap … -- tool-ns.sh true` inside the outer profile; a failure means `final "void — tool namespace probe failed"` | R25 (a PATH bwrap shim that fails only when it sees `--unshare-pid` nested; or `PRP_INTERROGATE_RUN_TEST_FAIL_TOOLNS=1` making tool-ns.sh exit 1) |
| B8 | guard-hook.py: for Read/Grep/Glob/Write/Edit, take `file_path`/`path`/`notebook_path`; `os.path.realpath`; deny if under `/proc/` or `$HOME/.claude/`, or equal to `/proc`; a missing path key means allow, as today | G-rows in interrogate-guard.bats: one deny each for /proc/self/fd/1, /proc/1/environ, $HOME/.claude/.credentials.json, and a symlink into /proc; one allow for a scratch file |
| B9 | one new `--setenv`; R9's whitelist gets the one name | R9 (updated list) |

Est. changed lines: ~230 (run.sh ~35, tool-ns.sh ~15, guard-hook.py ~25, bats ~120, stub ~15, CHANGELOG/header ~20) · Files: run.sh, tool-ns.sh (new), guard-hook.py, interrogate-run.bats, interrogate-guard.bats, fixtures/interrogate/claude, CHANGELOG.md
Covers all boundary cases: yes
Channels trusted: the host credential file (already trusted today) and claude's prefix contract (one argv = the command; P3 measured it on 2.1.334; argc ≠ 1 fails closed).

### D2: egress proxy (`--unshare-net` + a host-side forwarder that allows only api.anthropic.com), with the full credential kept inside

- r6: the token cannot leave except to Anthropic. r7 is untouched, so D1's prefix part would still be needed.
- Est. ~500+ lines: a host proxy, socket forwarding, TLS SNI allow-listing, and DNS inside.
- Covers all boundary cases: no. B1 fails, because a refresh token stays readable, which the issue's AC forbids. B6 also fails without D1's prefix.
- Channels trusted: the host credential, the proxy's SNI parsing, and DNS.

### D3: `CLAUDE_CODE_OAUTH_TOKEN` (a `claude setup-token` value) via `--setenv` instead of a file

- A setup-token is valid for about a year, so it is a long-lived credential and fails B1. Env is also inherited by every tool child unless every child scrubs it, so it fails B9 too.
- Covers all boundary cases: no.
- Channels trusted: env, plus a new human-minted secret to store and rotate.

SELECTED: D1. Rule step 1: it is the only design that covers every boundary case.
REJECTED: D2. Rule step 1: B1 and B6 are not covered, and it is about twice the size.
REJECTED: D3. Rule step 1: B1 and B9 are not covered, because it adds a long-lived token.

### Residuals after D1 (state these honestly in the run.sh header r6/r7 lines)

- r6′: the **access** token is readable by claude in-process. A prompt-injected claude could send it out with a tool other than Read, e.g. by pasting it into a Bash command line, because the token is in its context only if it reads it, and the guard denies that read. The token's remaining life is ≤ about 8 h and it cannot be refreshed. This is accepted and narrower than today.
- chela's `codex-auth` dir bind (`run.sh:163-183`) is a separate secret in chela's sandbox. It is out of scope here; file a follow-up issue at agent-devops, "interrogate: chela codex-auth exposure (r6b)", and link it in the PR.
- r7′: claude's in-process tools are not namespaced. B8's guard deny covers `/proc` and `.claude` paths; any other in-process route is out of contract.

## Metadata

- Type: SECURITY HARDENING · Complexity: MEDIUM · Tasks: 7
- Runner: bats 1.13.0 (CI) + python3 · Lint: `bash -n scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh; python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
- Test: `nice -n 19 bats tests/scripts/interrogate-run.bats tests/scripts/interrogate-guard.bats` · Full: `nice -n 19 bats -r tests`
- Tier: gate. It touches the `scripts/**` sandbox and guard (security and parser). R1 is full-diff, with conditional agents.

## Patterns to Mirror

| What | Source |
|---|---|
| Fail-closed void before start | `run.sh:109-110` (`[ -f "$CRED" ] \|\| final "void — credentials file missing"`) |
| Probe-before-use | `run.sh:107-108` (bwrap probe with `timeout -k 5 30`) |
| Guard dir hardening | `run.sh:113-116` (mkdir -m 700, not a symlink, link count 1) |
| python3 -I one-off writers | `run.sh:154-156` (settings.json) |
| Cleanup ordering | `run.sh:76-84`: add `rm -rf -- "$GD/cred"` first, still after reap |
| Stub probes from inside | `fixtures/interrogate/claude:9-11` (paths/writes recorded to `$S/.probe`) |
| Guard deny JSON + exit 2 | guard-hook.py C3 |

## Step-by-Step Tasks

1. **run.sh: derive the credential.** Keep `CRED=` and the R20 check. After the guard dir is prepared (`run.sh:116`), add:
   - `mkdir -m 700 "$GD/cred"`;
   - a `python3 -I` block that reads `$CRED` and writes `$GD/cred/.credentials.json` with only `claudeAiOauth` minus the two refresh keys. It exits 3 on parse, shape or empty-token failure, and exits 4 when `expiresAt/1000 <= time.time() + TMO + 300`;
   - map 3 to `void — credentials not usable`, 4 to `void — credentials expire before the run ends`, and anything else non-zero to "not usable".
   - The check order must still hold `[ ! -e "$S" ]` for B2/B3 (scratch is made later, at :123). **Never print the token**: no `set -x`, and python prints nothing on success.
2. **run.sh: profile.** Replace `--ro-bind "$CRED" "$CRED"` at :142 with `--ro-bind "$GD/cred/.credentials.json" "$HOME/.claude/.credentials.json"`. `$HOME` is tmpfs, so bwrap creates `.claude/`. Add `--setenv CLAUDE_CODE_SHELL_PREFIX "$HERE/tool-ns.sh"` to **SB only**, not CSB, because chela does not read it. `$GD` is already rw-bound, so the cred dir must be hidden from tools; tool-ns.sh's `--tmpfs "$GD/cred"` does that, so add it.
3. **tool-ns.sh (new, 0755).** `#!/usr/bin/bash`, `set -u`, `[ "$#" = 1 ] || { echo "tool-ns: expected 1 arg" >&2; exit 2; }`, then `exec /usr/bin/bwrap --unshare-pid --die-with-parent --dev-bind / / --proc /proc --tmpfs "$HOME/.claude" --tmpfs "${PRP_INTERROGATE_GUARD_LOG%/*}/cred" -- /usr/bin/bash -c "$1"`. The cred dir is derived from the already-whitelisted `PRP_INTERROGATE_GUARD_LOG` (`$GD/guard.log` → `$GD/cred`); if that env var is unset or not absolute, exit 2 (fail closed, never the cwd). Its header comments name agent-devops#1467 and the P3 measured contract.
4. **run.sh: tool-ns probe.** Right after SB is built, run `timeout -k 5 30 bwrap "${SB[@]}" -- "$HERE/tool-ns.sh" 'test "$(cat /proc/1/comm)" = bwrap' >/dev/null 2>&1 || final "void — tool namespace probe failed"` (B7).
5. **guard-hook.py: path deny (B8).** In the Read/Grep/Glob/Write/Edit branch, which today allows unlogged: for each of `file_path`, `path`, `notebook_path` present as a str, take `rp = os.path.realpath(v)`, and deny if `rp == "/proc"`, or `rp.startswith("/proc/")`, or `rp == H or rp.startswith(H + "/")`, where `H = os.path.realpath(os.path.join(os.environ["HOME"], ".claude"))`. Use the existing deny function. Update the docstring C1 line ("Read/Grep/Glob/Write/Edit are allowed unlogged unless a path is under /proc or $HOME/.claude").
6. **Tests.**
   - setup writes `$T/cred` as JSON with fake values: `claudeAiOauth{accessToken:"fake-a", refreshToken:"fake-r", refreshTokenExpiresAt:…, expiresAt:(now+24h)*1000, scopes:[]}` and `mcpOAuth{}`.
   - The stub records `python3 -I -c 'import json;print(sorted(json.load(open(HOME+"/.claude/.credentials.json"))))'` and the claudeAiOauth key set to `$S/.probe/cred-keys`. On request (`STUB_TOOLNS=1`) it runs `"$CLAUDE_CODE_SHELL_PREFIX" 'echo pid1=$(cat /proc/1/comm) cv=$(grep -l claude /proc/[0-9]*/comm 2>/dev/null | wc -l) cl=$(ls -A $HOME/.claude | wc -l)' > $S/.probe/toolns`. **Careful:** the stub *is* named `claude`, so `cv=0` proves invisibility.
   - Add R21–R25 and the R6/R9 edits, plus the G rows. Test names are literal, because the ci.yml JUnit by-name check requires it.
7. **Docs.**
   - In the run.sh header, rewrite r6 and r7 to the residuals above and cite #1463 and #1467.
   - Add a CHANGELOG `[Unreleased]` `### Security` line.
   - File the r6b follow-up issue and link it.
   - Live smoke: a real run of `run.sh` on a small PR, or psak's probe.sh adapted to call tool-ns.sh. Paste its `pid1=bwrap claude_visible=0 cred=HIDDEN` line in the PR body.

## NOT Building

- No egress proxy (D2).
- No change to chela's codex-auth bind (follow-up r6b).
- No namespacing of claude's in-process tools beyond the B8 guard deny.
- No host-side token refresh: the host claude keeps refreshing its own file, and the run voids if too little life is left.

## Validation Commands

1. Static: `bash -n scripts/review/interrogate/run.sh scripts/review/interrogate/tool-ns.sh && python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
2. Unit: `nice -n 19 bats tests/scripts/interrogate-run.bats tests/scripts/interrogate-guard.bats`
3. Full: `nice -n 19 bats -r tests` matches the baseline (record the before count)
4. Live smoke: described in Task 7; its output goes in the PR body. Never print credential values.
5. DB/Browser: N/A

## Acceptance Criteria (from #1463 / #1467)

- [ ] No long-lived credential is readable inside the sandbox: B1 and B9 (R21, R6, R9). Issue #1463.
- [ ] The run still authenticates: live smoke rc=0 with a real response. Issue #1463.
- [ ] A bats row proves the credential is absent inside: R6 has `$CRED` absent, and R21 has no refreshToken. Issue #1463.
- [ ] Tool processes cannot address claude's /proc: B6 and B7 (R24, R25) plus the live smoke `claude_visible=0`. Issue #1467.
- [ ] Guard denies /proc and .claude paths for in-process file tools: B8 (G rows). Issue #1467.

## Threat model

The adversary is code or prompt content from the PR under review, running as claude's tools inside the sandbox, with the network open. The goals it is denied are: (a) taking a credential that outlives the run, and (b) forging the verdict through claude's stdout. The verdict remains advisory under ops#144 either way.

## Confidence Score

8/10. The probes P1–P3 settled the claude contract on 2.1.334. The two open risks:
- A future claude could change how it calls the prefix. argc ≠ 1 fails closed, and the probe would void.
- Guard hooks may also run via the prefix. That is harmless, because the inner ns still sees `$GD` through `--dev-bind`, but verify it in the smoke: guard.log must still get its allow lines.

## Addendum R1 (re-plan before the one R1 fix commit, 2026-12-02)

R1 on PR #309 (run 20261202T143509Z-712487a9) found one defect family in three places: a credential copy still
reachable or left behind. Same Invariant, now stated per arm:

Invariant: no file, env value or /proc entry reachable by a sandboxed tool command (claude's or chela's) holds a
claude credential that outlives the run; the copy is gone when the runner prints `done`, or the run is void.

Design (mechanism over patching):
- F1 bind per profile, not shared. The credential bind moves from PROF to SB only; CSB gets `--tmpfs "$GD/cred"`
  after the `$GD` bind. Boundary: chela sees neither `$HOME/.claude/.credentials.json` nor `$GD/cred/*` (new row
  R26 via the chela stub's STUB_PATHS); claude still reads the access-only copy (R21 unchanged).
- F2 removal is verified. cleanup() runs `chmod -R u+rwx` then `rm -rf` on `$GD/cred`, then checks it is gone; a
  leftover turns the final line into `void — credential copy not removed` (stderr names the path). Boundary: an
  in-sandbox `chmod 500 $GD/cred` (new stub STUB_LOCKCRED, row R27) → still removed, `done`.
- F3 probe checks what it protects. The tool-ns probe asserts pid 1 = bwrap, `$HOME/.claude` empty AND the
  credential dir empty, each `ls` status checked separately; stderr goes to `$OUT/probe.log`. `timeout` missing →
  `void — timeout missing`.
- F4 Glob prefix. Braces are expanded (non-nested-limit 64 alternatives, more → deny); each alternative is cut at
  the first of `*?[`, then trimmed to its last `/`, `~` expanded, anchored; the existing equal/inside/ancestor rule
  applies. Boundary rows: `/pro[c]/self/environ`, `/pr*/self/environ`, `$HOME/.cl*/x`, `$HOME/.cl{a,}ude/x`,
  `{/proc,/nx}/*/environ` deny; `$R/src/*.py`, `**/*.py` allow.
- F5 derivation hardening: `math.isfinite` on expiresAt and `not (exp/1000 > now+TMO+300)`; claudeAiOauth keys by
  allowlist (accessToken, expiresAt, scopes, subscriptionType, subscriptionTypeSource, rateLimitTier, accountUuid,
  organizationUuid); exception type names only to `$OUT/cred-derive.log`; TMO of 0 rejected at argument check.
  Boundary rows: R22 c4 no expiresAt, c5 `expiresAt: true`, c6 NaN; R23 `--timeout 0` usage error.
- F6 guard fallthroughs: a non-dict file-tool input denies (malformed payload).
- Residuals added to r7′: B8 is checked at hook time, not open time (a racing Bash can swap a symlink in S); and
  nothing proves claude honours CLAUDE_CODE_SHELL_PREFIX at run time beyond the R24/R25 contract and the live
  smoke. Header text 9-10 and r2 updated to match.


## Addendum R2 re-scope (2026-12-02, after prp-framework#309 closed at the round cap)

R2 of #309 (head 7eaf730) found an Important in the same family as R1's three: the P7 scratch commit ran in
claude's profile `SB`, which still bound the credential, outside tool-ns and with the network open. A git
clean filter planted in `$S/wt` by a tool (V2-5 shows tools can plant one) runs in P7 and can read and send
the token. Re-planned from the invariant instead of patching:

Invariant: the claude credential exists only while claude's own sandbox runs. Nothing that runs after claude
exits (P7, validate, copy-out) can reach it, and no step that executes tool-influenced content holds it,
except claude's own session (the accepted r6′).

Design (replacement PR from origin/main):
- B9: `drop_cred()` (the verified chmod/rm/check block, shared with cleanup) runs right after claude and chela
  are reaped, before P7. A leftover voids (`void — credential copy not removed`).
- P7 uses its own profile `P7B` = PROF + `--tmpfs $GD/cred` + `--bind $S $S` + `--unshare-net` + PATH and
  chdir; it never gets the credential bind or the tool mounts.
- Boundary cases: (a) a planted clean filter at P7 sees both credential paths absent and only `lo` (R29);
  (b) a dir locked from inside is still removed before P7 (R27); (c) a removal that fails voids before P7
  runs anything (R28); (d) a filter that hangs P7 still voids in its bound (V2-5); (e) negative control:
  R29 fails when P7 runs under `SB` without the early removal (checked by hand).
- Also from R2 Lows: `command -v timeout` moved before the first use of `timeout`.

## Addendum pre-R1 interrogate (2026-12-03, before R1 of prp-framework#314)

The round-1 interrogate run (advisory, `run-pr314-20261202T174650Z`) raised five gaps against the same
invariant. Fixed before R1 so R1 reviews the hardened head; no R1 comment existed yet, so this is still round 1.

Invariant (unchanged, widened to file tools): the claude credential exists only while claude's own sandbox
runs; a Bash tool runs in its own PID namespace with both credential paths empty; a file tool (Read, Grep,
Glob, Write, Edit) cannot open /proc, $HOME/.claude or the per-run credential dir, by any spelling of the path.

- F1 tool-ns.sh: claude also runs hooks through CLAUDE_CODE_SHELL_PREFIX, and a hook's exit 1 does not block.
  A namespace that cannot be set up exited with bwrap's 1, so the B8 guard failed open. Now the inner shell
  writes a marker on fd 3 before it execs the command; no marker → exit 2. A started command keeps its own
  status (1, 2, 7 pass through). Boundary: setup failure (uncreatable tmpfs target) → 2; fd 3 is closed for
  the command; stdin/stdout pass through (R30).
- F2 run.sh: `--timeout` digits are capped at 6 (`^0*[1-9][0-9]{0,5}[smh]?$`), so `10#…*3600` can no
  longer wrap negative and pass the expiry check. Boundary: 2^63 s, 2562047788015216h, 1000000m → usage 2 (R23).
- F3 drop_cred: same-uid code can chmod 000 `$OUT/guard`, making `-e` on the copy false while it stays.
  `$OUT/guard` (never through a symlink) is restored first, and an unlistable guard dir counts as a leftover (R27b).
- F4 drop_cred: a whole copy moved or copied under `$OUT` (scratch included) is found by size + sha256
  recorded at creation; an incomplete scan counts as a leftover → void. Boundary: whole copy → void; same-size
  decoy → done (R28b). Partial or re-encoded copies of the token stay residual r6' (claude's own session holds it).
- F5 guard-hook.py: a Grep without path is checked at its cwd (no cwd → `/` → deny); every path is checked in
  lexical form as well as realpath, because realpath follows /proc magic links (/proc/self/cwd, fd/N, 1/root)
  out of /proc; a path realpath cannot resolve denies (G-B8g; C1-2 now gives Grep an explicit path).
- Negative control: R23, R30, R27b, R28b and G-B8g all fail against the e583b21 scripts with the new tests
  (checked by hand, 2026-12-03).

## Amendment R1-fix (2026-12-03, after R1 of prp-framework#314, run 20261202T185113Z-39aa3046)

R1 at c71d6dc: the three core passes reported 0 Critical / 0 Important. comment-analyzer (non-core) reported one
High: the text said the credential is "bound at one path", but SB inherits `--bind $GD $GD`, so claude also sees
`$GD/cred/.credentials.json`. Re-planned before the one R1 fix commit (round-cap rule: security + filesystem).

Invariant (unchanged): the claude credential exists only while claude's own sandbox runs, and is readable only
from claude's own process (Bash tools: tool-ns.sh hides both paths; file tools: B8 denies both); a file tool
cannot open /proc, $HOME/.claude or the credential dir by any spelling; every guard layer fails closed.

Design choice for the High: correct the text, not the mounts. Alternative considered: add `--tmpfs $GD/cred`
to SB so the only in-sandbox path is the bind target. Rejected for this PR: claude's process can already read
the token through `$HOME/.claude/.credentials.json` (residual r6'), so a second path inside the same process
adds no reachability; tool-ns.sh and B8 already cover both paths; and the change would remove R27's
locked-dir coverage. Recorded in follow-up #315.

- Text: run.sh header r6', the drop_cred comment (also no longer reuses the B9 label), CHANGELOG ("removed once
  claude and chela have both exited", not "as soon as claude exits"), and the r6 invariant above.
- silent-failure-hunter M1 — guard-hook.py: when `PRP_INTERROGATE_GUARD_LOG` is unset, relative, or directly
  under `/`, the credential dir cannot be named, so every file tool denies (`B8 guard log path unavailable`),
  matching tool-ns.sh. Boundary: unset, `guard.log`, `/log` → 2; the normal absolute path → allowed (G-B8h).
- silent-failure-hunter M3 — void reasons: `credentials not usable (<reason word>)` from cred-derive.log
  (reason words or exception type names only, filtered to `[A-Za-z0-9 _.-]`, 80 chars); `tool namespace probe
  failed (<first 200 printable bytes of probe.log>)`; `scratch commit failed (see p7.log)` with P7's stderr
  in `$OUT/p7.log` (R13, R22, R25).
- silent-failure-hunter L — tool-ns.sh exits 2 when HOME is unset (R30, with log unset/relative and argc 0).
- pr-test-analyzer M — the fake credential carries unknown keys at both levels and R21 asserts they are
  dropped (allowlist, not denylist); R22 gains `claudeAiOauth: []`, a numeric accessToken, a string expiresAt
  and Infinity.
- Deferred to follow-up gobikom/prp-framework#315 (not in this PR's invariant or scope): silent-failure-hunter M2 (runtime
  proof that claude honours the prefix — a design change to validate.py), security-reviewer Low (P7 DNS via
  the resolve socket), the SB tmpfs hardening above, and the could-not-verify items (git filter run by
  claude's own `git status`, Glob escapes/extglob, NPROC hook spawn).

