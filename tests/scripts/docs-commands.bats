#!/usr/bin/env bats
# Every command name in README.md, docs/*.md and docs/quickstart/*.md must exist in its adapter.
# docs/migration/ and CHANGELOG.md are history and are not scanned.

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    root="$BATS_TEST_TMPDIR/r"
}

# docs_commands_check <root>: print "file: reference" for each bad reference.
# Returns 1 when there is one, or when there is nothing to scan.
# A name followed by no letters (bare namespace, "*", "<...", "{...") is a placeholder.
docs_commands_check() {
    local root=$1 file rel refs ref name rc found failed=0
    local pattern='/prp-core:(prp-[<{]|[A-Za-z0-9_-]*)|/prp:[A-Za-z0-9_-]*|\$prp-[A-Za-z0-9_-]*'

    if [ ! -f "$root/README.md" ]; then
        echo 'MISSING README.md'
        return 1
    fi
    found=0
    for file in "$root"/docs/*.md; do
        [ -f "$file" ] && found=1
    done
    if [ "$found" -eq 0 ]; then
        echo 'MISSING docs/*.md'
        return 1
    fi

    for file in "$root/README.md" "$root"/docs/*.md "$root"/docs/quickstart/*.md; do
        [ -e "$file" ] || continue
        rel=${file#"$root/"}
        rc=0
        refs=$(grep -ohE "$pattern" "$file") || rc=$?
        if [ "$rc" -gt 1 ]; then
            echo "UNREADABLE $rel"
            failed=1
            continue
        fi
        while IFS= read -r ref; do
            case $ref in
                '' | '/prp-core:' | '/prp-core:prp-<' | '/prp-core:prp-{' | '/prp:' | '$prp-')
                    continue
                    ;;
                /prp-core:*)
                    name=${ref#/prp-core:}
                    [ -f "$root/adapters/claude-code/$name.md" ] && continue
                    ;;
                /prp:*)
                    name=${ref#/prp:}
                    [ -f "$root/adapters/opencode/$name.md" ] &&
                        [ -f "$root/adapters/gemini/$name.toml" ] && continue
                    ;;
                *)
                    name=${ref#'$prp-'}
                    [ -d "$root/adapters/codex/prp-$name" ] && continue
                    ;;
            esac
            printf '%s: %s\n' "$rel" "$ref"
            failed=1
        done <<<"$refs"
    done
    return "$failed"
}

mkcopy() {
    mkdir -p "$root"
    cp "$framework/README.md" "$root/"
    cp -R "$framework/docs" "$framework/adapters" "$root/"
}

# plant <file> <reference>: append the reference to a copy and expect it to be reported.
plant() {
    printf 'Run `%s` now.\n' "$2" >> "$root/$1"
    run docs_commands_check "$root"
    printf '%s\n' "$output"
    [ "$status" -eq 1 ] || return 1
    [ "$output" = "$1: $2" ] || return 1
}

@test "repository docs name only commands that exist" {
    run docs_commands_check "$framework"
    printf '%s\n' "$output"
    [ "$status" -eq 0 ]
}

@test "an unprefixed Claude Code name in README fails and is named" {
    mkcopy
    plant README.md '/prp-core:plan'
}

@test "an unknown OpenCode or Gemini name in docs fails and is named" {
    mkcopy
    plant docs/USER-GUIDE.md '/prp:nope'
}

@test "an unknown Codex name in a quickstart fails and is named" {
    mkcopy
    plant docs/quickstart/codex.md '$prp-nope'
}

@test "placeholders and bare namespaces pass" {
    mkcopy
    cat > "$root/README.md" <<'EOF'
/prp-core: /prp-core:* /prp-core:<name> /prp-core:prp-<command> /prp-core:prp-{command}
/prp: /prp:* /prp:<command> /prp:{command}
$prp- $prp-* $prp-<command> $prp-{command}
EOF
    run docs_commands_check "$root"
    printf '%s\n' "$output"
    [ "$status" -eq 0 ]
}

@test "a missing README fails" {
    mkcopy
    rm "$root/README.md"
    run docs_commands_check "$root"
    [ "$status" -eq 1 ] || return 1
    [ "$output" = 'MISSING README.md' ]
}

@test "an empty docs directory fails" {
    mkcopy
    rm -r "$root/docs"
    mkdir "$root/docs"
    run docs_commands_check "$root"
    [ "$status" -eq 1 ] || return 1
    [ "$output" = 'MISSING docs/*.md' ]
}
