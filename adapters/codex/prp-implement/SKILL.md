---
name: prp-implement
description: "Execute an implementation plan with rigorous validation loops — typecheck, lint, test, and build after every change. TDD approach with automatic failure recovery."
metadata:
  short-description: Execute implementation plan
---

> **Arguments:** this tool does not fill in `$ARGUMENTS`. Wherever this skill says `$ARGUMENTS`, use the text given when the skill was invoked; if none was given, use the request in the conversation, or ask. A reference such as `prp-plan <arguments>` means: run the `prp-plan` skill with those arguments.

## Agent Mode Detection

If your input context contains `[WORKSPACE CONTEXT]` (injected by a multi-agents framework),
you are running as a sub-agent. Apply these optimizations:

- **Skip Phase 0** (project environment detection) — if the context includes a `toolchain`
  JSON block with runner/type_check/lint/test/build commands, use those directly.
  If a plan Metadata table is present, plan commands still take precedence.
- **Skip CLAUDE.md reading** in Phase 1 — already loaded by parent session.
- **Phase 1 (Load Plan)**: If no plan file path in `$ARGUMENTS`, check context files for
  plan content — the multi-agents planner may have passed it inline.

All other phases (implementation, validation loops, reporting) run unchanged.
**Phase 0.0** (tracked `.prp` check) is never skipped.

---

# PRP Implement — Execute Implementation Plan

## Input

Path to plan file: `$ARGUMENTS`

Dev briefs invoke this as `/prp-core:prp-implement <plan path>`; the plan path also goes in the PR body.

## Mission

Execute the plan end-to-end with rigorous self-validation. You are autonomous.

**Core Philosophy**: Validation loops catch mistakes early. Run checks after every change. Fix issues immediately. The goal is a working implementation, not just code that exists.

**Golden Rule**: If a validation fails, fix it before moving on. Never accumulate broken state.

---

## Phase 0.0: CHECK - Tracked .prp

Run this first. If it prints `STOP:`, end this command here: do not implement, do not untrack or delete anything yourself, write no report and no review context (this overrides Early Abort), and make your final result line `STOPPED: tracked-prp — <the fence's STOP: text>`, because `run-all` treats only `STOPPED:` as terminal. A `WARNING:` line goes in your report and work continues.

```bash
# Early tracked-.prp check (agent-devops#1413). Reads the index only: runs nothing under .prp, changes nothing.
PRP_TOP=$(git rev-parse --show-toplevel) || { echo "STOP: not inside a git work tree (git error above)" >&2; exit 1; }
PRP_IDX=$(git -C "$PRP_TOP" ls-files -s -- ':(icase).prp') || { echo "STOP: cannot check whether .prp is tracked (git error above)" >&2; exit 1; }
if [ -n "$PRP_IDX" ] && [ -n "$(printf '%s\n' "$PRP_IDX" | grep -v '^160000 ')" ]; then
  echo "STOP: .prp is tracked by git in $PRP_TOP. PR review refuses a tracked .prp, so untrack it in its own commit first: git rm -r --cached .prp (keeps your local copy), then ignore /.prp" >&2; exit 1
elif [ -n "$PRP_IDX" ]; then echo "WARNING: .prp is a git submodule; prp-review-agents refuses a tracked .prp at review time" >&2
elif [ -L "$PRP_TOP/.prp" ] && [ ! -e "$PRP_TOP/.prp" ]; then echo "WARNING: .prp is a dangling link; re-run the framework's scripts/install.sh before review" >&2
elif [ ! -e "$PRP_TOP/.prp" ]; then echo "WARNING: .prp is not installed here; the PR review needs it (framework scripts/install.sh)" >&2
else
  PRP_RC=0; git -C "$PRP_TOP" check-ignore -q -- .prp || PRP_RC=$?
  case "$PRP_RC" in 0) echo "OK: .prp is local and ignored" ;; 1) echo "WARNING: .prp is untracked but not ignored; git add -A would commit it. Ignore /.prp (a .prp/ rule does not match a symlink)" >&2 ;; *) echo "WARNING: cannot check whether .prp is ignored (git exit $PRP_RC)" >&2 ;; esac
fi
```

---

## Phase 0: DETECT - Project Environment

**Skip this phase entirely** if the plan's Metadata table contains Runner/Type Check/Lint/Test/Build commands. These were verified during planning and are more reliable than re-detection.

Display: "Using toolchain from plan Metadata — skipping detection."

**Only run Phase 0 when plan has NO Metadata table** (e.g., manually created plan or legacy format):

### 0.1 Identify Package Manager

