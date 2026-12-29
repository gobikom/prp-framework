---
status: pending
mode: fast-track
runner: none (docs only)
---
# Release steps: find codex in a non-login shell, clean up merged branches

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
`docs/CONTRIBUTING.md` "Release Process" step 6 assumes `codex` is on PATH. Over plain `ssh host '<cmd>'` it is not (npm global bin is added by the login profile only), and the v4.2.2 deploy failed with rc 127. Merged branches also pile up in clones, because the merge is done on another host with `--no-cleanup`.

## Metadata
Type: ENHANCEMENT (docs) · Complexity: LOW · Tier: normal — docs only · Tasks: 2

## Files to Change
1. UPDATE `docs/CONTRIBUTING.md`, step 6 of "Release Process" (line 393), and add step 7 directly after it.
2. CREATE `changelog.d/release-steps.md`.

## Tasks
### 1. `docs/CONTRIBUTING.md`
Keep step 6's first sentence as it is and append: a non-login shell (`ssh host '<command>'`) may not have `codex` on `PATH`; run it by full path there, for example `"$(npm prefix -g)/bin/codex" plugin add prp-core@prp-marketplace`.

Add step 7: in every clone used for the release, list the local branches whose PR is merged at exactly the branch's current commit, with this read-only command in a fenced `bash` block indented under the list item:

```bash
git for-each-ref --format='%(refname:short) %(objectname)' refs/heads | while read -r b sha; do
  gh pr list --head "$b" --state merged --json number,headRefOid \
    --jq ".[] | select(.headRefOid == \"$sha\") | \"$b: merged as #\(.number)\"" </dev/null
done
```

Then say: remove the worktree of a listed branch first if it has one, then delete the branch with `git branch -D <branch>`. `-d` refuses a squash-merged branch. A branch that is not listed is open, closed without a merge, or has commits after the merge: keep it.

### 2. `changelog.d/release-steps.md`
A `### Changed` heading and one entry covering both steps, in the style of `CHANGELOG.md`.

## NOT Building
No script, no prompt change, no adapter regeneration. `/prp-core:prp-cleanup --all` is not used in step 7: it commits artifacts on `main` and deletes remote branches.

## Validation Commands
- `python3 scripts/changelog-assemble.py 9.9.9 --dry-run` exits 0 and prints the new entry.
- `git diff --check` exits 0; `git status --short` lists only the two files.

## Acceptance Criteria
- AC1: step 6 gives a form that works without a login shell.
- AC2: the step 7 command, copied from the document, runs with rc 0 and lists only merged branches.
- AC3: the changelog dry run includes the entry.

## Threat model / Out of scope
Branch names come from the maintainer's own clone. Hosts without `gh` or `npm` are out of scope.

## Docs Impact
This change is the docs. No user-facing behaviour changes.

## Gate Compliance
N/A — checked: no code, no workflow, no prompt or adapter, no installer change; contributor documentation only.
