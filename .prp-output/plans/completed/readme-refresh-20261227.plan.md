---
status: in-progress
runner: bats
mode: fast-track
---

# README refresh and correct command names

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

The README (371 lines) and docs name Claude Code commands as `/prp-core:plan`. The installed
commands are `/prp-core:prp-plan` (`adapters.yml` `tool_command_template: "/prp-core:prp-{cmd}"`),
so a reader who copies them gets "unknown command". The README also advertises things that no
longer exist. This PR shortens the README to about 120 lines, corrects the names everywhere in
the live docs, and adds a test that keeps them correct. Docs and test only.

## Metadata

- Type: ENHANCEMENT (docs). Complexity: LOW. Mode: fast-track
- Runner: bats 1.13.0. Type check, lint, build: none in this repo for Markdown
- Test: `bats tests/scripts/docs-commands.bats tests/scripts/release-versions.bats`
- Tier: normal — docs and one test, no gate, policy or parser behaviour changes
- Estimate: about 600 counted lines, mostly README deletions and one-token replacements

## Files to Change

| File | Action | What |
|------|--------|------|
| `README.md` | UPDATE (rewrite) | about 120 lines, see Task 2 |
| `docs/USER-GUIDE.md`, `docs/GETTING_STARTED.md`, `docs/WORKFLOWS.md`, `docs/AGENTS-HOW-IT-WORKS.md`, `docs/CONTRIBUTING.md`, `docs/quickstart/*.md` | UPDATE | names and dead claims, Tasks 1 and 3 |
| `tests/scripts/docs-commands.bats` | CREATE | Task 4 |

Integration points: CI runs every `tests/**/*.bats`; no registration needed.

## Tasks

### Task 1: correct the Claude Code names

In `README.md`, `docs/*.md` and `docs/quickstart/*.md`, not in `docs/migration/` or `CHANGELOG.md` (history):

- `/prp-core:<name>` becomes `/prp-core:prp-<name>` for the 20 names: cleanup commit debug design done
  feature-review implement issue-fix issue-investigate plan pr prd project-context qa review
  review-agents review-fix rollback run-all verify. Already-prefixed names stay as they are.
- `docs/AGENTS-HOW-IT-WORKS.md:311`: `/prp-core:prp-core-run-all` becomes `/prp-core:prp-run-all`.
- Placeholders: `/prp-core:command`, `/prp-core:cmd` and `/prp-core:{command}` become
  `/prp-core:prp-<command>`. In the same way use `$prp-<command>` and `/prp:<command>` for the
  `$prp-cmd`, `$prp-command`, `/prp:cmd` and `/prp:command` placeholders, and `prp-<command>` in the
  Antigravity table.
- GOTCHA: a bare `/prp-core:` used as the namespace is correct; keep it.
- GOTCHA: links and anchors. If a heading containing a command name changes, its GitHub anchor
  changes too; search for links to it (`grep -n '](#' <file>`) and update them.

VALIDATE: the bats test from Task 4.

### Task 2: rewrite README.md (110 to 140 lines, English)

Sections in this order:

1. Title, one-paragraph description, then the line
   `**Latest release:** v4.2.1 — see [CHANGELOG](CHANGELOG.md)`, kept exactly and exactly once
   (`tests/helpers/release-versions.bash` parses it).
2. What it is: the plan → implement → review → fix loop; 20 commands generated from `prompts/` for
   5 adapters (Claude Code, Codex, OpenCode, Gemini CLI, thClaws); Antigravity reads the Codex
   skills; Kimi and others use the hand-written `adapters/generic/AGENTS.md`; 16 Claude Code agents.
3. Install: submodule and local clone, each followed by `cd .prp && ./scripts/install.sh && cd ..`.
   Say when to choose each. One line on permissions linking to
   `docs/USER-GUIDE.md#permissions--unattended-mode-claude-code`.
4. How to call a command: a table with one row per tool. Claude Code `/prp-core:prp-plan`; Codex
   `$prp-plan`; OpenCode and Gemini CLI `/prp:plan`; Antigravity `prp-plan`; thClaws: read
   `adapters.yml` for its form; others natural language.
5. Commands: one table of all 20 with a one-line purpose each, grouped Build / Review / Debug /
   Automate. `review` is a deprecated alias for `review-agents --single`.
6. Typical use: at most 8 Claude Code examples (plan, implement, review-agents, review-fix,
   `run-all --issue 87 --merge`, cleanup).
7. Artifacts: `.prp-output/` with `prds/ designs/ plans/ reports/ reviews/`, one line each.
8. Update: submodule or clone `cd .prp && git pull --rebase origin main && ./scripts/install.sh && cd ..`;
   hard copy uses `./scripts/sync.sh`. Link to `docs/SCRIPTS-REFERENCE.md` and `docs/migration/`.
9. Documentation links, Contributing in one line (edit `prompts/`, run
   `python3 scripts/generate-adapters.py`), Attribution, License (keep both copyright lines), Issues link.

