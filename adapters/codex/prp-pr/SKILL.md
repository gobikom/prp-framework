---
name: prp-pr
description: "Create a pull request from current branch with proper title, body, linked issues, and implementation report enrichment. Uses PR templates if available."
metadata:
  short-description: Create pull request
---

> **Arguments:** this tool does not fill in `$ARGUMENTS`. Wherever this skill says `$ARGUMENTS`, use the text given when the skill was invoked; if none was given, use the request in the conversation, or ask. A reference such as `prp-plan <arguments>` means: run the `prp-plan` skill with those arguments.

## Agent Mode Detection

If your input context contains `[WORKSPACE CONTEXT]` (injected by a multi-agents framework),
you are running as a sub-agent. Apply these optimizations:

- **Skip Phase 2 template discovery** — if context files include PR body content, use it directly.
- **Skip CLAUDE.md reading** — already loaded by parent session.
- **Phase 1**: If PR number is already known from context, skip existing PR check.

All other phases (push, create, verify) run unchanged.

---

# PRP PR — Create Pull Request

## Input

Base branch: `$ARGUMENTS` (default: main)

## Mission

Create a well-formatted pull request from the current branch, using repository PR templates if available, with a clear summary of changes.

**Golden Rule**: PRs should tell reviewers what changed and why. Use existing templates when available.

---

## Step 0: PARSE FLAGS

Extract from `$ARGUMENTS`:
- `NO_INTERACT` = true if `--no-interact` found
- `BASE_BRANCH` = first non-flag argument, default "main"

