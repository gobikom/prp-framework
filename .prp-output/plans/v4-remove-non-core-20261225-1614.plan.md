---
status: in-progress
runner: bats
mode: full
issue: 457
---

# Plan: v4.0.0 (1/n) — remove the nine non-core marketing and bot commands

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

Issue: gobikom/prp-framework#457 · Base: `origin/main` 7842765 · Branch: `feat/v4-remove-non-core`

## 1. Summary

Remove nine commands from the framework: marketing (`landing`, `demo`, `pitch`, `competitor`) and bot (`intent`, `flow`, `prompt-eng`, `voice-ux`, `integration`). Delete their prompts, `adapters.yml` entries, generated adapters, install paths, tests and docs. Make the installer remove what an earlier version left behind. Add a fence-structure snapshot test so every remaining prompt has its code-fence layout pinned.

## 2. User Story

As a maintainer of prp-framework
I want the framework to hold only the development workflow commands
So that every prompt change regenerates and reviews 21 commands, not 30, and the fence test covers every prompt with no exceptions.

## 3. Problem / Solution

- Problem: nine commands (5,129 of the prompt lines at 7842765, 54 generated adapter files) are outside the plan → implement → review workflow. Three of them (`flow.md`, `integration.md`, `intent.md`) have mispaired fences, so the test `#454: fences pair by length in every prompt` carries a skip list.
- Solution: delete them everywhere, keep one upgrade path in `scripts/install.sh`, drop the skip list, pin fence structure per prompt in a fixture.

## 4. Invariant

Invariant: after this change, no tracked file outside `CHANGELOG.md`, `changelog.d/` and `.prp-output/` names any of the nine commands or the `prp-mkt` / `prp-bot` namespaces, except the installer's stale-removal list and the tests of that list; and every `prompts/*.md` has its ordered column-0 fence sequence equal to `tests/fixtures/prompt-fences.tsv`.

Verified by: T-absent (grep test, task 7), T-snapshot (task 6), `python3 scripts/generate-adapters.py --diff` exit 0.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| A name left in `adapters.yml` | T-absent fails | `v4: removed commands are absent` | re-add a `landing:` entry |
| Generated adapter left behind | `--diff` non-zero / T-absent fails | same + parity count tests | restore `adapters/gemini/landing.toml` |
| Fence length changed in a prompt | T-snapshot fails | `v4: fence structure matches the snapshot` | change one ```` to ``` in `prompts/design.md` |
| Fence pair inserted inside a template | T-snapshot fails | same | insert a bare ``` pair inside the `feature-review.md` template |
| Prose-only edit | T-snapshot passes | same | add a sentence outside any fence |
| New prompt without a fixture row | T-snapshot fails | same | `touch prompts/x.md` with one fence |
| Upgrade over a v3 install | stale targets removed | e2e upgrade test (task 5) | delete the removal loop |

Design alternatives: not Design-first (no gate, security, policy or parser path changes; `scripts/generate-adapters.py` is not edited). Single design below.

## 6. Metadata

- Type: REFACTOR (breaking removal) · Complexity: MEDIUM · Tasks: 9
- Systems: prompts, adapters.yml, generated adapters, installer, tests, docs
- Runner: bats (no package manager). Python ≥ 3.10 for the generator, ≥ 3.11 for tests (`tomllib`).
- Type Check: none · Lint: none
- Test: `bats -r tests` · Build: `python3 scripts/generate-adapters.py`
- Host note: the Mac has Python 3.9.6 and no bats. Run generation and bats in a goko worktree of this branch (`~/wt/prp-457`), or in CI.
- Tier: normal — deletions plus tests and docs; no gate/security/parser path.

## 7. UX

```
BEFORE  install.sh --full → .claude/commands/prp-core/ + prp-mkt/ + prp-bot/   (30 commands × 6 adapters)
AFTER   install.sh (any preset) → .claude/commands/prp-core/ only; stale prp-mkt/ prp-bot/ and per-tool
        stale entries are removed with one line each                           (21 commands × 6 adapters)
```

| Location | Before | After | Impact |
|---|---|---|---|
| `/prp-mkt:*`, `/prp-bot:*` | 9 commands | gone | breaking; noted in changelog |
| `install.sh --full` | installs marketing/bot | same set as the preset's core list | `full` no longer differs by these dirs |

## 8. Mandatory Reading