| File Found | Package Manager | Runner |
|------------|-----------------|--------|
| `bun.lockb` | bun | `bun` / `bun run` |
| `pnpm-lock.yaml` | pnpm | `pnpm` / `pnpm run` |
| `yarn.lock` | yarn | `yarn` / `yarn run` |
| `package-lock.json` | npm | `npm run` |
| `pyproject.toml` | uv/pip | `uv run` / `python` |
| `Cargo.toml` | cargo | `cargo` |
| `go.mod` | go | `go` |

### 0.2 Identify Validation Scripts

Check `package.json` (or equivalent) for available scripts:
- Type checking: `type-check`, `typecheck`, `tsc`
- Linting: `lint`, `lint:fix`
- Testing: `test`, `test:unit`, `test:integration`
- Building: `build`, `compile`

### 0.3 Detect Monorepo

If the plan Metadata contains `Monorepo` and `Package` fields, use those directly. Otherwise auto-detect:

| File Found | Monorepo Type |
|------------|---------------|
| `pnpm-workspace.yaml` | pnpm workspaces |
| `turbo.json` | Turborepo |
| `nx.json` | Nx |
| `lerna.json` | Lerna |
| root `package.json` with `"workspaces"` field | yarn/npm workspaces |

If monorepo detected and plan has `Package` field, scope commands using appropriate tool syntax (`pnpm --filter`, `turbo --filter=`, `nx run pkg:`, `lerna --scope=`, `yarn workspace`, `npm -w`).

---

## Phase 1: LOAD - Read the Plan

### 1.1 Load Plan File

```bash
cat $ARGUMENTS
```

### 1.2 Extract Key Sections

Locate and understand:

- **Plan Metadata** (frontmatter) — Runner, commands, mode, status. **If `status: blocked-design` → STOP immediately: report `STOPPED: blocked-design — no design covers all boundary cases`; do not implement, do not change the status.** Otherwise **update status from `pending` to `in-progress`** (never rewrite any other existing status).
- **Metadata table** — Runner and pre-filled validation commands (Type Check, Lint, Test, Build). **If present, use these instead of auto-detecting in Phase 0.**
- **Summary** — What we're building
- **Patterns to Mirror** — Code to copy from
- **Files to Change** — CREATE/UPDATE list with **Insert At** hints (line numbers are hints — verify before editing)
- **Integration Points** — Where new code hooks into existing code (caller, hook location, wiring details)
- **Step-by-Step Tasks** — Implementation order
- **Validation Commands** — How to verify (USE THESE, not hardcoded commands)
- **Confidence Score** — Plan quality indicator (for reporting)
- **Acceptance Criteria** — Definition of done

### 1.3 Validate Plan Exists

**If plan not found:**

```
Error: Plan not found at $ARGUMENTS

Create a plan first: prp-plan "feature description"
```

**PHASE_1_CHECKPOINT:**

- [ ] Plan file loaded
- [ ] Key sections identified
- [ ] Tasks list extracted

---

## Phase 2: PREPARE - Git State

### 2.1 Check Current State

```bash
git branch --show-current
git status --porcelain
git worktree list
```

### 2.2 Branch Decision

| Current State | Action |
|---------------|--------|
| Already in a worktree | Use it (log: "Using existing worktree") |
| On feature branch (not main) | Use it (log: "Using existing branch") |
| On main, dirty | WARN: "Uncommitted changes on main will NOT be included in the worktree." Then proceed. |
| On main, clean | Create isolated worktree (see below) |

**Worktree creation (when on main):**

```bash
REPO_ROOT="$(git rev-parse --show-toplevel)"
[ -n "$REPO_ROOT" ] || { echo "STOP: not inside a git repository."; exit 1; }
BRANCH="feature/{plan-slug}"
WORKTREE_PATH="/tmp/prp-worktree/$(whoami)-${BRANCH//\//-}"
[[ "$WORKTREE_PATH" == /tmp/prp-worktree/* ]] || { echo "STOP: invalid worktree path"; exit 1; }
mkdir -p /tmp/prp-worktree
git worktree add "$WORKTREE_PATH" -b "$BRANCH" main 2>/dev/null || \
  git worktree add "$WORKTREE_PATH" "$BRANCH" 2>/dev/null || {
    echo "FALLBACK: Worktree creation failed — using checkout-b in $(pwd)"
    git checkout -b "$BRANCH" || { echo "STOP: cannot create branch $BRANCH"; exit 1; }
    WORKTREE_PATH=""
  }
if [ -n "$WORKTREE_PATH" ]; then
    cd "$WORKTREE_PATH" || { echo "STOP: cannot enter worktree"; git worktree remove "$WORKTREE_PATH" 2>/dev/null; exit 1; }
    mkdir -p "$REPO_ROOT/.prp-output"
    ln -sfn "$REPO_ROOT/.prp-output" "$WORKTREE_PATH/.prp-output" || { echo "STOP: symlink failed — artifacts would be lost on cleanup"; exit 1; }
fi
```

