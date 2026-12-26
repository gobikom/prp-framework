---
status: completed
runner: bats
mode: fast-track
---

# Review kernel A1: move L2 start and post into one script

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

`prompts/review-agents.md` (169 KB) carries about 110 lines of bash for starting an L2 run (Step A) and for checking and posting the comments (Step C). The same text is copied into every generated adapter and read by the model on every review. Move both bodies, unchanged, into `scripts/review/post.sh` and leave a short call in the prompt. This is the first of three steps (A1 post, A2 prepare, A3 finish).

**User story**: as an agent running a review, I want posting to be one command, so that I read fewer tokens and cannot mistype the posting logic.

## Invariant

Invariant: L2 posting is unchanged. For the same inputs, Step A and Step C give the same exit code, the same messages, the same saved run file and the same posted comment bytes as before, and nothing reached through `.prp` runs before the symlink and tracked checks pass.
Verified by: `tests/commands/l2-comments.bats` run at the base commit and at the head with the same pass count plus the new rows, over every adapter it covers today; and a text comparison of the moved bodies (Task 5).

One intended ordering change, in Step A only: the `.prp` checks now run before the run-file cleanup and the reviewed-head check, because they must come before the script. Consequences: with two faults at once the `.prp` message is shown first; and when `.prp` is bad an older unconsumed run file is not deleted. That file cannot be posted wrongly: Step C has the same `.prp` checks and still validates the run file, saved head, live head, footers and run id. State this in the PR body.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| valid run, `l2-start` | exit 0, six-key run file, same stdout | existing Step A tests | drop one key from the printf |
| valid run, `l2-post` | exit 0, comments posted once each, byte-equal to the body files | existing Step C tests | edit a body before posting |
| `.prp` tracked | exit 1, same FATAL text, script never started | B28-B30, plus K1 with a planted marker `post.sh` | move the tracked check into the script |
| `git ls-files` fails | exit 1, same FATAL text, script never started | B28-B30 | ignore the status |
| `.prp` missing or not a symlink | exit 1, same FATAL text per step | existing + K2 | drop `[ -L .prp ]` |
| `.prp-output` is a tracked symlink | exit 1, D-NO-FOLLOW text, nothing removed | existing Step A tests | drop `dlink` from the script |
| moved head, bad body, bad run file, round cap, run-id refusal | exit 1, nothing posted, same text | existing Step C tests | remove the check |
| second post fails | exit 1, abandoned-run text naming the first URL | existing Step C tests | ignore the `gh pr comment` status |
| bad subcommand, missing or non-numeric PR number, extra argument | exit 2, usage on stderr, no `gh` call, no file touched | K3 | drop the argument check |
| `dlink` copy drifts | test fails | K4: script copy equals the prompt copies | change one character |

## Design Alternatives

Boundary cases: the Invariant table above.

### D1: one script `post.sh` with `l2-start <N>` and `l2-post <N>`; `.prp` checks stay inline
Invariant: as above. Handles every arm. Est. changed lines: ~170 script, ~120 removed per prompt/adapter copy, ~80 tests. Files: script, prompt, adapters, tests, fence snapshot, changelog fragment.
Covers all boundary cases: yes. Channels trusted: `.prp` target after the inline checks, run file (validated), gh output (validated).

### D2: move the `.prp` checks into the script as well
Covers all boundary cases: no (missing: "`.prp` tracked → script never started"). Channels trusted: as D1, plus an unverified `.prp`.

SELECTED: D1 — rule step 1 decided
REJECTED: D2 — fails rule 1 (runs the code it is meant to check)

## Metadata

| Field | Value |
|---|---|
| Type / Complexity | REFACTOR / MEDIUM |
| Runner | bats (goko or CI; the Mac has none) |
| Generate | `python3 scripts/generate-adapters.py` |
| Check | `python3 scripts/generate-adapters.py --check` |
| Test | `bats -j 4 tests/commands/l2-comments.bats tests/commands/l2-adapters-matrix.bats tests/commands/review-rounds.bats tests/commands/review-single.bats tests/commands/structure.bats tests/scripts/generate-adapters.bats` |
| Tier | gate — posting logic of the review (forecast; `pr-risk-tier` decides) |

## Files to Change

| File | Action | Where |
|---|---|---|
| `scripts/review/post.sh` | CREATE | mirror header and usage style of `scripts/review/run-id.sh` |
| `prompts/review-agents.md` | UPDATE | the fence under `**Step A — start the run**` and the fence under `**Step C — check all three` |
| `adapters/**` | REGENERATE | generator only, never by hand |
| `tests/commands/l2-comments.bats` | UPDATE | rows that grep the fence text (see Task 4) + K1-K4 |
| `tests/commands/review-rounds.bats` | UPDATE | the Step A `RUN_ID=` row, about line 323 |
| `tests/fixtures/prompt-fences.tsv` | REGENERATE | `tests/helpers/fence-snapshot.sh prompts > tests/fixtures/prompt-fences.tsv` |
| changelog fragment | CREATE | same directory and format as the newest existing fragment |

## Tasks

### Task 1: record the baseline
Run the Test command at `cb20f10` in a goko clone; save the TAP output. This is the reference for the invariant.

