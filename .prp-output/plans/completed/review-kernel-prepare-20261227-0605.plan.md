---
status: completed
runner: bats
mode: fast-track
---

# Review kernel A2: move round preparation into one script

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Second step of the review kernel, after A1 (`scripts/review/post.sh`). Phase 2.0 (capture the reviewed head, unchanged-head/tree refusal, round cap), 2.0a (review mode) and 2.0b (risk tier) hold about 230 lines of bash in `prompts/review-agents.md` and in every generated copy. Move the three bodies, unchanged, into `scripts/review/prepare.sh` with one subcommand each.

**User story**: as an agent running a review, I want round preparation to be three short commands, so that I read fewer tokens and cannot mistype the decision logic.

## Invariant

Invariant: round preparation is unchanged. For the same inputs, 2.0, 2.0a and 2.0b give the same exit code, messages and saved files (`reviewed-head`, `round`, `mode`, `tier`) as before, and nothing reached through `.prp` runs before the symlink and tracked checks pass.
Verified by: the existing 2.0, 2.0a and 2.0b rows in `tests/commands/l2-comments.bats`, unedited, before and after; and a text comparison of the moved bodies (Task 5).

Intended ordering changes, to state in the PR body:
- 2.0: the `.prp` checks now run first, before the scratch files are cleared and the PR head is read. With two faults at once the `.prp` message is shown first, and earlier scratch files stay. They cannot start a round: the block still ends in FATAL, which means no agent starts.
- 2.0a and 2.0b gain the same `.prp` checks because they now call a script. They run only after 2.0, which already refuses the same states, so no valid run changes.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| clean start, `head` | exit 0, head and round saved, same stdout | existing 2.0 rows | drop the round write |
| unchanged head, unchanged tree | exit 1, same `UNCHANGED-*` text | existing 2.0 rows | drop the comparison |
| round cap reached, or trusted login unavailable | exit 1, same FATAL text | existing 2.0 rows | ignore round-guard's status |
| `mode`: gate tier, no base, not an ancestor, over 40%, each tool failure | `full`, same WARNING or silence | existing 2.0a rows | default to `delta` |
| `mode`: all guards allow | `delta` + base sha | existing 2.0a rows | default to `full` |
| `tier`: prints trivial / anything else | `trivial` / `standard` | existing 2.0b rows | trust a non-zero exit |
| scratch path is a symlink | same refusal per block, target never written | existing D-NO-FOLLOW rows | drop `dlink` |
| `.prp` tracked, missing, or `ls-files` fails | exit 1, script never started, each of the three fences | K1 with a planted marker `prepare.sh` | move the check into the script |
| bad subcommand, bad number, extra argument | exit 2, usage, no `gh` call, no file touched | K2 | drop the argument check |
| `dlink` copy drifts | test fails | K3: every copy in prompts and scripts is identical | change one character |

## Design Alternatives

Boundary cases: the Invariant table above.

### D1: `prepare.sh head|mode|tier <N>`, one call per existing fence
Handles every arm; section headings, fence count and the per-section tests stay. Est. changed lines: ~270 script, ~230 removed per copy, ~80 tests. Covers all boundary cases: yes. Channels trusted: `.prp` target after the inline checks, gh output and saved files (validated as today).

### D2: one `prepare.sh` call that runs all three
Covers all boundary cases: yes. Same channels. Needs the per-section behaviour tests rewritten and changes which blocks run without `--l2-comments`; larger diff.

SELECTED: D1 — rule step 3 decided
REJECTED: D2 — more changed lines, and it edits the tests that prove the invariant

## Metadata

| Field | Value |
|---|---|
| Type / Complexity | REFACTOR / MEDIUM |
| Runner | bats (goko or CI; the Mac has none) |
| Generate / check | `python3 scripts/generate-adapters.py` / `python3 scripts/generate-adapters.py --diff` |
| Test | `bats -j 4 tests/commands/l2-comments.bats tests/commands/l2-adapters-matrix.bats tests/commands/review-rounds.bats tests/commands/review-single.bats tests/commands/review-clone-wiring.bats tests/commands/review-agents-interrogate-retired.bats tests/commands/structure.bats tests/scripts/generate-adapters.bats` |
| Tier | gate (forecast; `pr-risk-tier` decides) |

## Files to Change

| File | Action | Where |
|---|---|---|
| `scripts/review/prepare.sh` | CREATE | same shape as A1's `scripts/review/post.sh` |
| `prompts/review-agents.md` | UPDATE | the fences under `### 2.0 Capture the Reviewed Head`, `### 2.0a`, `### 2.0b` |
| `adapters/**`, `tests/fixtures/prompt-fences.tsv` | REGENERATE | generators only |
| `tests/commands/*.bats` | UPDATE | text-bound rows only (Task 4) + K1-K3 |
| changelog fragment | CREATE | as in A1 |

