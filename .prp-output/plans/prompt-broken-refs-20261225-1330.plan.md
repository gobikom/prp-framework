---
status: pending
runner: bats
mode: standard
issue: gobikom/prp-framework#454
---

# Plan: fix broken prompt content (#454)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## 1. Summary

Four defects in shared prompts make them render wrongly or point at things that do not exist. Fix the prompt text, pin the fixes with tests, regenerate adapters. No script, installer or workflow change.

## 2. User Story

As a user of any PRP adapter, I want every command's instructions to render as written and to reference paths and strings that exist, so that `issue-investigate`, `issue-fix`, `verify`, `qa`, `done`, `design` and `prd` behave as documented.

## 3. Problem / Solution

| # | Problem (verified at `d3c72f9`) | Solution |
|---|---|---|
| P1 | `prompts/issue-investigate.md`: the 4-backtick artifact template opened at 238 is closed at 319, mid-template. Later 4-backtick lines (417, 432, 501, 515, 563) and the 3-backtick blocks opened at 429 and 498 no longer pair up. | Re-pair every fence so each outer template is one 4-backtick block and each inner example is a 3-backtick block closed by 3 backticks. |
| P2 | `prompts/issue-fix.md`: ```` ```bash ```` at 380 and 414 are closed by 4-backtick lines (383, 417); stray 4-backtick line at 410. | Same re-pairing. |
| P3 | `prompts/qa.md:466` posts `## QA Results — FAILED ❌`; `prompts/done.md:124-126` searches for `QA PASSED` / `QA FAILED`. | Make the comment's first body line an explicit verdict line containing `QA FAILED` (keep the heading). |
| P4 | `prompts/verify.md` (77, 111, 117, 118, 119, 247, 255, 256) and `prompts/qa.md:82` call `scripts/prp-verify-map.sh`; consumer projects reach framework scripts via `.prp/scripts/` (see `prompts/implement.md:332`, `prompts/review.md:150`). | Replace with `.prp/scripts/prp-verify-map.sh` in those nine places. |
| P5 | `prompts/design.md:200` globs `{feature}-design-agents*.md` and `prompts/prd.md:174` globs `{kebab-case-name}-prd-agents*.md`; files are written as `…-design-{TOOL}-{TIMESTAMP}.md` / `…-prd-{TOOL}-{TIMESTAMP}.md`. | Glob `{feature}-design-*.md` and `{kebab-case-name}-prd-*.md`. Also correct the nearby "`-agents` suffix" notes (design ~209, prd ~184) if they describe the old name. |

## 4. Invariant

Invariant: in every prompt under prompts/ except flow.md, integration.md and intent.md, each opening backtick fence that starts in column 0 is closed by a fence of exactly the same length, and a fence nested inside an open block is shorter than that block.
Verified by: the bats test `#454: fences pair by length in every prompt` in `tests/commands/structure.bats`.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| fence pairing, issue-investigate | balanced | T-fence | restore the early ```` at line 319 |
| fence pairing, issue-fix | balanced | T-fence | close a ```bash with ```` |
| qa posts `QA FAILED` | present in the failure-comment block | T-verdict | revert heading-only comment |
| done searches `QA FAILED` | present | T-verdict | rename the pattern in done.md |

Design alternatives: not Design-first (prompt text only; no gate, parser or script behaviour changes).

## 6. Metadata

- Type: BUG_FIX · Complexity: LOW · Tasks: 8
- Runner: `bats` (CI: `bats -r tests` on `ubuntu-24.04`, workflow `.github/workflows/ci.yml`)
- Type Check / Lint / Build: none in this repo
- Test: `bats tests/commands/structure.bats tests/adapters/parity.bats`
- Generate: `python3 scripts/generate-adapters.py` (needs Python ≥ 3.10; tests need ≥ 3.11 for `tomllib`)
- Tier: normal — prompt text and tests only
- **Host note**: the Mac has Python 3.9.6 and no bats. The implementer edits sources and tests on the Mac and does NOT run the generator or bats there; the orchestrator regenerates adapters and runs bats on goko. Do not `brew install` anything.

## 8. Mandatory Reading

- P0 `prompts/issue-investigate.md` 230-570, `prompts/issue-fix.md` 340-420 (read whole regions before editing fences)
- P0 `tests/commands/structure.bats` 1-16 and 985-1015 (the `p3_pin` pins), plus the definition of `p3_pin` / `p3_all` in that file
- P1 `tests/helpers/fence.bash` (`prompt_text`), `changelog.d/README.md`, `changelog.d/441.md`
- P1 `prompts/qa.md` 455-480, `prompts/done.md` 112-135

## 9. Patterns to Mirror

Test style — SOURCE: `tests/commands/structure.bats:18-20`:

```bash
@test "plan.md contains Phase sections" {
    grep -q "## Phase" "$PROMPTS_DIR/plan.md"
}
```

String pin — SOURCE: `tests/commands/structure.bats:996`:

```bash
    p3_pin verify 'scripts/prp-verify-map.sh validate .prp-verify/feature-map.yaml'
