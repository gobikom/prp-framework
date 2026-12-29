#!/usr/bin/env bats

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    project="$BATS_TEST_TMPDIR/project"
    mkdir -p "$project" "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/bin"
    export HOME="$BATS_TEST_TMPDIR/home"
    REAL_CHMOD=$(command -v chmod)
    export REAL_CHMOD
    cat > "$BATS_TEST_TMPDIR/bin/chmod" <<'SH'
#!/bin/sh
operand_seen=0
for arg do
    case $arg in
        --)
            if [ "$operand_seen" -eq 0 ]; then break; fi
            printf '%s\n' 'chmod: --: No such file or directory' >&2
            exit 1
            ;;
        -?*) if [ "$operand_seen" -eq 0 ]; then continue; fi ;;
    esac
    operand_seen=1
done
exec "$REAL_CHMOD" "$@"
SH
    "$REAL_CHMOD" +x "$BATS_TEST_TMPDIR/bin/chmod"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

install_prp() { bash "$framework/scripts/install.sh" "$project" --minimal --no-inject; }

setup_gen_project() {
    cd "$project" || return 1
    git init -q . || return 1
    mkdir -p .prp src || return 1
    cp -R "$framework/templates" .prp/templates || return 1
    echo '{}' > package.json || return 1
    echo 'x=1' > src/a.py
}

file_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

@test "M1: install writes the preset stamp with BSD chmod" {
    run install_prp
    [ "$status" -eq 0 ]
    [ -f "$project/.claude/prp-preset" ]
}

@test "M2: --init writes PROJECT.md with mode 644 with BSD chmod" {
    setup_gen_project
    run bash "$framework/scripts/gen-ai-context.sh" --init
    [ "$status" -eq 0 ]
    run file_mode PROJECT.md
    [ "$status" -eq 0 ]
    [ "$output" = 644 ]
}

@test "M3: --init from a markerless template writes PROJECT.md with mode 644" {
    setup_gen_project
    template=.prp/templates/PROJECT.md.tmpl
    grep -v '^<!-- AUTO-GEN:' "$template" > "$template.markerless"
    mv "$template.markerless" "$template"
    run bash "$framework/scripts/gen-ai-context.sh" --init
    [ "$status" -eq 0 ]
    run file_mode PROJECT.md
    [ "$status" -eq 0 ]
    [ "$output" = 644 ]
}

@test "M4: the stub rejects a separator after the mode and accepts it before the mode" {
    fixture="$project/file"
    touch "$fixture"
    # Use a permissive delegate for the rejected order so BSD chmod cannot mask a broken stub.
    permissive_chmod=$(type -P true)
    late_separator=(644 -- "$fixture")
    run env REAL_CHMOD="$permissive_chmod" chmod "${late_separator[@]}"
    [ "$status" -eq 1 ]
    [ "$output" = 'chmod: --: No such file or directory' ]
    run chmod -- 644 "$fixture"
    [ "$status" -eq 0 ]
}