## Tasks

A1 (PR #471, branch `feat/review-kernel-post`) is landing in parallel. Branch from `origin/main`; use `git show origin/feat/review-kernel-post:scripts/review/post.sh` as the pattern. When #471 is merged, merge `origin/main` into this branch, regenerate the adapters and the snapshot (never hand-merge generated files), and set the shared counts from the merged state: `dlink` definitions per prompt copy (A1 leaves 8), guard lines per file, and the inner row count pinned in `l2-adapters-matrix.bats`.

1. **Baseline**: run the Test command at the base commit in a goko clone; save the TAP output.
2. **Script**: exactly two arguments, `head|mode|tier` and `^[1-9][0-9]*$`; otherwise usage on stderr and exit 2 before anything else. `PRP_DIR` as in `post.sh`. No `set -e`/`-u`. Each body = its fence minus the `.prp` lines, `{NUMBER}` → `$PR` (as in `post.sh`; first check that no moved body already uses the name `PR`, because in A1 the name `N` collided with a counter), `{owner}/{repo}` literal. Define `dlink` once. Use the Write tool, not a heredoc. Comments that explain a decision move with the code. VALIDATE: `bash -n scripts/review/prepare.sh`
3. **Prompt**: each fence becomes 2.0's three existing `.prp` lines (`[ -L .prp ]`, `PRP_DIR=`, `TRACKED=`), byte-identical, then `bash "$PRP_DIR/scripts/review/prepare.sh" head {NUMBER}` (or `mode`, `tier`) as the last line. Keep the prose around the fences: it states the rules. VALIDATE: generate, then the `--diff` check.
4. **Text-bound tests**: update deliberately, never weaken: the tracked-guard count per file (B31 in `review-rounds.bats`, 4 → 6); the `dlink` count (E6j); line-number rows that look for `round-guard.sh" --cap 2` or the round-file write in the prompt (`l2-comments.bats` near 1037, `review-agents-interrogate-retired.bats` S2) now check the script text plus the order of the calls in the prompt. Behaviour rows are not edited; if one fails, the script is wrong.
5. **Text move proof**: extract the three fences at the base commit, drop the `.prp` lines, replace `{NUMBER}` with `$PR`, `diff` against the script bodies. Command and every remaining difference go in the PR body.
6. **PR**: draft `refactor(review): move round preparation into scripts/review/prepare.sh`; `size-exception` label and section if over 800 lines; ready when the criteria hold.

## NOT Building

- 2.1.1 (review clone) and 2.2.0 (pass budget): already short callers of scripts.
- Phases 3 and 6 (A3); agent-devops#1325 (own PR).
- Any change to a rule, cap, tier, message, or saved file format; any new review step.

## Threat model / Out of scope

The reviewed tree controls `.prp`, `.prp-output` and file names; outside accounts can post PR comments. Inline checks, `dlink` and the trusted-login filter keep covering both. The installed framework checkout is trusted. Out of scope: a checkout edited by another local user during the run.

## Baseline

Command: the Test command at the base commit (Task 1 records counts; not runnable on the Mac). Callers of the moved text: the test files in the Test command. Later readers of the saved files: Step A and Step C in `post.sh`, 2.1.1, 2.3 and Phase 6; formats unchanged.

## Docs Impact

Changelog fragment only.

## Gate Compliance

N/A — checked: no web pages, API routes, schema, entities, flags or billing; internal refactor of a prompt and a script.

## Validation Commands

1. Static: `bash -n scripts/review/prepare.sh`
2. Targeted: the Test command, on goko in an own clone
3. Full suite: CI on the PR
4-5. Database, browser: N/A
6. Manual: `wc -c prompts/review-agents.md` before and after

## Acceptance Criteria

- [ ] Every 2.0, 2.0a and 2.0b behaviour row passes unedited; pass count is at least the baseline
- [ ] K1-K3 pass, each seen red once with its mutation
- [ ] Task 5 comparison in the PR body, no unexplained difference
- [ ] Generator check clean; prompt smaller, both sizes in the PR body
- [ ] CI green at the PR head

## Risks

| Risk | Mitigation |
|---|---|
| A saved file changes format and Step A refuses it | Step A rows run after 2.0/2.0a/2.0b in the suite; real PR review before release |
| `export TRUSTED_LOGIN` no longer reaches later shell lines | It was never used outside its own fence; each fence is a fresh shell |

## Confidence Score

9/10 (Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1)