```

Framework script path — SOURCE: `prompts/implement.md:332`:

```bash
.prp/scripts/prp-validate.sh . type_check,lint
```

## 10. Files to Change

| File | Action | Where |
|---|---|---|
| `prompts/issue-investigate.md` | UPDATE | fence lines 238-563 |
| `prompts/issue-fix.md` | UPDATE | fence lines 354-417 |
| `prompts/qa.md` | UPDATE | line 82; failure comment at 466 |
| `prompts/verify.md` | UPDATE | 8 occurrences of `scripts/prp-verify-map.sh` |
| `prompts/design.md` | UPDATE | ~200 (glob) and ~209 (note) |
| `prompts/prd.md` | UPDATE | ~174 (glob) and ~184 (note) |
| `tests/commands/structure.bats` | UPDATE | pins at 996-999, 1008, 1011; append two new tests at end of file |
| `changelog.d/454.md` | CREATE | one `### Fixed` fragment |
| `adapters/**` | REGENERATE | by the orchestrator on goko — not by the implementer |

## 11. Integration Points

- `tests/commands/structure.bats` pins exact prompt strings; any reworded line that a `p3_pin` names must be updated in the same commit. Before finishing, `grep -n 'prp-verify-map.sh' tests/commands/structure.bats` and confirm every pin matches the new text.
- Other suites read prompt text too: run `grep -rn "issue-investigate\|issue-fix\|QA Results\|design-agents\|prd-agents" tests/` and report every hit; update any pin your edits break.
- `README.md:118,122` describes `scripts/prp-verify-map.sh` as the location inside the framework repo — that is correct in that context; leave it.

## 12. NOT Building

- No change to `scripts/**`, `adapters.yml`, `.github/**`, or installer copy mode.
- No change to review-loop wording, `rollback` / `cleanup` / `commit` safety items, or `prompts/intent.md` (odd fence count, but the prompt is scheduled for removal).
- `qa` still posts no comment on a pass; `done` Gate 4 logic is unchanged.
- No rewording beyond what each fix needs.

## 13. Tasks

1. **issue-investigate fences** — UPDATE. Read 230-570 first and write down the intended nesting. Rule: an outer block that contains 3-backtick examples uses 4 backticks to open AND close; inner blocks open and close with 3. Remove the early ```` at 319 so the artifact template runs to its real end; make the blocks opened at 429 and 498 close with 3 backticks. GOTCHA: do not change any text between fences. VALIDATE: `awk` check in Task 6 passes on this file.
2. **issue-fix fences** — UPDATE, same rule: 380→383 and 414→417 close with 3 backticks if the block is a plain bash example, or keep 4 only where 354's outer block really ends; remove or re-pair the stray line at 410. VALIDATE: same.
3. **qa verdict string** — UPDATE `prompts/qa.md` failure comment: keep the heading, and add directly under it the line `**Verdict: QA FAILED** ❌`. VALIDATE: `sed -n '460,475p' prompts/qa.md | grep -c 'QA FAILED'` ≥ 1 inside the heredoc.
4. **script path** — UPDATE the nine occurrences to `.prp/scripts/prp-verify-map.sh`. VALIDATE: `grep -c 'scripts/prp-verify-map.sh' prompts/verify.md prompts/qa.md` equals `grep -c '\.prp/scripts/prp-verify-map.sh'` for each file (no bare occurrence left).
5. **globs** — UPDATE design.md and prd.md as in P5. VALIDATE: `grep -n -- '-agents\*' prompts/design.md prompts/prd.md` prints nothing.
6. **tests** — UPDATE `tests/commands/structure.bats`:
   - change the six pins (996-999, 1008, 1011) to the `.prp/scripts/…` text;
   - append `@test "#454: fences pair by length in issue-investigate.md and issue-fix.md"` — for each file, walk lines with awk keeping a stack of open fence lengths: a line matching `^(`{3,})` with trailing text opens; a bare fence line closes the top of the stack only if its length equals the top's length, else it opens; fail if a bare fence of a different length appears while a block is open in a way that leaves the stack non-empty at EOF. Keep the awk in the test body small and commented;
   - append `@test "#454: the failure comment qa posts carries the verdict string done searches for"` — assert `QA FAILED` occurs between the line `cat > /tmp/qa-comment-${RUN_ID}.md << 'EOF'` and the next `EOF` in qa.md, and that done.md still contains the literal `Contains \`QA FAILED\``.
   - GOTCHA: CI reconciles test names from the JUnit report; names must be unique and must not contain unescaped double quotes (see `tests/bats-name-quoting.bats`).
   - Each new test must fail on the unfixed file: prove it with `git stash`-free means — copy the original file from `git show origin/main:prompts/<file>` into a temp dir and run the same awk on it; record the red result in the report.
