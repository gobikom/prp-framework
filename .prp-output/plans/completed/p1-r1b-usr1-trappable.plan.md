---
status: complete
runner: bats
mode: fast-track
tier: gate — fail-closed write path in a generator (pf#432, #415)
---
# P1 re-plan: fail closed when SIGUSR1 cannot be trapped (pf#432, I-SUB)

> Plan by psak (orchestrator). Implement with `/prp-core:prp-implement <this plan>`.

## Why

The unposted R1 at head 1b5ae39 reported a High from silent-failure-hunter, `Invariant: I-SUB`, at `scripts/gen-ai-context.sh:625` and `:660`. It is the same family as plan H1: the sentinel fails open.

- **The gap.** Bash cannot trap a signal that was already ignored when the shell started. If the script starts under a parent that ran `trap '' USR1`, then `trap _on_abort USR1` silently does nothing.
- **The consequence.** When a subshell then fails to write the sentinel, its `kill -USR1 "$$" || true` has no effect, so `_sub_check` sees no sentinel and the `mv` replaces PROJECT.md.
- **Probe, measured by psak in bash 5.2.21.** In both cases `trap -p USR1` was run straight after `trap "…" USR1`:
  - started under `trap '' USR1`, it prints `trap -- '' SIGUSR1`;
  - started normally, it prints `trap -- 'echo caught' SIGUSR1`.

  So the failure is detectable at startup.

## Invariant

Invariant (I-SUB, tightened): in `--init`/`--update`, PROJECT.md is replaced only if a subshell failure can reach the run, either through the sentinel or through a SIGUSR1 that `_on_abort` will actually catch. If neither channel can be confirmed, the run refuses the write.

Verified by:
- a bats row that starts the script under `bash -c "trap '' USR1; exec bash scripts/gen-ai-context.sh --update …"`. It must exit 1 with PROJECT.md byte-identical (sha256 before and after) and an error naming SIGUSR1.
- the same row without the ignore, which must still succeed (no regression).

### Boundary cases

| # | Case | Expected |
|---|---|---|
| b1 | USR1 ignored at entry, `--update` | exit 1, PROJECT.md unchanged, stderr names SIGUSR1 |
| b2 | USR1 ignored at entry, `--init` | exit 1, no PROJECT.md is created |
| b3 | USR1 ignored at entry, `--check`/read-only modes | unchanged behaviour: no write happens, so there is no refusal. The gate does not get stricter for those modes. |
| b4 | Normal start | unchanged: the existing T-SUB rows pass |
| b5 | `kill -USR1 "$$"` itself fails (sentinel unwritable and kill errors) | the subshell prints `ERROR: could not signal the run` to stderr and exits 1. Drop the `|| true` so the failure is visible. The run's mv is still guarded by the b1/b2 startup check and the sentinel. Document that a kill to `$$` from the same user only fails if `$$` is already gone, in which case no write follows. |

## Design alternatives

- **D1 (SELECTED).** Right after `trap _on_abort USR1`, store whether the trap took. When `_WRITE_MODE` is set to 1 (lines ~776 and ~819), if the trap did not take, refuse: `log_fatal "SIGUSR1 is ignored by the parent process; a subshell failure could not stop the write — PROJECT.md not changed"; exit 1`. Compare `trap -p USR1` against the `_on_abort` string; it is one check and is deterministic.
- **D2 (REJECTED).** Drop signals and use a positive per-subshell success token. Subshells cannot be enumerated, so this would mean rewriting every generator. It is too big for this PR.
- **D3 (REJECTED).** Re-exec the script with USR1 reset. Bash cannot un-ignore a signal ignored at entry without an external helper such as `env --default-signal`, which is GNU coreutils 8.31+ and not portable to macOS.

## Tasks (max 5)

1. `scripts/gen-ai-context.sh`:
   - After `trap _on_abort USR1`, add `case "$(trap -p USR1)" in *_on_abort*) _USR1_OK=1 ;; *) _USR1_OK=0 ;; esac`.
   - At both `_WRITE_MODE=1` sites, refuse when `_USR1_OK -eq 0`, as in D1, before any temp dir or generator runs.
   - In `_on_err`, change `kill -USR1 "$$" || true` to `kill -USR1 "$$" 2> /dev/null || printf 'ERROR: could not signal the run\n' >&2`.
   - Update the header comment above `_on_err` to name the startup check.
2. Fix the Mediums from the same R1, each 10 lines or fewer:
   - the `_keep_sections` header must not claim it assigns `exports`;
   - the script header must not overstate which allow-listed lines handle their own status;
   - the CHANGELOG #417 bullet must not say "exit code unchanged" twice.
3. bats:
   - rows b1, b2 and b3 (`--check` under ignored USR1 still exits as before);
   - one row for T-SUB6 (c), so that `--check` with a planted failing `$( )` is exercised behaviourally and not by grepping the source, if this can be done in 10 lines or fewer; otherwise list it in the follow-up issue;
   - `skip_root` on T-SUB6.
4. Run the full bats suite. Expect 1623 + new rows passing and only the 8 known baseline failures, listed by name.
5. Commit with `fix(gen-ai-context): refuse the write when SIGUSR1 cannot be trapped (#415 I-SUB)`. Push to `refs/heads/batch/p1-415-417-424`. Then run R1 FRESH (full-diff) with `/prp-core:prp-review-agents 432 --l2-comments`. Its three per-pass comments are posted this time; this is round 1 of 2.

## NOT building

- D2/D3.
- Any change to `--check` exit semantics.
