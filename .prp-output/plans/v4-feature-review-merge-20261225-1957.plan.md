---
status: complete
runner: python3 + bats
mode: full
---

# v4.0.0 (3/n): merge `feature-review-agents` into `feature-review`

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## 1. Summary

Two commands review a package: `feature-review` (one session, sequential) and `feature-review-agents`
(parallel sub-agents). This PR leaves one command, `feature-review`: parallel agents by default,
`--single` (or no Agent tool) for the sequential mode. `feature-review-agents` is removed everywhere,
and `install.sh` removes its installed files on upgrade. 21 → 20 commands.

Owner decision 2026-12-25: merge this pair now; the `review` / `review-agents` pair is separate work
after 4.0.0 and is **not touched here**.

Base `origin/main` `9dd2e9f`. Branch `feat/v4-merge-review`. Worktree `~/Documents/GitHub/prp-framework-v4c`.

## 2. User Story

As a developer, I want one feature-review command that picks the best mode available, so that I do
not have to choose between two near-identical commands.

## 3. Problem / Solution

- Problem: two prompts (598 and 618 lines) share Phase 1, Phase 2 and the report shape; each points at the other.
- Solution: `prompts/feature-review.md` becomes the multi-agent prompt plus a sequential mode; `prompts/feature-review-agents.md` and its 5 generated adapter files are deleted.

Testable: `adapters.yml` has no `feature-review-agents` key; no file named `*feature-review-agents*` under `prompts/` or `adapters/`; the new prompt documents `--single`, `--quick`, `--focus`; an upgrade removes the old installed files.

## 4. Invariant

Not a gate/parser change; no Design-first section. Design alternatives: not applicable (single design below).

APPROACH_CHOSEN: start from the current `prompts/feature-review-agents.md` (the richer flow), save it as `prompts/feature-review.md`, and add the sequential mode into it.
ALTERNATIVES_REJECTED: keep both bodies behind a switch (largest prompt, duplicated Phase 1-2); alias `feature-review-agents` → `feature-review` (keeps the name alive; the owner chose removal).

## 6. Metadata

- Type: REFACTOR (breaking: a command name is removed) · Complexity: MEDIUM · Tasks: 7
- Type Check: `python3 -m py_compile scripts/generate-adapters.py` (unchanged file; goko only)
- Lint: `bash -n scripts/install.sh`
- Test: `bats -r tests` (GitHub CI) · Build: `python3 scripts/generate-adapters.py` (goko; the Mac has Python 3.9 and no bats)
- Tier: normal — prompt content, command list, installer cleanup by exact name

## 7. UX

```
BEFORE  feature-review <path> [--focus …]                      (sequential)
        feature-review-agents <path> [--focus …] [--quick]     (parallel agents)
AFTER   feature-review <path> [--focus …] [--quick] [--single] (parallel by default;
                                                                --single or no Agent tool = sequential)
```

## 8. Mandatory Reading

- P0: `prompts/feature-review-agents.md` (all), `prompts/feature-review.md` (all), `adapters.yml` 155-171
- P0: `scripts/install.sh` 355-370, 653-672 (`_remove_old_target`), 728-790, 1285-1295
- P1: `tests/adapters/parity.bats` 30-80, `tests/commands/structure.bats` 1130-1150 and the `v4:` tests, `tests/helpers/fence-snapshot.sh`, `tests/fixtures/prompt-fences.tsv`, `tests/e2e/install-sandbox.bats` (the `upgrade …` tests)
- P1: `docs/migration/v3.0-to-v4.0.md`, `changelog.d/v4-agents-skills.md` (format to mirror)

## 9. Patterns to Mirror

