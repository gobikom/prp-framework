---
status: pending
runner: bats
mode: fast-track
---
# Plan: pf#419 part 1 — X-L6 lint v4 (non-colliding rc contract)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

Supersedes for the helper's exit contract only: `.prp-output/plans/pf-419-lint-v3-fail-closed.plan.md` (the v3 matching rule, allow-list and script `--` edits are unchanged and already on this branch as 7568a4a + 867bc6f, carried from closed PR #425).

## Summary
PR #425 (v3) closed at the review cap: R2 (run 20261217T213229Z-71a236dd, comment 7821722687) found the helper cannot tell "awk failed" from "hit found" on busybox awk (busybox exits 1 on open/read errors; v3 uses 1 for a hit), and the negative self-tests assert only `rc -eq 1`, so on an awk error every "flagged" probe passes vacuously. Same rc-contract family as the R1 Important → re-plan. v4 gives each verdict positive evidence that no engine error can produce.

## Invariant
Invariant: I-OPERAND-LINT v4 — `x_l6_lint` returns 0 (clean) only when awk exited 0 AND its stdout ends with the completion marker line `__X_L6_END__ <n>` and carries no hit line; returns 1 (flagged) only when awk exited 42 AND stdout has the completion marker AND at least one hit line `^[0-9]+: `; every other outcome (any other awk status, a missing marker, a marker with rc 42 but no hit line, a hit line with rc 0) returns 2 with a message on stderr. A self-test that expects "flagged" asserts rc 1 AND a hit line for that probe; one that expects "error" asserts rc 2.
Verified by: the X-L6 test's self-tests below (each boundary case has its own probe), run under the host awk in CI, plus the PATH-shim probes that simulate engine failures independent of which awk the runner has.

### Invariant coverage
| Arm | Expected | Test (in X-L6) | Mutation that turns it red |
|-----|----------|----------------|----------------------------|
| clean | rc 0 + marker, no hit | legal-shapes loop + live script | drop the marker check → shim-exit-0 probe returns 0 |
| hit | rc 42 → 1 + hit line | negative-probe loop (now also asserts `^[0-9]+: `) | map any nonzero to 1 → shim-exit-1 probe returns 1 |
| engine error rc 1 (busybox) | 2 | shim `awk` = `exit 1`, no output | v3 mapping `0|1` |
| engine error rc 2 (gawk/mawk) | 2 | shim `awk` = `exit 2` | map 2 → 1 |
| exit 0 without scanning | 2 | shim `awk` = `exit 0`, no output | drop the marker requirement |
| 42 without hit line | 2 | shim prints marker only, exits 42 | accept rc 42 alone |
| hit line with rc 0 | 2 | shim prints `1: x` + marker, exits 0 | ignore hit lines when rc 0 |
| unreadable input | 2 | existing directory / missing probes | (unchanged) |

## Design alternatives: skipped — re-plan of an existing fail-closed lint design; the fix shape is fixed by the R2 finding (non-colliding hit status + positive evidence); alternatives were weighed in the v3 plan.

## Boundary cases
busybox awk read error (rc 1); gawk/mawk read error (rc 2); awk missing from PATH (rc 127 → 2, already covered by v3 check — keep); mid-scan crash (no marker → 2); empty file (marker `__X_L6_END__ 0`, rc 0 → clean); hit on line 1; hit on the last line without a trailing newline (awk still runs END; marker printed); a script line that itself contains the text `__X_L6_END__` (marker is matched only as the LAST stdout line, exact form `^__X_L6_END__ [0-9]+$`).

## Metadata
Type: BUG_FIX (test helper) · Complexity: LOW · Systems: `tests/scripts/gen-ai-context-sandbox.bats` only
Runner: bats 1.13.0 · Test: `bats tests/scripts/gen-ai-context-sandbox.bats` · Lint: `bash -n scripts/gen-ai-context.sh`
Tier: gate — test-side scanner behaviour (parser-shaped lint)
Est. changed lines: ~60 (helper ~20, self-tests ~40)

## Files to Change
| File | Action | Insert At |
|------|--------|-----------|
| `tests/scripts/gen-ai-context-sandbox.bats` | UPDATE `x_l6_lint` (:1774-1848) | docstring :1774-1786, awk `END` :1841-1844, wrapper tail :1846-1847 |
| `tests/scripts/gen-ai-context-sandbox.bats` | UPDATE X-L6 test (:1865-) | negative loop :1875-1876, continuation probes :1897-1911, new shim probes after the missing-input probe (:1916) |
| `CHANGELOG.md` | UPDATE the existing #419 part 1 `[Unreleased]` line | append "; a hit exits 42 and needs a hit line plus a completion marker, so an awk error is never read as a hit or as clean" |

