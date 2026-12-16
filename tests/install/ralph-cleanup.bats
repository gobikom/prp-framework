#!/usr/bin/env bats
# prp-framework#209: install removes ONLY the retired ralph artefacts from an earlier install.
# Invariant: the exact hook file, the exact Stop-hook entries whose command is
# .claude/hooks/prp-ralph-stop.sh and the exact installed ralph command/skill files go;
# every other hook, settings key and file is preserved (jq -S compare below).
# prp-framework#391: while .claude/settings.local.json or .claude/settings.json still names
# prp-ralph-stop.sh (any case, any JSON position) the script is kept and each mention is printed on
# stderr; the exit status is never higher than before (R17-R32).

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    project="$BATS_TEST_TMPDIR/project"
    mkdir -p "$project/.claude/hooks" "$BATS_TEST_TMPDIR/home"
    export HOME="$BATS_TEST_TMPDIR/home"
    settings="$project/.claude/settings.local.json"
    RALPH=".claude/hooks/prp-ralph-stop.sh"
}

install_prp() { bash "$framework/scripts/install.sh" "$project" --minimal --no-inject "$@"; }
# stderr only (bats `run` merges the streams): the warnings must be on stderr
install_stderr() { bash "$framework/scripts/install.sh" "$project" --minimal --no-inject 2>&1 >/dev/null; }
hook_entry() { printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":%s}]}]}}\n' "$1"; }
W="still names prp-ralph-stop.sh:"

# Mixed settings: ralph entry alone, ralph entry sharing an inner array with another hook,
# a pre-existing empty inner array, a look-alike command, and unrelated keys.
write_mixed_settings() {
    cat > "$settings" <<'JSON'
{
  "permissions": {"allow": ["Bash(ls)"], "deny": []},
  "env": {"A": "1"},
  "hooks": {
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "pre.sh"}]}],
    "Stop": [
      {"hooks": [{"type": "command", "command": "keep-stop.sh"}]},
      {"hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh"}]},
      {"matcher": "x", "hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh"}, {"type": "command", "command": "also-keep.sh"}]},
      {"hooks": []},
      {"hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh --other"}]}
    ]
  }
}
JSON
}

@test "R1 hook present + mixed settings: only the exact ralph entries go, the look-alike keeps the hook (jq -S)" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '#!/bin/bash\nexit 0\n' > "$project/.claude/hooks/prp-ralph-stop.sh"
    printf '#!/bin/bash\necho mine\n' > "$project/.claude/hooks/my-hook.sh"
    printf 'notes\n' > "$project/.claude/hooks/README.md"
    write_mixed_settings
    cat > "$BATS_TEST_TMPDIR/expected.json" <<'JSON'
{
  "permissions": {"allow": ["Bash(ls)"], "deny": []},
  "env": {"A": "1"},
  "hooks": {
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "pre.sh"}]}],
    "Stop": [
      {"hooks": [{"type": "command", "command": "keep-stop.sh"}]},
      {"matcher": "x", "hooks": [{"type": "command", "command": "also-keep.sh"}]},
      {"hooks": []},
      {"hooks": [{"type": "command", "command": ".claude/hooks/prp-ralph-stop.sh --other"}]}
    ]
  }
}
JSON
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" != *"Removed retired ralph artefact: $RALPH"* ]]
    [[ "$output" == *"Removed ralph Stop hook entry from .claude/settings.local.json"* ]]
    # the look-alike entry still names the script: warned (path + value) and the script is KEPT
    [[ "$output" == *"$W .claude/settings.local.json: [\"hooks\",\"Stop\",3,\"hooks\",0,\"command\"] = \".claude/hooks/prp-ralph-stop.sh --other\""* ]]
    [[ "$output" != *"❌"* ]]
    [ -f "$project/$RALPH" ]
    [ "$(cat "$project/.claude/hooks/my-hook.sh")" = $'#!/bin/bash\necho mine' ]
    [ "$(cat "$project/.claude/hooks/README.md")" = notes ]
    diff <(jq -S . "$settings") <(jq -S . "$BATS_TEST_TMPDIR/expected.json")
    [ -z "$(find "$project" -name '.prp-tmp.*' 2>/dev/null)" ]
    # second run: nothing left to do, nothing rewritten
    cp "$settings" "$BATS_TEST_TMPDIR/after1.json"
    run install_prp
    [ "$status" -eq 0 ]
    # the look-alike entry still names the path: warned about, left alone, nothing ledgered
    [[ "$output" == *"$W .claude/settings.local.json: [\"hooks\",\"Stop\",3,"* ]]
    [ -f "$project/$RALPH" ]
    [[ "$output" != *"❌"* ]]
    cmp "$settings" "$BATS_TEST_TMPDIR/after1.json"
}