**Autonomous mode (`--no-interact`)**: NEVER ask user questions. Auto-resolve decisions:
- Uncommitted changes → WARN only, PROCEED (don't stop)
- Existing PR found → reuse it (set PR_NUMBER/URL), apply 2.5a and push first (§1.2), then Phase 5
- Push fails → STOP with error; do not retry automatically.
- Multiple templates → auto-select default
- Pre-condition errors (on main, no commits) still STOP.

---

## Phase 1: VALIDATE — Check Prerequisites

### 1.1 Verify Git State

```bash
# Current branch (must not be main/master)
git branch --show-current

# Check for uncommitted changes
git status --short

# Verify we have commits to PR
git log origin/main..HEAD --oneline
```

**Decision Tree:**

| State | Action |
|-------|--------|
| On main/master | STOP: "Cannot create PR from main. Create a feature branch first." |
| Uncommitted changes + `NO_INTERACT` | WARN only (print message), then PROCEED — do NOT ask or wait. |
| Uncommitted changes + interactive | WARN: "You have uncommitted changes. Commit or stash before creating PR." |
| No commits ahead | STOP: "No commits to create PR from. Branch is up to date with main." |
| Has commits, clean | PROCEED |

### 1.2 Check for Existing PR

```bash
gh pr list --head $(git branch --show-current) --json number,url
```

**If PR exists + `NO_INTERACT`:**
- Reuse the existing PR — set `PR_NUMBER` and `PR_URL` from the result.
- Before **Phase 5: VERIFY**, apply Phase 2.5a for any batch candidate and push new commits first if needed (that push is the final head; see Phase 3 PUSH-ONCE).
- Do not ask; the STOP conditions in Phase 2.5a and Phase 3 still apply.

**If PR exists + interactive:**
```
PR already exists for this branch: {url}
Use `gh pr view` to see details or `gh pr edit` to modify.
```

**PHASE_1_CHECKPOINT:**
- [ ] Not on main/master branch
- [ ] Working directory is clean (or user acknowledged)
- [ ] Has commits ahead of base branch
- [ ] No existing PR for this branch (or reused existing in `--no-interact` mode)

---

## Phase 2: DISCOVER — Gather Context

### 2.1 Check for PR Template

```bash
# Check common template locations
ls -la .github/PULL_REQUEST_TEMPLATE.md 2>/dev/null
ls -la .github/pull_request_template.md 2>/dev/null
ls -la .github/PULL_REQUEST_TEMPLATE/ 2>/dev/null
ls -la docs/pull_request_template.md 2>/dev/null
```

**If template found:**
- Read the template
- Use it as the PR body structure
- Fill in sections based on commits and changes

**If no template:**
- Use default format (see Phase 4)

### 2.2 Analyze Commits

```bash
# Get commit messages for PR body
git log origin/main..HEAD --pretty=format:"- %s"

# Get detailed commit info
git log origin/main..HEAD --pretty=format:"%h %s%n%b" --no-merges
```

### 2.3 Analyze Changed Files

```bash
# Files changed
git diff --stat origin/main..HEAD

# Get list of changed files
git diff --name-only origin/main..HEAD
```

### 2.4 Determine PR Title

**From commits, derive title:**
- If single commit: Use commit message as title
- If multiple commits: Summarize the change in imperative mood
- Format: `{type}: {description}` (e.g., "feat: Add user authentication")

**Common prefixes:**

| Prefix | Usage |
|--------|-------|
| `feat:` | New feature |
| `fix:` | Bug fix |
| `refactor:` | Code restructuring |
| `docs:` | Documentation |
| `test:` | Adding tests |
| `chore:` | Maintenance |

### 2.5 Extract Issue References

From commit messages, find patterns like:
- `Fixes #123`
- `Closes #123`
- `Relates to #123`
- `#123`

Include these in the PR body under "Related Issues".

### 2.5a Batch PR

If the commits refer to more than one distinct issue with `Fixes #N` or `Closes #N`, use batch mode only if all conditions hold:

- Every listed issue is in this PR's repository.
- The issues share one theme, named in the PR title.
- The diff is at most 400 counted lines, and the size must be KNOWN: use `pr-risk-tier --size` when a PR exists; before creating it, sum added and deleted lines with `git diff --numstat` against the merge base, using the tool's exclusions if available. If `pr-risk-tier` is missing, errors, or has no `--size`, say so and count with that same `git diff --numstat` method; a missing or failing tool never refuses batch mode on size by itself. State which one produced the count (`pr-risk-tier --size` or the `git diff --numstat` fallback). If both fail, say that the size is unknown and treat batch mode as not available (that is what "not known" means; a known count behaves exactly as above).
- Refuse batch mode for any gate/security/parser/policy path: `.github/**`, `scripts/review/**`, `**/merger-policy.yaml`, gate rules, parsers/validators/scanners, or anything `pr-risk-tier` rates gate.
- Every hunk maps to exactly one listed issue; name any unmapped or ambiguous hunk.

If a condition fails, ask for a split; `--no-interact` STOPs and names the failed condition. Never fall back to single-issue mode while retaining multiple closing references. Existing size caps and tier rules are unchanged.

In the PR body, use one `Fixes #N` line and one `### #N — <title>` section per issue, plus a `## Hunk → issue map` table mapping each `file:line-range` to `#N`.

### 2.6 Load Implementation Report (optional enrichment)

```bash
# Find the most recent implementation report
ls -t .prp-output/reports/*-report*.md 2>/dev/null | head -1
```

**If report found**, extract:
- **Summary** — use to enrich PR description's summary section
- **Deviations from plan** — include as notable context for reviewers
- **Validation results** — pre-fill testing section with actual results
- **Test coverage** — include in testing section

**If not found**: Skip silently — git log is sufficient for PR description.

**PHASE_2_CHECKPOINT:**
- [ ] PR template located (or confirmed none exists)
- [ ] Commit messages extracted
- [ ] Changed files listed
- [ ] PR title determined
- [ ] Issue references extracted
- [ ] Implementation report loaded (if available)

---

## Phase 3: PUSH — Ensure Branch is Remote

**PUSH-ONCE:** Push once, at the final head. Finish every commit (code, docs, CHANGELOG, plan archive) before pushing. If the remote branch already points to this head, skip the push; check that on the remote itself with `BRANCH=$(git branch --show-current)` and `HEAD_SHA=$(git rev-parse HEAD)`, then `[ -n "$HEAD_SHA" ] && [ "$(git ls-remote origin "refs/heads/$BRANCH" | cut -f1)" = "$HEAD_SHA" ]` (two empty values must never count as a match), never with a possibly stale local `origin/<branch>` ref. A later push starts a new head; a round running on the old head is void for the new head because the marker binds to the reviewed head. The one exception is review-agents' own artifacts commit, which re-binds the marker only as its "Commit artifacts BEFORE the marker" step allows.

### 3.1 Push to Origin

```bash
# Push with upstream tracking if the final head is not already on origin
git push -u origin HEAD
```

If the push fails, report the error and stop; do not automatically force-push.

**Already pushed, then rebased:** the plain push is rejected because the remote branch is no longer an ancestor of the final head. This workflow never force-pushes: stop and report it. The operator recovers by hand, after checking that the remote branch holds no commit they lack: `git push --force-with-lease origin HEAD`.

**PHASE_3_CHECKPOINT:**
- [ ] Origin branch points to the final head

---

## Phase 4: CREATE — Build and Submit PR

### 4.1 If Template Exists

Read the template and fill in each section based on:
- Commit messages
- Changed files
- Implementation report (if loaded in Phase 2.6)
- Any linked issues (look for `#123` or `Fixes #123` in commits)

For a batch PR, include all Phase 2.5a sections regardless of the template.

### 4.2 If No Template — Use Default Format

```bash
gh pr create \
  --title "{title}" \
  --base "{base-branch}" \
  --body "$(cat <<'EOF'
## Summary

{1-2 sentence description of what this PR accomplishes}
{If implementation report found: include summary from report}

## Changes

{List of commit summaries}
- {commit 1}
- {commit 2}

## Files Changed

{Count} files changed

<details>
<summary>File list</summary>

{list of changed files}

</details>

{If implementation report found:}
## Implementation Notes

{Deviations from plan, if any}
{Notable decisions or trade-offs}

## Testing

{If implementation report found: actual validation results}
{Otherwise: checklist}
- [ ] Type check passes
- [ ] Tests pass
- [ ] Manually verified

## Related Issues

{For a batch PR: use the closing lines, issue sections and hunk map from Phase 2.5a. Otherwise: any linked issues from commits, or "None".}
EOF
)"
```

**PHASE_4_CHECKPOINT:**
- [ ] PR body generated (from template or default)
- [ ] Title is clear and follows convention
- [ ] Implementation report context included (if available)
- [ ] Related issues linked

---

## Phase 5: VERIFY — Confirm Creation

### 5.1 Get PR Details

```bash
# Get the created PR info
gh pr view --json number,url,title,state
```

### 5.2 Verify PR is Ready

```bash
# Check PR status
gh pr checks
```

**PHASE_5_CHECKPOINT:**
- [ ] PR created successfully
- [ ] PR URL retrieved

---

## Phase 6: OUTPUT — Report to User

```markdown
## Pull Request Created

**PR**: #{number}
**URL**: {url}
**Title**: {title}
**Base**: {base-branch} <- {current-branch}

### Summary

{Brief description of what the PR contains}

### Changes

- {N} commits
- {M} files changed

### Files

{List of changed files}

{If implementation report was used:}
### Implementation Context

- Report: `.prp-output/reports/{name}-report-{TIMESTAMP}.md`
- Validation: All checks passed
- Deviations: {summary or "None"}

### Checks

{Status of any CI checks, or "Pending"}

### Next Steps

- Start `prp-review-agents {PR_NUMBER} --l2-comments` now; it may run while CI is pending. Merge needs CI green and a clean linked round at the same head.
- Request review if needed: `gh pr edit --add-reviewer @username`
- View PR: `gh pr view --web`
- Merge: `safe-merge {PR_NUMBER} --squash` (preferred — CI + review gates). Fallback: `gh pr merge --squash`
```

> **Note for orchestrators**: The "Next Steps" above are for standalone usage only. If this command was invoked as part of run-all, the orchestrator should ignore these suggestions and proceed to its next step.

---

## Handling Edge Cases

### Branch has diverged from main

Rebase before the final push: `git fetch origin` then `git rebase origin/main`. Once the branch is ready, follow Phase 3; do not push here.

### PR template has required sections

- Parse template for required sections (often marked with `<!-- required -->`)
- Ensure all required sections are filled
- Warn if any appear incomplete

### Multiple PR templates exist

```bash
# If .github/PULL_REQUEST_TEMPLATE/ directory exists
ls .github/PULL_REQUEST_TEMPLATE/
```

- If multiple templates:
  - **Default**: Ask user which template to use
  - **If `--no-interact`**: Auto-select the default template (first one alphabetically, or `default.md` if it exists). Do NOT ask.

### Draft PR requested

```bash
gh pr create --draft --title "{title}" --body "{body}"
```

---

## Usage Examples

```
prp-pr                    # Create PR to main
prp-pr develop            # Create PR to develop branch
prp-pr --no-interact      # Fully autonomous, no questions
prp-pr main --no-interact # Autonomous to main
```

---

## Success Criteria

- BRANCH_PUSHED: Current branch exists on origin
- PR_CREATED: PR successfully created via gh
- TEMPLATE_USED: If template exists, it was used
- REPORT_ENRICHED: If implementation report exists, PR body includes context from it
- ISSUES_LINKED: Any referenced issues are linked
- URL_RETURNED: User has the PR URL to share/review
