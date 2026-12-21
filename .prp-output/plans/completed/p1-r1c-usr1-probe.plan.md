---
status: complete
runner: bats
mode: fast-track
tier: gate — fail-closed write path (pf#432, #415)
---
# P1 re-plan 2: test that USR1 is trappable by sending one, not by reading `trap -p` text (pf#432)

> Plan by psak. Implement with `/prp-core:prp-implement <this plan>`. This is the R1 fix pass; R2 is the last round.

## Why

R1 (run 20261221T192727Z-c1b62459) found an Important in silent-failure-hunter, in the USR1 family. The startup check reads `$(trap -p USR1)`. That depends on how a command substitution reports the parent's traps, which differs across bash versions (bash 3.2, the macOS `/bin/bash`, is unverified). If the output comes back empty, every `--init` and `--update` refuses with a false message.

The family has repeated, so the change is to the mechanism, not another patch: stop parsing text and test the behaviour directly.

## Invariant

Invariant (I-SUB): `--init`/`--update` replace PROJECT.md only when a SIGUSR1 sent to `$$` actually runs a handler in this shell. That is shown by sending one at startup and seeing the handler run.

Verified by:
- bats b1/b2: start under `trap '' USR1`, then refuse and exit 1, with PROJECT.md byte-identical;
- b4: a normal start succeeds;
- a grep showing the script no longer has `trap -p` in it.

## Design alternatives

- **D1 (SELECTED): a self-probe.** Use builtins only, no subshell, no text parsing:
  ```bash
  _USR1_OK=0
  trap '_USR1_OK=1' USR1
  kill -USR1 "$$" 2> /dev/null || true   # ignored-at-entry: trap did not install, signal is discarded
  trap _on_abort USR1
  ```
  - Bash runs a pending trap handler before the next simple command. `_USR1_OK` is checked at the `_WRITE_MODE=1` sites, well after the probe, so the handler has already run by then.
  - If USR1 was ignored at entry, both `trap` calls silently do nothing, the signal is discarded, and `_USR1_OK` stays 0, so the run refuses.
  - It behaves the same on bash 3.2 through 5.x. The probe itself writes nothing to disk.
  - The probe's `|| true` is correct here. A failed kill to `$$` leaves `_USR1_OK=0`, which refuses the write, so it fails closed. Comment that on the line.
- **D2 (REJECTED): `trap -p` text with a bash ≥ 4.4 guard.** It is still string parsing, and it would skip the protection on old bash.
- **D3 (REJECTED): drop the signal channel altogether.** That is a rewrite; see the earlier plan's D2.

## Tasks

1. `scripts/gen-ai-context.sh`:
   - Replace the `_USR1_TRAP=$(trap -p USR1)` and `case` lines with the D1 probe, placed where `trap _on_abort USR1` is now.
   - The refusal sites keep their message, but the text changes to "SIGUSR1 cannot be delivered to this run (ignored by the parent?)".
   - Update the header comment.
2. bats:
   - Keep T-USR1a/b/c.
   - Add T-USR1d: `grep -c 'trap -p' scripts/gen-ai-context.sh` == 0. This is a regression guard against going back to text parsing.
   - If the probe on this host behaves differently with `bash --posix`, record it.
3. CHANGELOG: list T-SUB7 and T-USR1a–d in the #415 tests line. This fixes an R1 Medium.
4. Full bats run. Expected: 1627 plus the new row, and only the same 8 baseline failures.
5. Commit `fix(gen-ai-context): probe SIGUSR1 delivery instead of parsing trap -p (#415 I-SUB)` and push. Then run R2 (round 2 of 2, full diff) with `/prp-core:prp-review-agents 432 --l2-comments`.
6. Put the R1 Mediums that are still open (ERR trap off in conditional-context functions; the test-analyzer gaps) into ONE follow-up issue in gobikom/prp-framework that names PR #432. Add a column-0 `Follow-up: <url>` line to the PR body before reporting.

## Stop rule

If R2 has a Critical, or an Important in the USR1/sentinel family, report ESCALATE. psak will then close the PR and re-scope.