If the fence prints `STOP:`, end this command here: do not implement, write no report and no review context (this overrides Early Abort), and make your final result line `STOPPED: worktree-setup — <the fence's STOP: text>`, because `run-all` treats only `STOPPED:` as terminal. A `FALLBACK:` line is not a stop: continue on the branch it created.

After this step, ALL subsequent operations (edits, commits, builds) happen inside the worktree.
The original working tree stays clean — other agents can work there simultaneously.
Use **absolute paths** within the worktree for Edit/Write tool calls.
Artifacts (`.prp-output/`) are symlinked to the original repo — they persist after worktree removal.

### 2.3 Sync with Remote

```bash
git fetch origin
git pull --rebase origin main 2>/dev/null || true
```

**Re-check `.prp`:** the base may have changed. Run the Phase 0.0 fence again in the current directory before Phase 3, even if the sync changed nothing or earlier phases were skipped. Same rule: on `STOP:`, end this command here: do not implement, do not untrack or delete anything yourself, write no report and no review context (this overrides Early Abort), and make your final result line `STOPPED: tracked-prp — <the fence's STOP: text>`, because `run-all` treats only `STOPPED:` as terminal.

**PHASE_2_CHECKPOINT:**

- [ ] On correct branch (not main with uncommitted work)
- [ ] Working in isolated worktree (or existing feature branch)
- [ ] Up to date with remote
- [ ] `.prp` re-checked after the sync (no `STOP:`)

---

## Phase 3: EXECUTE - Implement Tasks (TDD Approach)

**For each task in the plan's Step-by-Step Tasks section:**

### 3.0 Before Writing Code — Minimal-Code Ladder

Before writing code for the task, go down this ladder and stop at the first rung that solves it. The ladder applies to code the plan did not ask for; it never removes a planned task or acceptance criterion.

1. **Is it needed?** Don't write code that no planned task, acceptance criterion or test requires. That covers speculative flags, options "for later", and abstractions with one caller. If a *planned* task itself looks unneeded, implement it as specified anyway and record your doubt under Deviation Handling (3.5). Never skip it silently.
2. **Does the codebase already have it?** Search for an existing helper, function or pattern (the MIRROR file, utils, shared modules) and call it rather than re-implementing it, as long as it fits this trust boundary (a lenient internal validator is not a boundary check).
3. **Does the language or an existing dependency cover it?** Prefer the standard library or a dependency already in the lockfile. Do not add a new dependency for something a few lines of stdlib can do. The exception is security-sensitive primitives (crypto, password hashing, auth/session tokens, sanitization, parsing untrusted input), where a vetted library beats hand-rolled code.
4. **Write the smallest change that passes the tests.** Change only the lines the task needs. Leave unrelated refactors, renames and reformatting out of this PR.

The ladder is about how much code you write, never about how much you check. Security and robustness controls are always "needed" (rung 1), even when no acceptance criterion or test names them: input validation at trust boundaries, authentication and authorization checks, error handling, secret handling, output encoding and logging. Add them where the change needs them, and never omit or remove them to make a change smaller. The same holds for the tests the plan asks for: a test written in 3.2 is never deleted because code was cut.

Record what the ladder changed in the report (5.2, "Minimal-Code Notes"). Any planned task, acceptance criterion or RED test that ended up not implemented is a deviation: log it in 3.5 and in "Deviations from Plan", never only under "Cut".

### 3.1 Read Context

1. Read the **MIRROR** file reference from the task
2. Understand the pattern to follow
3. Read any **IMPORTS** specified
4. Read the **Testing Strategy** section from the plan for relevant test specs

### 3.2 Write Test First (RED)

**When to write tests first:**

| Task Type | Action |
|-----------|--------|
| **CREATE** new functions/modules | Write tests first (RED → GREEN) |
| **UPDATE** existing business logic (services, handlers, algorithms) | Write/update tests first for the changed behavior (RED → GREEN) |
| **UPDATE** configuration, schema, wiring, or imports | Skip to 3.3 (no test-first needed) |
| **DELETE** functions/modules | Update dependent tests first — remove or update tests that reference deleted code, verify callers still pass |

**Finding the test file:**
- Check plan's Testing Strategy for test file paths
- Look for co-located tests: `{filename}.test.ts`, `{filename}.spec.ts`, `__tests__/{filename}.ts`
- If no test file exists for UPDATE tasks: **create one** in the project's test directory following the existing test file naming convention. If no convention is clear, use `{filename}.test.{ext}` co-located with the source file.

