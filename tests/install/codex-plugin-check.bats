#!/usr/bin/env bats

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    project="$BATS_TEST_TMPDIR/project"
    bin="$BATS_TEST_TMPDIR/bin"
    stderr="$BATS_TEST_TMPDIR/stderr"
    export HOME="$BATS_TEST_TMPDIR/home"
    export CODEX_STUB_PID="$BATS_TEST_TMPDIR/codex.pid"
    export PRP_CODEX_TIMEOUT=1 GIT_OPTIONAL_LOCKS=0
    unset PRP_AGENTS_SKILLS
    mkdir -p "$project" "$HOME" "$bin"
}

install_prp() {
    bash "$framework/scripts/install.sh" "$project" --minimal --no-inject 2>"$stderr"
}

stub_codex() {
    { printf '#!/bin/sh\n'; cat; } >"$bin/codex"
    chmod +x "$bin/codex"
}

shared_skills_installed() {
    [ -f "$project/.agents/skills/prp-implement/SKILL.md" ]
}

check_timeout() {
    local start=$SECONDS
    PATH="$bin:$PATH" run install_prp
    [ "$((SECONDS - start))" -lt 20 ]
    [ "$status" -eq 0 ]
    shared_skills_installed
    grep -Fq 'Codex plugin check timed out' "$stderr"
    grep -Fq 'Installing shared skills into .agents/skills' "$stderr"
    grep -Fq 'Codex will list each skill twice if its prp-core plugin is installed' "$stderr"
    if grep -Eq 'Terminated|Killed' "$stderr"; then
        cat "$stderr" >&2
        return 1
    fi
    [ -s "$CODEX_STUB_PID" ]
    ! kill -0 "$(cat "$CODEX_STUB_PID")" 2>/dev/null
}

@test "C1 Codex timeout terminates a hung check and installs the shared skills" {
    stub_codex <<'SH'
printf '%s\n' "$$" >"$CODEX_STUB_PID"
exec sleep 60
SH
    check_timeout
}

@test "C2 Codex timeout kills a hung check that ignores TERM" {
    stub_codex <<'SH'
trap '' TERM
printf '%s\n' "$$" >"$CODEX_STUB_PID"
exec sleep 60
SH
    check_timeout
}

@test "C3 only the PRP marketplace is queried and an installed plugin skips the shared skills" {
    stub_codex <<'SH'
[ "$#" -eq 4 ] && [ "$1" = plugin ] && [ "$2" = list ] &&
    [ "$3" = -m ] && [ "$4" = prp-marketplace ] || exit 2
printf '%s\n' 'prp-core@prp-marketplace  installed, enabled  4.2.2'
SH
    PATH="$bin:$PATH" run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$project/.agents/skills" ]
    [[ "$output" == *"Codex prp-core plugin already installed"* ]]
    ! grep -Fq 'Codex plugin check' "$stderr"
}

@test "C4 not installed is not mistaken for an installed plugin" {
    stub_codex <<'SH'
printf '%s\n' 'prp-core@prp-marketplace  not installed'
SH
    PATH="$bin:$PATH" run install_prp
    [ "$status" -eq 0 ]
    shared_skills_installed
}

@test "C5 a failed Codex check warns with its exit code and installs the shared skills" {
    stub_codex <<'SH'
exit 2
SH
    PATH="$bin:$PATH" run install_prp
    [ "$status" -eq 0 ]
    shared_skills_installed
    grep -Fq 'Codex plugin check exited with code 2' "$stderr"
    grep -Fq 'Installing shared skills into .agents/skills' "$stderr"
}

@test "C6 without Codex on PATH the shared skills are installed silently" {
    local dir tool name
    local -a path_dirs
    IFS=: read -r -a path_dirs <<<"$PATH"
    for dir in "${path_dirs[@]}"; do
        for tool in "${dir:-.}"/*; do
            name=${tool##*/}
            [ "$name" != codex ] && [ -f "$tool" ] && [ -x "$tool" ] || continue
            [ -L "$bin/$name" ] || ln -s "$tool" "$bin/$name"
        done
    done
    ! PATH="$bin" command -v codex
    PATH="$bin" run install_prp
    [ "$status" -eq 0 ]
    shared_skills_installed
    ! grep -Fq 'Codex plugin check' "$stderr"
}

@test "C7 the cached plugin skips the shared skills without calling Codex" {
    mkdir -p "$HOME/.codex/plugins/cache/prp-marketplace/prp-core"
    stub_codex <<'SH'
printf '%s\n' "$$" >"$CODEX_STUB_PID"
exit 2
SH
    PATH="$bin:$PATH" run install_prp
    [ "$status" -eq 0 ]
    [ ! -e "$project/.agents/skills" ]
    [ ! -e "$CODEX_STUB_PID" ]
}
