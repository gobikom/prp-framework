#!/usr/bin/env bats
# prp-framework#209: install removes ONLY the retired ralph artefacts from an earlier install.
# Invariant: the exact hook file, the exact Stop-hook entries whose command is
# .claude/hooks/prp-ralph-stop.sh and the exact installed ralph command/skill files go;
# every other hook, settings key and file is preserved (jq -S compare below).

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    project="$BATS_TEST_TMPDIR/project"
    mkdir -p "$project/.claude/hooks" "$BATS_TEST_TMPDIR/home"
    export HOME="$BATS_TEST_TMPDIR/home"
    settings="$project/.claude/settings.local.json"
    RALPH=".claude/hooks/prp-ralph-stop.sh"
}

install_prp() { bash "$framework/scripts/install.sh" "$project" --minimal --no-inject "$@"; }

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

@test "R1 hook present + mixed settings: only the ralph artefacts go, everything else is identical (jq -S)" {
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
    [[ "$output" == *"Removed retired ralph artefact: $RALPH"* ]]
    [[ "$output" == *"Removed ralph Stop hook entry from .claude/settings.local.json"* ]]
    [ ! -e "$project/$RALPH" ]
    [ "$(cat "$project/.claude/hooks/my-hook.sh")" = $'#!/bin/bash\necho mine' ]
    [ "$(cat "$project/.claude/hooks/README.md")" = notes ]
    diff <(jq -S . "$settings") <(jq -S . "$BATS_TEST_TMPDIR/expected.json")
    [ -z "$(find "$project" -name '.prp-tmp.*' 2>/dev/null)" ]
    # second run: nothing left to do, nothing rewritten
    cp "$settings" "$BATS_TEST_TMPDIR/after1.json"
    run install_prp
    [ "$status" -eq 0 ]
    # the look-alike entry still names the path: warned about, left alone, nothing ledgered
    [[ "$output" == *"no Stop hook entry has exactly that command"* ]]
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

@test "R11 settings names the path but no Stop entry has that exact command: hook KEPT, ledgered once, settings untouched" {
    command -v jq >/dev/null || skip "jq not installed"
    printf '{"permissions":{"allow":["Bash(.claude/hooks/prp-ralph-stop.sh)"]}}\n' > "$settings"
    cp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    printf '#!/bin/bash\n' > "$project/$RALPH"
    run install_prp
    [ "$status" -eq 1 ]
    [[ "$output" == *"$settings"*"no Stop entry has exactly that command"*"retired hook $RALPH kept"* ]]
    [ -f "$project/$RALPH" ]
    cmp "$settings" "$BATS_TEST_TMPDIR/orig.json"
    [ "$(grep -c 'ralph stop hook entry not removed' <<<"$output")" -eq 1 ]
    # no hook file to keep: a partial match alone is a warning, not a failure
    rm -f "${project:?}/${RALPH:?}"
    run install_prp
    [ "$status" -eq 0 ]
    [[ "$output" == *"no Stop hook entry has exactly that command"* ]]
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