1. Create the test file for this task (or add test cases to existing test file)
2. Write test cases based on the plan's Testing Strategy section:
   - Happy path tests
   - Error/edge case tests from the plan's Edge Cases Checklist
   - For UPDATE tasks: test the NEW expected behavior (should fail against current code)
3. Run tests — they SHOULD FAIL (RED) because implementation doesn't exist yet
4. If tests pass without implementation — tests are not testing the right thing, rewrite

### 3.3 Implement (GREEN)

1. Make the change exactly as specified in the task
2. Follow the pattern from MIRROR reference
3. Handle any **GOTCHA** warnings
4. Run tests — they should now PASS (GREEN)

### 3.4 Validate Immediately

**After EVERY file change, run the type-check command from the plan's Validation Commands section.**

**If the task modifies existing code** (UPDATE, not CREATE), also run focused tests:

```
{test command from plan} -- {relevant-test-file-or-pattern}
```

**To find the relevant test pattern**: look for co-located `{filename}.test.*` or `{filename}.spec.*`, check `__tests__/` directory, or search: `grep -rl "{function-or-class-name}" --include="*.test.*" --include="*.spec.*"`. If no matching test file found, skip focused tests for this task (full suite in Phase 4 will still catch regressions).

This catches regressions early — a broken test discovered after 5 more tasks is much harder to fix than one caught immediately. Skip focused tests only for CREATE tasks (no existing tests to break) and pure config/wiring tasks.

**If types or tests fail:**

1. Read the error
2. Fix the issue
3. Re-run type-check (and focused tests if applicable)
4. Only proceed when passing

### 3.5 Track Progress

Log each task as you complete it (include TDD status):

```
Task 1: CREATE src/features/x/models.ts — Test: ✅ (3 cases) — Impl: ✅
Task 2: CREATE src/features/x/service.ts — Test: ✅ (5 cases) — Impl: ✅
Task 3: UPDATE src/routes/index.ts — Impl: ✅ (no test-first for wiring)
```

**Deviation Handling:**
If you must deviate from the plan:

- Note WHAT changed
- Note WHY it changed
- Continue with the deviation documented

**PHASE_3_CHECKPOINT:**

- [ ] All tasks executed in order
- [ ] Tests written BEFORE implementation for new functions/modules
- [ ] Each task passed type-check
- [ ] Deviations documented

---

## Phase 3.5: DOCS — Update Documentation + Translate

**Skip this phase if** the plan's `## Docs Impact` section says "N/A" with justification, OR the project has no documentation directory.

When the plan has a `## Docs Impact` section listing pages to update:

### 3.5.1 Write/Update EN Documentation

You just implemented the feature — you understand it best. Write the docs now.

1. Read the plan's Docs Impact section for which pages need updating
2. Read the existing EN doc page
3. Add or update the relevant section with clear, concise documentation
4. Follow the existing page's style and component usage

### 3.5.2 Translate Changed Sections

For each EN section you added or modified:

1. Determine translation targets from the project's locale config (e.g. `locales.ts`, `translate-manifest.json`, or equivalent). Do NOT hardcode locale lists — read from the project's source of truth.
2. For each target locale:
   - Read the existing locale file
   - Translate ONLY the changed/new section — keep all other sections intact
   - Preserve exactly: import statements, frontmatter keys, component names, URLs, code blocks, image paths
   - Translate: headings, paragraphs, list items, text inside components
   - Write the updated locale file
3. Update the translation manifest with new section hashes

### 3.5.3 Validate Docs Build

Run the project's docs build command to verify no syntax errors were introduced.

Must build with zero errors. If build fails, fix the MDX syntax before proceeding.

### Checklist
- [ ] EN docs section written/updated for the implemented feature
- [ ] 13 locale translations updated (changed sections only)
- [ ] translate-manifest.json updated with section hashes
- [ ] `pnpm --filter docs build` passes

---

## Phase 4: VALIDATE - Full Verification

### 4.1 Static Analysis

**If `prp-validate` is available** (`test -x .prp/scripts/prp-validate.sh`):
```bash
.prp/scripts/prp-validate.sh . type_check,lint
```
Parse JSON output — if any check has `"status":"fail"`, read `failures` and fix.

**Otherwise**, run the type-check and lint commands from the plan's Validation Commands section.

**Must pass with zero errors.**

If lint errors:

1. Run the lint fix command (e.g., `{runner} run lint:fix`, `ruff check --fix .`)
2. Re-check
3. Manual fix remaining issues

### 4.2 Unit Tests