- Exact-name upgrade removal with a link guard: `_remove_v4_layout` and `_remove_old_target` in `scripts/install.sh` (added by #459).
- Upgrade tests with an empty HOME: `tests/e2e/install-sandbox.bats` ("upgrade removes stale v3 targets").
- Changelog fragment: `changelog.d/v4-agents-skills.md`.

## 10. Files to Change

| File | Action | Why |
|---|---|---|
| `prompts/feature-review.md` | REPLACE with the merged prompt | one command |
| `prompts/feature-review-agents.md` | DELETE | merged |
| `adapters.yml` | UPDATE: delete the `feature-review-agents` stanza; `feature-review` description, argument-hint, `description-overrides` | command list |
| `adapters/*/…feature-review-agents…` (5 files) | DELETE (`git rm`) | generated |
| `adapters/*/…feature-review…` (5 files) | REGENERATE on Linux (not on the Mac) | generated |
| `scripts/install.sh` | UPDATE: `STANDARD_EXTRA` (362), summary line (~1292), upgrade removal | installer |
| `tests/adapters/parity.bats` | UPDATE 45-75 (title constant, per-adapter checks) and any count that assumed both | tests |
| `tests/fixtures/prompt-fences.tsv` | UPDATE: drop the `feature-review-agents.md` row, new `feature-review.md` row | fence snapshot |
| `tests/commands/structure.bats` | UPDATE 1144 if the `{architecture style}` template block moves or goes; add the absence test | tests |
| `tests/e2e/install-sandbox.bats` | ADD upgrade tests | tests |
| other tests naming `feature-review-agents` | UPDATE (find with grep; 13 hits in `tests/`) | tests |
| `CLAUDE.md` 96-97, 195; `README.md`; `docs/USER-GUIDE.md`, `docs/AGENTS-HOW-IT-WORKS.md`, `docs/GETTING_STARTED.md`, `docs/CONTRIBUTING.md`, `docs/quickstart/*.md` | UPDATE | docs |
| `docs/migration/v3.0-to-v4.0.md` | ADD section | migration |
| `changelog.d/v4-feature-review-merge.md` | CREATE | changelog |

Records that stay as they are: `CHANGELOG.md`, `docs/migration/v2.*`.

## 11. Integration Points

- `adapters.yml` `commands:` drives every adapter and the parity counts (`yml_cmd_count`, `yml_core_count`).
- `scripts/install.sh:362` preset list drives which Claude Code command files are installed.
- The Claude Code plugin skill name `prp-core:prp-feature-review-agents` disappears with the adapter file.

## 12. NOT Building

- Nothing for `review`, `review-agents`, `review-fix`, `run-all` or any gate script.
- No alias for the old name. No version bump, no `CHANGELOG.md` fold (PR 4/n).
- No change to the agents in `adapters/claude-code-agents/`.

## 13. Tasks

### Task 1 — merged prompt
- Write `prompts/feature-review.md` from `prompts/feature-review-agents.md`, then `git rm prompts/feature-review-agents.md`.
- Title line: `# Feature & Code Review` (the old single-pass title).
- Mission: say that it spawns parallel agents by default and runs sequentially with `--single` or when no Agent tool exists. Remove the paragraph "This command differs from `{TOOL}:feature-review`…" but keep its three bullets as the benefits of the default mode.
- Phase 1.1 table: add `--single` | "Run every analysis pass in this session, one after another (no sub-agents)". Keep `--focus` values and `--quick`.
- Phase 3: keep the agent blocks. Replace the sentence that sends the reader to `{TOOL}:feature-review` with: when `--single` is set, do not spawn; go to 3.4.
- 3.4 becomes "Sequential mode (`--single`, or no Agent tool)": for each agent block selected by `--focus` / `--quick`, carry out that block's instructions yourself in this session, in the listed order, writing the same output sections; then continue with Phase 4. When it was chosen because the Agent tool is missing, print one line saying so. No reference to another command.
- Port from the old single-pass prompt what the multi-agent prompt lacks and is mode-independent: effort estimate and ROI ordering (old 4.2, 4.3) into Phase 4; keep the block that `tests/commands/structure.bats:1144` checks (`{architecture style}` in one fenced block) if it exists in the old prompt's context template, or update that test to the merged prompt's real template.
- Report title: `# Feature & Code Review: {PACKAGE_NAME}` with a line naming the mode used (agents or sequential). Keep ONE report path; use the path the multi-agent prompt uses today unless it differs from `CLAUDE.md:195`, in which case keep the `CLAUDE.md` one and say which in the report.
- GOTCHA: every code fence must stay paired (the fence snapshot test fails otherwise). Use the Write/Edit tools, not sed.
- VALIDATE: `! grep -n 'feature-review-agents' prompts/*.md` and `bash tests/helpers/fence-snapshot.sh` if it runs under bash 3.2 (it did in PR-1); read its usage first.

### Task 2 — `adapters.yml`
- Delete the `feature-review-agents` stanza. `feature-review`: argument-hint `"<package-path> [--focus code|product|perf|security|a11y|deps|obs|all] [--quick] [--single]"` (take the focus list from the merged prompt, do not invent values); descriptions say parallel agents by default, `--single` for one session; carry over the `description-overrides` only if still needed.
- VALIDATE: `! grep -n 'feature-review-agents' adapters.yml`

### Task 3 — generated files
- `git rm` the 5 `feature-review-agents` adapter files (claude-code, codex, opencode, gemini, thclaws). Do NOT hand-edit the 5 `feature-review` adapter files and do NOT run the generator on the Mac: the orchestrator regenerates on Linux.

### Task 4 — `install.sh`
- Line 362: drop `prp-feature-review-agents`. Summary line (~1292): drop it from the list.
- Upgrade removal, in the style of `_remove_v4_layout` and using `_remove_old_target` (read how it guards linked parents and what it prints): remove, by exact name only, `.claude/commands/prp-core/prp-feature-review-agents.md`, `.agents/skills/prp-feature-review-agents` (dir), `.codex/skills/prp-feature-review-agents` (dir), `.thclaws/skills/prp-feature-review-agents` (dir), `.opencode/commands/prp/feature-review-agents.md`, `.gemini/commands/prp/feature-review-agents.toml`, with the reason text `merged into feature-review in v4.0.0`.
- GOTCHA: in a link install, `.claude/commands/prp-core` and the per-tool directories are links into the framework; the guard must keep such targets (their files vanish with the framework update anyway). Check what a copy-mode install does to the whole directory first: if `install_directory` replaces the directory, the stale file is already gone and the removal is a no-op there.
- VALIDATE: `bash -n scripts/install.sh`

### Task 5 — tests
- `parity.bats`: one title constant for `feature-review` (`Feature & Code Review`), checks point at the `feature-review` files in all five adapters; keep the `review-agents` checks unchanged; fix test names that mention the removed command.
- `prompt-fences.tsv`: regenerate the two rows with `tests/helpers/fence-snapshot.sh` (read the helper for the exact command); if it cannot run here, say so and leave the rows for the orchestrator.
- `structure.bats`: add `feature-review-agents` to the existing "removed commands are absent" style check if its mechanism fits (read it; the migration guide and CHANGELOG are excluded there), else add a small test: no `prompts/feature-review-agents.md`, no adapter file with that name, no `adapters.yml` key.
- New prompt tests (structure or parity): the merged prompt contains `--single`, `--quick`, a "Sequential mode" heading, and no `{TOOL}:feature-review` self-reference.
- `install-sandbox.bats` (empty HOME): (a) copy-install upgrade: pre-create the six old targets as real files/dirs → all gone after `install.sh`; (b) a user's own `.agents/skills/my-skill` survives; (c) fresh install has `feature-review` and no `feature-review-agents` in `.claude/commands/prp-core` and `.agents/skills`.
- Fix every other `feature-review-agents` hit in `tests/` (grep), and any hard-coded command count (search `21` near "commands" in tests and docs).
- VALIDATE: `bash -n` on each changed `.bats` file (the PR-2 implementer rewrote `@test` headers to functions for this check); `grep -rn 'feature-review-agents' tests` shows only the absence/upgrade tests.

### Task 6 — docs
- Replace the two-command descriptions with the one command and its flags in the files listed in section 10; counts 21 → 20 where a count is stated.
- `docs/migration/v3.0-to-v4.0.md`: section "`feature-review-agents` merged into `feature-review`": old → new invocation table (`feature-review-agents X` → `feature-review X`; old `feature-review X` → `feature-review X --single`), and what `install.sh` removes.
- `changelog.d/v4-feature-review-merge.md`: BREAKING entry, same headings as `changelog.d/v4-agents-skills.md`.
- VALIDATE: `grep -rn 'feature-review-agents' README.md CLAUDE.md AGENTS.md docs templates | grep -v 'docs/migration/'` is empty.

### Task 7 — commits and report
- Commit in groups (prompt+config+deleted adapters, installer, tests, docs); set the plan `status: complete` in the last commit. Do not push.

## 14. Testing Strategy

Parity and structure tests cover the prompt and command list; the e2e sandbox covers install and upgrade; the fence snapshot covers prompt structure; "generated adapters are idempotent" covers regeneration. Edge cases: linked `.claude/commands/prp-core`; user skill beside the removed one; `--single` together with `--quick`.

## 15. Docs Impact

Listed in section 10 and Task 6. No `packages/docs/`, no locales.

## 16. Gate Compliance

Tooling repo: no web pages, API routes, schema, flags or billing (none exist here). new_feature → tests and docs in the same PR; a major release needs a migration guide entry (Task 6). post_ship → version bump and changelog fold in PR 4/n. Review: fast-ship for the v4 stack by owner order 2026-12-25 (GitHub CI green at the head, then the owner merges).

## 17. Validation Commands

1. Static: `bash -n scripts/install.sh`
2. Unit: `bats tests/adapters/parity.bats tests/commands/structure.bats tests/e2e/install-sandbox.bats` (Linux)
3. Full: `bats -r tests` (GitHub CI on the PR)
4. Database: not applicable · 5. Browser: not applicable
6. Manual: `python3 scripts/generate-adapters.py --diff` reports no change after regeneration (Linux)

## 18. Confidence

Patterns 2 + Gotchas 1 + Integration 2 + Validation 1 + Testing 2 = 8/10.

## 19. Acceptance Criteria

- AC1 no `feature-review-agents` prompt, adapter file or `adapters.yml` key.
- AC2 merged prompt documents `--focus`, `--quick`, `--single`, has a sequential mode and no reference to a second feature-review command.
- AC3 fresh install has no `feature-review-agents`; a copy-install upgrade removes the six old targets and keeps user files.
- AC4 docs and migration guide updated; changelog fragment present.
- AC5 `review`, `review-agents` files unchanged apart from regeneration no-ops (`git diff origin/main -- prompts/review.md prompts/review-agents.md` empty).
- AC6 GitHub CI green at the PR head. New tests cover each new installer branch and the new prompt flags.

## 20. Completion Checklist

- [ ] static - [ ] unit - [ ] full suite (CI) - [ ] manual

## 21. Risks

| Risk | Mitigation |
|---|---|
| A test or doc still names the removed command | greps in Tasks 5-6; CI |
| Fleet agents call `/prp-core:prp-feature-review-agents` | named in the migration guide; search of fleet rules is the orchestrator's follow-up |
| Merged prompt loses single-pass detail | Task 1 ports effort/ROI; sequential mode reuses the agent blocks |

## 23. Threat model / Out of scope

Inputs are repo files changed by PR, and the user's own project tree when `install.sh` runs. Removal is by exact name and never through a linked parent. Not defended: a tree changed by another process during install; macOS BSD userland for the e2e sandbox (pre-existing `chmod --` failure).

## 24. Baseline

`origin/main` `9dd2e9f`: GitHub CI run 51780344349 was in progress when this plan was written (PR head `f346ffa` had run 51773130781 green). References measured with `grep -rn feature-review-agents`: tests 13 (parity 45-74, `prompt-fences.tsv:6`), scripts 2 (`install.sh` 362, 1292), `CLAUDE.md` 1, docs 35 (10 files), prompts 0 outside the two prompts themselves, `adapters.yml` 163.

## Assumptions

- `--single` is the flag name. Old `feature-review` users get the sequential behaviour only with `--single` (default changes to agents); the migration guide states it.
