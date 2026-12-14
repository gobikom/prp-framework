#!/usr/bin/env bats
# Direct tests for the shared refute_match assertion.

setup() {
    bats_require_minimum_version 1.5.0
    # shellcheck source=../helpers/refute-match.bash
    source "$BATS_TEST_DIRNAME/../helpers/refute-match.bash"
    mkdir "$BATS_TEST_TMPDIR/input"
    printf '%s\n' 'matched line' '-literal' > "$BATS_TEST_TMPDIR/input/file"
    file="$BATS_TEST_TMPDIR/input/file"
}

@test "R1: a successful scan with no match passes" {
    run refute_match absent "$file"
    [ "$status" -eq 0 ]
    run refute_match -- -literal "$file"
    [ "$status" -eq 1 ]
    run refute_match -- -absent "$file"
    [ "$status" -eq 0 ]
}

@test "R2: a match fails and reports an unexpected match" {
    run --separate-stderr refute_match matched "$file"
    [ "$status" -eq 1 ]
    [[ "$stderr" == *'unexpected match'* ]]
}

@test "R3: a missing file fails with a scan error" {
    run refute_match absent "$file.missing"
    [ "$status" -eq 1 ]
    [[ "$output" == *'grep error (status 2)'* ]]
    # With grep -q, a match takes precedence over a scan error.
    run refute_match matched "$file" "$file.missing"
    [ "$status" -eq 1 ]
    [[ "$output" == *'unexpected match'* ]]
}

@test "R4: a bad regex fails with a scan error" {
    run refute_match -E '(' "$file"
    [ "$status" -eq 1 ]
    [[ "$output" == *'grep error (status 2)'* ]]
}

@test "R5: an unsupported option or missing pattern fails" {
    run refute_match -P x "$file"
    [ "$status" -eq 1 ]
    [[ "$output" == *'unsupported option -P'* ]]
    run refute_match -F --
    [ "$status" -eq 1 ]
    [[ "$output" == *'missing pattern'* ]]
}

@test "R6: a here-string is scanned with or without a trailing newline" {
    run refute_match absent <<< $'matched line\n'
    [ "$status" -eq 0 ]
    run refute_match matched <<< 'matched line'
    [ "$status" -eq 1 ]
}

@test "R7: recursive scans preserve both match and no-match statuses" {
    run refute_match -r absent "$BATS_TEST_TMPDIR/input"
    [ "$status" -eq 0 ]
    run refute_match -r matched "$BATS_TEST_TMPDIR/input"
    [ "$status" -eq 1 ]
}

@test "R8: inverted matching and combined exact/fixed flags are supported" {
    run refute_match -v gemini <<< $'gemini a\ngemini b'
    [ "$status" -eq 0 ]
    run refute_match -v gemini <<< $'gemini a\ncodex b'
    [ "$status" -eq 1 ]
    run refute_match -xF 'matched' "$file"
    [ "$status" -eq 0 ]
    run refute_match -xF 'matched line' "$file"
    [ "$status" -eq 1 ]
}

@test "R9: a match fails even with stderr closed" {
    local rc=0
    refute_match matched "$file" 2>&- || rc=$?
    [ "$rc" -ne 0 ]
}

assert_quiet_grep_without_redirection() {
    local definition calls
    # Bash joins continuation lines in the function definition.
    definition=$(declare -f refute_match) || return 1
    calls=$(grep -E '^[[:space:]]*grep[[:space:]]' <<< "$definition") || return 1
    [[ "$calls" != *$'\n'* && "$calls" == *' -q '* ]] || return 1
    if [[ "$calls" == *'>'* ]]; then
        echo 'grep call has output redirection' >&2
        return 1
    fi
}

@test "R10: the helper runs grep quietly without output redirection" {
    assert_quiet_grep_without_redirection
}

@test "R10 negative control: output redirection on a continuation line is rejected" {
    local fixture="$BATS_TEST_TMPDIR/refute-match.bash" line
    while IFS= read -r line; do
        if [[ "$line" == '    grep -q '* ]]; then
            printf '%s \\\n        >/dev/null || %s\n' "${line%%' || '*}" "${line#*' || '}"
        else
            printf '%s\n' "$line"
        fi
    done < "$BATS_TEST_DIRNAME/../helpers/refute-match.bash" > "$fixture"
    unset -f refute_match
    source "$fixture"
    run --separate-stderr assert_quiet_grep_without_redirection
    [ "$status" -eq 1 ]
    [ "$stderr" = 'grep call has output redirection' ]
}