### Task 2: create `scripts/review/post.sh`
- `#!/usr/bin/env bash`; no `set -e` and no `set -u` (the bodies were written without them and check each status themselves).
- Arguments: exactly two; `$1` is `l2-start` or `l2-post`; `$2` matches `^[1-9][0-9]*$`. Anything else: usage on stderr, exit 2, before any other action.
- `PRP_DIR` comes from the script's own real location (`cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P`, status checked). The working directory stays the reviewed repo; never `cd` in the main shell.
- `l2-start` body = Step A fence minus the three `.prp` lines (`[ -L .prp ]`, `PRP_DIR=`, `TRACKED=`). `l2-post` body = Step C fence minus its two `.prp` lines, plus the existing readability check of `pass-budget.sh` with the same FATAL text.
- The only text substitution is `{NUMBER}` → `$N`. `{owner}/{repo}` stays literal (gh fills it). Keep comments, messages and order.
- Create it with the Write tool, not a heredoc: it has regexes and escaped quotes.
- VALIDATE: `bash -n scripts/review/post.sh`

### Task 3: shorten the two prompt fences
Step A fence becomes the three existing `.prp` lines, byte-identical, then:
`bash "$PRP_DIR/scripts/review/post.sh" l2-start {NUMBER}`
Step C fence becomes its two existing `.prp` lines (the readability check there names `post.sh` instead of `pass-budget.sh`), then:
`bash "$PRP_DIR/scripts/review/post.sh" l2-post {NUMBER}`
The call is the last line, so its exit code is the fence's exit code. Surrounding prose stays, except where it describes the bash itself. The tracked-`.prp` line still appears 4 times per file (B31).
VALIDATE: `python3 scripts/generate-adapters.py && python3 scripts/generate-adapters.py --check`

### Task 4: adapt text-bound tests without weakening them
- Rows that grep the extracted Step A or Step C fence for posting logic (footer string near 128, the `--jq` filter near 1621, no standalone `jq` near 1643, `run-id.sh new` in review-rounds near 323): point them at `scripts/review/post.sh`. The no-`jq` row checks both the fence and the script.
- E6j (near 2017): expects 9 identical `dlink() {` lines per file; now 8, plus K4 for the script's copy.
- Behaviour rows are not edited. If one fails, the script is wrong, not the test.
- Add K1-K4 from the Invariant table.

### Task 5: prove the text move
Extract both fences at `cb20f10`, drop the `.prp` lines, replace `{NUMBER}` with `$N`, and `diff` against the two bodies in `post.sh` (ignore function indentation only). Put the command and the remaining differences, each explained, in the PR body.

### Task 6: PR
Draft PR `refactor(review): move L2 start and post into scripts/review/post.sh`. Generated adapters probably push it over 800 lines: add the `size-exception` label and a `## Size exception` section. Mark ready when the acceptance criteria hold.

## NOT Building

- Save Local Review guard: it works today without `.prp`; a script would make saving depend on it.
- Legacy commit-artifact, `MARKER_HEAD` and marker-emit fences: no behaviour tests exist for them; not in this PR.
- Phases 2.0-2.2.0 (A2) and 3 + 6 (A3).
- Any new check, gate, flag or review step. No change to comment format, footers, marker or round cap.
- `prompts/implement.md`, `run-all.md`, `issue-fix.md`: owned by the agent-devops#1413 PR running in parallel.

## Threat model / Out of scope

The reviewed tree is untrusted: it controls `.prp`, `.prp-output` and file names; the inline checks and `dlink` keep covering that. PR comments are untrusted input; their parsing moves unchanged. The installed framework checkout is trusted. Out of scope: an installed checkout that another local user edits during the run.

## Baseline

Command: the Test command above at `cb20f10`; Task 1 records the counts (not runnable on the Mac).
Callers of the moved text: `tests/commands/l2-comments.bats`, `l2-adapters-matrix.bats` (section names, unchanged), `review-rounds.bats`, `structure.bats` (fence snapshot). External readers of the posted format on goko (`safe-merge`, `merger-preflight`) read comments, not this file. `scripts/package-codex-plugin.py` has no per-script list for `scripts/review`.

## Docs Impact

Changelog fragment only: no command, flag or output changes for users.

## Gate Compliance

N/A — checked: no web pages, no API routes, no schema or entities, no flags or billing; internal refactor of a prompt and a script.

## Validation Commands

1. Static: `bash -n scripts/review/post.sh`
2. Targeted: the Test command in Metadata, on goko in an own clone
3. Full suite: CI on the PR
4. Database: N/A
5. Browser: N/A
6. Manual: `wc -c prompts/review-agents.md` before (169480) and after

## Acceptance Criteria

- [ ] Every behaviour row in `l2-comments.bats` passes unedited; targeted pass count is at least the baseline
- [ ] K1-K4 pass, and each was seen red once with its mutation
- [ ] Task 5 comparison is in the PR body with no unexplained difference
- [ ] `generate-adapters.py --check` exits 0 and `prompts/review-agents.md` is smaller; both sizes in the PR body
- [ ] CI green at the PR head

## Risks

| Risk | Mitigation |
|---|---|
| Fence ran in the agent's shell (maybe zsh), script runs in bash | The code is bash already (`[[ =~ ]]`); the tests run it in bash |
| A test passes because it no longer reads the moved text | Task 4 moves each grep to the script; K rows are mutation-checked |
| Conflict with the #1413 PR in adapters or fence snapshot | Regenerate after rebase; never hand-merge generated files |

## Confidence Score

9/10 (Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1: baseline not yet measured)
