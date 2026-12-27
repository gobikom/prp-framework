---
status: pending
runner: bats
mode: fast-track
---

# Early tracked-`.prp` diagnostic (agent-devops#1413)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

multi-agents#256 passed CI and was then refused at review because its tree tracked `.prp`. The review-time guard is right but late. Add one small inline check to the three prompts that write code (`implement`, `run-all`, `issue-fix`), run before any work, so the problem is reported before implementation. Review-time guards stay byte-identical.

**User story**: as a developer agent starting a PRP workflow, I want a tracked `.prp` reported first, so that I do not find out after CI and implementation are done.

## Invariant

Invariant: A PRP workflow reports tracked `.prp` before implementation begins. Local ignored provisioning remains usable and checks do not execute code reached through a tracked or unverified path.
Verified by: `tests/commands/early-prp-check.bats` (runs the generated Claude and Codex adapters' fence in fixture repos).

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| tracked symlink, committed | exit 1, `STOP:` names `.prp` | E1 | drop the non-gitlink branch |
| tracked symlink, staged only | exit 1 | E2 | query HEAD instead of the index |
| tracked, dangling link | exit 1 | E3 | test `-e` before the index |
| tracked regular dir (copied files) | exit 1 | E4 | match only mode 120000 |
| tracked under another case (`.PRP`) | exit 1 | E5 | drop `icase` |
| git submodule (mode 160000 only) | exit 0, WARNING that review refuses it | E6 | drop the gitlink branch |
| ignored local link | exit 0, no output but the OK line | E7 | invert check-ignore |
| untracked, not ignored | exit 0, WARNING that `git add -A` would commit it | E8 | drop check-ignore |
| missing / dangling untracked | exit 0, own WARNING for each | E9, E10 | merge both messages |
| git query fails (not a repo; `git` stub failing ls-files) | exit 1, git's own error visible | E11 | add `2>/dev/null` |
| nothing changed or executed | index and tree hashes same before and after; a planted `.prp/scripts/*` marker script never runs | E12 | call a `.prp` script |
| run from a subdirectory | same verdict as E1 | E13 | drop `-C "$PRP_TOP"` |

## Design Alternatives

Boundary cases: the Invariant table above.

### D1: inline fence in each writing prompt
Handles every arm; one test per arm. Est. changed lines: ~60 prompts + ~450 generated + ~170 tests. Files: 3 prompts, adapters, 1 test, fence snapshot, changelog fragment.
Covers all boundary cases: yes. Channels trusted: the git index of the current checkout.

### D2: shared `scripts/prp-preflight.sh` called through `.prp`
Covers all boundary cases: no (missing: "checks do not execute code reached through a tracked or unverified path": the script itself would be reached through `.prp`). Channels trusted: git index, `.prp`.

SELECTED: D1 — rule step 1 decided
REJECTED: D2 — fails rule 1 (executes code through the path it is meant to check)

## Metadata

| Field | Value |
|---|---|
| Type / Complexity | ENHANCEMENT / LOW |
| Runner | bats (goko or CI; the Mac has none) |
| Generate | `python3 scripts/generate-adapters.py` |
| Check | `python3 scripts/generate-adapters.py --check` |
| Test | `bats tests/commands/early-prp-check.bats tests/commands/structure.bats tests/scripts/generate-adapters.bats tests/adapters` |
| Tier | gate — touches a guard prompt (forecast; `pr-risk-tier` decides) |

## The fence (identical text in all three prompts)

```bash
# Early tracked-.prp check (agent-devops#1413). Reads the index only: runs nothing under .prp, changes nothing.
PRP_TOP=$(git rev-parse --show-toplevel) || { echo "STOP: not inside a git work tree (git error above)" >&2; exit 1; }
PRP_IDX=$(git -C "$PRP_TOP" ls-files -s -- ':(icase).prp') || { echo "STOP: cannot check whether .prp is tracked (git error above)" >&2; exit 1; }
if [ -n "$PRP_IDX" ] && printf '%s\n' "$PRP_IDX" | grep -qv '^160000 '; then
  echo "STOP: .prp is tracked by git in $PRP_TOP. PR review refuses a tracked .prp, so untrack it in its own commit first: git rm -r --cached .prp (keeps your local copy), then ignore /.prp" >&2; exit 1
elif [ -n "$PRP_IDX" ]; then echo "WARNING: .prp is a git submodule; prp-review-agents refuses a tracked .prp at review time" >&2
elif [ -L "$PRP_TOP/.prp" ] && [ ! -e "$PRP_TOP/.prp" ]; then echo "WARNING: .prp is a dangling link; re-run the framework's scripts/install.sh before review" >&2
elif [ ! -e "$PRP_TOP/.prp" ]; then echo "WARNING: .prp is not installed here; the PR review needs it (framework scripts/install.sh)" >&2
else
  git -C "$PRP_TOP" check-ignore -q -- .prp; PRP_RC=$?
  case "$PRP_RC" in 0) echo "OK: .prp is local and ignored" ;; 1) echo "WARNING: .prp is untracked but not ignored; git add -A would commit it. Ignore /.prp (a .prp/ rule does not match a symlink)" >&2 ;; *) echo "WARNING: cannot check whether .prp is ignored (git exit $PRP_RC)" >&2 ;; esac
fi
```

The text around it: "Run this first. If it prints `STOP:`, stop and report it; do not implement, and do not untrack or delete anything yourself. A `WARNING:` line goes in your report and work continues."

Verify at implementation time, and adjust the fence (not the arms) if wrong: `:(icase).prp` does not match `.prp-output`; the fence works under `set -e` shells (`check-ignore` returns 1); it has no text the generator would treat as a placeholder; `grep -q` on a long list cannot SIGPIPE into a wrong verdict under `pipefail`.

## Files to Change

| File | Action | Insert at |
|---|---|---|
| `prompts/implement.md` | new `## Phase 0.0: CHECK - Tracked .prp` | directly before `## Phase 0: DETECT`; also say in Agent Mode Detection that it is never skipped |
| `prompts/run-all.md` | new `## Step 0.4: CHECK TRACKED .prp` | directly before `## Step 0.5` (before the lock is created, so a STOP leaves no lock) |
| `prompts/issue-fix.md` | same section | before its first phase that changes files |
| `adapters/**` | regenerate | `python3 scripts/generate-adapters.py` |
| `tests/fixtures/prompt-fences.tsv` | regenerate | `tests/helpers/fence-snapshot.sh prompts > tests/fixtures/prompt-fences.tsv` |
| `tests/commands/early-prp-check.bats` | create | E1-E13, plus E14: the fence text is identical in the three prompts |
| `changelog.d/1413-early-prp-check.md` | create | `### Added` |

`run-all` starts from the caller's checkout but branches from `main`; `implement` repeats the check inside the worktree, so a `.prp` tracked on `main` only is still caught.

## Integration Points

Tests use `tests/helpers/fence.bash` (`fence "$ADAPTER" "<heading>"`), as `tests/commands/l2-comments.bats` does. Run E1-E13 against `adapters/claude-code/prp-implement.md` and the Codex equivalent.

## NOT Building

No change to review-time guards; no auto-untrack; no new script; no check in read-only commands (plan, review, verify).

## Tasks

1. Add the fence and its heading to the three prompts. Validate: `grep -c 'Early tracked-.prp check' prompts/implement.md prompts/run-all.md prompts/issue-fix.md` gives 1 each.
2. Regenerate adapters and the fence snapshot. Validate: `python3 scripts/generate-adapters.py --check` exits 0.
3. Write the bats file (E1-E14). Use fixture repos under `$BATS_TEST_TMPDIR`; E5 skips nothing (`git update-index --add --cacheinfo` creates the `.PRP` entry on any filesystem).
4. Write the changelog fragment (user's view, with #1413).
5. Run the tests on goko (see brief) and confirm `git diff origin/main -- prompts/review-agents.md scripts/review` is empty.

## Threat model / Out of scope

The reviewed repository controls the index and `.prp`. The caller's own git binary and config are trusted. Out of scope: a hostile `git` on PATH.

## Baseline

CI at `cb20f10` (4.1.1, main) is green for CI and Bats name reconciliation. New headings only; no existing symbol changes.

## Docs Impact / Gate Compliance

Docs: one line in `docs/` only if a page lists implement's phases by number (`grep -rn 'Phase 0' docs README.md`). Gate Compliance: N/A — prompt and test change; no web pages, API routes, schema, flags or billing in this repository.

## Validation Commands

1. Static: `python3 scripts/generate-adapters.py --check`
2. Unit: `bats tests/commands/early-prp-check.bats`
3. Suite: `bats tests/commands/structure.bats tests/scripts/generate-adapters.bats tests/adapters`, then CI for the rest
4-5. Database, browser: none
6. Manual: run the generated Codex fence once in a fixture repo with a tracked link

## Acceptance Criteria

- [ ] AC1 committed or staged `.prp`, dangling included, is reported before implementation or dispatch (E1-E5, E13)
- [ ] AC2 ignored local link passes; missing provisioning has its own diagnostic (E7-E10)
- [ ] AC3 a failed git query is visible; nothing is edited or removed (E11, E12)
- [ ] AC4 review-time guard unchanged and its existing tests green; Codex and Claude adapters both exercised

## Confidence Score

9/10 (P2 G2 I2 V1 T2)

## Amendment 2 (after the second change request on #470): the refusal must end the whole run

Invariant: when the `.prp` check refuses, no later step of that run happens, whichever prompt ran the check.
Verified by: E15, E16 (existing), E17, E18 (new).

Callers, from `grep -nE '(\{TOOL\}|prp-core):(prp-)?(implement|issue-fix|run-all)' prompts/*.md`: `run-all` Step 3 is the only
prompt that delegates to a checked prompt. `issue-fix` and `run-all` itself have no parent prompt.

| Arm | Where the refusal happens | Required result | Test | Mutation that turns it red |
|---|---|---|---|---|
| A | `run-all` Step 0.4, top level | the run stops there, before Step 0.5 | E14 (existing order check) | move Step 0.4 after Step 0.5 |
| B | `implement` Phase 0.0, called by `run-all` after it made a worktree from a `main` that tracks `.prp` | `implement` ends with a `STOPPED: tracked-prp` line, which `run-all` Step 3 treats as terminal | E17, E18 | drop the `STOPPED:` wording from Phase 0.0 |
| C | `implement` re-check after the Phase 2 sync, called by `run-all` | same as B | E18 | drop the `STOPPED:` wording from the re-check |
| D | `issue-fix` Step 0.4 and its re-check | the run stops; there is no parent to tell | E16 (existing) | existing |

Design: change the child, not the parent. `run-all` already has one terminal protocol (`STOPPED:`); a second token there would
give it two. The shell line stays `STOP:` (a diagnostic, shared byte for byte by three prompts); only the two reporting
sentences in `prompts/implement.md` change.

Not in scope: the older `STOP:` lines in `implement` (worktree creation errors) that have the same reporting gap. They
predate this PR.
