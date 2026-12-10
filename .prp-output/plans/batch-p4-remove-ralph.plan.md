# Plan: batch P4 — remove prp-ralph (#209)

Issue: gobikom/prp-framework#209. นุด 2026-12-10: "prp#209: remove ralph ได้เลย" — skip the deprecate PR, remove directly.
Base: origin/main a72510b. Tier forecast: normal (installer + prompts; no gate logic). Size: over 800 counted (generated adapters) → `size-exception` label + `## Size exception` section.
Runner: bats (`bats tests/<dir>`), generator `python3 scripts/generate-adapters.py` (+ `--diff` must report 0 differ).

Invariant: after this PR nothing in the repo invokes, installs or documents ralph as available, and an install over an existing repo removes ONLY the ralph artefacts (the exact hook file `.claude/hooks/prp-ralph-stop.sh`, the exact Stop-hook entry whose command is `.claude/hooks/prp-ralph-stop.sh`, and the exact installed ralph command/skill files) — every other hook, settings key and file is byte-preserved. No gate changes; `run-all --ralph` is not rejected (it warns and proceeds as implement), so no input that worked before now fails.
Verified by: install bats cases on a fixture repo that has the old hook + a settings.local.json with the ralph Stop entry AND another Stop hook + unrelated keys (after install: ralph entry gone, other entries/keys identical via jq -S compare, hook file gone, other files in .claude/hooks untouched); `git grep -i ralph` allow-list check (only CHANGELOG, this plan, the install cleanup code + its tests, and the run-all deprecation warning); `generate-adapters.py --diff` 0 differ; full `bats tests` green.

## Footprint (measured at a72510b, `git grep -l -i ralph`, 65 files)
prompts/ralph.md, prompts/ralph-cancel.md, prompts/run-all.md (28 hits), prompts/review.md:12,35, prompts/review-agents.md:12,46; adapters.yml:215-228 (+ run-all argument-hint :261); 6 platform adapter dirs × 5 files + claude-code-skills + generic; adapters/claude-code-hooks/{README.md,prp-ralph-stop.sh}; scripts/install.sh:362,475-536,668,942,1075-1084; scripts/prp-run-all-state.sh:10,56-57,73-74; tests/ralph/ (README, fixtures, ralph-stop.bats); tests/adapters/parity.bats (10), tests/commands/structure.bats (9), tests/e2e/install-sandbox.bats (4), tests/install/{install,fs-write}.bats (7), tests/run-all/state-file.bats (5); docs: quickstart (5), migration, WORKFLOWS, USER-GUIDE, SCRIPTS-REFERENCE, GETTING_STARTED, CONTRIBUTING, AGENTS-HOW-IT-WORKS; README.md, CLAUDE.md, AGENTS.md.

## Tasks
1. Delete prompts/ralph.md, prompts/ralph-cancel.md, the `ralph` and `ralph-cancel` entries in adapters.yml, tests/ralph/, and the TRACKED files in adapters/claude-code-hooks/ (README.md, prp-ralph-stop.sh) — `git rm` only; untracked files in that dir on other hosts must survive. Regenerate adapters; `--diff` 0 differ.
2. prompts/run-all.md + adapters.yml argument-hint: remove `--ralph` / `--ralph-max-iter` documentation and branches. If either flag is passed, print one warning line ("--ralph was removed (prp-framework#209); running implement") and continue as implement — never an error. prompts/review.md / review-agents.md: drop the "or ralph" mentions.
3. scripts/prp-run-all-state.sh: stop writing `use_ralph` / `ralph_max_iter`; keep the positional signature accepting (and ignoring) args 3-4 so existing callers and old state files keep working (readers ignore the old keys). Update tests/run-all/state-file.bats.
4. scripts/install.sh: remove prp-ralph/prp-ralph-cancel from STANDARD_EXTRA and the summary lines; remove the hook chmod + registration block (475-536); stop creating `ralph-archives` (keep the existing .gitignore line so old archives stay ignored). ADD a cleanup step (logged per action, never silent, failures go to the existing ledger like the other writes): remove `$PROJECT_DIR/.claude/hooks/prp-ralph-stop.sh` if present; with jq, remove from `.claude/settings.local.json` only Stop-hook entries whose command equals `.claude/hooks/prp-ralph-stop.sh` (drop an emptied inner hooks array / Stop array, leave everything else identical); invalid JSON or no jq → warn + ledger, do not touch the file; remove previously installed ralph command/skill files by exact name (find how install.sh lays out commands/skills per platform and whether it already prunes stale files — reuse that mechanism if it exists). Tests in tests/install for: hook present + mixed settings, no hook, invalid JSON, no jq.
5. Docs + README/CLAUDE/AGENTS: remove ralph sections/rows (no "deprecated" prose — it is gone); CHANGELOG `Removed` entry naming #209 and the install cleanup. Update parity/structure/e2e bats counts.