Remove: template install, Discussions link, the `~99K tokens` claim, `--interrogate` lines, the
Static-only bullet, the Architecture tree, the feature-map section. GOTCHA: before removing the
feature-map section confirm `docs/USER-GUIDE.md` or `docs/WORKFLOWS.md` explains `.prp-verify/feature-map.yaml`
(schema path, `--init`, `--sync`, forced verify on `run-all --merge`); move the text to the
USER-GUIDE verify section when it does not. The same goes for the divergent-branches
troubleshooting: keep it in `docs/GETTING_STARTED.md` if it is not already in a doc. State the
`git reset --hard` there with a note that it discards local commits in `.prp`.

VALIDATE: `wc -l README.md`; every relative link resolves.

### Task 3: remove dead claims from docs

- `docs/GETTING_STARTED.md`: delete "Method 3: Template Repository"; `submodule v2.0.0` becomes
  `submodule or local clone`; delete the Discussions line.
- `docs/CONTRIBUTING.md:397`: Questions points to GitHub Issues.
- PRD artifact names `{name}-prd-agents-{TIMESTAMP}.md` become `{name}-prd-claude-code-{TIMESTAMP}.md` in
  `docs/USER-GUIDE.md:100`, `docs/GETTING_STARTED.md:202`, `docs/WORKFLOWS.md:32,843`. Confirm against
  `adapters/claude-code/prp-prd.md` first, and check the neighbouring rows for other tools the same way.
- Leave the retired-interrogate note in `docs/USER-GUIDE.md:461`: the flags are still accepted.

VALIDATE: `grep -rnE 'template gobikom|/discussions|99K|prd-agents' README.md docs --include='*.md'` prints
nothing outside `docs/migration/`.

### Task 4: `tests/scripts/docs-commands.bats`

A helper function in the file takes a root directory and reports every bad reference as
`file: reference`, returning 1 when there is one. It scans `README.md`, `docs/*.md` and
`docs/quickstart/*.md`.

| Reference | Good when |
|-----------|-----------|
| `/prp-core:X` | X is empty, `*`, `prp-<…`, or `adapters/claude-code/X.md` exists |
| `/prp:X` | X is empty, `*`, `<…`, or `adapters/opencode/X.md` and `adapters/gemini/X.toml` exist |
| `$prp-X` | X is empty, `*`, `<…`, or `adapters/codex/prp-X/` exists |

Tests: (1) the repository passes; (2) a copy with `/prp-core:plan` added fails and names it;
(3) the same for `/prp:nope` and `$prp-nope`; (4) placeholders and bare namespaces pass; (5) a missing
README or an empty docs directory fails, so an empty scan cannot pass.
Style: `setup()` as in `tests/scripts/release-versions.bats`; plain ASCII `@test "name" {` lines;
works in bash 3.2 and with BSD and GNU grep. Every assertion must be able to fail (no bare `[[ ]]`
followed by another command under bash 3.2; put `|| return 1` where needed).

VALIDATE: `bats tests/scripts/docs-commands.bats`.

## Validation Commands

1. Static: `git diff --check origin/main`
2. Unit: `bats tests/scripts/docs-commands.bats tests/scripts/release-versions.bats`
3. Full suite: CI on the PR head
4. Database: N/A. 5. Browser: N/A
6. Manual: `grep -rnE '/prp-core:[a-z]' README.md docs/*.md docs/quickstart/*.md | grep -v '/prp-core:prp-'` prints nothing

macOS has no bats; run level 2 on goko or rely on CI.

## Acceptance Criteria

- AC1: every command the live docs name exists in its adapter (the new test passes)
- AC2: the test fails when a wrong name is planted
- AC3: README is 110 to 140 lines and has none of the dead claims listed in Task 2
- AC4: `release-versions.bats` still passes
- AC5: every relative link in README and docs resolves
- AC6: no change under `prompts/`, `adapters/`, `scripts/`, `.github/`, `docs/migration/`

## Docs Impact

This PR is the docs change.

## Gate Compliance

N/A — checked: no web pages, no API routes, no schema or entities, no flags or billing, no
generated adapters, no workflow change. Only Markdown and one bats file.

## Threat model / Out of scope

The test reads repository files that a PR author controls; it executes none of them. Out of scope:
merging duplicated docs, translating docs, checking flags, and `docs/migration/` or `CHANGELOG.md`
history.

## Baseline

`origin/main` `753b28e` (4.2.1). References to correct, counted today: README 42 to 84 occurrences by
pattern, USER-GUIDE 105, claude-code quickstart 31, WORKFLOWS 22, GETTING_STARTED 7, and 2
placeholders in each other quickstart. No test reads `README.md` except `release-versions.bats`.

## Confidence Score

9/10 (Patterns 2, Gotchas 2, Integration 2, Validation 1, Testing 2)
