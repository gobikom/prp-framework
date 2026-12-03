---
status: complete
runner: bats
issues: gobikom/agent-devops#1463
rescope: gobikom/prp-framework#316 (PR-A)
---

# Plan: interrogate runner — per-run access-only credential, removed before P7 (r6 only)

> Plans are written by the orchestrator (psak). Implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.
> Fast-ship (นุด 2026-12-02): review cap 2, never R3; an R2 Critical or repeated-family Important → close and re-scope.

## Summary

This is PR-A of the re-scope in gobikom/prp-framework#316. It ports **only the r6 part** of the closed gobikom/prp-framework#314, which R1 and R2 found free of Critical and Important findings. It also fixes the R2 Medium and Low findings on that part.

- **r6, agent-devops#1463.** `run.sh:142` read-only binds the host's `~/.claude/.credentials.json`. That file holds a long-lived **refresh token** plus `mcpOAuth`, and claude, chela, every tool and the P7 scratch commit can read it while the network is open.
- **Fix:**
  - claude's sandbox gets a per-run copy holding only an allowlist of `claudeAiOauth` keys (no refresh token, no `mcpOAuth`).
  - The copy is bound only into claude's profile; chela's profile gets a tmpfs over it.
  - The copy is removed and verified gone once claude and chela are reaped, before P7.
  - P7 runs in its own profile with no network and no credential.
- **Not in this PR:** r7 (tool PID namespace, `tool-ns.sh`, `CLAUDE_CODE_SHELL_PREFIX`, the B8 file guard). It is re-planned as PR-B.

User story: as the operator of the interrogate review runner, I want the PR under review to be unable to take a credential that outlives the run, so that reviewing a hostile PR cannot cost me my Claude account.

## Real-data samples (psak, 2026-12-02 ~18:50, goko, claude 2.1.334)

Shapes were read with python, and no values were printed.

- Host file shape: `{mcpOAuth: {…60 entries…}, claudeAiOauth: {accessToken(108), refreshToken(108), expiresAt:int(ms), refreshTokenExpiresAt:int, scopes[7], subscriptionType, subscriptionTypeSource, rateLimitTier, accountUuid, organizationUuid}}`.
- The access token had 5.49 h left, and the file had been rewritten 0.15 h earlier, so the host refreshes it continually.
- Probe P2 (`~/.task-state/psak/tmp/credprobe/probe.sh`): `claude -p --model haiku` authenticated (rc=0) with the derived copy, which has no refresh token, ro-bound at `$HOME/.claude/.credentials.json`.

## Invariant

Invariant: the claude credential exists only while claude's own sandbox runs. The only credential inside any sandbox is a per-run copy that holds only the access token, and it is bound into claude's profile only. No step that runs after claude exits (P7, validate, copy-out) can reach it, and chela's profile never sees it. The copy is gone, and verified gone (including whole copies moved elsewhere under `$OUT`), before P7, or the run is void. An unusable credential, or one that expires before `TMO + 300 s`, voids the run before anything starts. Every void says why.

Verified by: the boundary rows B1–B13 below, each a named bats row in `tests/scripts/interrogate-run.bats`. The PR body also carries the negative control: R29 fails when P7 runs under `SB` without the early removal.

## Design Alternatives

Boundary cases (coverage is judged against this table):

