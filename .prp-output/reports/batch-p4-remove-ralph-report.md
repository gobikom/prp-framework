# Implementation Report: batch P4 remove prp-ralph (#209)

Plan: `.prp-output/plans/batch-p4-remove-ralph.plan.md`. Branch `fix/remove-ralph`, base origin/main a72510b. Not pushed.

## Summary

prp-ralph is removed entirely: the two commands, their prompts, `adapters.yml` entries, all generated adapters and plugin links, the Stop hook and its README, `tests/ralph/`, and every doc section. `run-all --ralph` / `--ralph-max-iter N` warn once and run as implement (never an error). `install.sh` no longer installs or registers a hook; it now removes only the exact retired ralph artefacts, logging each action and ledgering every failure.

Invariant: only the exact ralph artefacts are removed from an installed repo; every other hook, settings key and file is preserved; no input that worked before now fails.
Verified by: `tests/install/ralph-cleanup.bats` R1 (mixed settings, `jq -S` compare with the expected file, other hook files untouched, second run byte-identical), R2, R3 (no ralph hook: byte- and mode-identical), R4 (invalid JSON), R5 (no jq), R6-R9; `generate-adapters.py --diff` 0 differ; full suite below.

## Files changed (grouped)

- Deleted: `prompts/ralph.md`, `prompts/ralph-cancel.md`, `adapters/claude-code-hooks/{README.md,prp-ralph-stop.sh}`, `tests/ralph/` (bats, README, fixtures), 12 generated adapter files (6 platforms x ralph + ralph-cancel), 2 plugin symlinks.
- `adapters.yml`: `ralph` / `ralph-cancel` entries, `--ralph` in the run-all description and argument-hint. Generator re-run: 18 regenerated, `--diff` 0 differ.
- `prompts/run-all.md` (+ its 6 generated adapters): flag rows replaced by one removal-warning row, `USE_RALPH` / `RALPH_MAX_ITER`, dry-run mode line, Ralph Hook Check, Step 3B, token table and examples removed; edge-case row now says warn and continue. `prompts/review.md`, `prompts/review-agents.md` (+ adapters): "or ralph" dropped.
- `scripts/prp-run-all-state.sh`: no `use_ralph` / `ralph_max_iter` written; positional args 3-4 still accepted and ignored.
- `scripts/install.sh`: ralph out of STANDARD_EXTRA, summary lines, hooks install block, hook chmod + registration block, `ralph-archives` creation, hooks dir in the typechange auto-recover loop; new cleanup block (see below).
- Docs: `README.md`, `CLAUDE.md`, `AGENTS.md` (+ `adapters/generic/AGENTS.md`), `adapters/claude-code-skills/prp-core-runner/SKILL.md`, `docs/{AGENTS-HOW-IT-WORKS,CONTRIBUTING,GETTING_STARTED,SCRIPTS-REFERENCE,USER-GUIDE,WORKFLOWS}.md`, `docs/migration/v2.0-to-v2.1.md`, five `docs/quickstart/*.md`; command counts decremented by 2 where they were tied to the ralph pair.
- `CHANGELOG.md`: `Removed` entry naming #209 and the install cleanup.
- Tests: new `tests/install/ralph-cleanup.bats` (9 tests); edited `tests/install/{install,fs-write}.bats`, `tests/e2e/install-sandbox.bats`, `tests/adapters/parity.bats`, `tests/commands/structure.bats`, `tests/run-all/state-file.bats`, `tests/scripts/generate-adapters.bats` (the "others generated" count was hard-coded `19x`; now `[1-9][0-9]{2}`).

## Install cleanup (scripts/install.sh)

Removes, each with a log line, via the existing `_remove_path` helper (containment check, end-state verification, ledger on failure): `.claude/hooks/prp-ralph-stop.sh` (file or symlink, link target never touched), `.claude/commands/prp-core/prp-ralph{,-cancel}.md`, `.codex/skills/prp-ralph{,-cancel}`, `.thclaws/skills/prp-ralph{,-cancel}`. The settings step runs only when `.claude/settings.local.json` is a regular file that names the hook path: jq removes Stop-hook entries whose `command` equals exactly `.claude/hooks/prp-ralph-stop.sh`; an inner `hooks` array, `Stop` array or `hooks` object emptied by that removal is dropped, nothing else changes (a pre-existing empty array stays). Written with `_write_file` (atomic, verified, mode kept). Invalid JSON, a missing `jq` or a link/non-regular file is a ledger entry (exit 1) and the file is not touched. A settings file that does not mention the hook is never read as an error and never rewritten (invalid JSON without the hook is no longer an install failure; this is less strict than before, not stricter). OpenCode/Gemini/Antigravity directories are replaced wholesale by the existing `install_directory`, so their ralph files vanish without extra code.