**You MUST write or update tests for new code.** This is not optional.

**Test requirements:**

1. Every new function/feature needs at least one test
2. Edge cases identified in the plan need tests
3. Update existing tests if behavior changed

**Write tests**, then run the test command from the plan's Validation Commands section.

**If tests fail:**

1. Read failure output
2. Determine: bug in implementation or bug in test?
3. Fix the actual issue
4. Re-run tests
5. Repeat until green

### 4.2.1 Coverage Check

**After tests pass, verify coverage on new/changed code.**

1. **Detect coverage tool:**

| Ecosystem | Coverage Command | Report |
|-----------|-----------------|--------|
| JS/TS (jest) | `{runner} test --coverage` | `--coverageReporters=text` |
| JS/TS (vitest) | `{runner} run test --coverage` | built-in |
| Python | `pytest --cov=. --cov-report=term-missing` | or `coverage run -m pytest && coverage report` |
| Rust | `cargo tarpaulin` | or `cargo llvm-cov` |
| Go | `go test -coverprofile=coverage.out ./... && go tool cover -func=coverage.out` | built-in |

2. **Focus on new/changed files only:**

```bash
# Get list of changed source files (exclude tests themselves)
CHANGED_FILES=$(git diff --name-only origin/main...HEAD | grep -E '\.(ts|tsx|js|jsx|py|rs|go)$' | grep -v -E '(test|spec|__test__)' )
```

3. **Evaluate against threshold:**

| Result | Action |
|--------|--------|
| Coverage >= 90% on new code | Proceed to Phase 4.3 |
| Coverage 70-89% on new code | Write additional tests for uncovered paths, re-run until >= 90% |
| Coverage < 70% on new code | Major gap — review test strategy, write tests for all critical paths |
| No coverage tool available | Skip with warning: "Coverage tool not detected — relying on review phase" |

**Coverage target: 90% on new/changed code** (not overall project coverage).

**Important**: This is a lightweight metric gate. The deeper behavioral quality analysis happens later during the review phase.

### 4.2.5 Integration Tests (conditional)

> **Run if**: Plan's Testing Strategy includes integration test specifications, OR project has `test:integration` or `test:e2e` script.
> **Skip if**: No integration test specs in plan and no integration test script exists.

1. Check for integration test command in plan or package.json/config
2. Run integration tests:
   ```bash
   {runner} run test:integration  # or equivalent from plan
   ```
3. **If fail**: Read error — fix — re-run — only proceed when passing

### 4.3 Build Check

**If `prp-validate` is available**, run the full suite at once:
```bash
.prp/scripts/prp-validate.sh .
```
This runs type-check, lint, test, and build in parallel and returns compact JSON with failures only.

**Otherwise**, run the build command from the plan's Validation Commands section.

**Must complete without errors.**

### 4.4 Integration Testing (if applicable)

**If the plan involves API/server changes, use the integration test commands from the plan.**

Example pattern:
```bash
# Start server in background (command varies by project)
{runner} run dev &
SERVER_PID=$!
sleep 3

# Test endpoints (adjust URL/port per project config)
curl -s http://localhost:{port}/health | jq

# Stop server
kill $SERVER_PID
```

### 4.5 Edge Case Testing

Run any edge case tests specified in the plan.

### 4.6 Security Checks (conditional — basic SAST)

> **Run if**: Feature involves user input handling, authentication, or data storage.
> **Skip if**: Internal tooling, tests-only changes, or documentation.

**Check for common security issues in changed files:**

1. **Hardcoded secrets**: Search for API keys, tokens, passwords in source
2. **SQL injection patterns**: Search for string concatenation in queries
3. **Unsafe eval/exec**: Search for `eval()`, `exec()`, `Function()` in changed files

**If issues found**: Fix immediately. If false positive, add inline comment explaining.

### 4.7 Performance Regression (conditional)

> **Run if**: Plan's Testing Strategy includes performance benchmarks AND project has benchmark tooling.
> **Skip if**: No performance benchmarks in plan or no benchmark tool available.

1. Check for benchmark command: `test:bench`, `bench`, or plan-specified command
2. If available, run benchmark and compare against plan's baseline targets
3. Flag any regression > 20% from baseline

### 4.8 API Contract Validation (conditional)

> **Run if**: Project has OpenAPI spec, GraphQL schema, or tRPC router, AND feature modifies API surface.
> **Skip if**: No API schema files, or feature doesn't touch API endpoints.

1. Detect API schema: `openapi.yaml`, `openapi.json`, `schema.graphql`, tRPC routers
2. Validate spec/schema is still valid after changes
3. For tRPC: type-check covers this (already done in 4.1)

