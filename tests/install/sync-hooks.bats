#!/usr/bin/env bats
# prp-framework#209 R1 fix: sync.sh no longer syncs the removed adapters/claude-code-hooks.
# Invariant: a hard-copy project's own .claude/hooks/ is never deleted or replaced by sync.sh
# (it used to be rm -rf'd and re-copied from the framework's hooks adapter).

setup() {
    framework_src=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    project="$BATS_TEST_TMPDIR/project"
    # sync.sh treats the parent of its framework dir as the project
    mkdir -p "$project/prp-framework/scripts" "$project/.claude/hooks" "$project/.claude/agents"
    cp "$framework_src/scripts/sync.sh" "$project/prp-framework/scripts/sync.sh"
    cp -r "$framework_src/adapters" "$project/prp-framework/adapters"
}

@test "S1 sync.sh with a project .claude/hooks/custom.sh: exit 0, custom hook survives, later steps still run" {
    printf '#!/bin/bash\necho mine\n' > "$project/.claude/hooks/custom.sh"
    run bash "$project/prp-framework/scripts/sync.sh"
    [ "$status" -eq 0 ]
    [ "$(cat "$project/.claude/hooks/custom.sh")" = $'#!/bin/bash\necho mine' ]
    [[ "$output" != *"Claude Code Hooks"* ]]
    [[ "$output" == *"Synced: Claude Code Agents"* ]]
    [[ "$output" == *"Sync complete"* ]]
}

@test "S2 sync.sh leaves a retired ralph hook and a hooks symlink alone" {
    printf '#!/bin/bash\n' > "$project/.claude/hooks/prp-ralph-stop.sh"
    run bash "$project/prp-framework/scripts/sync.sh"
    [ "$status" -eq 0 ]
    [ -f "$project/.claude/hooks/prp-ralph-stop.sh" ]
    mkdir -p "$BATS_TEST_TMPDIR/shared"
    mv "$project/.claude/hooks" "$BATS_TEST_TMPDIR/old-hooks"
    ln -s "$BATS_TEST_TMPDIR/shared" "$project/.claude/hooks"
    run bash "$project/prp-framework/scripts/sync.sh"
    [ "$status" -eq 0 ]
    [ -L "$project/.claude/hooks" ]
}

@test "S3 sync.sh references no adapter directory that does not exist" {
    run bash -c 'grep -o "adapters/[A-Za-z0-9_-]*" "$1" | sort -u' _ "$framework_src/scripts/sync.sh"
    [ "$status" -eq 0 ]
    local d
    for d in $output; do [ -d "$framework_src/$d" ] || { echo "missing: $d" >&2; return 1; }; done
}
