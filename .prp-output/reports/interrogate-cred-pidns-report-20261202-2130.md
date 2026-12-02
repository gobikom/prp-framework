# Implementation Report

**Plan**: `.prp-output/plans/interrogate-cred-pidns-20261202-1900.plan.md`
**Issues**: agent-devops#1463 (r6), agent-devops#1467 (r7)
**Branch**: `fix/interrogate-cred-pidns-1463-1467`

## Summary

- **#1463 (r6)**: claude now gets a per-run credential that holds only the access token.
  - `run.sh` derives `$OUT/guard/cred/.credentials.json` with `python3 -I`, `O_EXCL|O_NOFOLLOW`, mode 0600 and umask 077.
  - It drops `refreshToken`, `refreshTokenExpiresAt` and every block other than `claudeAiOauth`.
  - The copy is bound at `$HOME/.claude/.credentials.json`, and the host file is no longer mounted.
  - The run voids with "credentials not usable" or "credentials expire before the run ends" (`expiresAt/1000 ≤ now + TMO + 300`), before any scratch exists.
  - `cleanup()` removes the copy on every exit path.
- **#1467 (r7)**:
  - `tool-ns.sh` is the new `CLAUDE_CODE_SHELL_PREFIX` for claude only. It runs every Bash tool command in a fresh PID namespace (`bwrap --unshare-pid --proc /proc`), with `$HOME/.claude` and the credential dir hidden under tmpfs. It refuses argc ≠ 1.
  - A probe voids the run with "tool namespace probe failed" before chela or claude starts.
  - The guard (B8) denies Read/Grep/Glob/Write/Edit paths that realpath into `/proc`, `$HOME/.claude` or the credential dir. For Grep and Glob, a path that is an ancestor of one of those trees is also denied.

## Tasks

| Row | Change | Test |
|-----|--------|------|
| B1 | derive + bind at `$HOME/.claude/.credentials.json`; host file unmounted | R6, R21 |
| B2 | unusable credential voids before scratch | R22 (3 shapes) |
| B3 | expiry margin vs TMO (TMO parsed base-10, so `08m` works) | R23 (4 cases) |
| B4 | missing credential unchanged | R20 |
| B5 | cleanup removes `$GD/cred` | R21 |
| B6 | `tool-ns.sh` | R24 (pid1=bwrap, claude invisible, home/cred hidden, argc refusal) |
| B7 | namespace probe | R25 |
| B8 | guard file-tool paths | G-B8a–d |
| B9 | env whitelist + `CLAUDE_CODE_SHELL_PREFIX` | R9 |

## Deviations

- **Stub visibility probe**: the stub runs as `bash …/claude`, so its `comm` is `bash`. The fixture counts `/bin/clau[d]e` in `/proc/*/cmdline` instead.
- **B8 ancestor rule (added during self-review)**: `Grep path=$HOME`, `Grep path=/` and `Glob path=<out dir>` would otherwise recurse into a protected tree. The rule applies only to recursive tools; `Read file_path=$HOME` stays allowed.
- **r6b (chela codex-auth)**: split out to agent-devops#1477, as the plan said.

## Validation

- `bash -n run.sh tool-ns.sh`: ok. `python3 -I -m py_compile guard-hook.py`: ok.
- Focused: `bats -f 'G-B8|R2[0-5]|R6 |R9 '` → 12/12 ok.
- Full suite: see the PR body. Baseline vs new is compared there.

## Live smoke

Real claude 2.1.334 with haiku and one Bash tool call, inside the same bwrap shape, using run.sh's own derivation block and the real `tool-ns.sh`. Only key names and the probe line are printed:

```
derive rc=0
inside keys: ['claudeAiOauth'] ['accessToken', 'accountUuid', 'expiresAt', 'organizationUuid', 'rateLimitTier', 'scopes', 'subscriptionType', 'subscriptionTypeSource']
pid1=bwrap claude_visible=0 cred=HIDDEN creddir=0
control (no prefix): pid1=bwrap claude_visible=1 cred=VISIBLE creddir=1
```

- With the prefix, a tool command cannot see claude or the credential.
- Without the prefix (control), it can.
- claude authenticated and ran with the access-only copy, so it needs no refresh token.

## Residuals

- **r6′**: claude and its in-process tools can read the access token for the run (≤ its remaining lifetime, about 8 h).
- **r6b**: chela still gets the codex-auth dir (agent-devops#1477).
- **r7′**: in-process tools are not namespaced, and `stream.jsonl` is still claude's stdout, so the verdict stays advisory.