**PHASE_4_CHECKPOINT:**

- [ ] Type-check passes (command from plan)
- [ ] Lint passes (0 errors)
- [ ] Tests pass (all green)
- [ ] Coverage >= 90% on new/changed code (or skipped if no coverage tool)
- [ ] Integration tests pass (if applicable)
- [ ] Build succeeds
- [ ] Security checks pass (if applicable)
- [ ] Performance regression check (if applicable)
- [ ] API contract validation (if applicable)

---

## Phase 5: REPORT - Create Implementation Report

### 5.1 Create Report Directory

```bash
mkdir -p .prp-output/reports
```

### 5.2 Generate Report

**Artifact Naming (Timestamp Format)**:

```bash
TIMESTAMP=$(date +%Y%m%d-%H%M)
ls .prp-output/reports/{name}-report*.md 2>/dev/null
```

**Path**: `.prp-output/reports/{name}-report-{TIMESTAMP}.md`

> **Note**: Uses timestamp format to prevent overwriting previous reports.

```markdown
# Implementation Report

**Plan**: `$ARGUMENTS`
**Source Issue**: #{number} (if applicable)
**Branch**: `{branch-name}`
**Date**: {YYYY-MM-DD}
**Status**: {COMPLETE | PARTIAL}

> **If PARTIAL**: Explain why — which tasks were completed and which remain. Mark incomplete tasks with ❌ and include the failure reason. This enables review-agents to provide partial feedback on completed work.

---

## Summary

{Brief description of what was implemented}

---

## Assessment vs Reality

Compare the original plan's assessment with what actually happened:

| Metric | Predicted | Actual | Reasoning |
|--------|-----------|--------|-----------|
| Complexity | {from plan} | {actual} | {Why it matched or differed} |
| Confidence | {from plan} | {actual} | {e.g., "root cause was correct" or "had to pivot"} |

**If implementation deviated from the plan, explain why:**

- {What changed and why}

---

## Tasks Completed

| # | Task | File | Status | Notes |
|---|------|------|--------|-------|
| 1 | {task description} | `src/x.ts` | ✅ | |
| 2 | {task description} | `src/y.ts` | ✅ | |
| 3 | {if partial: task description} | `src/z.ts` | ❌ | {failure reason} |

---

## Validation Results

| Check | Result | Details |
|-------|--------|---------|
| Type check | ✅ | No errors |
| Lint | ✅ | 0 errors, N warnings |
| Unit tests | ✅ | X passed, 0 failed |
| Build | ✅ | Compiled successfully |
| Integration | ✅/⏭️ | {result or "N/A"} |

---

## Files Changed

| File | Action | Lines |
|------|--------|-------|
| `src/x.ts` | CREATE | +{N} |
| `src/y.ts` | UPDATE | +{N}/-{M} |

---

## Minimal-Code Notes

- **Reused:** {existing helpers, functions or patterns called instead of writing new code, with file:line, or "None"}
- **Cut:** {unplanned code, flags or abstractions the ladder (3.0) left out, or "None". Mark any cut that touches a security or robustness control listed in 3.0 as `SECURITY-RELEVANT`. Planned tasks or ACs never go here; they are Deviations}

---

## Deviations from Plan

{List any deviations with rationale, or "None"}

---

## Issues Encountered

{List any issues and how they were resolved, or "None"}

---

## Tests Written

| Test File | Test Cases |
|-----------|------------|
| `src/x.test.ts` | {list of test functions} |

---

## Next Steps

- [ ] Review implementation
- [ ] Create PR: `gh pr create` (if applicable)
- [ ] Merge: `safe-merge {PR_NUMBER} --squash` (fallback: `gh pr merge --squash`)
```

### 5.3 Update Source PRD (if applicable)

**Check if plan was generated from a PRD:**
- Look in the plan file for `Source PRD:` reference
- Or check if plan filename matches a phase pattern (e.g., `feature-phase-1.plan.md`)

**If PRD source exists, you MUST update it:**

1. **Read the PRD file** using the path from plan's metadata
2. **Find the Implementation Phases table** in the PRD
3. **Locate the row** matching the phase name from this plan
4. **Update the row** by changing:
   - Status: `in-progress` → `complete`
   - Add completion date if there's a date column
5. **Save the PRD file**

**Example before:**
```markdown
| 1 | User Authentication | in-progress | `plans/auth.plan.md` |
```

**Example after:**
```markdown
| 1 | User Authentication | complete | `plans/auth.plan.md` |
```

**CRITICAL**: Do NOT skip this step. The PRD tracks overall progress and other phases depend on accurate status.

### 5.4 Archive Plan to Completed

**Always archive the plan after successful implementation:**

