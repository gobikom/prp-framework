---
status: complete
runner: bats
mode: fast-track
---
# P1 R1 fixes: fail-closed sentinel and honest #417 wording (gobikom/prp-framework#432)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

PR #432 (branch `batch/p1-415-417-424`, head 43c59f9) is not reviewed yet. Two pre-R1 passes found the problems below; no review comment is on the PR. The re-hunt is subagent a55084beba8d6330e (static reading) and the earlier pass is code-reviewer. This addendum fixes those findings on the same branch, then R1 runs.

- **H1:** if `_on_err` cannot write the sentinel `$_GEN_DIR/failed` (full disk, read-only dir, quota), it only prints a WARNING. The parent then validates and runs `mv`, so `--update` rewrites PROJECT.md with rc 0, which breaks I-SUB.
- **H2:** the #417 claim "rc ≥ 2 still fails with grep's own rc" is false. That `exit "$r"` runs inside `< <( )`, and bash drops the exit status of a process substitution. `--check`'s exit code must **stay unchanged**, because นุด ruled that no gate may become stricter. So the fix is the wording plus a test that pins the unchanged status.
- **Mediums and Low:** listed under Tasks.

## Invariant

Invariant (I-SUB, tightened): in `--update` or `--init`, if a command with the ERR trap live fails inside a command substitution, the run exits 1 and PROJECT.md stays byte-identical (absent for `--init`). This holds even when the sentinel cannot be written. `--check`'s exit codes are unchanged on every input.

Verified by: T-SUB1, T-SUB3, the new T-SUB3b (markerless `--init`), the new T-SUB6 (unwritable `_GEN_DIR`), and the rewritten T-417b, which asserts the same status as the run without a shim.

### Invariant coverage

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| subshell fails, sentinel written, `--update` | rc 1, cmp identical | T-SUB1 | delete the `_sub_check` call before the mv |
| subshell fails, sentinel written, `--init` with markers | rc 1, no PROJECT.md | T-SUB3 | same |
| subshell fails, markerless `--init` | rc 1, no PROJECT.md | T-SUB3b (new) | delete the `_sub_check` at :892 |
| subshell fails, sentinel write fails | rc 1, cmp identical, "could not record" on stderr | T-SUB6 (new) | replace the `kill -USR1` with the old WARNING |
| `--check`, grep rc 2 in the reverse scan | status == the no-shim status, ERROR printed once, no "PROJECT.md not changed" | T-417b (rewritten) | make the reverse scan propagate rc, which would change the status |
| failure after the mv | "after PROJECT.md was written", PROJECT.md **was** replaced | T-SUB5 (extended) | drop `_WRITTEN=1` |

## Design Alternatives

Boundary cases: (a) the sentinel is written; (b) the sentinel write fails while `_GEN_DIR` exists; (c) `_GEN_DIR` is empty or missing in a write mode; (d) `--check` mode with a subshell failure; (e) the same filesystem is full for every path.

### D1: signal the parent when the sentinel cannot be written
Invariant: as above.

| Case | How it is handled | Test |
|---|---|---|
| (a) | unchanged: `_sub_check` refuses | T-SUB1/3/3b |
| (b) | `_on_err` (subshell, write mode) falls back to `kill -USR1 "$$"`. The parent's `trap '_on_abort' USR1` prints "ERROR: a subshell failed and its failure could not be recorded; PROJECT.md not changed" and exits 1. `$$` is the parent PID inside `$( )`, and the trap runs when the substitution returns, before any mv. | T-SUB6 |
| (c) | `_sub_check` treats an empty or missing `_GEN_DIR` as fatal (it is reached only in write modes, after `_mk_gen_dir`) | T-SUB6 asserts the stderr message for (b). (c) cannot be reached on valid input, so it gets a code comment and a grep in the lint. |
| (d) | no USR1 and no sentinel effect in `--check` (gated on `_WRITE_MODE=1`). The status is unchanged. | T-417b |
| (e) | a signal needs no disk | T-SUB6 (chmod a-w covers the same path) |

