---
status: pending
runner: bats
mode: fast-track
issue: 456
branch: fix/456-qa-done-verify
base: 162827f6e5c1f620659a50c139ad2932ef93a0df
---

# QA/done verdict contract, honest comment delivery, verify-map trust and staleness (#456)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Four small defects where a gate reads something other than what happened:

1. `qa` and `done` do not share a verdict format, and `qa` posts nothing on a pass.
2. `qa` deletes the comment body it says it saved, and exits 0 when the post failed.
3. `verify` / `qa` call the feature-map helper at a path that does not exist in a consumer project, and its trust source is not stated.
4. A staleness error can read as "not stale", because ids are printed before the error.

User story: as an agent closing an issue, I want `done` Gate 4 to read exactly what `qa` posted, so that an issue is closed only on a real QA pass.

## Invariant

Invariant: `done` Gate 4 is PASS only when the newest QA verdict on the issue is a canonical pass line written by a repo owner, member or collaborator; every other state (fail, unclear, none, read error) is not PASS, and a verdict or staleness result that could not be delivered or computed is reported as an error, never as a result.

Verified by: `tests/commands/qa-done-verdict.bats` (runs the real fenced commands of `prompts/qa.md` and `prompts/done.md` against a stub `gh`) and the new `stale` test in `tests/scripts/verify-map.bats`.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| pass | qa posts line, done reads `PASS` | V1 | change the heading in qa only |
| pass with warnings | `PASS` | V2 | drop the warnings alternative in done |
| fail | `FAIL` | V3 | map the fail line to nothing |
| no QA comment | `NONE` | V4 | default to `PASS` |
| post failed | non-zero exit, error on stderr, body file kept | V5 | restore `rm -f` or `echo` only |
| fail after pass, and pass after fail | newest wins | V6 | use `first` |
| prose that only mentions `QA PASSED` | `NONE` | V7 | substring match |
| hand-written QA heading or `QA FAIL…` text after a canonical pass | `UNCLEAR` | V8 | ignore non-canonical text |
| canonical pass by an outsider (`NONE`) | ignored | V9 | drop the association check |
| `gh` read fails | `ERROR`, not `NONE` | V10 | drop the `\|\|` arm |
| stale error on a later entry | exit 3 and empty stdout | S1 | print inside the loop |

## Design Alternatives

The boundary cases are the eleven arms above.

### D1: shared first line, parsed inline by `done`
Invariant: as stated above.

| Boundary case | Handled how | Test |
|---|---|---|
| V1–V4, V6–V9 | one `-q` filter in `done` classifies each comment by its exact first line; last classification wins | V1–V4, V6–V9 |
| V5 | body lives in `{RUN_DIR}`, no `rm`, `exit 1` on failure | V5 |
| V10 | `\|\| VERDICT=ERROR` | V10 |
| S1 | collect ids, print after the loop | S1 |

Est. changed lines: about 100 source lines, about 170 test lines · Files: 3 prompts, 1 script, 2–3 test files, changelog, migration note
Covers all boundary cases: yes
Channels trusted: issue comments from OWNER/MEMBER/COLLABORATOR; the `.prp` symlink (feature map only)

### D2: new `scripts/prp-qa-verdict.sh` with `post` and `read`
Invariant: as stated above.

| Boundary case | Handled how | Test |
|---|---|---|
| all verdict arms | script subcommands | V1–V10 against the script |
| S1 | same as D1 | S1 |

Est. changed lines: about 230 · Files: D1's plus a script and its install wiring
Covers all boundary cases: yes
Channels trusted: D1's, and the `.prp` symlink also for the QA verdict

SELECTED: D1 — rule step 2 decided (the verdict does not depend on finding a helper script)
REJECTED: D2 — step 2: `done` would trust one more channel, and would break where `.prp` is a copy

## Metadata

- Type: BUG_FIX · Complexity: MEDIUM · Mode: fast-track
- Runner: bats (goko or CI; this Mac has bash 3.2, Python 3.9 and no bats)
- Type Check: N/A · Build: `python3 scripts/generate-adapters.py` (orchestrator, on goko)
- Lint: `bash -n scripts/prp-verify-map.sh`
- Test: `bats tests/commands/qa-done-verdict.bats tests/scripts/verify-map.bats tests/commands/structure.bats`
- Tier: gate — changes a completion gate and a parser of comments

## Real inputs sampled