```bash
# Create completed directory if it doesn't exist
mkdir -p .prp-output/plans/completed

# Move plan to completed folder. If the plan is TRACKED in git (prp-plan committed it, #801),
# use `git mv` so the archive stays tracked — a plain `mv` would un-track it (.prp-output/** is
# gitignored for NEW paths, so a later `git add -A` stages the deletion but never re-adds the
# moved file, silently reverting it to on-disk-only — the exact state #801 fixes). Fall back to
# plain mv when the plan is not tracked.
# Collision-safe destination (no -f overwrite — matches the name-collision fallback below):
DEST=".prp-output/plans/completed/$(basename "$ARGUMENTS")"
[ -e "$DEST" ] && DEST=".prp-output/plans/completed/$(basename "$ARGUMENTS" .plan.md)-$(date +%Y%m%d-%H%M).plan.md"
if git ls-files --error-unmatch "$ARGUMENTS" >/dev/null 2>&1; then
  git mv "$ARGUMENTS" "$DEST"
  BR=$(git branch --show-current)
  if [ -n "$BR" ] && [ "$BR" != "main" ] && [ "$BR" != "master" ]; then
    git commit -q -m "chore(plan): archive $(basename "$DEST") to completed/" || echo "WARNING: archive commit failed — commit the moved plan manually (#801)"
  else
    echo "WARNING: on '${BR:-<detached HEAD>}' — archive move is STAGED but NOT committed (won't commit to main/master/detached). Commit it manually so the plan isn't left uncommitted (#801)."
  fi
else
  mv "$ARGUMENTS" "$DEST"
fi
```

**Verify both destination AND source removal:**
```bash
# Verify plan exists in completed/
ls -la .prp-output/plans/completed/$(basename "$ARGUMENTS")
# Verify plan no longer exists at original location
test ! -f "$ARGUMENTS" || echo "WARNING: Plan still exists at original location"
```

**If move fails:**

| Failure | Action |
|---------|--------|
| Name collision (file exists in `completed/`) | Use timestamped name: `mv "$ARGUMENTS" ".prp-output/plans/completed/$(basename $ARGUMENTS .plan.md)-$(date +%Y%m%d-%H%M).plan.md"` |
| Permission denied (read-only file/filesystem) | WARN: "Could not archive plan (permission denied). Plan remains at original location. Manually move it after fixing permissions." Skip the GATE — proceed to Phase 6. |
| Other error | WARN with the actual error message. Proceed to Phase 6. |

### 5.5 Generate Review Context File (for run-all workflow)

**Purpose**: Pre-generate context for review to save ~60K tokens when running via run-all workflow.

**CRITICAL**: Generate this file even if implementation fails early. Include note: "Implementation incomplete at task {N}/{total}. Partial context for review." List completed tasks with validation status and remaining tasks. This enables review to provide partial feedback.

**Path**: `.prp-output/reviews/pr-context-{BRANCH}.md`

```bash
BRANCH=$(git branch --show-current)
mkdir -p .prp-output/reviews
```

**Generate the context file:**

```markdown
# PR Review Context

**Branch**: `{BRANCH}`
**Generated**: {YYYY-MM-DD HH:MM}
**Source Plan**: `$ARGUMENTS`

---

## Files Changed

{List from git diff --name-only origin/main...HEAD}

| File | Action | Summary |
|------|--------|---------|
| `src/x.ts` | CREATE | {brief description} |
| `src/y.ts` | UPDATE | {brief description} |

---

## Implementation Summary

{Copy from the report's Summary section}

---

## Validation Status

**IMPORTANT**: Copy ACTUAL results from Phase 4 validation — do NOT use placeholders.
Use ✅ PASS or ❌ FAIL with real counts. Review will skip re-running validation
only if this table contains concrete results (not template placeholders).

| Check | Result | Details |
|-------|--------|---------|
| Type check | {✅ PASS or ❌ FAIL} | {error count or "clean"} |
| Lint | {✅ PASS or ❌ FAIL} | {warning/error count or "clean"} |
| Tests | {✅ PASS or ❌ FAIL} | {N passed, M failed, or "all passed"} |
| Build | {✅ PASS or ❌ FAIL} | {output size or "success"} |

---

## Key Changes for Review

### New Files
{List new files with brief purpose}

### Modified Files
{List modified files with what changed}

### Tests Added
{List test files and what they cover}

---

## Review Focus Areas

Based on implementation:
- {Area 1 that reviewers should focus on}
- {Area 2 that might need extra attention}
- {Any gotchas or edge cases}
- Deviations: {copy of "Deviations from Plan", including any planned task, AC or RED test not implemented; or "None"}
- Minimal-Code Notes: {the Reused and Cut lines from the report; flag any `SECURITY-RELEVANT` cut}
```