@test "R2 settings holding only the ralph entry: emptied Stop and hooks are dropped, other keys kept" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '{"keep":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}\n' > "$settings"
    run install_prp
    [ "$status" -eq 0 ]
    diff <(jq -S . "$settings") <(printf '{"keep":true}\n' | jq -S .)
    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}],"PreToolUse":[{"hooks":[]}]}}\n' > "$settings"
    run install_prp
    [ "$status" -eq 0 ]
    diff <(jq -S . "$settings") <(printf '{"hooks":{"PreToolUse":[{"hooks":[]}]}}\n' | jq -S .)
}

@test "R3 no ralph hook anywhere: settings file is byte- and mode-identical, nothing removed" {
    printf '{"keep":true,"hooks":{"Stop":[],"Other":[{"hooks":[]}]}}\n' > "$settings"
    chmod 640 "$settings"
    cp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    printf 'x\n' > "$project/.claude/hooks/my-hook.sh"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"No retired ralph artefacts found"* ]]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    [ "$(stat -c %a "$settings")" = 640 ]
    [ "$(cat "$project/.claude/hooks/my-hook.sh")" = x ]
}

@test "R4 invalid JSON naming the ralph hook: ledgered once, exit 1, settings byte-unchanged, hook file KEPT, later steps still run" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '{bad .claude/hooks/prp-ralph-stop.sh' > "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 1 ]
    [[ "$output" == *"$settings"*"not valid JSON"*"ralph stop hook entry not removed; retired hook $RALPH kept"* ]]
    [ "$(cat "$settings")" = '{bad .claude/hooks/prp-ralph-stop.sh' ]
    [ -f "$project/$RALPH" ]
    [[ "$output" != *"No retired ralph artefacts found"* ]]
    [ "$(grep -c 'ralph stop hook entry not removed' <<<"$output")" -eq 1 ]
    [ -f "$project/.gitignore" ]
    [[ "$output" == *"Installed preset"* ]]
}