Est. changed lines: ~70. Files: `scripts/gen-ai-context.sh`, `tests/scripts/gen-ai-context-sandbox.bats`, `CHANGELOG.md`.
Covers all boundary cases: yes.
Channels trusted: none. The signal travels from our own subshell to our own `$$`.

### D2: second file channel (`mkdir "$_GEN_DIR/failed.d"`, then `$TMPDIR/…`)
Covers all boundary cases: no. In case (e) both writes fail on a full disk, and a read-only `_GEN_DIR` defeats `mkdir` too.
Channels trusted: the filesystem.

SELECTED: D1. Rule step 1 decided.
REJECTED: D2. Step 1: it does not cover (e).

## Metadata

- Type: BUG_FIX. Complexity: LOW to MEDIUM.
- Runner: bats.
  - Test: `bats tests/scripts/gen-ai-context-sandbox.bats`
  - Full: `bats -r tests/`
  - Lint: `shellcheck scripts/gen-ai-context.sh`, `bash -n scripts/gen-ai-context.sh`
- Tier: gate. Reason: the change is under `scripts/**` and touches fail-closed write safety; the machine tier decides.

## Tasks

1. **`scripts/gen-ai-context.sh`: write-mode flag and USR1 abort (H1, Medium 2).**
   - Add `_WRITE_MODE=0` next to `_WRITTEN=0` (:600). Set `_WRITE_MODE=1` at the top of `do_init` and `do_update`, before `_mk_gen_dir`.
   - Add `_on_abort() { trap - ERR; printf 'ERROR: a command failed inside a subshell and the failure could not be recorded; PROJECT.md not changed\n' >&2; exit 1; }` and `trap _on_abort USR1` next to the INT/TERM traps (:632-634).
   - In `_on_err`, replace the sentinel line with this: when `BASH_SUBSHELL > 0` and `_WRITE_MODE = 1`, if `_GEN_DIR` is non-empty and a directory, try `: > "$_GEN_DIR/failed" 2>/dev/null`. If that fails (or `_GEN_DIR` is unusable), print `ERROR: could not record a subshell failure; aborting the run` and `kill -USR1 "$$"`.
   - The subshell's own message becomes `ERROR: a command failed (exit N, line L) inside a subshell; the run will refuse the write`. In `--check` (`_WRITE_MODE=0`) the subshell message has no "PROJECT.md not changed" suffix. The parent's messages are unchanged.
   - GOTCHA: `kill` must not be under `set -e` surprise. Use `kill -USR1 "$$" || true`, then `exit 1`.
   - VALIDATE: `bash -n scripts/gen-ai-context.sh && shellcheck scripts/gen-ai-context.sh`.
2. **`_sub_check` hardening (Medium 1, Low).**
   - If `_GEN_DIR` is empty or not a directory, call `log_fatal "no temp directory for the subshell sentinel"` and `exit 1`.
   - Call `_sub_check` again immediately before the `mv` at :990 (after validate and chmod). :892 is already directly before its mv at :895, so check that and leave it.
   - VALIDATE: `bats -f 'T-SUB' tests/scripts/gen-ai-context-sandbox.bats`.
3. **Wording (H2 docs and the Mediums).**
   - Change the #417 comment at :1147 to "grep rc 1 = no entry; rc ≥ 2 prints ERROR once; --check's exit code is unchanged (a `<( )` status is not visible to the loop)".
   - Change header lines 15-18: limit the claim to "a failing `$( )` whose ERR trap fires (statement-initial `NAME=$(…)`, or an argument-position `$( )` inside a statement). X-L7 freezes the allowed shapes; each allow-listed conditional-context line handles its own status". Read the X-L7 test first and state only what it checks.
   - Change the stale comment at :245-247 ("A tool failure is out of scope (#415)") to "A tool failure is not the scan flag: it is I-SUB (#415)".
   - CHANGELOG #417 entry: replace "still fails, once, with its own exit code" with "prints the ERROR line once; `--check`'s exit code is unchanged".
   - CHANGELOG #415 entry: drop "or `<( )`" from "any depth". Add "if the sentinel cannot be written, the subshell signals the run (SIGUSR1), which exits 1 with PROJECT.md unchanged". Add tests T-SUB3b and T-SUB6.
   - Update the PR #432 body's #417 and #415 bullets the same way (`gh pr edit 432 -R gobikom/prp-framework --body-file …`).