- 16 issues with QA comments. Real forms: `## QA verdict: FAILED (…)`, `## QA re-test (Vera): PASSED`, `**Verdict: QA PASS …**`, `QA PASS v1f=13/13 …`. None matches the strings `done` searches today. Status comments also mention QA results in prose, so loose matching is unsafe.
- `gh issue view --json comments` returns `authorAssociation` and `body` for each comment (checked on #455: `OWNER`).
- goko: 60 of 60 `.prp` entries are symlinks to the framework; no `feature-map.yaml` was found in `~/repos` to depth 5. The feature-map part therefore stays minimal.

## Files to Change

| File | Action | Where |
|---|---|---|
| `prompts/qa.md` | UPDATE | `:82` (map tool), `:457-488` (6.4), `:503` (frontmatter), Display Summary |
| `prompts/done.md` | UPDATE | `:17`, `:114-133` (Gate 4), `:200` |
| `prompts/verify.md` | UPDATE | `:77`, `:111`, `:117-119`, `:247`, `:255-256` |
| `scripts/prp-verify-map.sh` | UPDATE | `cmd_stale`, `:248-266` |
| `tests/commands/qa-done-verdict.bats` | CREATE | V1–V10 |
| `tests/scripts/verify-map.bats` | UPDATE | S1, after "B2: unknown synced_sha exits 3" |
| `tests/commands/structure.bats` | UPDATE | P3-216 pins, `:994-1030` |
| `changelog.d/456.md` | CREATE | `### Fixed` |
| `docs/migration/v4.0-to-v4.1.md` | UPDATE | one short section on Gate 4 |
| `adapters/**` | GENERATED | orchestrator only; never by hand |

## Integration Points

- `prompts/qa.md` 6.4 writes the first line; `prompts/done.md` Gate 4 reads it. Delegated QA (`--delegate`) runs the same prompt on the target agent, so it posts the same line.
- `tests/helpers/fence.bash` `fence <file> <heading>` extracts the fenced command. `tests/commands/l2-comments.bats:76` shows a stub `gh` that reads `--body-file`.
- Trusted lookup to mirror, `prompts/review-agents.md:1895`:
  ```bash
  [ -L .prp ] && PRP_DIR=$(readlink -f .prp) && [ -r "$PRP_DIR/scripts/review/pass-budget.sh" ] || { echo "FATAL: ..." >&2; exit 1; }
  TRACKED=$(git ls-files -- .prp) || { ...; exit 1; }; [ -z "$TRACKED" ] || { echo "FATAL: .prp is tracked by the reviewed tree — refusing to run its scripts" >&2; exit 1; }
  ```

## Tasks

Write the tests of a task before its change.

### Task 1: `qa` posts one canonical verdict line and never hides a failed post

- ACTION: UPDATE `prompts/qa.md`.
- IMPLEMENT:
  - Split 6.4 in two headings so `fence` can find each command: `### 6.4 Post the Verdict (with --issue)` and `### 6.5 Issue Creation (On Failure, no source issue)`. Keep the SHELL SAFETY note above the first command.
  - 6.4 runs for **all three** verdicts. The first line of the comment is exactly one of these, with nothing before it and no emoji or bold on it:
    - `## QA Verdict: QA PASSED`
    - `## QA Verdict: QA PASSED (with warnings)`
    - `## QA Verdict: QA FAILED`
  - Say that `{TOOL}:done` Gate 4 reads that line exactly. Bug details go in the body only on a failure.
  - Write the body to `{RUN_DIR}/qa-comment.md` (heredoc with `'EOF'`, as today). No `rm`. On a `gh` failure: print to stderr `ERROR: QA verdict NOT posted to issue #{ISSUE_NUMBER} — body kept at {RUN_DIR}/qa-comment.md` plus the retry command, then `exit 1`.
  - 6.5: same treatment with `{RUN_DIR}/qa-issue.md` and `gh issue create`.
  - After a failed post, Display Summary must carry the line `Verdict comment: NOT POSTED — {TOOL}:done cannot see this run`. The run must not be reported as finished.
  - `:503` becomes `verdict: {QA PASSED / QA PASSED (with warnings) / QA FAILED}`.
- GOTCHA: the post command must leave the first line as a fill-in the test can substitute, for example `## QA Verdict: {verdict}`, with the three allowed values listed next to it. Keep the P3-216 sentences in `:82` except for the helper path (Task 3).
- VALIDATE: `bats tests/commands/qa-done-verdict.bats` (goko)

### Task 2: `done` Gate 4 reads that line and nothing looser

- ACTION: UPDATE `prompts/done.md`.
- IMPLEMENT: replace the comment search with this command:
  ```bash
  VERDICT=$(gh issue view {ISSUE_NUMBER} -R {REPO} --json comments -q '
    [ .comments[]
      | ((.body | split("\n")[0]) // "" | sub("[[:space:]]+$"; "")) as $line
      | if $line == "## QA Verdict: QA PASSED" or $line == "## QA Verdict: QA PASSED (with warnings)"
        then (if (.authorAssociation | IN("OWNER", "MEMBER", "COLLABORATOR")) then "PASS" else empty end)
        elif $line == "## QA Verdict: QA FAILED" then "FAIL"
        elif (.body | test("QA FAIL"; "i")) or ($line | test("^#+ *QA([^A-Za-z0-9]|$)"; "i")) then "UNCLEAR"
        else empty end
    ] | last // "NONE"') || VERDICT=ERROR
  echo "QA verdict: ${VERDICT:-ERROR}"
  ```
  Result table: `PASS` → ✅ PASS. `FAIL` → ❌ FAIL with today's text. `UNCLEAR` → ⏳ PENDING, "the newest QA comment has no canonical verdict line; re-run `{TOOL}:qa … --issue #{N}`". `NONE` → ⏳ PENDING with today's text. `ERROR` or anything else → ⏳ PENDING, "could not read the comments of issue #{N}"; never treat it as no comment.
  Update `:17` and `:200` to name the verdict line.
- GOTCHA: no `\b` in the regex, because the prompt is also rendered to TOML. Check that the filter runs under both `jq` (the test stub) and `gh -q` (gojq).
- VALIDATE: `bats tests/commands/qa-done-verdict.bats` (goko)

### Task 3: one stated, trusted source for the feature-map helper

- ACTION: UPDATE `prompts/verify.md` and `prompts/qa.md:82`.
- IMPLEMENT:
  - Add a short resolve step before the first use. In `verify` it is needed for MAP_PRESENT, `--init` and `--sync`; in `qa` only when the map exists. It prints one absolute path, `{MAP_TOOL}`, from the `.prp` **symlink** target: `[ -L .prp ]`, `readlink -f .prp`, `.prp` not tracked by git, and `scripts/prp-verify-map.sh` readable there.
  - State the reason in one sentence: a `.prp` that is a copy, or is tracked, can come from the PR under review, so its scripts are never run.
  - Replace every `scripts/prp-verify-map.sh <cmd>` with `{MAP_TOOL} <cmd>`.
  - Not resolved: in `verify`, handle it as the existing tool error (every AC UNVERIFIED, heading `VERIFY INCOMPLETE (feature map tool error)`, escalate); `--init` and `--sync` STOP with the reason. In `qa`, record the existing line `feature map present but unreadable — env requirements NOT applied`.
  - Update the P3-216 pins from `scripts/prp-verify-map.sh …` to `{MAP_TOOL} …`. Add one pin for the `[ -L .prp ]` line in both prompts, and a `refute_match` that no bare `scripts/prp-verify-map.sh <subcommand>` call remains.
- GOTCHA: do not change `install.sh`. NO_MAP projects must see no new step and no new failure.
- VALIDATE: `bats tests/commands/structure.bats` (goko, after adapters are regenerated)

### Task 4: a staleness error is never a partial answer

- ACTION: UPDATE `scripts/prp-verify-map.sh` and `prompts/verify.md`.
- IMPLEMENT:
  - `cmd_stale`: append ids to a list in the loop; print them after the loop.
  - `verify` 2.0: if `stale` exits non-zero, ignore its stdout; every AC with a `live:` match is 🔍 UNVERIFIED + escalate. Never PASS, never diff evidence, no `run`.
  - `--sync`: if `stale` exits non-zero, STOP with the tool error and sync nothing.
  - S1: `stale` runs on a map whose first entry is stale and whose later entry has a well-formed but unknown SHA. Expect exit 3 and empty **stdout** (capture stdout on its own; `run` merges stderr). Use a hex SHA with letters, because YAML reads an unquoted all-digit SHA as an integer.
- VALIDATE: `bash -n scripts/prp-verify-map.sh && bats tests/scripts/verify-map.bats` (goko)

### Task 5: tests V1–V10, changelog, migration note

- ACTION: CREATE `tests/commands/qa-done-verdict.bats` and `changelog.d/456.md`; UPDATE `docs/migration/v4.0-to-v4.1.md`.
- IMPLEMENT:
  - Extract both commands with `fence`, substitute the `{…}` fill-ins, and run them in a temp directory with a stub `gh` first on `PATH`. The stub's `issue comment` appends the body to a JSON comment store, or fails when told to. Its `issue view` pipes the store through real `jq -r` with the given `-q` filter, or fails when told to.
  - V1–V3 must be round trips: post with the `qa` command, read with the `done` command.
  - V5 covers both the comment and the issue-create command.
  - Also check that all five adapters carry the canonical line in `qa` and `done`.
  - Migration note: Gate 4 now needs the exact verdict line; a free-text "QA PASSED" comment leaves the gate PENDING; re-run `qa --issue`.
- GOTCHA: write files with the file-write/edit tools, never a shell heredoc. Do not use `run !` or an assertion form that `scan-dead-asserts` rejects. Test names must be unique, literal strings.
- VALIDATE: `bats tests/commands/qa-done-verdict.bats tests/scripts/scan-dead-asserts.bats` (goko)

## NOT Building

- No new gate, flag, script or review step. No parser for hand-written QA wording: it stays PENDING, as it mostly does today.
- No change to `install.sh`, to `--skip-vera`, or to the QA pass/fail rules.
- No local cross-check in `done` for a run whose post failed (see Risk below).

## Threat model / Out of scope

- Issue comments are writable by anyone on a public repo. An outsider can hold Gate 4 at PENDING or FAIL (fails closed) but cannot produce PASS.
- A collaborator account posting a false pass line is out of scope: every agent comments with the same account.
- `.prp` in a PR checkout is untrusted unless it is an untracked symlink. Whoever controls the host's framework clone is trusted.
- Feature-map content from a foreign PR keeps its current rules; this plan does not change them.

## Risk

An earlier canonical pass stays newest when a later failing run cannot post its comment. `done` cannot see that run. Mitigation: `qa` exits non-zero, keeps the body, prints the retry command and reports `NOT POSTED`.

## Baseline

- Full suite: `bats -r tests` in CI. `main` at `162827f` has the same tree as the merged head of #465. Its own CI run 51857907087 was still in progress when this plan was written; the orchestrator confirms it before the PR is handed over.
- `grep -rnE 'QA (PASSED|FAILED|Results)'`: only `prompts/qa.md`, `prompts/done.md` and their adapters. No test covers these strings.
- `grep` for `prp-verify-map` callers: `prompts/verify.md`, `prompts/qa.md:82`, `README.md:117,121` and `schemas/verify-map.schema.json:4` (descriptions, unchanged), `tests/scripts/verify-map.bats`, `tests/commands/structure.bats:994-1030`.

## Docs Impact

`docs/migration/v4.0-to-v4.1.md` gets a short section. README text about the helper stays correct.

## Gate Compliance

N/A — checked: no web pages, API routes, schema or entities, feature flags or billing in this repo; the change is prompts, one script and tests.

## Validation Commands

1. Static: `bash -n scripts/prp-verify-map.sh`
2. Targeted (goko): `bats tests/commands/qa-done-verdict.bats tests/scripts/verify-map.bats tests/commands/structure.bats tests/scripts/scan-dead-asserts.bats`
3. Adapters (goko): `python3 scripts/generate-adapters.py && git diff --stat && bats tests/adapters tests/scripts/generate-adapters.bats`
4. Full suite: CI `bats tests` on the PR head
5. Manual: run the new `done` filter with real `gh -q` against one real issue (read-only)
6. Size: count added and deleted lines against `origin/main`, adapters included, before a merge line is handed over; estimate 700–850, so the size-exception label and section may be needed

## Acceptance Criteria

- AC1: V1–V4 and V6–V10 pass against the real prompt commands.
- AC2: V5 passes: non-zero exit, error text, body file still there, for both commands.
- AC3: no bare helper call remains; the trust source is stated in `verify` and `qa`; pins updated and green.
- AC4: S1 passes, and `verify` says any non-zero `stale` exit makes every mapped AC UNVERIFIED.
- AC5: each mutation in the Invariant table turns its test red (orchestrator samples at least three).
- AC6: CI green on the PR head.

## Confidence Score

8/10 (Patterns 2, Gotchas 2, Integration 1, Validation 1, Testing 2). Bats cannot run on the Mac, so the first real run is on goko.