- P0 `scripts/install.sh:260-340` (`install_directory`, `install_files_into_dir`, `install_file`, `_deliver`, `_remove_path`), `:405-445`, `:676-725`, `:1225-1232`
- P0 `adapters.yml:25-33`, `:273-357`
- P0 `tests/adapters/parity.bats:1-105`, `:636-646`
- P0 `tests/commands/structure.bats` — the two `#454:` tests and `one_block`
- P1 `tests/e2e/install-sandbox.bats:1-80`, `tests/install/install.bats:30-100`, `tests/scripts/generate-adapters.bats:580-610`
- P1 `changelog.d/README.md`, `scripts/ci/verify-bats-name-reconciliation.py`
- P2 `README.md:1-30,160-180,245-260`, `CLAUDE.md:80-120,155-162`

## 9. Patterns to Mirror

Stale removal with a message — SOURCE: codebase (`scripts/install.sh:433-438`):

```bash
    if [ -d "$PROJECT_DIR/.claude/commands/prp-mkt" ]; then
        if _remove_path "$PROJECT_DIR/.claude/commands/prp-mkt" "stale prp-mkt not removed" dir; then
            echo -e "${YELLOW}  ⏭ Removed prp-mkt (not in $PRESET preset)${NC}"
        fi
    fi
```

Loop that collects failures and names the file — SOURCE: codebase (`tests/commands/structure.bats`, test `#454: fences pair by length in every prompt`):

```bash
    for f in "$PROMPTS_DIR"/*.md; do
        name="${f##*/}"
        ...
        ' "$f")" || { echo "$name: ${out:-awk failed}" >&2; failed=1; }
    done
    [ "$failed" -eq 0 ]
```

Count floor so equalities cannot pass at 0 == 0 — SOURCE: codebase (`tests/adapters/parity.bats:28-35`).

## 10. Files to Change

| Action | File | Note |
|---|---|---|
| DELETE | `prompts/{landing,demo,pitch,competitor,intent,flow,prompt-eng,voice-ux,integration}.md` | 9 files |
| UPDATE | `adapters.yml` | remove lines 29-32 (comment + `group_dirs`) and the two group sections 273-357 |
| DELETE (generated) | 54 files under `adapters/` | produced by regeneration plus `git rm`; includes dirs `claude-code-marketing/`, `claude-code-bot/` |
| UPDATE | `scripts/install.sh` | replace block 424-443; add per-tool stale removal; drop lines 1229-1230 |
| UPDATE | `tests/adapters/parity.bats` | drop marketing/bot tests, fix floor and sum tests |
| UPDATE | `tests/e2e/install-sandbox.bats` | replace lines 62-75 with upgrade tests |
| UPDATE | `tests/install/install.bats` | drop tests at 39-45 and 90-96; add absence checks |
| UPDATE | `tests/scripts/generate-adapters.bats` | line 597: fixture must create `group_dirs` itself |
| UPDATE | `tests/commands/structure.bats` | remove skip list; add T-snapshot and T-absent |
| CREATE | `tests/helpers/fence-snapshot.sh` | prints the snapshot |
| CREATE | `tests/fixtures/prompt-fences.tsv` | one row per remaining prompt |
| UPDATE | `README.md`, `CLAUDE.md`, `docs/USER-GUIDE.md`, `docs/quickstart/claude-code.md`, `docs/SCRIPTS-REFERENCE.md`, `templates/claude-md-section.md`, `adapters/claude-code-plugin/marketplace.json` | see task 8 |
| CREATE | `changelog.d/457.md` | `### Removed` |

## 11. Integration Points

- `scripts/generate-adapters.py:830-834` reads `group` / `group_dirs`. It stays as is: with no `group:` in `adapters.yml` the branch is never taken. Its validation (lines 96, 102, 190, 197, 225-230) stays and is still tested by `generate-adapters.bats` A1b.
- `scripts/install.sh` delivery: `.codex/skills/prp-<name>` and `.thclaws/skills/prp-<name>` are one target per skill (lines 686-691, 717-722), so a removed skill stays behind on upgrade. OpenCode, Gemini and Antigravity deliver one directory; in copy mode stale files can stay.

## 12. NOT Building

- No change to `scripts/generate-adapters.py` (keeps the group mechanism; out of the parser path).
- No version bump, no tag, no `CHANGELOG.md` edit: the 4.0.0 release PR at the end of the stack runs `scripts/changelog-assemble.py 4.0.0`.
- Not merging duplicate commands, not moving Antigravity to skills, not replacing `$ARGUMENTS`.
- Not removing the marketing/sales agents in `adapters/claude-code-agents/` (open question for นุด; README line 28 keeps its agent count).
- Not fixing `prompts/overlays/`; the snapshot covers `prompts/*.md` only.