**Save the file** to `.prp-output/reviews/pr-context-{BRANCH}.md`

**PHASE_5_CHECKPOINT:**

- [ ] Report created at `.prp-output/reports/{name}-report-{TIMESTAMP}.md`
- [ ] PRD updated (if applicable) — phase status changed from `in-progress` to `complete`
- [ ] Plan moved to `.prp-output/plans/completed/`
- [ ] Verified plan file no longer exists in original location
- [ ] Review context file created at `.prp-output/reviews/pr-context-{BRANCH}.md`

**GATE**: Do NOT proceed to Phase 6 until plan is archived. This prevents re-running the same plan.

---

## Phase 6: OUTPUT - Report to User

**Skip this phase** if invoked as part of `prp-run-all` (detected by: `.prp-output/state/run-all.state.md` exists, or `[WORKSPACE CONTEXT]` present). The orchestrator produces its own summary in Step 7.

```markdown
## Implementation Complete

**Plan**: `$ARGUMENTS`
**Source Issue**: #{number} (if applicable)
**Branch**: `{branch-name}`
**Status**: ✅ Complete

### Validation Summary

| Check | Result |
|-------|--------|
| Type check | ✅ |
| Lint | ✅ |
| Tests | ✅ ({N} passed) |
| Build | ✅ |

### Files Changed

- {N} files created
- {M} files updated
- {K} tests written

### Deviations

{If none (no deviation, and no planned task, AC or test left out): "Implementation matched the plan."}
{If any: Brief summary of what changed and why}

### Minimal-Code Notes

{The Reused and Cut lines from the report.}

### Artifacts

- Report: `.prp-output/reports/{name}-report-{TIMESTAMP}.md`
- Review Context: `.prp-output/reviews/pr-context-{BRANCH}.md`
- Plan archived to: `.prp-output/plans/completed/`

{If from PRD:}
### PRD Progress

**PRD**: `{prd-file-path}`
**Phase Completed**: #{number} - {phase name}

| # | Phase | Status |
|---|-------|--------|
{Updated phases table showing progress}

**Next Phase**: {next pending phase, or "All phases complete!"}
{If next phase can parallel: "Note: Phase {X} can also start now (parallel)"}

To continue: `prp-plan {prd-path}`

### Next Steps

1. Review the report (especially if deviations noted)
2. Do not push here; prp-pr pushes once at the final head.
3. Create PR: `gh pr create` or `prp-pr`
4. Merge: `safe-merge {PR_NUMBER} --squash` (fallback: `gh pr merge --squash`)
{If more phases: "5. Continue with next phase: `prp-plan {prd-path}`"}
```

> **Note for orchestrators**: The "Next Steps" above are for standalone usage only. If this command was invoked as part of run-all, the orchestrator should ignore these suggestions and proceed to its next step (Step 3.1: verify artifacts, then Step 4: commit).

---

## Handling Failures

### Type Check Fails

1. Read error message carefully
2. Fix the type issue
3. Re-run the type-check command
4. Don't proceed until passing

### Tests Fail

1. Identify which test failed
2. Determine: implementation bug or test bug?
3. Fix the root cause (usually implementation)
4. Re-run tests
5. Repeat until green

### Lint Fails

1. Run the lint fix command for auto-fixable issues
2. Manually fix remaining issues
3. Re-run lint
4. Proceed when clean

### Build Fails

1. Usually a type or import issue
2. Check the error output
3. Fix and re-run

### Integration Test Fails

1. Check if server started correctly
2. Verify endpoint exists
3. Check request format
4. Fix implementation and retry

### Early Abort (any phase)

**Jump to Phase 5.5 (Generate Review Context) before stopping** — generate partial context with completed/remaining tasks, then Phase 5.2 (Report) if possible. Partial feedback is better than no feedback.

---

## Success Criteria

- TASKS_COMPLETE: All plan tasks executed
- TYPES_PASS: Type-check command exits 0
- LINT_PASS: Lint command exits 0 (warnings OK)
- TESTS_PASS: Test command all green
- BUILD_PASS: Build command succeeds
- REPORT_CREATED: Implementation report exists at `.prp-output/reports/`
- PR_CONTEXT_CREATED: Review context file exists at `.prp-output/reviews/pr-context-{BRANCH}.md`
- PRD_UPDATED: If plan came from PRD, phase status is `complete`
- PLAN_ARCHIVED: Original plan moved to `.prp-output/plans/completed/`
- PLAN_REMOVED: Original plan no longer in `.prp-output/plans/` (prevents re-run)