4. **Tests (`tests/scripts/gen-ai-context-sandbox.bats`).**
   - T-417b: rename it "grep exit 2 in the --check reverse scan prints ERROR once; exit code unchanged". Compute the reference status `s0` by running `GEN --check` without the shim, then `run` with the shim. Assert `[ "$status" -eq "$s0" ]`, exactly one `ERROR: a command failed (exit 2` line, and `absent -q 'PROJECT.md not changed'`.
   - T-SUB3b: a markerless template (`mk_markerless`) plus the `.p1plant` planted copy, then `--init`. Assert rc 1, no PROJECT.md, and no temp files left.
   - T-SUB5: before the run, `mkdir newdir && echo 'x=1' > newdir/a.py; cp PROJECT.md before.md`. After it, also assert `! cmp -s PROJECT.md before.md`, which proves the file was replaced.
   - T-SUB6: `p1_sub` with the plant `': "$(chmod a-w "$_GEN_DIR"; dirname -- "$f.p1plant")"'`. Pass the plant through a new optional `p1_sub` 2nd arg; the default stays the current plant. Run `--update` and assert rc 1, `cmp PROJECT.md before.md`, and `could not record a subshell failure` in the output. Then `chmod -R u+w` every `.PROJECT.md.gen.*` dir that is left, by its exact name from `ls -d`, so teardown can remove it.
   - VALIDATE: `bats tests/scripts/gen-ai-context-sandbox.bats`.
5. **Full suite.** `bats -r tests/`. The 8 known failures on main must be the only failures (baseline below). Commit as one commit: `fix(gen-ai-context): fail closed when the subshell sentinel cannot be written; honest #417 wording (#415 #417)`.

## NOT Building

- No change to `--check` exit codes. This is นุด's rule that no gate becomes stricter.
- No propagation of the reverse-scan rc. That would turn H2 into a stricter gate.

## Threat model / Out of scope

- Inputs: the project tree (untrusted file names, already handled by I-SAN) and the host tools on PATH.
- Out of scope: a host whose `kill` builtin is unavailable. That is not possible in bash, because `kill` is a builtin.
- Out of scope: SIGUSR1 sent by another process. It causes a refused write (rc 1), which is fail-closed.

## Baseline

At 43c59f9, `bats -r tests/` gives 1621/1629. The 8 failures already exist on origin/main (P1 dev report, 2026-12-21).

Callers:
- `_on_err` is used only as the ERR trap.
- `_sub_check` is called at :892 and :983.
- `_mk_gen_dir` is called from do_init, do_update, `_run_gens` and check. Run `grep -n '_mk_gen_dir\|_sub_check' scripts/gen-ai-context.sh` to confirm.

## Gate Compliance

Gate Compliance: N/A. This is a shell generator script in a framework repo. It adds no web pages, `/api` routes, schema, entities, feature flags or billing. The only observable change is stderr wording and an rc 1 when the sentinel write fails.

## Docs Impact

CHANGELOG entries for #415 and #417, plus the PR body. There is no `packages/docs/` in this repo.

## Acceptance Criteria

- Every row of the Invariant coverage table is green.
- `--check` status is unchanged (T-417b).
- shellcheck is clean.
- The full suite has only the 8 baseline failures.

## Confidence Score

8/10 (P2 G2 I2 V1 T1).
