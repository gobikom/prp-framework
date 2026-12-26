---
status: in-progress
mode: fast-track
runner: python3 + bats (CI)
---
# Remove the BUSINESS-CONTEXT leftovers from project-context

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
4.1.0 (PR #467) removed the agent that wrote `BUSINESS-CONTEXT.md`. The `project-context` prompt still reads that file and still documents a `--from-business-context` flag. Remove both.

Design alternatives: skipped — removal of dead prompt text, no gate, parser or policy behaviour.

Invariant: no shipped prompt or adapter names `BUSINESS-CONTEXT` or `--from-business-context`.
Verified by: `git grep -niE 'business-context' -- prompts adapters adapters.yml` prints only cleanup-list or history lines, each explained in the PR body.

## Metadata
Type: REFACTOR · Complexity: LOW · Tier: normal — prompt text only
Generate: `python3 scripts/generate-adapters.py`
Test: CI (bats is not installed on the Mac); locally run the generator's drift check if one exists.

## Files to change (lines at origin/main 6516117)
| File | Change |
|---|---|
| `prompts/project-context.md` L18 | Format line becomes `[--from-prd <path>]` |
| same, L47 | delete the `cat .prp-output/BUSINESS-CONTEXT.md` line |
| same, L83-89 | delete section 1.4 and renumber later 1.x headings if any, plus references to them |
| same, L95 | delete the BUSINESS-CONTEXT checkpoint item |
| same, L111 | Users row becomes `PRD users & context > CLAUDE.md` |
| same, L239 | drop `BUSINESS-CONTEXT` from Sources used |
| `adapters.yml` L205-206 | description without "and business context"; argument-hint `[--from-prd <path>]` |
| `adapters/**` | regenerate only; never hand-edit |
| docs / README | same edit where the flag or file is documented as current |
| `changelog.d/remove-business-context.md` | CREATE, `### Removed`; follow the README in that directory |

## NOT building
- `scripts/install.sh:859` and `tests/e2e/install-sandbox.bats:273`: the `business-context-agent` name is in the cleanup list that removes old installs. Keep both.
- CHANGELOG history, migration docs and `.prp-output/` history stay as they are.
- No version bump and no tag.

## Tasks
1. Edit the prompt and `adapters.yml`. Validate: the invariant grep on `prompts adapters.yml` is empty.
2. Regenerate. Validate: `git status --short` lists only project-context adapter files (5 expected) plus the edits above; a second generator run changes nothing.
3. Add the fragment. It says that the flag is gone, that its only producer was removed in 4.1.0, and that the PRD or CLAUDE.md covers the same input.
4. Grep the rest of the repo, including tests that pin the old text, and fix those.

## Threat model / Out of scope
Prompt text only; no untrusted input is handled.

## Baseline
`git grep -niE 'business-context'` at 6516117, recorded before the first edit and quoted in the report.

## Docs Impact
Any README or docs page that lists the flag. If none does, say so with the grep.

## Gate Compliance
N/A — checked: no endpoint, schema, entity, feature flag, billing or web page; prompt text and generated copies only.

## Acceptance criteria
- AC1: the Invariant holds.
- AC2: generator output is stable (no drift on a second run).
- AC3: CI is green at the PR head.

Confidence: 9/10