## NOT building
- A deprecation period (นุด chose direct removal).
- Removing ralph from repos that never re-run install (the cleanup runs on the next install; soul-install-all/prp install covers the fleet).

## Validation
`python3 scripts/generate-adapters.py --diff` (0 differ); `bats tests/install tests/run-all tests/adapters tests/commands`; full `bats tests` (slow, ~25 min — run in background); `git grep -n -i ralph` reviewed against the allow-list above.

## #374 R1 fixes

Invariant (reworded, replaces the "byte-preserved" wording above): when the ralph Stop entry IS removed, jq rewrites `.claude/settings.local.json`, so every other hook, key and file is preserved SEMANTICALLY (compare with `jq -S`), not byte for byte; when nothing ralph-related is present the file is untouched byte for byte. The retired hook script is deleted only when no settings entry points at it any more. No input that worked before now fails: a `.claude/hooks` linked outside the project is a warning, not an exit 1.
Verified by: `tests/install/ralph-cleanup.bats` R1-R16 and `tests/install/sync-hooks.bats` S1-S3.

| Finding | Fix | Test |
|---|---|---|
| C1 `sync.sh` synced the deleted `adapters/claude-code-hooks` (rm -rf of the user's `.claude/hooks/`, then cp from a missing source, set -e abort) | Hooks block removed from `scripts/sync.sh`; the user's `.claude/hooks` is never touched. No other ralph/hooks remnant in sync.sh. | sync-hooks.bats S1 (custom.sh survives, exit 0, later steps run), S2 (retired hook and hooks symlink left alone), S3 (every adapters/ path in sync.sh exists) |
| I1 stale docs/comments | `docs/SCRIPTS-REFERENCE.md` (auto-recovery line, per-file symlink line, target row, jq note, sync targets, sync "register hooks", cleanup paragraph), `docs/quickstart/claude-code.md:20` (Thai kept), `scripts/install.sh` comments (allow-link-dir list, `install_files_into_dir`, auto-recover) | `git grep "claude-code-hooks\|\.claude/hooks"` outside CHANGELOG/plan/tests/cleanup code: no installation claim left |
| I2 order: hook deleted before the settings edit | Settings step first; hook deleted only if the entry was removed or there is no reference. Could not edit (no jq, invalid JSON, link/non-regular, unreadable, path named but no exact `.command ==` match with the hook present): hook KEPT, ONE ledger entry "ralph stop hook entry not removed; retired hook <path> kept" with the reason | R4, R5 (updated: hook kept, one ledger line), R11 (`_has=no` partial match; with no hook file it is a warning only), R13 (settings link), R10 (no reference: hook removed) |
| I3 `.claude/hooks` symlinked outside the project failed `_contained` (exit 1 every run) | Warning "skipped: .claude/hooks resolves outside the project (shared dir) — retired ralph hook not removed", no ledger entry, exit 0 | R14 |
| Low: "No retired ralph artefacts found" even when a removal failed | Separate found/failed flags; found-but-failed prints "found but not all removed" | R8 (updated), R3, R1 second run |
| Low: unreadable settings (`grep` exit 2) silent | Treated as could-not-edit: ledger, hook kept | R12 |
| Low: dangling `.claude/hooks/README.md` link | Removed only if a symlink whose target is exactly `$FRAMEWORK_DIR/adapters/claude-code-hooks/README.md` (or its realpath) | R15 |
| Low: jq collapse of pre-existing empty containers | Checked: the filter only runs when a ralph entry exists, so `.hooks.Stop` / `.hooks` are dropped only when the filter itself emptied them; behaviour unchanged, now pinned | R16 |