| # | Boundary case | Expected |
|---|---|---|
| B1 | host cred valid | inside claude, `$HOME/.claude/.credentials.json` holds only `claudeAiOauth` allowlisted keys (no `refreshToken`, `refreshTokenExpiresAt`, `mcpOAuth` or unknown keys); host path `$CRED` absent inside; run valid |
| B2 | host cred not JSON / no `claudeAiOauth` / not a dict / empty or non-string `accessToken` / `expiresAt` missing, bool, string, NaN or Infinity | `void — credentials not usable (<reason word>)`; no scratch created |
| B3 | `expiresAt` ≤ now + TMO + 300 s | `void — credentials expire before the run ends` |
| B4 | host cred file missing | the existing R20 (unchanged) |
| B5 | any exit path after the copy exists | copy gone; a copy that cannot be removed voids (`void — credential copy not removed`), path named on stderr |
| B6 | chela's profile | sees neither the bind target nor `$GD/cred/*`; claude still has the copy |
| B7 | `$GD/cred` locked from inside (chmod 500), or `$OUT/guard` chmod 000 | still removed; run `done` |
| B8 | a whole copy moved/copied under `$OUT` (scratch included) | void; a same-size decoy does not void |
| B9 | B8 with a filename containing `\` or a newline | still detected (R2 Medium) |
| B10 | P7 runs a git clean filter planted by a tool | the filter sees both credential paths absent and only `lo` |
| B11 | mkdir of the cred dir fails, or the copy cannot be fingerprinted | void with a reason (R2 Medium) |
| B12 | `--timeout` too large for bash arithmetic (2^63 s, `1000000m`) or `0` | usage error (exit 2), never a wrapped expiry check |
| B13 | copy-out `cp` fails; chela `exit.txt` missing | void naming the file; `gpt-sol: exit status missing`, never `exit=` (R2 Lows) |

### D1: derived access-only copy + per-profile bind + `drop_cred` before P7 + `P7B` (SELECTED)

| Boundary case | Handled how | Test |
|---|---|---|
| B1 | `python3 -I` derives `$GD/cred/.credentials.json` (O_EXCL\|O_NOFOLLOW, 0600, dir 0700) with the allowlist `accessToken expiresAt scopes subscriptionType subscriptionTypeSource rateLimitTier accountUuid organizationUuid`; `SB` gets `--ro-bind <copy> $HOME/.claude/.credentials.json`; the `--ro-bind "$CRED" "$CRED"` in PROF is removed | R21 + R6 (`$CRED` absent) |
| B2 | the derivation exits 3 with a reason word or exception type name in `$OUT/cred-derive.log`; run.sh filters it to `[A-Za-z0-9 _.-]`, 80 chars | R22 (sub-cases) |
| B3 | `not exp/1000 > time.time() + TMO_S + 300` → exit 4 | R23 |
| B4 | unchanged | R20 |
| B5 | `drop_cred()`, called from `cleanup()` and before P7: restore perms (never through a symlink), `rm -rf`, re-check; leftover sets `CRED_LEFT`, which `exit_once` turns into the void; chmod/rm stderr goes to run.sh stderr (no values, paths only) | R27, R28 |
| B6 | `CSB=("${PROF[@]}" --tmpfs "$GD/cred")` | R26 |
| B7 | `chmod u+rwx $OUT/guard` first, then `chmod -R u+rwx` the cred dir; an unlistable guard dir counts as a leftover | R27, R27b |
| B8 | size + sha256 recorded at creation; scan `find $OUT -xdev -type f -size <n>c -print0`, then each candidate is hashed **by stdin** (`sha256sum < "$f"`) in a `read -d ''` loop; a find or hash failure counts as a leftover | R28b |
| B9 | stdin hashing has no filename in its output, so escaping cannot hide a match | R28c (new) |
| B10 | `drop_cred \|\| final …` right after both reaps; `P7B=("${PROF[@]}" --tmpfs "$GD/cred" --bind "$S" "$S" --unshare-net --setenv PATH /usr/bin --chdir "$S/wt")`; P7 stderr goes to `$OUT/p7.log` | R29 + negative control |
| B11 | `mkdir … \|\| final "void — credentials not usable (credential dir not created)"`; fingerprint failure → `(credential copy not fingerprinted)` | R22 (two added sub-cases via test hooks) |
| B12 | `$TMO` regex `^0*[1-9][0-9]{0,5}[smh]?$` | R23 (usage sub-cases) |
| B13 | `cp -- … \|\| final "void — copy-out failed (<name>)"`; `e=$(sed …)`, then `[[ $e =~ ^[0-9]+$ ]] && GPT="exit=$e" \|\| GPT="exit status missing"` (keeps line 229's `exit=*` billing test honest) | R31, R32 (new) |

Est. changed lines: ~330 (run.sh ~110, bats ~180, stub ~25, CHANGELOG ~5, plan excluded). Files: `scripts/review/interrogate/run.sh`, `tests/scripts/interrogate-run.bats`, `tests/scripts/fixtures/interrogate/claude`, `CHANGELOG.md`.
Covers all boundary cases: yes.
Channels trusted: the host credential file (already trusted today), bwrap mount semantics, and the same-uid file system under `$OUT` (the scan is a check, not a boundary; partial or re-encoded copies are residual r6′).

### D2: egress proxy (`--unshare-net` plus a host forwarder allowing only api.anthropic.com), keeping the full credential inside

- Covers all boundary cases: no. B1 fails because a refresh token stays readable, which #1463's AC forbids. B6 also fails, since chela would still see it.
- Est. ~500+ lines: proxy, socket forwarding, SNI allowlist, DNS.
- Channels trusted: host credential, the proxy's SNI parsing, and DNS.

### D3: `CLAUDE_CODE_OAUTH_TOKEN` (a `claude setup-token` value) via `--setenv`

- Covers all boundary cases: no. A setup-token lives about a year, so it fails B1. Env is inherited by every tool child and by chela if set in PROF, so B6 needs care too.
- Channels trusted: env, plus a new human-minted secret to store and rotate.

SELECTED: D1. Rule step 1: it is the only design that covers every boundary case.
REJECTED: D2. Rule step 1: B1 and B6 are not covered, and it is larger.
REJECTED: D3. Rule step 1: B1 is not covered, because it adds a long-lived token.

### Residuals (state them in the run.sh header r6′ line)

- r6′: claude, and so its tools, can read the access token while claude runs (at most its remaining life, about 8 h; it cannot be refreshed). Bash tools still share claude's PID namespace until PR-B (r7).
- r6b: chela still gets the codex-auth dir (agent-devops#1477).
- A SIGKILL of run.sh skips cleanup, so the copy can stay on disk until the token expires (same window as r6′).
- The deferred items of gobikom/prp-framework#315 apply unchanged, notably item 2 (P7 DNS via `/run/systemd/resolve`) and item 3 (SB tmpfs over `$GD/cred`).

## Metadata

- Type: SECURITY HARDENING · Complexity: MEDIUM · Tasks: 6
- Runner: bats 1.13.0 (CI) + python3 · Lint: `bash -n scripts/review/interrogate/run.sh`
- Test: `nice -n 19 bats tests/scripts/interrogate-run.bats` · Full: `nice -n 19 bats -r tests/scripts`
- Tier: gate. It touches the `scripts/**` sandbox (security, filesystem). R1 is full-diff with conditional agents. Label: `ci-change`.

## Patterns to Mirror

Line numbers are on origin/main decf454; the source is the r6 hunks of `fix/interrogate-cred-1463-1467-v2` @87e9eb4 (merge-base decf454, so they port without drift).

| What | Source |
|---|---|
| Fail-closed void before start | `run.sh:109-110` (`[ -f "$CRED" ] \|\| final "void — credentials file missing"`) |
| Guard dir hardening | `run.sh:112-116` (mkdir -m 700, not a symlink, link count 1) |
| python3 -I one-off writers | the settings.json writer after SB is built |
| Cleanup ordering | `run.sh:76-84` `cleanup()`: `drop_cred` goes first, still after reap |
| One exit funnel | `run.sh:85-90` `exit_once`: `CRED_LEFT` overrides the message |
| P7 | `run.sh:213-217` (moves from `SB` to `P7B`) |
| Copy-out | `run.sh:218-220` |
| Stub probes from inside | `fixtures/interrogate/claude` (paths/writes to `$S/.probe`) |

## Step-by-Step Tasks

1. **run.sh: argument and preconditions.** Tighten the `$TMO` regex (B12); add `cred-derive.log p7.log` (not r7's `probe.log`) to the out-dir collision list; move `command -v timeout` before the first `timeout` (from #309 R2 Low).
2. **run.sh: derive.** After the guard dir is prepared: compute `TMO_S`; `mkdir -m 700 "$GD/cred"` with a reasoned void (B11); the `python3 -I` heredoc from 87e9eb4 unchanged (B1–B3); map 4 and other codes as at 87e9eb4; fingerprint `CRED_SZ` and `CRED_SUM` with a reasoned void (B11). **Never print the token**: no `set -x`; python prints nothing on success.
3. **run.sh: `drop_cred`.** Port from 87e9eb4 with three changes:
   - (a) the scan loops over `find … -print0` and hashes each candidate by stdin (B8, B9);
   - (b) chmod/rm stderr is not discarded but prefixed `interrogate: drop_cred:` on stderr;
   - (c) a find failure or a candidate that cannot be hashed sets `hit=1`.
   - Call it first in `cleanup()`, and `drop_cred || final "void — credential copy not removed"` right after the claude and chela reaps.
4. **run.sh: profiles and P7.** Remove the `--ro-bind "$CRED" "$CRED"` from PROF; `SB` gets the copy bind; `CSB` gets `--tmpfs "$GD/cred"`; P7 uses `P7B` with stderr to `$OUT/p7.log` and the void `scratch commit failed (see p7.log)`. Copy-out `cp` is checked (B13). The `GPT` exit line is validated (B13). Header comment: rewrite r6 to r6′/r6b as in Residuals, citing #1463 (r7 text is unchanged).
5. **Tests.**
   - setup writes `$T/cred` as fake JSON. `claudeAiOauth` holds `accessToken:"fake-a"`, `refreshToken:"fake-r"`, `refreshTokenExpiresAt`, `expiresAt:(now+24h)*1000`, `scopes:[]`, `subscriptionType:"fake"` and an unknown key. The top level holds `mcpOAuth{}` and an unknown key. `PRP_INTERROGATE_CREDENTIALS` points at it.
   - The stub records the inside key sets to `$S/.probe/cred-keys`, plus the `STUB_LOCKCRED`, `STUB_MOVECRED` and `STUB_DECOY` hooks from 87e9eb4.
   - Port rows R21, R22, R23, R26, R27, R27b, R28, R28b and R29 from 87e9eb4. Add R28c (backslash and newline names), R31 (copy-out cp failure, via a test hook making `interrogate-report.md` a dir) and R32 (chela exit.txt missing → `exit status missing`). Add the B11 sub-cases to R22 through test-only env `PRP_INTERROGATE_RUN_TEST_FAIL_CREDDIR` / `_FAIL_CREDSUM` (inert unless =1; listed in the header).
   - Do **not** port R24, R25, R30 or any G-B8 row (r7).
   - Test names are literal, because ci.yml's JUnit by-name check requires it.
6. **Docs.** Add a CHANGELOG `[Unreleased]` `### Security` line: "interrogate: claude gets a per-run access-token-only credential copy, removed and verified gone before the scratch commit, which now runs without network (agent-devops#1463)."

## NOT Building

- r7: `tool-ns.sh`, `CLAUDE_CODE_SHELL_PREFIX`, guard-hook B8 (PR-B, re-planned).
- The #315 items (P7 DNS socket, SB tmpfs over `$GD/cred`, runtime prefix proof, etc.).
- No egress proxy (D2), no chela codex-auth change (#1477), no host-side token refresh.

## Validation Commands

1. Static: `bash -n scripts/review/interrogate/run.sh`
2. Unit: `nice -n 19 bats tests/scripts/interrogate-run.bats` (baseline at decf454 recorded in the report)
3. Full: `nice -n 19 bats -r tests/scripts` (no new failures against the decf454 baseline)
4. Negative control (by hand, result in the PR body): revert the P7 profile to `SB` and drop the early `drop_cred`; R29 must fail.
5. Live smoke: one real `run.sh` run on a small PR (or psak's probe.sh P2) shows claude authenticating with the copy. Never print credential values.
6. DB/Browser: N/A

## Acceptance Criteria (agent-devops#1463)

- [ ] No long-lived credential is readable inside any sandbox: B1, B6 (R21, R6, R26).
- [ ] The run still authenticates: live smoke rc=0.
- [ ] A bats row proves the refresh token is absent inside: R21.
- [ ] Nothing after claude exits can reach the copy: B5, B10 (R28, R29 + negative control).
- [ ] The R2 Medium and Low findings from #314 are fixed: B9, B11, B13 (R28c, R22, R31, R32).

## Gate Compliance

- E2E / Vera QA: N/A. This is a CLI review-runner script with no user-facing UI or deploy; behaviour is verified by the bats rows plus the live smoke.
- Docs: CHANGELOG entry plus the run.sh header. No docs site page describes the sandbox.

## Threat model

The adversary is code or prompt content from the PR under review. It runs as claude's tools (or chela's) inside the sandbox with the network open, and can plant repo config that P7 executes. Denied goals: (a) taking a credential that outlives the run, (b) reading the access token after claude exits. Accepted: reading the access token while claude runs (r6′). The verdict stays advisory under ops#144.

## Confidence Score

9/10. The r6 code already survived two full-diff rounds on #314 with no Critical or Important. The new code is the stdin-hash scan, the reasoned voids and the two Low fixes, all small and each with its own row.
