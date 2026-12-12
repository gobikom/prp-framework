---
status: pending
runner: bats
mode: fast-track
---
# Plan: P1a — prp-framework test honesty + v3.0.0 docs precision (#370 #360 #382)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

This is a batch PR covering three issues, with one commit per issue. It touches only tests and docs, so there is no gate, security or parser path. The merger BATCH PR rule applies: at most 400 counted lines, and every hunk maps to exactly one issue.

- **#370:** `tests/commands/structure.bats:396-402` puts four bare `! grep -q` lines mid-test. Bats ignores a non-final negated command, so the test checks nothing.
- **#360:** the B17 mutant e2e half in `tests/scripts/harness-hops.bats` asserts only `status -eq 1` and `not ok 1`. An unrelated B14 failure would also pass it.
- **#382:** the CHANGELOG [3.0.0] entry (`CHANGELOG.md:50`) and `docs/migration/v2.0-to-v3.0.md:35` say a different-form Stop entry "only warns (exit 0)" without the qualifier. That is true only when the hook script is already gone (`scripts/install.sh:535-548`: with `_hook_present` the same case is a ledger entry and the install exits 1). They also state that "invalid JSON or a missing jq … exits 1" unconditionally, but those checks run only when the settings file contains the literal hook path.

## Invariant

**Invariant:** every assertion in the touched tests can fail, and each test fails for its stated reason only. The docs state the exact conditions the code implements, and the code is unchanged.

**Verified by:**
- **#370:** a mutation that adds a forbidden placeholder turns the test red.
- **#360:** a mutation that breaks B14 in an unrelated way (for example, deleting a sourced helper in the copied tree) turns the B17 assertion red, while the real mutant still passes it.
- **#382:** a reviewer cross-check of each doc sentence against `scripts/install.sh` (file:line cited in the PR body).

The skill's Design-first trigger does not apply: no gate, security or parser behaviour changes. Design alternatives are not triggered, but #370 needs one decision, recorded below.

### #370 decision: option (b), narrow the check to what it can honestly enforce

Option (a) would rename the placeholders across 4 prompts and regenerate every adapter. That is a large diff, it changes agent-facing instructions, and it is not worth it for a naming nicety.

Option (b), chosen:
- Keep the assertions that hold on current text, and make them real with `run grep` plus `[ "$status" -ne 0 ]`, or `! grep -q … || false`.
- Drop the assertions that contradict current, intentional naming (`{kebab-case-name}` in prd.md, `{feature}-design` in design.md, `{kebab-case-feature-name}` in plan.md).
- Update the test title and comment to say what the test enforces now.

First run each of the four greps on main to see which currently match, and quote the results. If `{plan-name}` does not appear in implement.md, keep that assertion as the real check. The PR body explains why (b) was chosen.

## Metadata

- Type: BUG_FIX (tests) + DOCS. Complexity: LOW.
- Runner: bats. Test: `bats tests/commands/structure.bats tests/scripts/harness-hops.bats` (bwrap may be needed for harness-hops; run on goko). Full suite: check `package.json` or `Makefile` for the documented test command and use it.
- Tier: normal.

## Mandatory Reading

- `tests/commands/structure.bats:392-402` (quoted in #370).
- `tests/scripts/harness-hops.bats`: find the B17 test with `grep -n "B17" tests/scripts/harness-hops.bats`. #360 cites :433-436, which may have moved. Also read the B14 test, to learn the mutant-specific symptom B14 prints when the mutant is live (the B15p half asserts `want not under: /a/bc /a/b`; mirror that exactness).
- `scripts/install.sh:470-560`: the ralph cleanup, including `_hook_present`, `_settings_hard`, the jq/JSON checks and their guarding condition.
- `CHANGELOG.md:50` and `docs/migration/v2.0-to-v3.0.md:35`.

## Files to Change

- UPDATE `tests/commands/structure.bats` (#370).
- UPDATE `tests/scripts/harness-hops.bats` (#360).
- UPDATE `CHANGELOG.md` (#382). Edit the existing [3.0.0] entry, which is a released-notes correction. Do NOT add an [Unreleased] entry (#362 explains why those conflict).
- UPDATE `docs/migration/v2.0-to-v3.0.md` (#382).

## NOT Building

- Placeholder renames (option a).
- Any `install.sh` behaviour change.

## Tasks

1. **#370:** quote the 4 greps on main, rewrite the test, and prove it can fail with a temp-copy mutation.
   - VALIDATE: `bats tests/commands/structure.bats -f "variable"`
   - Commit: `test(structure): make {name}-variable check real (#370)`
2. **#360:** add the mutant-specific assertion, and prove an unrelated-failure mutation turns it red.
   - VALIDATE: `bats tests/scripts/harness-hops.bats -f B17`
   - Commit `(#360)`.
3. **#382:** make the doc edits, each sentence citing an `install.sh` line.
   - Commit `(#382)`.
4. Run the full documented test suite, open the PR with `Closes #370`, `Closes #360` and `Closes #382`, and report.

## Gate Compliance

N/A, enumerated:
- tests and docs only;
- no web, API, schema, flags or billing;
- no `scripts/**` or `.github/**`.

## Docs Impact

Covered by #382 itself (CHANGELOG plus the migration doc).

## Threat model / Out of scope

The repo authors control the tests and docs. Out of scope: hosts without bwrap for harness-hops. Run on goko.

## Baseline

Record the full-suite command and its result at main 5fb43b7 before any change. Callers: none, since these are tests and docs.

## Acceptance Criteria

- [ ] Each changed assertion has a failing mutation.
- [ ] The docs sentences match the cited install.sh lines.
- [ ] One commit per issue.
- [ ] Counted lines ≤ 400.
- [ ] The full suite is green.

Confidence: 8/10.
