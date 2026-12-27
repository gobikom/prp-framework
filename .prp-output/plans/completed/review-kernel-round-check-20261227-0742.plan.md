---
status: in-progress
runner: bats
mode: fast-track
---

# Review kernel A3: move the Round Check into one script

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Last step of the review kernel, after A1 (`post.sh`) and A2 (`prepare.sh`). The Round Check in Phase 6 of `prompts/review-agents.md` is a 6.5 KB bash fence. Move its body, unchanged, into `scripts/review/round-check.sh`.

**User story**: as an agent finishing a review, I want the Round Check to be one short command, so that I read fewer tokens and cannot mistype its logic.

## Invariant

Invariant: the Round Check prints the same lines, writes the same file and gives the same exit code as before for the same inputs, and nothing reached through `.prp` runs before the symlink and tracked checks pass.
Verified by: rows RC1-RC10 and D-NO-FOLLOW E4, E5a, E6b in `tests/commands/l2-comments.bats`, assertions unedited, before and after; and a text comparison of the moved body (Task 5).

Intended change, to state in the PR body: the fence now needs an installed `.prp`. Phase 2.0 already refuses a run without one, so no valid run changes. The Round Check stays advice: if the `.prp` lines print FATAL, the agent reports both lines as "check by hand", and the verdict does not change.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| shared tag with the previous trusted run | `RE-ROUTE REQUIRED: <tag>` | RC1 | empty `SHARED` |
| other account, or own login unreadable | `check by hand` | RC2 | drop the login filter |
| newest run listed first | greatest run id wins | RC3 | take the last row |
| `Unstated`, too many tags, no reviews directory | `check by hand` | RC4, RC5, RC8 | drop each check |
| Critical count: number, 0, unfilled placeholder | note, no note, by-hand note | RC6, RC9 | reject a non-number as a usage error |
| tier tool fails | `2`, with its first error line | RC7 | default `N=1` |
| scratch path is a symlink | target never written, exit 0 | E4, E5a, E6b | drop `dlink` |
| `.prp` tracked, missing, or `ls-files` fails | exit 1, script never started | R1, planted marker `round-check.sh` | move the check into the script |
| wrong argument count, bad PR number | exit 2, usage, no `gh` call, no file touched | R2 | drop the argument check |