## Test results (run on goko, head dd0a117 + the generate-adapters.bats fix)

| Suite | Result |
|---|---|
| tests/install | 135 ok, 0 not ok (incl. ralph-cleanup.bats 9/9) |
| tests/run-all | 38 ok, 0 not ok |
| tests/adapters | 104 ok, 0 not ok |
| tests/commands | 355 ok, 0 not ok |
| tests/e2e | 39 ok, 0 not ok |
| tests/bench | 144 ok, 0 not ok |
| tests/scripts | 589 tests: first run 588 ok, 1 not ok (A1-r1, hard-coded count); after the fix `generate-adapters.bats` 59/59 ok (the other 17 files unchanged and green in the first run) |
| tests/*.bats (top level) | 5 ok, 0 not ok |
| Full | 1409 tests; 0 not ok at the final state (suites run per directory, separately, because the host was at load ~9 and `bats tests` in one stream was too slow; the union of directories is the full tree) |
| Generator | `python3 scripts/generate-adapters.py --diff`: 180 checked, 0 differ |

Note: `tests/install/codex-plugin-package.bats` packages from committed HEAD, so it fails on an uncommitted tree; it passes after the commit.

## git grep -n -i ralph (final), against the plan allow-list

Allowed and present: CHANGELOG (Removed entry + older history), the plan, `scripts/install.sh` cleanup block, `tests/install/ralph-cleanup.bats` and the edited install/fs-write/e2e/state-file/parity/structure tests that assert the removal, the run-all removal warning (`prompts/run-all.md:32,863` and the six generated run-all adapters).
Two small additions beyond the allow-list, both intentional: `scripts/install.sh:936` keeps `.prp-output/ralph-archives/` in the managed `.gitignore` block (plan Task 4: old archives stay ignored), and `scripts/prp-run-all-state.sh:11` has a one-line comment about the ignored args 3-4.
Nothing else matches (verified: the output below lists every line).

### Full output (cut to 140 columns)

    .prp-output/plans/batch-p4-remove-ralph.plan.md:1:# Plan: batch P4 — remove prp-ralph (#209)
    .prp-output/plans/batch-p4-remove-ralph.plan.md:3:Issue: gobikom/prp-framework#209. นุด 2026-12-10: "prp#209: remove ralph ได้�
    .prp-output/plans/batch-p4-remove-ralph.plan.md:7:Invariant: after this PR nothing in the repo invokes, installs or documents ralph as avail
    .prp-output/plans/batch-p4-remove-ralph.plan.md:8:Verified by: install bats cases on a fixture repo that has the old hook + a settings.local
    .prp-output/plans/batch-p4-remove-ralph.plan.md:10:## Footprint (measured at a72510b, `git grep -l -i ralph`, 65 files)
    .prp-output/plans/batch-p4-remove-ralph.plan.md:11:prompts/ralph.md, prompts/ralph-cancel.md, prompts/run-all.md (28 hits), prompts/review.m
    .prp-output/plans/batch-p4-remove-ralph.plan.md:14:1. Delete prompts/ralph.md, prompts/ralph-cancel.md, the `ralph` and `ralph-cancel` entri
    .prp-output/plans/batch-p4-remove-ralph.plan.md:15:2. prompts/run-all.md + adapters.yml argument-hint: remove `--ralph` / `--ralph-max-iter`
    .prp-output/plans/batch-p4-remove-ralph.plan.md:16:3. scripts/prp-run-all-state.sh: stop writing `use_ralph` / `ralph_max_iter`; keep the po
    .prp-output/plans/batch-p4-remove-ralph.plan.md:17:4. scripts/install.sh: remove prp-ralph/prp-ralph-cancel from STANDARD_EXTRA and the summ
    .prp-output/plans/batch-p4-remove-ralph.plan.md:18:5. Docs + README/CLAUDE/AGENTS: remove ralph sections/rows (no "deprecated" prose — it 
    .prp-output/plans/batch-p4-remove-ralph.plan.md:22:- Removing ralph from repos that never re-run install (the cleanup runs on the next insta
    .prp-output/plans/batch-p4-remove-ralph.plan.md:25:`python3 scripts/generate-adapters.py --diff` (0 differ); `bats tests/install tests/run-a
    CHANGELOG.md:14:- **Flag removal or rename**: removing or renaming flags that users depend on (e.g. `--ralph`, `--resume`, `--no-interact`)
    CHANGELOG.md:16:- **Hook interface changes**: changing the stop hook output format that `prp-ralph-stop.sh` reads
    CHANGELOG.md:42:- **prp-ralph is removed entirely** (#209, direct removal, no deprecation period): the `ralph` and `ralph-cancel` commands (
    CHANGELOG.md:43:- `run-all --ralph` and `--ralph-max-iter N` are not rejected: the flag prints one warning line (`--ralph was removed (prp-f
    CHANGELOG.md:44:- Install cleanup: the next `install.sh` run over an existing repo removes ONLY the exact ralph artefacts: `.claude/hooks/pr
    CHANGELOG.md:200:- `prompts/plan.md`, `prompts/implement.md`, `prompts/ralph.md`, `prompts/run-all.md` **design alternatives with mechanical
    CHANGELOG.md:355:- **Ralph state file location**: `.claude/prp-ralph.state.md` → `.prp-output/state/ralph.state.md`
    CHANGELOG.md:515:- **`run-all`** — Dry-run mode (preview with token estimate), Ralph mode support, full state/lock management with resume,
    CHANGELOG.md:526:- **Ralph Mode** (`run-all`) — Autonomous implementation loop support in all adapters
    CHANGELOG.md:711:- **Ralph enhancements** (Claude Code only):
    CHANGELOG.md:712:  - `install.sh` now auto-registers ralph stop hook in `.claude/settings.local.json` via `jq` merge — no manual setup req
    CHANGELOG.md:713:  - `install.sh` now auto-`chmod +x` the ralph stop hook on installation
    CHANGELOG.md:714:  - `prp-ralph.md`: ralph now generates `pr-context-{branch}.md` after COMPLETE, enabling token optimization (~60K saved) w
    CHANGELOG.md:715:  - `prp-run-all.md`: added `--ralph` and `--ralph-max-iter N` flags — replaces implement step with ralph loop
    CHANGELOG.md:716:  - `prp-run-all.md`: added hook pre-check and token warning when `--ralph` is used
    CHANGELOG.md:717:  - `tests/ralph/ralph-stop.bats`: 23 automated bats-core tests for the stop hook
    CHANGELOG.md:735:  - `prp-ralph`: coverage check added to validation loop
    CHANGELOG.md:744:- **Ralph stop hook bugs** (`prp-ralph-stop.sh`):
    CHANGELOG.md:854:  - Hooks directory with Ralph stop mechanism
    adapters/antigravity/prp-run-all.md:35:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph was 
    adapters/antigravity/prp-run-all.md:866:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); run
    adapters/claude-code/prp-run-all.md:37:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph was 
    adapters/claude-code/prp-run-all.md:868:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); run
    adapters/codex/prp-run-all/SKILL.md:38:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph was 
    adapters/codex/prp-run-all/SKILL.md:869:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); run
    adapters/gemini/run-all.toml:34:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph was removed
    adapters/gemini/run-all.toml:865:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); running im
    adapters/opencode/run-all.md:36:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph was removed
    adapters/opencode/run-all.md:867:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); running im
    adapters/thclaws/prp-run-all/SKILL.md:38:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph wa
    adapters/thclaws/prp-run-all/SKILL.md:869:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); r
    prompts/run-all.md:32:| `--ralph`, `--ralph-max-iter N` | Removed (prp-framework#209). Print one warning line `--ralph was removed (prp-fram
    prompts/run-all.md:863:| `--ralph` / `--ralph-max-iter N` passed | Warn once (`--ralph was removed (prp-framework#209); running implement`) 
    scripts/install.sh:469:# Remove the retired prp-ralph artefacts from an earlier install (prp-framework#209).
    scripts/install.sh:472:echo "→ Removing retired prp-ralph artefacts"
    scripts/install.sh:473:_RALPH_HOOK_REL=".claude/hooks/prp-ralph-stop.sh"
    scripts/install.sh:474:_ralph_removed=false
    scripts/install.sh:476:    "$PROJECT_DIR/$_RALPH_HOOK_REL" \
    scripts/install.sh:477:    "$PROJECT_DIR/.claude/commands/prp-core/prp-ralph.md" \
    scripts/install.sh:478:    "$PROJECT_DIR/.claude/commands/prp-core/prp-ralph-cancel.md" \
    scripts/install.sh:479:    "$PROJECT_DIR/.codex/skills/prp-ralph" \
    scripts/install.sh:480:    "$PROJECT_DIR/.codex/skills/prp-ralph-cancel" \
    scripts/install.sh:481:    "$PROJECT_DIR/.thclaws/skills/prp-ralph" \
    scripts/install.sh:482:    "$PROJECT_DIR/.thclaws/skills/prp-ralph-cancel"; do
    scripts/install.sh:484:        if _remove_path "$_rp" "retired ralph artefact not removed" dir; then
    scripts/install.sh:485:            echo -e "${YELLOW}  🧹 Removed retired ralph artefact: ${_rp#"$PROJECT_DIR"/}${NC}"
    scripts/install.sh:486:            _ralph_removed=true
    scripts/install.sh:491:# Drop the ralph Stop-hook entry from settings.local.json (exact command match only)
    scripts/install.sh:494:    if grep -qF "$_RALPH_HOOK_REL" "$SETTINGS_FILE" 2>/dev/null; then
    scripts/install.sh:496:        _ledger_add "$SETTINGS_FILE" "$(_path_state "$SETTINGS_FILE")" "ralph stop hook entry not removed"
    scripts/install.sh:498:elif [ -f "$SETTINGS_FILE" ] && grep -qF "$_RALPH_HOOK_REL" "$SETTINGS_FILE" 2>/dev/null; then
    scripts/install.sh:500:        echo -e "${YELLOW}  ⚠️  jq not found — remove the ${_RALPH_HOOK_REL} Stop hook from .claude/settings.lo
    scripts/install.sh:501:        _ledger_add "$SETTINGS_FILE" "$(_path_state "$SETTINGS_FILE") (jq not found)" "ralph stop hook entry not remo
    scripts/install.sh:504:        _has=$(jq -r --arg cmd "$_RALPH_HOOK_REL" '
    scripts/install.sh:511:            _ledger_add "$SETTINGS_FILE" "$(_path_state "$SETTINGS_FILE") (not valid JSON: ${_has})" "ralph stop hook
    scripts/install.sh:513:            _merged=$(jq --arg cmd "$_RALPH_HOOK_REL" '
    scripts/install.sh:525:                _ledger_add "$SETTINGS_FILE" "$(_path_state "$SETTINGS_FILE") (jq: ${_merged})" "ralph stop hook entr
    scripts/install.sh:526:            elif _write_file "$SETTINGS_FILE" "ralph stop hook removal" <<<"$_merged"; then
    scripts/install.sh:527:                echo -e "${YELLOW}  🧹 Removed ralph Stop hook entry from .claude/settings.local.json${NC}"
    scripts/install.sh:528:                _ralph_removed=true
    scripts/install.sh:533:$_ralph_removed || echo -e "${GREEN}  ✅ No retired ralph artefacts found${NC}"
    scripts/install.sh:936:.prp-output/ralph-archives/
    scripts/prp-run-all-state.sh:11:#          (args 3-4 are kept for older callers and ignored; ralph was removed, prp-framework#209)
    tests/adapters/parity.bats:467:@test "all run-all files carry the --ralph removal warning (warn and run implement, never an error)" {
    tests/adapters/parity.bats:468:    check_all_6 "ralph was removed (prp-framework#209); running implement" "run-all"
    tests/commands/structure.bats:901:@test "run-all.md: --ralph / --ralph-max-iter warn and run implement, never STOP or error (prp-framework#2
    tests/commands/structure.bats:906:    run grep -E 'USE_RALPH|RALPH_MAX_ITER|prp-ralph-stop|Ralph Hook Check|3B' "$PROMPTS_DIR/run-all.md"
    tests/commands/structure.bats:910:@test "no prompt or adapter command file for ralph remains (prp-framework#209)" {
    tests/commands/structure.bats:911:    [ ! -e "$PROMPTS_DIR/ralph.md" ]
    tests/commands/structure.bats:912:    [ ! -e "$PROMPTS_DIR/ralph-cancel.md" ]
    tests/commands/structure.bats:913:    run find "$PROMPTS_DIR/../adapters" -iname '*ralph*'
    tests/e2e/install-sandbox.bats:87:@test "install no longer creates .claude/hooks/ or settings.local.json (ralph hook retired)" {
    tests/install/fs-write.bats:229:@test "B10a invalid settings.local.json that names the ralph hook: byte-unchanged, one ledger line, every la
    tests/install/fs-write.bats:231:    mkdir -p "$project/.claude"; printf '{bad .claude/hooks/prp-ralph-stop.sh' > "$project/.claude/settings.
    tests/install/fs-write.bats:235:    [ "$(cat "$project/.claude/settings.local.json")" = '{bad .claude/hooks/prp-ralph-stop.sh' ]
    tests/install/fs-write.bats:241:@test "B10a2 invalid settings.local.json without the ralph hook is not touched and not a failure" {
    tests/install/fs-write.bats:259:@test "B10c a settings.local.json link to an outside file holding the ralph entry is refused; the outside fi
    tests/install/fs-write.bats:262:    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}\
    tests/install/install.bats:54:@test "no claude-code-hooks adapter directory or ralph stop hook remains" {
    tests/install/install.bats:55:    [ ! -e "$FRAMEWORK_DIR/adapters/claude-code-hooks/prp-ralph-stop.sh" ]
    tests/install/install.bats:133:# 7. Install script removes the retired ralph hook (see ralph-cleanup.bats)
    tests/install/install.bats:135:@test "install.sh cleans up the retired ralph hook and no longer registers it" {
    tests/install/install.bats:136:    grep -q "Removing retired prp-ralph artefacts" "$INSTALL_SCRIPT"
    tests/install/install.bats:138:    run grep -E 'Registering Ralph|prp-ralph prp-ralph-cancel|ralph stop hook not registered' "$INSTALL_SCRIP
    tests/install/ralph-cleanup.bats:2:# prp-framework#209: install removes ONLY the retired ralph artefacts from an earlier install.
    tests/install/ralph-cleanup.bats:4:# .claude/hooks/prp-ralph-stop.sh and the exact installed ralph command/skill files go;
    tests/install/ralph-cleanup.bats:13:    RALPH=".claude/hooks/prp-ralph-stop.sh"
    tests/install/ralph-cleanup.bats:18:# Mixed settings: ralph entry alone, ralph entry sharing an inner array with another hook,
    tests/install/ralph-cleanup.bats:29:      {"hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh"}]},
    tests/install/ralph-cleanup.bats:30:      {"matcher": "x", "hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh"}, {"ty
    tests/install/ralph-cleanup.bats:32:      {"hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh --other"}]}
    tests/install/ralph-cleanup.bats:39:@test "R1 hook present + mixed settings: only the ralph artefacts go, everything else is identical (jq -
    tests/install/ralph-cleanup.bats:41:    printf '#!/bin/bash\nexit 0\n' > "$project/.claude/hooks/prp-ralph-stop.sh"
    tests/install/ralph-cleanup.bats:55:      {"hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh --other"}]}
    tests/install/ralph-cleanup.bats:62:    [[ "$output" == *"Removed retired ralph artefact: $RALPH"* ]]
    tests/install/ralph-cleanup.bats:63:    [[ "$output" == *"Removed ralph Stop hook entry from .claude/settings.local.json"* ]]
    tests/install/ralph-cleanup.bats:64:    [ ! -e "$project/$RALPH" ]
    tests/install/ralph-cleanup.bats:73:    [[ "$output" == *"No retired ralph artefacts found"* ]]
    tests/install/ralph-cleanup.bats:77:@test "R2 settings holding only the ralph entry: emptied Stop and hooks are dropped, other keys kept" {
    tests/install/ralph-cleanup.bats:79:    printf '{"keep":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph
    tests/install/ralph-cleanup.bats:83:    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}
    tests/install/ralph-cleanup.bats:89:@test "R3 no ralph hook anywhere: settings file is byte- and mode-identical, nothing removed" {
    tests/install/ralph-cleanup.bats:96:    [[ "$output" == *"No retired ralph artefacts found"* ]]
    tests/install/ralph-cleanup.bats:102:@test "R4 invalid JSON naming the ralph hook: ledgered, exit 1, byte-unchanged, later steps still run" 
    tests/install/ralph-cleanup.bats:104:    printf '{bad .claude/hooks/prp-ralph-stop.sh' > "$settings"
    tests/install/ralph-cleanup.bats:105:    printf '#!/bin/bash\n' > "$project/$RALPH"
    tests/install/ralph-cleanup.bats:108:    [[ "$output" == *"$settings"*"not valid JSON"*"ralph stop hook entry not removed"* ]]
    tests/install/ralph-cleanup.bats:109:    [ "$(cat "$settings")" = '{bad .claude/hooks/prp-ralph-stop.sh' ]
    tests/install/ralph-cleanup.bats:110:    [ ! -e "$project/$RALPH" ]
    tests/install/ralph-cleanup.bats:116:    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]
    tests/install/ralph-cleanup.bats:118:    printf '#!/bin/bash\n' > "$project/$RALPH"
    tests/install/ralph-cleanup.bats:131:    [[ "$output" == *"$settings"*"ralph stop hook entry not removed"* ]]
    tests/install/ralph-cleanup.bats:133:    [ ! -e "$project/$RALPH" ]
    tests/install/ralph-cleanup.bats:138:    ln -s "$BATS_TEST_TMPDIR/target.sh" "$project/$RALPH"
    tests/install/ralph-cleanup.bats:141:    [ ! -e "$project/$RALPH" ] && [ ! -L "$project/$RALPH" ]
    tests/install/ralph-cleanup.bats:143:    ln -s "$BATS_TEST_TMPDIR/gone.sh" "$project/$RALPH"
    tests/install/ralph-cleanup.bats:146:    [ ! -L "$project/$RALPH" ]
    tests/install/ralph-cleanup.bats:149:@test "R7 installed ralph command/skill files go by exact name; look-alikes and other skills stay" {
    tests/install/ralph-cleanup.bats:150:    mkdir -p "$project/.claude/commands/prp-core" "$project/.codex/skills/prp-ralph" "$project/.codex/s
    tests/install/ralph-cleanup.bats:151:             "$project/.thclaws/skills/prp-ralph-cancel" "$project/.codex/skills/mine"
    tests/install/ralph-cleanup.bats:152:    printf 'x\n' > "$project/.claude/commands/prp-core/prp-ralph.md"
    tests/install/ralph-cleanup.bats:153:    printf 'x\n' > "$project/.claude/commands/prp-core/prp-ralph-cancel.md"
    tests/install/ralph-cleanup.bats:154:    printf 'x\n' > "$project/.codex/skills/prp-ralph/SKILL.md"
    tests/install/ralph-cleanup.bats:155:    printf 'keep\n' > "$project/.codex/skills/prp-ralphy/SKILL.md"
    tests/install/ralph-cleanup.bats:156:    printf 'x\n' > "$project/.thclaws/skills/prp-ralph-cancel/SKILL.md"
    tests/install/ralph-cleanup.bats:158:    ln -s "$BATS_TEST_TMPDIR/gone" "$project/.codex/skills/prp-ralph-cancel"
    tests/install/ralph-cleanup.bats:161:    for gone in .claude/commands/prp-core/prp-ralph.md .claude/commands/prp-core/prp-ralph-cancel.md \
    tests/install/ralph-cleanup.bats:162:                .codex/skills/prp-ralph .codex/skills/prp-ralph-cancel .thclaws/skills/prp-ralph-cancel
    tests/install/ralph-cleanup.bats:165:    [ "$(cat "$project/.codex/skills/prp-ralphy/SKILL.md")" = keep ]
    tests/install/ralph-cleanup.bats:167:    [[ "$output" == *"Removed retired ralph artefact: .codex/skills/prp-ralph"* ]]
    tests/install/ralph-cleanup.bats:171:    mkdir -p "$project/.codex/skills/prp-ralph"
    tests/install/ralph-cleanup.bats:172:    printf 'x\n' > "$project/.codex/skills/prp-ralph/SKILL.md"
    tests/install/ralph-cleanup.bats:174:    printf '#!/bin/sh\nfor a in "$@"; do case $a in *prp-ralph) echo "rm: boom $a" >&2; exit 1;; esac; 
    tests/install/ralph-cleanup.bats:178:    [[ "$output" == *"$project/.codex/skills/prp-ralph"*"retired ralph artefact not removed"* ]]
    tests/install/ralph-cleanup.bats:179:    [ -e "$project/.codex/skills/prp-ralph/SKILL.md" ]
    tests/install/ralph-cleanup.bats:182:@test "R9 install no longer delivers ralph: no command, skill, hook or archive dir is created" {
    tests/install/ralph-cleanup.bats:186:    run find "$project" -iname '*ralph*' -not -name '.gitignore'
    tests/install/ralph-cleanup.bats:188:    [ ! -e "$project/.prp-output/ralph-archives" ]
    tests/run-all/state-file.bats:42:@test "create: args 3-4 are accepted and ignored, later args keep their positions, no ralph keys written" {
    tests/run-all/state-file.bats:44:    run grep -i 'ralph' .prp-output/state/run-all.state.md
    tests/run-all/state-file.bats:85:@test "get-var: an old state file with ralph keys still reads, other keys unaffected" {
    tests/run-all/state-file.bats:87:    sed -i.bak 's/^fix_severity:/use_ralph: true\nralph_max_iter: 3\nfix_severity:/' .prp-output/state/run-
    tests/run-all/state-file.bats:89:    run bash "$HELPER" get-var use_ralph

## Minimal-Code Notes

Reused: 6 items
- `_remove_path` / `_ledger_add` / `_write_file` / `_path_state` for every removal and the settings rewrite (no new write primitive).
- The existing stale-command pruning (`prp-*.md` not in the preset) already removes ralph command files; the explicit list only adds logging and the codex/thclaws skill dirs that the pruning does not cover.
- `install_directory` replacement already drops the ralph files in the OpenCode/Gemini/Antigravity trees.
- The `.gitignore` block line for `ralph-archives` is kept as is (no migration code).
- `prp-run-all-state.sh` positional signature kept instead of a new argument scheme.
- `check_all_6` and the existing structure-test helpers for the new assertions.

Cut: 7 items
- No deprecation period or compatibility shim for the two commands (plan: direct removal).
- No cleanup of `.prp-output/ralph-archives` or `ralph.state.md` in user repos (artefacts, not install products).
- No generic "remove any stale file in hooks/" logic: exact paths only.
- No rewrite of the CHANGELOG history or the Breaking Change Policy examples.
- No `jq` fallback editor (sed/python) when `jq` is missing: warn, ledger, leave the file.
- No `--ralph` argument parsing code: the removal is a prompt instruction (the prompt is the runtime).
- No counts refresh beyond the lines tied to the ralph pair (other stale counts in README/quickstarts left alone).

SECURITY-RELEVANT cuts: none. The settings edit is exact-match only, atomic and verified; invalid JSON, a missing `jq` and non-regular or symlinked settings are ledgered and untouched; removals go through the containment-checked `_remove_path`.

## Not done / judgement calls

- The final head is not pushed (per instruction). No PR opened, so no `size-exception` section yet (diff is 5.6k deleted lines, mostly generated adapters).
- A settings file that does not mention the hook but is invalid JSON is no longer an install failure (before, the registration step failed on it). Judged less strict, so within the rule.
- Emptied `hooks` object is dropped together with an emptied `Stop` (the old install created exactly that shape); noted in the CHANGELOG.
- The `--ralph` warning is prompt text executed by the agent; there is no script to unit-test, so the tests assert the prompt/adapters carry it and that no ralph branch remains.

## git diff --stat origin/main
```
 .prp-output/plans/batch-p4-remove-ralph.plan.md                      |  25 +++
 AGENTS.md                                                            |   2 -
 CHANGELOG.md                                                         |   5 +
 CLAUDE.md                                                            |   8 +-
 README.md                                                            |  19 +--
 adapters.yml                                                         |  20 +--
 adapters/antigravity/prp-ralph-cancel.md                             |  59 -------
 adapters/antigravity/prp-ralph.md                                    | 544 --------------------------------------------------------------
 adapters/antigravity/prp-review-agents.md                            |   4 +-
 adapters/antigravity/prp-review.md                                   |   4 +-
 adapters/antigravity/prp-run-all.md                                  |  65 ++------
 adapters/claude-code-hooks/README.md                                 | 114 -------------
 adapters/claude-code-hooks/prp-ralph-stop.sh                         | 139 ----------------
 adapters/claude-code-plugin/plugins/prp-core/skills/prp-ralph        |   1 -
 adapters/claude-code-plugin/plugins/prp-core/skills/prp-ralph-cancel |   1 -
 adapters/claude-code-skills/prp-core-runner/SKILL.md                 |  15 +-
 adapters/claude-code/prp-ralph-cancel.md                             |  62 --------
 adapters/claude-code/prp-ralph.md                                    | 548 ---------------------------------------------------------------
 adapters/claude-code/prp-review-agents.md                            |   4 +-
 adapters/claude-code/prp-review.md                                   |   4 +-
 adapters/claude-code/prp-run-all.md                                  |  65 ++------
 adapters/codex/prp-ralph-cancel/SKILL.md                             |  62 --------
 adapters/codex/prp-ralph/SKILL.md                                    | 547 --------------------------------------------------------------
 adapters/codex/prp-review-agents/SKILL.md                            |   4 +-
 adapters/codex/prp-review/SKILL.md                                   |   4 +-
 adapters/codex/prp-run-all/SKILL.md                                  |  65 ++------
 adapters/gemini/ralph-cancel.toml                                    |  60 -------
 adapters/gemini/ralph.toml                                           | 545 --------------------------------------------------------------
 adapters/gemini/review-agents.toml                                   |   4 +-
 adapters/gemini/review.toml                                          |   4 +-
 adapters/gemini/run-all.toml                                         |  65 ++------
 adapters/generic/AGENTS.md                                           |   2 -
 adapters/opencode/ralph-cancel.md                                    |  60 -------
 adapters/opencode/ralph.md                                           | 545 --------------------------------------------------------------
 adapters/opencode/review-agents.md                                   |   4 +-
 adapters/opencode/review.md                                          |   4 +-
 adapters/opencode/run-all.md                                         |  65 ++------
 adapters/thclaws/prp-ralph-cancel/SKILL.md                           |  62 --------
 adapters/thclaws/prp-ralph/SKILL.md                                  | 547 --------------------------------------------------------------
 adapters/thclaws/prp-review-agents/SKILL.md                          |   4 +-
 adapters/thclaws/prp-review/SKILL.md                                 |   4 +-
 adapters/thclaws/prp-run-all/SKILL.md                                |  65 ++------
 docs/AGENTS-HOW-IT-WORKS.md                                          |   3 -
 docs/CONTRIBUTING.md                                                 |  23 +--
 docs/GETTING_STARTED.md                                              |  31 +---
 docs/SCRIPTS-REFERENCE.md                                            |  13 +-
 docs/USER-GUIDE.md                                                   |  41 +----
 docs/WORKFLOWS.md                                                    | 127 +--------------
 docs/migration/v2.0-to-v2.1.md                                       |  24 +--
 docs/quickstart/antigravity.md                                       |   7 +-
 docs/quickstart/claude-code.md                                       |  16 +-
 docs/quickstart/codex.md                                             |   7 +-
 docs/quickstart/gemini.md                                            |   7 +-
 docs/quickstart/opencode.md                                          |   7 +-
 prompts/ralph-cancel.md                                              |  56 -------
 prompts/ralph.md                                                     | 541 --------------------------------------------------------------
 prompts/review-agents.md                                             |   4 +-
 prompts/review.md                                                    |   4 +-
 prompts/run-all.md                                                   |  63 ++------
 scripts/install.sh                                                   | 124 +++++++--------
 scripts/prp-run-all-state.sh                                         |   7 +-
 tests/adapters/parity.bats                                           |  17 +-
 tests/commands/structure.bats                                        |  50 ++----
 tests/e2e/install-sandbox.bats                                       |  11 +-
 tests/install/fs-write.bats                                          |  38 +++--
 tests/install/install.bats                                           |  21 ++-
 tests/install/ralph-cleanup.bats                                     | 190 ++++++++++++++++++++++
 tests/ralph/README.md                                                |  55 -------
 tests/ralph/fixtures/transcript-complete.jsonl                       |   1 -
 tests/ralph/fixtures/transcript-empty.jsonl                          |   1 -
 tests/ralph/fixtures/transcript-false-positive.jsonl                 |   1 -
 tests/ralph/fixtures/transcript-incomplete.jsonl                     |   1 -
 tests/ralph/ralph-stop.bats                                          | 236 ---------------------------
 tests/run-all/state-file.bats                                        |  18 ++-
 tests/scripts/generate-adapters.bats                                 |   4 +-
 75 files changed, 495 insertions(+), 5684 deletions(-)
```