7. **changelog** — CREATE `changelog.d/454.md` mirroring `changelog.d/441.md` (`### Fixed`, one bullet per defect, each naming #454).
8. **commit** — one commit, message `fix(prompts): balanced fences, qa/done verdict string, installed helper path, live globs (#454)`. Do not push. Do not touch `adapters/`.

## 14. Testing Strategy

| Test | Asserts | Red on |
|---|---|---|
| T-fence (new) | fence pairing in the two files | original `origin/main` copies |
| T-verdict (new) | qa failure comment contains `QA FAILED`; done searches it | original qa.md |
| existing P3-216 pins (updated) | new `.prp/scripts/…` text present in verify/qa and in every adapter (`p3_all`) | stale adapters |

Edge cases: nested 3-in-4 fences; a 4-backtick block that legitimately contains no inner block; gemini TOML adapters (pins read through `prompt_text`).

## 15. Docs Impact

N/A — checked: no page under `docs/` quotes the changed lines (`grep -rn 'prp-verify-map\|QA Results\|design-agents' docs/` → the orchestrator confirms at review); README lines 118/122 stay correct. User-visible behaviour change is limited to prompts rendering correctly.

## 16. Gate Compliance

Gate Compliance: N/A — internal prompt-text fix. Checked: no new command, flag, script, endpoint, schema, entity or workflow; no installer change; CI workflow untouched; release notes handled by the `changelog.d` fragment.

## 17. Validation Commands

1. Static: `grep -c '^````' prompts/issue-investigate.md prompts/issue-fix.md` (4-backtick lines even per file) and the Task 4/5 greps.
2. Unit (goko): `bats tests/commands/structure.bats`
3. Full suite (CI): `bats -r tests` via the PR's `CI` workflow
4. Database: n/a · 5. Browser: n/a
6. Manual: render both fixed prompts in a Markdown preview and confirm each template is one block.

## 19. Acceptance Criteria

AC1–AC5 of #454. New tests cover both invariant arms; each proven red on the unfixed text.

## 21. Risks

| Risk | Mitigation |
|---|---|
| A fence edit changes template text | diff must show only fence lines changed in Tasks 1-2 (`git diff --stat` + review of every hunk) |
| Other suites pin reworded strings | Task 11 grep before commit; CI full suite |
| Adapters stale | orchestrator regenerates on goko and commits before the PR opens |

## 23. Threat model / Out of scope

Inputs are repository files edited by maintainers; no runtime input channel changes. Out of scope: hosts without `.prp` installed (the prompts already assume it elsewhere).

## 24. Baseline

At `d3c72f9`: CI on main is the baseline (the Mac cannot run bats). `grep -c '^```'` gives 25 three-or-more-backtick lines… specifically `issue-investigate.md` has 8 four-backtick lines and an odd count of three-backtick lines (25); `issue-fix.md` has four 4-backtick lines (354, 383, 410, 417). Callers of the changed strings: `tests/commands/structure.bats:996-999,1008,1011`.

## 18. Confidence

8/10 (Patterns 2, Gotchas 2, Integration 2, Validation 1, Testing 1) — validation runs off-host.

## Amendment 2026-12-25 (after review round 1)

Scope cut to fences and globs:

- The qa/verify items P3 and P4 (Tasks 3 and 4, the T-verdict test and the pin changes) leave this PR and move to a follow-up issue.
- The fence fix extends to `prompts/design.md` and `prompts/feature-review.md`.
- The fence test covers every prompt except three listed ones: `flow.md`, `integration.md` and `intent.md`.
