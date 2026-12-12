---
status: complete
runner: bats
mode: fast-track
---
# Plan: P1b — install.sh gitignore stage: single-line common-dir + surfaced git stderr (prp-framework #363)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
Follow-up #363 from PR #361. The gitignore stage of `scripts/install.sh` has two problems:

1. It calls `git rev-parse --git-common-dir --path-format=absolute`. On git < 2.31 that flag is echoed back with exit 0, so `EXCLUDE_FILE` becomes two lines.
2. Every git call uses `2>/dev/null`. The ledger therefore carries only an exit code, and the closing hint "fix permissions" does not fit dubious ownership or a corrupt HEAD.

## Invariant
**Invariant:**
- The gitignore stage writes to exactly one resolved `info/exclude` path, which is a single absolute path, or it writes nothing and records a ledger entry.
- Every git failure in the stage puts the first line of that git's stderr into the ledger entry.

**Verified by:** a bats test for each case:
- (a) a stub `git` that echoes `--path-format=absolute` with exit 0 (old git): no stray directory is created, and the ledger entry or exclude path is correct.
- (b) a relative `--git-common-dir` output (`.git`) resolves against the physical project dir.
- (c) a stub git failing with `fatal: detected dubious ownership` stderr: the ledger reason contains that text.
- (d) a normal modern git: behaviour is unchanged (an existing test covers this; cite it).

## Design Alternatives
The trigger applies: `scripts/**` is gate-integrity by effect, and the stage parses tool output.

| Boundary case | Expected |
|---|---|
| git ≥ 2.31, absolute output | unchanged |
| git < 2.31 echoing the flag | single path, no stray dir |
| relative `--git-common-dir` (`.git`, `../x/.git`) | resolved against `pwd -P` of the project |
| output with 2+ lines or not starting with `/` after resolution | ledger entry, nothing written |
| git fails (dubious ownership / corrupt) | ledger reason has git's stderr line 1 |

- **D1: drop `--path-format`; call `git rev-parse --git-common-dir`; require exactly one line; resolve relative paths with `cd "$PROJECT_DIR" && cd "$out" && pwd -P`; capture stderr into a temp var.**
  - Covers all boundary cases: yes.
  - Channels trusted: git output (already trusted).
  - Est. ~30 lines + tests. Files: `install.sh`, one bats file.
- **D2: keep the flag and post-validate the output (one line starting with `/`).**
  - Covers all boundary cases: no. It is missing the relative resolution, so it is less robust on old git.
  - Channels trusted: same.

SELECTED: D1 (rule step 1). REJECTED: D2 (step 1).

## Metadata
Type: BUG_FIX · Complexity: LOW · Runner: bats · Tier: gate (scripts/** by effect) · label `gate-rules-change` if merger policy maps scripts/** there; otherwise `ci-change` — check `.github/merger-policy.yaml` in soul-orchestra (or the repo's own policy) and pick the matching label.

## Mandatory Reading
- `scripts/install.sh`: find the stage with `grep -n "path-format\|git-common-dir\|EXCLUDE_FILE" scripts/install.sh`. #363 cites lines 844-852, which may have moved.
- The surrounding `_ledger_add` usage and messages (around :535-560 for the pattern).
- The existing gitignore-stage bats tests: `grep -rln "EXCLUDE_FILE\|info/exclude" tests/`. Mirror their stub-git PATH pattern.

## Files to Change
- UPDATE `scripts/install.sh`, gitignore stage only.
- UPDATE or CREATE a bats test next to the existing gitignore-stage tests.

## NOT Building
- Other install stages.
- A git version check.

## Tasks
1. Read the stage and its tests, then quote the current code in the PR body.
2. Implement D1. Capture stderr with `err=$(git … 2>&1 >/dev/null)`, or a temp file. Make the hint name the git message.
3. Add tests (a)-(d), and show that (a) and (c) fail on base.
   - VALIDATE: `bats <test file>`.
4. Run the full documented suite, then open the PR with `Closes #363`.

## Gate Compliance
N/A, enumerated: no web, API, schema, flags or billing. This is an installer script change, and it is labelled as gate-integrity.

## Docs Impact
If the ledger message text is documented in `docs/`, update it; grep first. Otherwise N/A.

## Threat model / Out of scope
The host controls git output and the project directory. Out of scope: hosts without `pwd -P`, which is POSIX and always present.

## Baseline
Record the full suite at main 5fb43b7 before changes. Callers: `install.sh` main flow → gitignore stage (cite the line).

## Acceptance Criteria
- [ ] Boundary tests (a)-(d) exist, and (a) and (c) fail on base.
- [ ] No `2>/dev/null` left in the stage without capture.
- [ ] The full suite is green.
- [ ] Counted lines ≤ 200.

Confidence: 8/10.