One extra row closes a gap A2 reported (2.0's round file had only a text check). It covers `prepare.sh`, which this PR does not change:

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| 2.0 with no earlier run, then with one earlier run | exit 0; `pr-<N>-round` holds exactly `1`, then `2` | R3, next to "Phase 2.0 allows round 2" in `l2-comments.bats`, same fixtures | delete the `printf` that writes `pr-$PR-round` |

## Design Alternatives

Boundary cases: the Invariant table above.

### D1: new `round-check.sh <PR> <important> <critical>`
Covers all boundary cases: yes. Est. changed lines: ~90 script, ~65 removed per copy, ~50 tests. Files: 1 script + prompt + tests. Channels trusted: `.prp` target after the inline checks; gh output and saved files, validated as today.

### D2: a fourth subcommand in `prepare.sh`
Covers all boundary cases: yes. Same channels, similar size, but `prepare.sh` takes exactly two arguments and this needs four, so its usage rules and K2 would change.

SELECTED: D1 — rule step 3 decided
REJECTED: D2 — more changed lines, and it reopens A2's argument contract

## Metadata

| Field | Value |
|---|---|
| Type / Complexity | REFACTOR / LOW |
| Runner | bats (goko or CI; the Mac has none) |
| Generate / check | `python3 scripts/generate-adapters.py` / `python3 scripts/generate-adapters.py --diff` |
| Test | `bats -j 4 tests/commands/l2-comments.bats tests/commands/l2-adapters-matrix.bats tests/commands/review-rounds.bats tests/commands/review-single.bats tests/commands/review-clone-wiring.bats tests/commands/review-agents-interrogate-retired.bats tests/commands/structure.bats tests/scripts/generate-adapters.bats` |
| Tier | gate (forecast; `pr-risk-tier` decides) |

## Files to Change

| File | Action | Where |
|---|---|---|
| `scripts/review/round-check.sh` | CREATE | same shape as `post.sh` |
| `prompts/review-agents.md` | UPDATE | the fence under `### Round Check`, plus one sentence of prose |
| `adapters/**`, `tests/fixtures/prompt-fences.tsv` | REGENERATE | generators only |
| `tests/commands/*.bats` | UPDATE | text-bound rows only (Task 4) + R1, R2, R3 |
| changelog fragment | CREATE | as in A1 |

## Tasks

1. **Baseline**: run the Test command at the base commit in a goko clone; save the TAP output.
2. **Script**: exactly three arguments; the first matches `^[1-9][0-9]*$`, otherwise usage on stderr and exit 2 before anything else. The two counts are NOT validated there: the body already turns a non-number into "check by hand", and RC9 needs that. Body = the fence, `{NUMBER}` → `$PR`, `RI={ROUND_IMPORTANT}` → `RI=$2`, `RC={ROUND_CRITICAL}` → `RC=$3`, `{owner}/{repo}` literal. Do not reuse `N`: the body assigns it. No `set -e`/`-u`. Comments that explain a decision move with the code. Use the Write tool, not a heredoc. VALIDATE: `bash -n scripts/review/round-check.sh`
3. **Prompt**: the fence becomes the three `.prp` lines, byte-identical to the ones A2 put in 2.0, then `bash "$PRP_DIR/scripts/review/round-check.sh" {NUMBER} '{ROUND_IMPORTANT}' '{ROUND_CRITICAL}'` as the last line. Keep the prose around it, and add one sentence: a FATAL here means both lines are reported as "check by hand"; the verdict does not change. The "run the block with bash" sentence is no longer needed. VALIDATE: generate, then the `--diff` check.
4. **Text-bound tests**: update deliberately, never weaken. Known: B31's tracked-guard count per file (one more than A2 left); the `dlink` copy count; P2-17 in `structure.bats` (the script must start with a bash shebang, and the fence must call it with `bash`); RC9's `grep 'RC={ROUND_CRITICAL}'` line (now the quoted placeholder in the call); the row count pinned in `l2-adapters-matrix.bats` for every new row (R1, R2, R3) the matrix runs; it was 197 after A2, and B31 was 6. Every other assertion in RC1-RC10, E4, E5a and E6b stays as it is; if one fails, the script is wrong.
5. **Text move proof**: extract the fence at the base commit, apply the substitutions of Task 2, `diff` against the script body. Command and every remaining difference go in the PR body.
6. **PR**: draft `refactor(review): move the Round Check into scripts/review/round-check.sh`; `size-exception` label and section if over 800 lines; ready when the criteria hold.

## NOT Building

- 3.0 author-worktree check: 1.3 KB, and no behaviour test covers it today.
- Clone cleanup, 3.0 `verify`: already short callers of `review-clone.sh`.
- The non-`--l2-comments` output path (artifact commit, marker re-bind, marker emit): no behaviour tests, so a move could not be proven.
- agent-devops#1325 (own PR); any change to a rule, message or count; any new review step.

## Threat model / Out of scope

The reviewed tree controls `.prp`, `.prp-output` and file names; outside accounts can post PR comments. Inline checks, `dlink` and the trusted-login filter keep covering both. The two counts come from the agent's own aggregation and are passed quoted. The installed framework checkout is trusted. Out of scope: a checkout edited by another local user during the run.

## Baseline

Command: the Test command at the base commit (Task 1 records counts; not runnable on the Mac). Callers of the moved text: `roundcheck` in `l2-comments.bats` (RC1-RC10, E4, E5a, E6b), P2-17 in `structure.bats`. The output is read by the agent only; no script parses it.

## Docs Impact

Changelog fragment only.

## Gate Compliance

N/A — checked: no web pages, API routes, schema, entities, flags or billing; internal refactor of a prompt and a script.

## Validation Commands

1. Static: `bash -n scripts/review/round-check.sh`
2. Targeted: the Test command, on goko in an own clone
3. Full suite: CI on the PR
4-5. Database, browser: N/A
6. Manual: `wc -c prompts/review-agents.md` before and after

## Acceptance Criteria

- [ ] RC1-RC10, E4, E5a and E6b pass with only the Task 4 edits; pass count is at least the baseline
- [ ] R1, R2 and R3 pass, each seen red once with its mutation
- [ ] Task 5 comparison in the PR body, no unexplained difference
- [ ] Generator check clean; prompt smaller, both sizes in the PR body
- [ ] CI green at the PR head

## Risks

| Risk | Mitigation |
|---|---|
| Agent leaves a placeholder unfilled | Quoted in the call; the body prints "check by hand" (RC9) |
| Script run by `sh` breaks process substitution | Shebang plus an explicit `bash` call |

## Confidence Score

9/10 (Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1)
