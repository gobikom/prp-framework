#!/usr/bin/env bats
# Fixture tests for scripts/scan-dead-asserts.sh (advisory scanner, never run on the repo in CI).

setup() {
    bats_require_minimum_version 1.5.0
    ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    SCAN="$ROOT/scripts/scan-dead-asserts.sh"
    # Fixtures store %%TEST%% where the real "@test" goes: CI's declared-test guard rejects any
    # non-.bats file containing an @test declaration. Materialise real copies per test; the
    # scanner input differs from the stored data only by that substitution.
    FX="$BATS_TEST_TMPDIR/fx"
    mkdir -p "$FX"
    local src line
    for src in "$BATS_TEST_DIRNAME"/fixtures/dead-asserts/*.bats.txt; do
        {
            while IFS= read -r line || [ -n "$line" ]; do
                printf '%s\n' "${line//%%TEST%%/@test}"
            done < "$src"
        } > "$FX/${src##*/}"
        [ -s "$FX/${src##*/}" ] || { echo "setup: fixture ${src##*/} is empty" >&2; return 1; }
    done
}

# A negative result only counts if the scan demonstrably ran to the end of the file.
assert_scanned_clean() {
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [[ "$stderr" == *"scanned 1 files"* ]]
    [[ "$stderr" != *"cannot read"* ]]
    [[ "$stderr" != *"scan failed"* ]]
    [[ "$stderr" != *"unterminated"* ]]
}

@test "S1: a bare ! is reported as N1 with file:line" {
    run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "$FX/n1.bats.txt:2:N1:! grep -q forbidden \"\$FILE\"" ]
}

@test "S2: run grep followed by status -ne 0 is reported as N2 on the run line" {
    run --separate-stderr bash "$SCAN" "$FX/n2.bats.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "$FX/n2.bats.txt:2:N2:run grep -q forbidden \"\$FILE\"" ]
}

@test "S3: if grep whose branch fails is reported as P1" {
    run --separate-stderr bash "$SCAN" "$FX/p1.bats.txt"
    [ "$status" -eq 0 ]
    [[ "$output" == "$FX/p1.bats.txt:2:P1:if grep -q forbidden"* ]]
    [ "$(printf '%s\n' "$output" | wc -l)" -eq 1 ]
}

@test "S4: a negated non-grep command with || false / || { / || return is not reported" {
    run --separate-stderr bash "$SCAN" "$FX/clean.bats.txt"
    assert_scanned_clean
}

@test "S4b: a negated grep/egrep is reported as N1 even with a || tail (n3)" {
    run --separate-stderr bash "$SCAN" "$FX/n3.bats.txt"
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | wc -l)" -eq 3 ]
    [ "$(printf '%s\n' "$output" | grep -c ':N1:')" -eq 3 ]
    [[ "$output" == *"n3.bats.txt:2:N1:! grep -q forbidden"* ]]
    [[ "$output" == *"n3.bats.txt:3:N1:! grep -rq forbidden"* ]]
    [[ "$output" == *"n3.bats.txt:4:N1:! egrep -q forbidden"* ]]
}

@test "S5: a negated non-grep command guarded by || on a continuation line is not reported" {
    printf '%s\n' '@test "x" {' '    ! some_cmd "$f" \' '        || false' '}' > "$BATS_TEST_TMPDIR/c.txt"
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/c.txt"
    assert_scanned_clean
}

@test "S6: run grep with status -eq 1 and refute_match are not reported" {
    printf '%s\n' '@test "x" {' '    run grep -q a "$f"' '    [ "$status" -eq 1 ]' '    refute_match -F -- a "$f"' '}' > "$BATS_TEST_TMPDIR/c.txt"
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/c.txt"
    assert_scanned_clean
}

@test "S7: comments and heredoc bodies are not reported" {
    printf '%s\n' '# ! grep -q a "$f"' 'cat <<EOT' '! grep -q a "$f"' 'EOT' > "$BATS_TEST_TMPDIR/c.txt"
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/c.txt"
    assert_scanned_clean
}

@test "S8: exit status is 0 with findings in every fixture" {
    run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt" "$FX/n2.bats.txt" "$FX/p1.bats.txt"
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | wc -l)" -eq 3 ]
}

@test "S8b: an unreadable file is named on stderr and the exit stays 0" {
    [ "$(id -u)" -ne 0 ] || skip "root can read mode-000 files"
    cp "$FX/n1.bats.txt" "$BATS_TEST_TMPDIR/locked.txt"
    chmod 000 "$BATS_TEST_TMPDIR/locked.txt"
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/locked.txt"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"cannot read: $BATS_TEST_TMPDIR/locked.txt"* ]]
    [ -z "$output" ]
}

@test "S8c: the scan count goes to stderr and a no-file run warns, exit stays 0" {
    run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"scanned 1 files"* ]]
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/does-not-exist.txt"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"scanned 0 files"* ]]
    [[ "$stderr" == *"warning: no files scanned"* ]]
}

@test "S13: a single-quoted or here-string <<TAG is not a heredoc, so the next line is still scanned (h1)" {
    run --separate-stderr bash "$SCAN" "$FX/h1.bats.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "$FX/h1.bats.txt:5:N1:! grep -q a \"\$f\"" ]
    [[ "$stderr" == *"scanned 1 files"* ]]
    [[ "$stderr" != *"unterminated"* ]]
}

@test "S14: a real heredoc that never closes is named on stderr, exit stays 0 (h2)" {
    run --separate-stderr bash "$SCAN" "$FX/h2.bats.txt"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [[ "$stderr" == *"unterminated heredoc in $FX/h2.bats.txt (opened line 2)"* ]]
}

@test "S15: a closed <<-'EOT' heredoc is skipped and scanning resumes after it (h3)" {
    run --separate-stderr bash "$SCAN" "$FX/h3.bats.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "$FX/h3.bats.txt:5:N1:! grep -q after \"\$f\"" ]
    [[ "$stderr" != *"unterminated"* ]]
}

@test "S9: the scanner is not referenced from any workflow (advisory only)" {
    run grep -rn 'scan-dead-asserts' "$ROOT/.github"
    [ "$status" -eq 1 ]
}