## 13. Tasks

### Task 1 — Delete prompts and `adapters.yml` entries
- ACTION: `git rm` the nine prompt files. In `adapters.yml` remove the comment and `group_dirs` stanza (lines 29-32) and everything from the `# Marketing Commands (group: marketing)` banner (line 273) to the end of the `integration:` entry.
- GOTCHA: use the Edit tool, not sed. Check the file still ends with whatever followed the `integration:` entry (read to EOF first).
- VALIDATE: `grep -c -E '^  (landing|demo|pitch|competitor|intent|flow|prompt-eng|voice-ux|integration):' adapters.yml` prints `0`; `grep -c 'group' adapters.yml` prints `0`.

### Task 2 — Regenerate adapters (goko or CI)
- ACTION: in the goko worktree run `python3 scripts/generate-adapters.py`, then `git rm -r adapters/claude-code-marketing adapters/claude-code-bot` and `git rm` every remaining generated file for the nine names (antigravity `prp-<n>.md`, codex and thclaws `prp-<n>/`, gemini `<n>.toml`, opencode `<n>.md`).
- GOTCHA: the generator does not delete outputs of removed commands; check with the grep below. If the generator has an orphan check, follow its message.
- VALIDATE: `python3 scripts/generate-adapters.py --diff; echo $?` prints `0`; `git ls-files adapters | grep -c -E '(^|[/-])(landing|demo|pitch|competitor|flow|integration|intent|prompt-eng|voice-ux)(\.|/)'` prints `0` (it prints `54` on main).

### Task 3 — Installer: stop installing, remove stale targets
- ACTION: replace `scripts/install.sh` lines 424-443 (`if [[ "$PRESET" == "full" ]] … fi`) with an unconditional removal of `.claude/commands/prp-mkt` and `.claude/commands/prp-bot` (message: `Removed prp-mkt (removed in v4.0.0)`). Remove lines 1229-1230.
- ACTION: add one function `_remove_v4_commands` holding the nine names once, called after the per-tool installs. For each name remove, when present: `.codex/skills/prp-<n>`, `.thclaws/skills/prp-<n>`, and, only when the parent target is a real directory and not a symlink to the framework, `.opencode/commands/prp/<n>.md`, `.gemini/commands/prp/<n>.toml`, `.agents/workflows/prp/prp-<n>.md`. Also cover the Claude Code plugin/copy layouts if lines 445-680 install per-command files there (read them; list what you found in the PR body).
- MIRROR: `scripts/install.sh:433-438`; use `_remove_path` so a failed removal is reported, never silent.
- GOTCHA: `_remove_path` and symlinks: removing a path through a symlinked parent would delete files in the framework checkout. Guard with `[ -L "$parent" ]`.
- VALIDATE: `bash -n scripts/install.sh`; `grep -n -E 'claude-code-marketing|claude-code-bot' scripts/install.sh` prints nothing.

### Task 4 — Parity and install unit tests
- ACTION `tests/adapters/parity.bats`: delete the marketing/bot tests (lines 41-103 region: "has every marketing command", "has every bot command", the two "route to" tests, and any loop over the nine names); change the floor test to `adapters.yml declares at least one command` (core only); change the sum test to `adapters.yml has no grouped command` asserting `yml_core_count == yml_cmd_count`. Keep `yml_group_count` only if still used.
- ACTION `tests/install/install.bats`: delete the two "adapter directory exists" tests and the two "references … target" tests; add `adapters/claude-code-marketing and claude-code-bot do not exist`.
- ACTION `tests/scripts/generate-adapters.bats:597`: change the mutation to `c["adapters"]["claude-code"].setdefault("group_dirs", {})["marketing"] = val` so A1b still tests the path validation.
- GOTCHA: a test whose loop becomes empty passes vacuously; delete such tests instead of leaving them.
- VALIDATE (goko): `bats tests/adapters/parity.bats tests/install/install.bats tests/scripts/generate-adapters.bats`.

### Task 5 — E2E upgrade tests
- ACTION `tests/e2e/install-sandbox.bats`: replace the two tests at 62-75 with:
  1. `install --full creates no prp-mkt or prp-bot`.
  2. `upgrade removes stale v3 targets`: before running the installer create `.claude/commands/prp-mkt/x.md`, `.claude/commands/prp-bot/x.md`, `.codex/skills/prp-landing/SKILL.md`, `.thclaws/skills/prp-intent/SKILL.md`; run the default install; assert all four are gone, the output names each removal, and `.codex/skills/prp-plan` exists.
  3. `upgrade leaves a user's own files`: create `.codex/skills/my-skill/SKILL.md` and `.claude/commands/prp-core/` content from the install; assert `my-skill` is untouched.
