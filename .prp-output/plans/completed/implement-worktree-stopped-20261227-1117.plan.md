---
status: in-progress
runner: bash + python3
mode: fast-track
---

# implement: a failed worktree step ends with STOPPED:

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Two leftovers from 4.2.0. (1) `implement`'s worktree-creation fence prints `STOP:` and exits 1, but nothing tells the command to end with a `STOPPED:` line, the only word `run-all` treats as terminal (`prompts/run-all.md:402`). (2) The released 4.2.0 changelog entry for agent-devops#1413 says a tracked `.prp` is "reported"; the commands stop.

## Metadata

- Type: BUG_FIX, complexity LOW, 4 tasks
- Runner: bash + python3. Type check: N/A. Lint: `python3 scripts/generate-adapters.py --diff`. Build: `python3 scripts/generate-adapters.py`
- Test: `bats tests/commands/early-prp-check.bats` (on goko or CI; the Mac has no bats)
- Tier: normal — prompt wording and one test; no gate, parser or script changes
- Mode: fast-track

## Invariant

Invariant: every `STOP:` exit of `implement`'s worktree-creation fence becomes a `STOPPED:` final result line, so `run-all` never continues to Step 3.1 after it.
Verified by: test E19 in `tests/commands/early-prp-check.bats`.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| The rule follows the worktree fence and names `STOPPED: worktree-setup — ` | present in the prompt and 5 adapters | E19 | delete the paragraph, or write `STOP:` instead of `STOPPED:` |
| It says to write no report and no review context | present on that same line | E19 | remove the phrase |
| It sits between the fence and `### 2.3 Sync with Remote` | order holds | E19 | move it below 2.3 |

## Files to Change

| File | Action | Insert At |
|---|---|---|
| `prompts/implement.md` | UPDATE | one paragraph right after the worktree-creation fence (after line 182), before "After this step, ALL subsequent operations" |
| `tests/commands/early-prp-check.bats` | UPDATE | new `@test "E19: ..."` after E18 |
| `CHANGELOG.md` | UPDATE | line 41 (4.2.0, Added): only the word "reported" |
| `changelog.d/implement-worktree-stopped.md` | CREATE | - |
| `adapters/**` | REGENERATE | generator output only |

## Integration Points

- `prompts/run-all.md:402` already handles any `STOPPED:` line. It needs no change.
- The wording mirrors `prompts/implement.md:39`: "end this command here: do not implement, ... write no report and no review context (this overrides Early Abort), and make your final result line `STOPPED: tracked-prp — <the fence's STOP: text>`, because `run-all` treats only `STOPPED:` as terminal."

## Tasks

1. **UPDATE `prompts/implement.md`.** Add as one line after the fence:
   > If the fence prints `STOP:`, end this command here: do not implement, write no report and no review context (this overrides Early Abort), and make your final result line `STOPPED: worktree-setup — <the fence's STOP: text>`, because `run-all` treats only `STOPPED:` as terminal. A `FALLBACK:` line is not a stop: continue on the branch it created.

   Leave the fence itself byte-identical. GOTCHA: E18 finds `implement`'s two `.prp` refusals by heading and by `**Re-check`; do not touch those.
2. **UPDATE the bats file.** E19 loops over the same six implement files as E18. Use awk to find `**Worktree creation (when on main):**`, then the closing fence, then the rule line, then `### 2.3`, in that order. The rule line must hold `` `STOPPED: worktree-setup — `` and `write no report and no review context`. Fail with the file name when the rule is missing, like `refusal_is_terminal` does. Use Edit, not shell replacement.
3. **UPDATE the changelog.** In the 4.2.0 #1413 entry change "is now reported before any work starts" to "now stops the command before any work starts". Create the fragment with a `### Fixed` heading and one entry for the `STOPPED: worktree-setup` rule; name the test. Keep the README's fragment format.
4. **REGENERATE adapters**: `python3 scripts/generate-adapters.py`, then `python3 scripts/generate-adapters.py --diff | grep -iE "checked|differ"` shows no difference.

## Threat model / Out of scope

No untrusted input is involved: the text is a fixed prompt rule. Not defended: a model that ignores the prompt. Out of scope: `run-all`'s own worktree fence (lines 302-316), which already ends the run itself; the `STOP:` rows elsewhere in `run-all`.

## Baseline

At ebcc692, `git grep -c "STOPPED: worktree" -- prompts tests` finds nothing. CI on #475 (the same tree) was green before its merge. Consumers of `STOPPED:`: `prompts/run-all.md:402-403`, test E18.

## Docs Impact

N/A: no user-facing command, flag or output file changes; the changelog records it.

## Gate Compliance

N/A: checked for web pages, API routes, schema, entities, feature flags and billing; this repository has none of them.

## Validation Commands

- Static: `python3 scripts/generate-adapters.py --diff | grep -iE "checked|differ"`
- Tests (goko or CI): `bats tests/commands/early-prp-check.bats tests/commands/structure.bats tests/adapters/parity.bats`
- Mutation: with the new paragraph deleted from `prompts/implement.md` only, E19 fails and names that file

## Acceptance Criteria

- [ ] E19 passes, and fails with the paragraph removed
- [ ] Adapters match the generator output
- [ ] `git diff origin/main -- prompts/` shows only the one added paragraph
- [ ] CI green at the PR head

## Confidence Score

9/10