## Tasks
1. **Helper (awk side)** — in `END`, after the pending-buffer flush: `print "__X_L6_END__ " NR; exit any ? 42 : 0`. Nothing else in the matching rule changes.
2. **Helper (wrapper side)** — capture instead of streaming: `out=$(X_L6_ALLOW="$allow" awk '…' "$1")`, `rc=$?` (the `local` declared on its own line first so `$?` is awk's). Then:
   - `last=${out##*$'\n'}`; marker ok iff `[[ $last =~ ^__X_L6_END__\ [0-9]+$ ]]`; `body=${out%"$last"}` (strip marker; body may be empty).
   - hits present iff `grep -qE '^[0-9]+: ' <<<"$body"` (status 0 = present, 1 = none, anything else → return 2).
   - rc 0 + marker + no hits → return 0; rc 42 + marker + hits → `printf '%s' "$body"`, return 1; everything else → `echo "x_l6_lint: awk failed or incomplete (exit $rc, marker=${ok}, hits=${h}) on $1" >&2; return 2`.
   - Update the docstring's last sentence to the v4 contract (Invariant text).
   GOTCHA: `$(…)` strips trailing newlines — the marker is still the last line; a body with hits keeps its internal newlines. Do not pipe awk into anything (pipe status would hide awk's).
3. **Self-tests (positive evidence)** — in the negative-probe loop capture `out=$(x_l6_lint "$d/bad$i") || rc=$?` and require `[ "$rc" -eq 1 ] && grep -qE '^[0-9]+: ' <<<"$out"`; same for comment-cont, eof-cont, crlf-cont and the mutant copy (the mutant must report the appended line's number: `grep -qE "^$(wc -l < "$copy"): "`).
4. **Shim probes** — create `$BATS_TEST_TMPDIR/awkshim/` with one executable `awk` script per case, written with `printf` (no heredoc needed), and run `PATH="$shimdir:$PATH" x_l6_lint "$d/ok1"`:
   - `exit 1` (no output) → rc 2 (busybox read error)
   - `exit 2` → rc 2
   - `exit 0` (no output) → rc 2 (no marker)
   - `printf '__X_L6_END__ 1\n'; exit 42` → rc 2 (no hit line)
   - `printf '1: x\n__X_L6_END__ 1\n'; exit 0` → rc 2 (hit with rc 0)
   - `printf '1: x\n__X_L6_END__ 1\n'; exit 42` → rc 1 (sanity: the shim path itself can flag)
   - empty file under the real awk → rc 0.
   Each asserts its rc explicitly with an `|| { echo …; return 1; }` message, mirroring the existing probes.
5. **CHANGELOG** — amend the existing line (above). Then run validation.

## Validation
```bash
cd ~/wt/pf-419-lint4
bash -n scripts/gen-ai-context.sh
bats tests/scripts/gen-ai-context-sandbox.bats --filter 'X-L6'
bats tests/scripts/gen-ai-context-sandbox.bats          # full file, expect 0 not ok
# manual: helper under busybox awk on the live script returns 0
d=$(mktemp -d -p ~/.task-state/psak/tmp); printf '#!/bin/sh\nexec busybox awk "$@"\n' > "$d/awk"; chmod +x "$d/awk"
PATH="$d:$PATH" bash -c 'source <(sed -n "/^x_l6_lint()/,/^}/p" tests/scripts/gen-ai-context-sandbox.bats); x_l6_lint scripts/gen-ai-context.sh; echo rc=$?'
```

## Threat model / Out of scope
Inputs: the repo's own `scripts/gen-ai-context.sh` (author-controlled, reviewed) and the probes in the test. The awk engine is whatever the CI runner and dev hosts provide (gawk on ubuntu-latest, mawk/busybox possible). Out of scope: an awk that prints a forged hit line plus marker and exits 42 on a clean file (that is a malicious tool, not an engine error). R2 Medium (`_first_dir` ls stderr, script :401) and the Lows stay in #426.

## Baseline
On 867bc6f (v3 head content): X-L6 passes under gawk; R2 measured rc 1 for a busybox read error (the defect). Callers of `x_l6_lint`: only the X-L6 test (`grep -n x_l6_lint tests/scripts/gen-ai-context-sandbox.bats` → :1787 def, :1868-1926 uses).

## Acceptance Criteria
- Every Invariant coverage row has its probe and it passes; mutating the wrapper back to the v3 `0|1` mapping makes the `exit 1` shim probe fail (check once by hand, note in the PR body).
- Full bats file: 0 not ok. `bash -n` ok. Diff ≤ ~80 lines on top of the carried commits.
- PR body: `Refs #419` (part 1 — never a closing keyword for #419; never write "does not close #N"), `Follow-up: https://github.com/gobikom/prp-framework/issues/426`, plan path, Invariant + Verified by lines.

## Confidence: 9/10 (P2 G2 I2 V2 T1)