- VALIDATE (goko): `bats tests/e2e/install-sandbox.bats`.

### Task 6 — Fence snapshot (T-snapshot) and skip-list removal
- ACTION: CREATE `tests/helpers/fence-snapshot.sh` (executable, `set -euo pipefail`): for each `prompts/*.md` in `LC_ALL=C` sorted order print `<file name><TAB><tokens>`, where the tokens are, for every line starting with three or more backticks at column 0, in file order, `<run length>` followed by `:<info string>` when text follows the backticks (trim trailing whitespace; replace spaces in the info string with `_`). A prompt with no fence prints the name and an empty second field. Takes the prompts dir as `$1`.
- ACTION: CREATE `tests/fixtures/prompt-fences.tsv` by running the helper on the branch after task 1.
- ACTION `tests/commands/structure.bats`: remove `local skip=…` and the `case "$skip"` line from `#454: fences pair by length in every prompt`. Add `@test "v4: fence structure matches the snapshot"`: run the helper, `diff -u` against the fixture, on difference print the diff and the line `update with: tests/helpers/fence-snapshot.sh prompts > tests/fixtures/prompt-fences.tsv`, and fail. A helper failure fails the test with its own message (do not compare empty output).
- GOTCHA: awk must be POSIX (CI is ubuntu mawk/gawk; goko gawk). No line numbers in the fixture, so prose edits do not churn it.
- VALIDATE (goko): `bats tests/commands/structure.bats`; then the four mutations of section 4 (fence length, inserted pair, prose-only edit, new prompt) give red, red, green, red; restore after each with `git checkout -- prompts`.

### Task 7 — T-absent
- ACTION `tests/commands/structure.bats`: add `@test "v4: removed commands are absent"`: `git -C "$FRAMEWORK_DIR" grep -n -I -E 'prp-(landing|demo|pitch|competitor|intent|flow|prompt-eng|voice-ux|integration)([^a-z-]|$)|prp-mkt|prp-bot|claude-code-(marketing|bot)' -- . ':!CHANGELOG.md' ':!changelog.d' ':!.prp-output' ':!scripts/install.sh' ':!tests'` must print nothing; plus the nine `prompts/<n>.md` do not exist. Print the hits on failure.
- GOTCHA: `git grep` exits 1 on no match and >1 on error; treat only exit 1 with empty output as pass. If the test runs where `.git` is absent, fall back to `grep -rn` over the same paths.
- VALIDATE (goko): `bats tests/commands/structure.bats -f 'v4:'`.

### Task 8 — Docs
- ACTION: remove the marketing/bot command lists, namespaces and directory rows from `README.md` (lines 168-179, 253-254; fix the counts on line 24 from `adapters.yml`; reword lines 3 and 11 to development workflows), `CLAUDE.md` (85-86, 110-120, 159-160, line 5), `docs/USER-GUIDE.md` (62 references: delete the sections, fix tables of contents and counts), `docs/quickstart/claude-code.md`, `docs/SCRIPTS-REFERENCE.md:61-62`, `templates/claude-md-section.md:14`, `adapters/claude-code-plugin/marketplace.json:3`.
- GOTCHA: `README.md` `**Latest release:**` line stays `v3.0.6` (`tests/helpers/release-versions.bash`). If `marketplace.json` or `CLAUDE.md` text is generated or pinned by a test, change its source and the pin together.
- VALIDATE: T-absent passes; `grep -n -i -E 'marketing|bot commands' README.md CLAUDE.md` shows only agent-related lines.

### Task 9 — Changelog fragment and full run
- ACTION: CREATE `changelog.d/457.md` with `### Removed` and one entry: the nine commands, the `/prp-mkt:` and `/prp-bot:` namespaces, what the installer removes on upgrade, and that this is a breaking change for 4.0.0. No other line starts with `#`.
- VALIDATE (goko): `bats -r tests` and `python3 scripts/ci/verify-bats-name-reconciliation.py` both exit 0; `python3 scripts/changelog-assemble.py 4.0.0 --dry-run` exits 0.

## 14. Testing Strategy

| Test | File | Proves |
|---|---|---|
| `v4: removed commands are absent` | structure.bats | AC1, AC5 |
| `v4: fence structure matches the snapshot` | structure.bats | AC4 |
| `#454: fences pair by length in every prompt` (no skip list) | structure.bats | AC3 |
| three upgrade tests | install-sandbox.bats | AC2 |
| parity count tests | parity.bats | adapters match `adapters.yml` |