@test "R5 no jq: warned and ledgered once, settings file untouched, the hook file is KEPT" {
    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}\n' > "$settings"
    cp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    local nojq="$BATS_TEST_TMPDIR/nojq" d f bashbin
    mkdir -p "$nojq"
    for d in /usr/bin /bin; do
        for f in "$d"/*; do
            [ "$(basename "$f")" = jq ] && continue
            [ -e "$nojq/$(basename "$f")" ] || ln -s "$f" "$nojq/$(basename "$f")"
        done
    done
    bashbin=$(command -v bash)
    PATH="$nojq" run "$bashbin" "$framework/scripts/install.sh" "$project" --minimal --no-inject
    [ "$status" -eq 1 ]
    [[ "$output" == *"jq not found"* ]]
    [[ "$output" == *"$settings"*"ralph stop hook entry not removed; retired hook $RALPH kept"* ]]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    [ -f "$project/$RALPH" ]
    [ "$(grep -c 'ralph stop hook entry not removed' <<<"$output")" -eq 1 ]
}

@test "R6 a symlinked hook is unlinked without touching its target; a dangling one too" {
    printf 'target\n' > "$BATS_TEST_TMPDIR/target.sh"
    ln -s "$BATS_TEST_TMPDIR/target.sh" "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$project/$RALPH" ] && [ ! -L "$project/$RALPH" ]
    [ "$(cat "$BATS_TEST_TMPDIR/target.sh")" = target ]
    ln -s "$BATS_TEST_TMPDIR/gone.sh" "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -L "$project/$RALPH" ]
}

@test "R7 installed ralph command/skill files go by exact name; look-alikes and other skills stay" {
    mkdir -p "$project/.claude/commands/prp-core" "$project/.codex/skills/prp-ralph" "$project/.codex/skills/prp-ralphy" \
             "$project/.thclaws/skills/prp-ralph-cancel" "$project/.codex/skills/mine"
    printf 'x\n' > "$project/.claude/commands/prp-core/prp-ralph.md"
    printf 'x\n' > "$project/.claude/commands/prp-core/prp-ralph-cancel.md"
    printf 'x\n' > "$project/.codex/skills/prp-ralph/SKILL.md"
    printf 'keep\n' > "$project/.codex/skills/prp-ralphy/SKILL.md"
    printf 'x\n' > "$project/.thclaws/skills/prp-ralph-cancel/SKILL.md"
    printf 'keep\n' > "$project/.codex/skills/mine/SKILL.md"
    ln -s "$BATS_TEST_TMPDIR/gone" "$project/.codex/skills/prp-ralph-cancel"
    run install_prp
    [ "$status" -eq 0 ]
    for gone in .claude/commands/prp-core/prp-ralph.md .claude/commands/prp-core/prp-ralph-cancel.md \
                .codex/skills/prp-ralph .codex/skills/prp-ralph-cancel .thclaws/skills/prp-ralph-cancel; do
        [ ! -e "$project/$gone" ] && [ ! -L "$project/$gone" ] || { echo "still there: $gone" >&2; return 1; }
    done
    [ "$(cat "$project/.codex/skills/prp-ralphy/SKILL.md")" = keep ]
    [ "$(cat "$project/.codex/skills/mine/SKILL.md")" = keep ]
    [[ "$output" == *"Removed retired ralph artefact: .codex/skills/prp-ralph"* ]]
}

@test "R8 a failed removal is a ledger entry, never silent" {
    mkdir -p "$project/.codex/skills/prp-ralph"
    printf 'x\n' > "$project/.codex/skills/prp-ralph/SKILL.md"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\nfor a in "$@"; do case $a in *prp-ralph) echo "rm: boom $a" >&2; exit 1;; esac; done\nexec %s "$@"\n' "$(command -v rm)" > "$BATS_TEST_TMPDIR/bin/rm"
    chmod +x "$BATS_TEST_TMPDIR/bin/rm"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    [ "$status" -eq 1 ]
    [[ "$output" == *"$project/.codex/skills/prp-ralph"*"retired ralph artefact not removed"* ]]
    [ -e "$project/.codex/skills/prp-ralph/SKILL.md" ]
    # found but failed: never reported as "none found"
    [[ "$output" != *"No retired ralph artefacts found"* ]]
    [[ "$output" == *"found but not all removed"* ]]
}

@test "R9 install no longer delivers ralph: no command, skill, hook or archive dir is created" {
    rmdir "$project/.claude/hooks"
    run install_prp --full
    [ "$status" -eq 0 ]
    run find "$project" -iname '*ralph*' -not -name '.gitignore'
    [ -z "$output" ]
    [ ! -e "$project/.prp-output/ralph-archives" ]
    [ ! -e "$project/.claude/hooks" ]
}

@test "R10 hook present, settings has no reference to it: the hook is removed" {
    printf '{"keep":true}\n' > "$settings"
    cp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$project/$RALPH" ]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
}

@test "R11 settings names the path only outside a Stop command: warned, hook KEPT, exit 0, settings untouched" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '{"permissions":{"allow":["Bash(.claude/hooks/prp-ralph-stop.sh)"]}}\n' > "$settings"
    cp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    # #391: was a ledger entry (exit 1); now a warning, so a re-run is never stricter
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: [\"permissions\",\"allow\",0] = \"Bash(.claude/hooks/prp-ralph-stop.sh)\""* ]]
    [[ "$output" != *"❌"* ]]
    [ -f "$project/$RALPH" ]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    # no hook file to keep: still a warning, not a failure
    rm -f "${project:?}/${RALPH:?}"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$RALPH is already gone"* ]]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
}

@test "R12 unreadable settings naming the hook: not silent, ledgered, hook KEPT" {
    [ "$(id -u)" -ne 0 ] || skip "root can read mode 000 files"
    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}\n' > "$settings"
    chmod 000 "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    chmod 644 "$settings"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$settings"*"not readable"*"retired hook $RALPH kept"* ]]
    [ -f "$project/$RALPH" ]
}

@test "R13 a settings.local.json link naming the hook: ledgered, hook KEPT, link target unchanged" {
    mkdir -p "$BATS_TEST_TMPDIR/outside"
    printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}\n' > "$BATS_TEST_TMPDIR/outside/s.json"
    cp "$BATS_TEST_TMPDIR/outside/s.json" "$BATS_TEST_TMPDIR/s.orig"
    ln -s "$BATS_TEST_TMPDIR/outside/s.json" "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 1 ]
    [[ "$output" == *"retired hook $RALPH kept"* ]]
    [ -f "$project/$RALPH" ]
    cmp "$BATS_TEST_TMPDIR/outside/s.json" "$BATS_TEST_TMPDIR/s.orig"
}

@test "R14 .claude/hooks linked to a shared dir outside the project: warning only, no ledger, exit 0, shared files untouched" {
    mkdir -p "$BATS_TEST_TMPDIR/shared-hooks"
    printf '#!/bin/bash\n' > "$BATS_TEST_TMPDIR/shared-hooks/prp-ralph-stop.sh"
    printf 'mine\n' > "$BATS_TEST_TMPDIR/shared-hooks/team.sh"
    ln -s "$framework/adapters/claude-code-hooks/README.md" "$BATS_TEST_TMPDIR/shared-hooks/README.md"
    rmdir "$project/.claude/hooks"
    ln -s "$BATS_TEST_TMPDIR/shared-hooks" "$project/.claude/hooks"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"skipped: .claude/hooks resolves outside the project (shared dir) — retired ralph hook not removed"* ]]
    [[ "$output" != *"❌"* ]]
    [ -f "$BATS_TEST_TMPDIR/shared-hooks/prp-ralph-stop.sh" ]
    [ -f "$BATS_TEST_TMPDIR/shared-hooks/team.sh" ]
    [ -L "$BATS_TEST_TMPDIR/shared-hooks/README.md" ]
    [ -L "$project/.claude/hooks" ]
}

@test "R15 .claude/hooks/README.md: removed only as a link to the framework's old hooks README" {
    local hooks="$project/.claude/hooks"
    # a link to the exact old target (dangling now) goes
    ln -s "$framework/adapters/claude-code-hooks/README.md" "$hooks/README.md"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$hooks/README.md" ] && [ ! -L "$hooks/README.md" ]
    [[ "$output" == *"Removed retired ralph artefact: .claude/hooks/README.md"* ]]
    # a regular file stays
    printf 'mine\n' > "$hooks/README.md"
    run install_prp
    [ "$status" -eq 0 ]
    [ "$(cat "$hooks/README.md")" = mine ]
    # a link to anything else stays, dangling or not
    rm -f "${hooks:?}/README.md"
    ln -s "$BATS_TEST_TMPDIR/other-readme.md" "$hooks/README.md"
    run install_prp
    [ "$status" -eq 0 ]
    [ -L "$hooks/README.md" ]
    printf 'x\n' > "$BATS_TEST_TMPDIR/other-readme.md"
    run install_prp
    [ "$status" -eq 0 ]
    [ -L "$hooks/README.md" ] && [ "$(cat "$BATS_TEST_TMPDIR/other-readme.md")" = x ]
}

@test "R16 jq collapses only what the filter emptied: pre-existing empty arrays and objects stay" {
    command -v jq >/dev/null || skip "jq not installed"
    cat > "$settings" <<'JSON'
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]},{"hooks":[]}],"Empty":[],"Obj":{}},"emptyTop":{}}
JSON
    run install_prp
    [ "$status" -eq 0 ]
    diff <(jq -S . "$settings") <(printf '{"hooks":{"Stop":[{"hooks":[]}],"Empty":[],"Obj":{}},"emptyTop":{}}\n' | jq -S .)
    # the filter empties Stop itself: Stop goes, a pre-existing empty sibling keeps `hooks` alive
    cat > "$settings" <<'JSON'
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}],"Empty":[]}}
JSON
    run install_prp
    [ "$status" -eq 0 ]
    diff <(jq -S . "$settings") <(printf '{"hooks":{"Empty":[]}}\n' | jq -S .)
}

# --- #391: leftover mentions keep the hook script (warn only) ---
SJ_EXACT='{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}'
P0='["hooks","Stop",0,"hooks",0,"command"]'
write_r18() {
    cat > "$settings" <<'JSON'
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]},{"hooks":[{"type":"command","command":"bash $CLAUDE_PROJECT_DIR/.claude/hooks/prp-ralph-stop.sh"}]}]}}
JSON
}
make_nojq() {
    nojq="$BATS_TEST_TMPDIR/nojq"; mkdir -p "$nojq"
    local d f
    for d in /usr/bin /bin; do
        for f in "$d"/*; do
            [ "$(basename "$f")" = jq ] && continue
            [ -e "$nojq/$(basename "$f")" ] || ln -s "$f" "$nojq/$(basename "$f")"
        done
    done
}

@test "R17 exact entry only: entry and script removed, no leftover warning" {
    command -v jq >/dev/null || skip "jq not installed"
    hook_entry '".claude/hooks/prp-ralph-stop.sh"' > "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$project/$RALPH" ]
    diff <(jq -S . "$settings") <(printf '{}\n')
    [[ "$output" != *"still names"* ]] && [[ "$output" != *"❌"* ]]
}

@test "R18 exact + variant (#404 R2 repro): variant warned on stderr, script KEPT; re-run exit 0; emptied settings free the script" {
    command -v jq >/dev/null || skip "jq not installed"
    write_r18
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_stderr
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: $P0 = \"bash \$CLAUDE_PROJECT_DIR/.claude/hooks/prp-ralph-stop.sh\""* ]]
    [[ "$output" == *"Kept $RALPH: a settings file above still names it or could not be read"* ]]
    [[ "$output" != *"❌"* ]]
    [ -f "$project/$RALPH" ]
    [ "$(jq '.hooks.Stop | length' "$settings")" -eq 1 ]
    cp "$settings" "$BATS_TEST_TMPDIR/after1.json"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: $P0"* ]] && [[ "$output" != *"❌"* ]]
    [ -f "$project/$RALPH" ]
    cmp "$settings" "$BATS_TEST_TMPDIR/after1.json"
    printf '{}\n' > "$settings"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$project/$RALPH" ]
    [[ "$output" != *"still names"* ]] && [[ "$output" != *"❌"* ]]
}

@test "R19 variant only: warned and KEPT; with the script gone: 'already gone', never 'none found' or 'not all removed'" {
    command -v jq >/dev/null || skip "jq not installed"
    hook_entry '"./.claude/hooks/prp-ralph-stop.sh"' > "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: $P0 = \"./.claude/hooks/prp-ralph-stop.sh\""* ]]
    [ -f "$project/$RALPH" ]
    rm -f "${project:?}/${RALPH:?}"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$RALPH is already gone: remove the settings entries above by hand"* ]]
    [[ "$output" != *"No retired ralph artefacts found"* ]]
    # nothing was removable, so nothing "not all removed" (red-team L5)
    [[ "$output" != *"found but not all removed"* ]]
    [[ "$output" != *"❌"* ]]
}

@test "R20 matcher group + exact command under SubagentStop: Stop sibling kept, SubagentStop warned, script KEPT" {
    command -v jq >/dev/null || skip "jq not installed"
    cat > "$settings" <<'JSON'
{"hooks":{"Stop":[{"matcher":"x","hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"},{"type":"command","command":"also-keep.sh"}]}],
 "SubagentStop":[{"hooks":[{"type":"command","command":".claude/hooks/prp-ralph-stop.sh"}]}]}}
JSON
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [ "$(jq -c '.hooks.Stop' "$settings")" = '[{"matcher":"x","hooks":[{"type":"command","command":"also-keep.sh"}]}]' ]
    [[ "$output" == *"$W .claude/settings.local.json: [\"hooks\",\"SubagentStop\",0,\"hooks\",0,\"command\"] = \".claude/hooks/prp-ralph-stop.sh\""* ]]
    [ -f "$project/$RALPH" ]
    [[ "$output" != *"❌"* ]]
}

@test "R21 other forms (absolute, no exact substring, \\/-escaped, upper case, ESC/newline in value and key): each warned exactly, KEPT" {
    command -v jq >/dev/null || skip "jq not installed"
    local -a fix exp
    fix+=("$(hook_entry "\"$project/.claude/hooks/prp-ralph-stop.sh\"")");  exp+=("$P0 = \"$project/.claude/hooks/prp-ralph-stop.sh\"")
    fix+=("$(hook_entry '"cd .claude && hooks/prp-ralph-stop.sh"')");       exp+=("$P0 = \"cd .claude && hooks/prp-ralph-stop.sh\"")
    fix+=("$(hook_entry '".claude\/hooks\/prp-ralph-stop.sh --x"')");       exp+=("$P0 = \".claude/hooks/prp-ralph-stop.sh --x\"")
    fix+=("$(hook_entry '".claude/hooks/PRP-Ralph-Stop.sh"')");             exp+=("$P0 = \".claude/hooks/PRP-Ralph-Stop.sh\"")
    fix+=('{"v":"prp-ralph-stop.sh \u001b[31mX\nFAKE LINE"}');               exp+=('["v"] = "prp-ralph-stop.sh \u001b[31mX\nFAKE LINE"')
    fix+=('{"hooks":{"Stop\u001b[31mRED\nFAKE LINE":[{"hooks":[{"type":"command","command":"x prp-ralph-stop.sh"}]}]}}')
    exp+=('["hooks","Stop\u001b[31mRED\nFAKE LINE",0,"hooks",0,"command"] = "x prp-ralph-stop.sh"')
    local i
    for i in "${!fix[@]}"; do
        printf '%s\n' "${fix[$i]}" > "$settings"
        printf '#!/bin/bash\n' > "$project/$RALPH"
        run install_prp
        [ "$status" -eq 0 ] || { echo "case $i: status $status" >&2; return 1; }
        [[ "$output" == *"$W .claude/settings.local.json: ${exp[$i]}"* ]] || { echo "case $i: $output" >&2; return 1; }
        [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]]
        [[ "$output" != *$'\e[31m'* ]]
        [ -z "$(grep '^FAKE LINE' <<<"$output" || true)" ]
    done
    [[ "$output" == *'\u001b[31m'* ]]
}

@test "R22 .claude/settings.json is read, never written: its mention warned on stderr and keeps the script" {
    command -v jq >/dev/null || skip "jq not installed"
    local sj="$project/.claude/settings.json"
    printf '%s\n' "$SJ_EXACT" > "$sj"
    cp "$sj" "$BATS_TEST_TMPDIR/sj.orig"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_stderr
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.json: $P0 = \".claude/hooks/prp-ralph-stop.sh\""* ]]
    [ -f "$project/$RALPH" ]
    cmp "$sj" "$BATS_TEST_TMPDIR/sj.orig"
    # exact in local + variant in settings.json: local edited, settings.json warned
    printf '%s\n' "$SJ_EXACT" > "$settings"
    hook_entry '"bash .claude/hooks/prp-ralph-stop.sh"' > "$sj"
    cp "$sj" "$BATS_TEST_TMPDIR/sj.orig"
    run install_prp
    [ "$status" -eq 0 ]
    diff <(jq -S . "$settings") <(printf '{}\n')
    [[ "$output" == *"$W .claude/settings.json: $P0 = \"bash .claude/hooks/prp-ralph-stop.sh\""* ]]
    [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]]
    cmp "$sj" "$BATS_TEST_TMPDIR/sj.orig"
}

@test "R23 symlinked settings.local.json with a variant only: target read, never written, warned, KEPT" {
    command -v jq >/dev/null || skip "jq not installed"
    hook_entry '"cd .claude && hooks/prp-ralph-stop.sh"' > "$BATS_TEST_TMPDIR/out.json"
    cp "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.orig"
    ln -s "$BATS_TEST_TMPDIR/out.json" "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: $P0 = \"cd .claude && hooks/prp-ralph-stop.sh\""* ]]
    [ -f "$project/$RALPH" ] && [ -L "$settings" ] && [[ "$output" != *"❌"* ]]
    cmp "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.orig"
}

@test "R24 invalid JSON without the exact path: 'not valid JSON' warning, KEPT, exit 0, byte-unchanged" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '{bad hooks/prp-ralph-stop.sh' > "$settings"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: names prp-ralph-stop.sh (not valid JSON; entry form not parsed)"* ]]
    [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]]
    [ "$(cat "$settings")" = '{bad hooks/prp-ralph-stop.sh' ]
}

@test "R25 no jq: settings.json, a local variant and an upper-case local form are warned 'jq not found', KEPT, exit 0" {
    local sj="$project/.claude/settings.json" bashbin f c
    make_nojq; bashbin=$(command -v bash)
    for c in a b c; do
        rm -f "$sj" "$settings"
        case $c in
            a) f=$sj; printf '%s\n' "$SJ_EXACT" > "$sj" ;;
            b) f=$settings; hook_entry '"cd .claude && hooks/prp-ralph-stop.sh"' > "$settings" ;;
            c) f=$settings; hook_entry '".claude/hooks/PRP-Ralph-Stop.sh"' > "$settings" ;;
        esac
        cp "$f" "$BATS_TEST_TMPDIR/f.orig"
        printf '#!/bin/bash\n' > "$project/$RALPH"
        PATH="$nojq" run "$bashbin" "$framework/scripts/install.sh" "$project" --minimal --no-inject
        [ "$status" -eq 0 ] || { echo "case $c: status $status" >&2; return 1; }
        [[ "$output" == *"$W ${f#"$project"/}: names prp-ralph-stop.sh (jq not found; entry form not parsed)"* ]] || { echo "case $c" >&2; return 1; }
        [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]]
        cmp "$f" "$BATS_TEST_TMPDIR/f.orig"
    done
}

@test "R26 unreadable settings.json: 'not readable' warning, KEPT, exit 0, no ledger" {
    [ "$(id -u)" -ne 0 ] || skip "root can read mode 000 files"
    local sj="$project/.claude/settings.json"
    printf '%s\n' "$SJ_EXACT" > "$sj"
    chmod 000 "$sj"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    chmod 644 "$sj"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.json: not readable — cannot tell whether it names prp-ralph-stop.sh"* ]]
    [[ "$output" == *"Kept $RALPH: a settings file above still names it or could not be read"* ]]
    [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]]
}

@test "R27 .claude linked to a shared dir whose hooks link points elsewhere: cleanup runs there, script removed, exit 0" {
    command -v jq >/dev/null || skip "jq not installed"
    local s="$BATS_TEST_TMPDIR/shared" h="$BATS_TEST_TMPDIR/shared-hooks"
    mkdir -p "$s" "$h"
    rm -r "${project:?}/.claude"
    ln -s "$s" "$project/.claude"
    ln -s "$h" "$s/hooks"
    printf '#!/bin/bash\n' > "$h/prp-ralph-stop.sh"
    printf '%s\n' "$SJ_EXACT" > "$s/settings.local.json"
    run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$h/prp-ralph-stop.sh" ]
    diff <(jq -S . "$s/settings.local.json") <(printf '{}\n')
    [[ "$output" != *"skipped"* ]] && [[ "$output" != *"❌"* ]]
}

@test "R28 name visible only after JSON decoding (value, key, nested key, scalar root, stream): warned, KEPT" {
    command -v jq >/dev/null || skip "jq not installed"
    local c fx want; for c in a b c d e; do
        case $c in
            a) fx='{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash .claude/hooks/\u0070rp-ralph-stop.sh"}]}]}}'; want="$P0 = \"bash .claude/hooks/prp-ralph-stop.sh\"" ;;
            b) fx='{"\u0070rp-ralph-stop.sh":1}'; want='["prp-ralph-stop.sh"] (key)' ;;
            c) fx='{"hooks":{"Stop":[{"\u0050RP-Ralph-Stop.sh":1}]}}'; want='["hooks","Stop",0,"PRP-Ralph-Stop.sh"] (key)' ;;
            d) fx='"\u0070rp-ralph-stop.sh"'; want='[] = "prp-ralph-stop.sh"' ;;
            e) fx='{"a":1} {"x":"\u0070rp-ralph-stop.sh"}'; want='["x"] = "prp-ralph-stop.sh"' ;;
        esac
        printf '%s\n' "$fx" > "$settings"
        [ "$(grep -ciF prp-ralph-stop.sh "$settings")" -eq 0 ] && [ "$(grep -cF '\u00' "$settings")" -eq 1 ] || return 1   # escape, not the name
        printf '#!/bin/bash\n' > "$project/$RALPH"
        run install_prp
        [ "$status" -eq 0 ] || { echo "case $c: status $status" >&2; return 1; }
        [[ "$output" == *"$W .claude/settings.local.json: $want"* ]] && [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]] || { echo "case $c" >&2; return 1; }
    done
}

@test "R29 name only in an object key: '(key)' warning, KEPT, byte-unchanged" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '{"prp-ralph-stop.sh":true}\n' > "$settings"
    cp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"$W .claude/settings.local.json: [\"prp-ralph-stop.sh\"] (key)"* ]]
    [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
}

@test "R30 stderr not writable: exit 0 as on 75ef0b2, script KEPT" {
    command -v jq >/dev/null || skip "jq not installed"
    write_r18
    printf '#!/bin/bash\n' > "$project/$RALPH"
    local rc=0
    bash "$framework/scripts/install.sh" "$project" --minimal --no-inject >/dev/null 2>/dev/full || rc=$?
    [ "$rc" -eq 0 ]
    [ -f "$project/$RALPH" ]
}

@test "R31 more than 20 mentions in one file: 20 lines, then 'and N more'" {
    command -v jq >/dev/null || skip "jq not installed"
    jq -n '{permissions:{allow:[range(25) | "Bash(.claude/hooks/prp-ralph-stop.sh \(.))"]}}' > "$project/.claude/settings.json"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 0 ]
    [ "$(grep -cF "$W .claude/settings.json: [\"permissions\",\"allow\"," <<<"$output")" -eq 20 ]
    [[ "$output" == *"$W .claude/settings.json: and 5 more"* ]]
    [ -f "$project/$RALPH" ]
}

@test "R32 unparseable file with an escape that may spell the name: 'cannot rule out', KEPT; neither name nor escape: removed" {
    local sj="$project/.claude/settings.json" c f fx want bashbin; make_nojq; bashbin=$(command -v bash)
    for c in a b c d; do
        rm -f "$sj" "$settings"
        case $c in
            a) f=$settings; fx='{bad "bash .claude/hooks/\u0070rp-ralph-stop.sh"'; want="not valid JSON" ;;
            b) f=$settings; fx='{"a":1} {"x":"\u0070rp-ralph-stop.sh"} {bad'; want="not valid JSON" ;;
            c) f=$sj; fx='{"x":"\u0070rp-ralph-stop.sh"}'; want="jq not found" ;;
            d) f=$settings; fx='{bad "x"' ;;
        esac
        printf '%s\n' "$fx" > "$f"; cp "$f" "$BATS_TEST_TMPDIR/f.orig"
        [ "$(grep -ciF prp-ralph-stop.sh "$f")" -eq 0 ] && [ "$(grep -cF '\u00' "$f")" -eq "$([ "$c" = d ] && echo 0 || echo 1)" ] || return 1
        printf '#!/bin/bash\n' > "$project/$RALPH"
        if [ "$c" = c ]; then PATH="$nojq" run "$bashbin" "$framework/scripts/install.sh" "$project" --minimal --no-inject; else run install_prp; fi
        [ "$status" -eq 0 ] || { echo "case $c: status $status" >&2; return 1; }
        if [ "$c" = d ]; then [ ! -e "$project/$RALPH" ] && [[ "$output" != *"still names"* ]] && [[ "$output" != *"cannot rule out"* ]] || return 1
        else [[ "$output" == *"$W ${f#"$project"/}: cannot rule out an escaped mention of prp-ralph-stop.sh ($want)"* ]] && [ -f "$project/$RALPH" ] && [[ "$output" != *"❌"* ]] || { echo "case $c" >&2; return 1; }; fi
        cmp "$f" "$BATS_TEST_TMPDIR/f.orig"
    done
}