Edge cases: symlinked tool target (must not delete inside the framework checkout); user's own skill dir kept; removal failure reported; prompt without fences; info string with spaces.

## 15. Docs Impact

User-facing: yes. Pages: `README.md`, `CLAUDE.md`, `docs/USER-GUIDE.md`, `docs/quickstart/claude-code.md`, `docs/SCRIPTS-REFERENCE.md`, `templates/claude-md-section.md` (task 8). This repo has no `packages/docs/` and no locale set. Other files under `docs/` were checked with `git grep` at 7842765 and have no reference.

## 16. Gate Compliance

Gate Compliance: N/A — checked: no web pages, no API routes, no schema or entities, no feature flags, no billing; the repo ships prompts, a generator and an installer. Applicable post-ship items: version bump (release PR at the end of the stack), fleet update of `~/repos/agents/prp-framework` on goko (gated deploy, นุด), branch cleanup.

## 17. Validation Commands

1. Static: `bash -n scripts/install.sh && bash -n tests/helpers/fence-snapshot.sh`
2. Unit: `bats tests/commands/structure.bats tests/adapters/parity.bats tests/install/install.bats tests/scripts/generate-adapters.bats`
3. Full suite: `bats -r tests && python3 scripts/ci/verify-bats-name-reconciliation.py && python3 scripts/generate-adapters.py --diff`
4. Database: none
5. Browser: none
6. Manual: in a temp dir, run the installer over a v3 layout (task 5 setup) and read the removal lines.

## 18. Confidence Score

7/10 — Patterns 2, Gotchas 1 (copy-mode and plugin layouts in `install.sh:445-680` not read line by line), Integration 2, Validation 1 (cannot run on the Mac), Testing 1.

## 19. Acceptance Criteria

AC1-AC6 of issue #457. Every new test has the mutation evidence of section 4 recorded in the PR body.

## 20. Completion Checklist

- [ ] Levels 1-3 pass on goko at the PR head; CI green at the same SHA
- [ ] Mutation results recorded
- [ ] PR body: plan path, Invariant + Verified by, size-exception section, list of install layouts checked

## 21. Risks

| Risk | L | I | Mitigation |
|---|---|---|---|
| Stale removal deletes through a symlink into the framework checkout | M | H | `[ -L ]` guard + e2e test with the default (symlink) install |
| A test pinned to command counts (30, 9) elsewhere | M | L | full `bats -r tests` on goko before push |
| Docs drift in `USER-GUIDE.md` (62 refs) | M | L | T-absent |
| Fleet agents still call `/prp-mkt:*` | L | L | Mac transcripts show zero uses; goko not measured — say so in the PR |

## 23. Threat model / Out of scope

Inputs: repository files only, controlled by maintainers; the installer's `PROJECT_DIR` is chosen by the person running it. Not defended: a project where `.codex/skills/prp-landing` is the user's own unrelated skill with the same name (it is removed; stated in the changelog), hosts without bash ≥ 4 for the installer beyond what it supports today.

## 24. Baseline

- `bats -r tests` at PR #455 head 7727775: CI run 51758014865 green. Main run 51760398231 at 7842765 was still in progress when this plan was written; re-read it before the first push.
- References at 7842765 (`git grep`): `scripts/install.sh` 12, `tests/adapters/parity.bats` 20+, `tests/e2e/install-sandbox.bats` 9, `tests/install/install.bats` 4 tests, `tests/scripts/generate-adapters.bats:597`, `README.md` 11, `docs/USER-GUIDE.md` 62, `docs/quickstart/claude-code.md` 14, `CLAUDE.md` 6, `docs/SCRIPTS-REFERENCE.md` 2, `templates/claude-md-section.md` 1; no core prompt references a removed command; 54 tracked adapter files.

## 25. PR stack

| PR | Scope | Est. counted lines | Depends on |
|---|---|---|---|
| 1 (this) | remove nine commands + installer upgrade path + snapshot test + docs | about 6,000 deleted (5,129 prompt lines), about 250 added | — |
| 2 | Antigravity workflows → skills; `$ARGUMENTS` → prose | to plan | 1 |
| 3 | merge duplicate commands | to plan | 1 |
| 4 | release 4.0.0 (`changelog-assemble.py`, README, plugin.json) | small | 1-3 |

Size exception: PR 1 is over 800 counted lines because it is one deletion that cannot be split without leaving `adapters.yml`, the adapters and the tests inconsistent between PRs. The orchestrator adds the `size-exception` label and section to the PR.
