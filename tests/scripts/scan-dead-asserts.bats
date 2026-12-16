#!/usr/bin/env bats
# Fixture tests for scripts/scan-dead-asserts.sh (advisory scanner, never run on the repo in CI).

setup() {
    bats_require_minimum_version 1.5.0
    ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    SCAN="${SCAN_OVERRIDE:-$ROOT/scripts/scan-dead-asserts.sh}"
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

# Boundary corpus (#402): one inline file per B-row of the plan, shared by S16-S47 and S50.
write_boundary_corpus() {
    B="$BATS_TEST_TMPDIR/b"
    mkdir -p "$B"
    _w() { local f=$1; shift; printf '%s\n' "$@" > "$B/$f"; }
    _w b1 'echo hi # note \' '! grep -q hidden "$f"'
    _w b1b 'foo # see C:\dir\' '! grep -q hidden "$f"'
    _w b2 'echo foo\\' '! grep -q a "$f"'
    _w b3 'echo foo\ ' '! grep -q a "$f"'
    printf 'true \\\r\n! grep -q b "$f"\r\n' > "$B/b4"
    printf 'cat <<EOT\r\nbody\r\nEOT\r\n! grep -q a "$f"\r\n' > "$B/b5"
    _w b6 "! foo 'a # b' \\" '    || false'
    _w b7 '! foo "a # b" \' '    || false'
    _w b8 '! foo a#b \' '    || false'
    _w b8b 'echo a;# c \' '! grep -q a "$f"'
    _w b9 'x=$((1<<SHIFT))' '! grep -q a "$f"'
    _w b10 '(( a << 2 ))' '! grep -q a "$f"'
    _w b10b '(( (a) << B ))' '! grep -q a "$f"'
    _w b11 'x=$((1+2)); cat <<EOT' '! grep -q inbody "$f"' 'EOT' '! grep -q after "$f"'
    printf 'cat <<-EOT\n\t! grep -q inbody "$f"\n\tEOT\n! grep -q after "$f"\n' > "$B/b12"
    _w b13 "cat <<'Q'" '! grep -q inbody "$f"' 'Q' '! grep -q after "$f"'
    _w b13b 'cat <<"Q"' '! grep -q inbody "$f"' 'Q' '! grep -q after "$f"'
    _w b14 'cat <<<EOT' '! grep -q a "$f"'
    _w b15 'cat <<A <<B' '! grep -q inA "$f"' 'A' '! grep -q inB "$f"' 'B' '! grep -q after "$f"'
    _w b16 "cat <<'EOT'" 'foo \' '! grep -q inbody "$f"' 'EOT' '! grep -q after "$f"'
    _w b16a "cat <<'EOT'" 'foo \' 'EOT' '! grep -q after "$f"'
    _w b16c 'cat <<EOT' 'foo \' 'EOT' '! grep -q inbody "$f"' 'EOT' '! grep -q after "$f"'
    _w b17 'cat <<EOT' '! grep -q inbody "$f"'
    printf '! grep -q a "$f"' > "$B/b18"
    printf '! grep -q a "$f" \\' > "$B/b18b"
    _w b19 "run bash -c '" '! grep -q inq "$f"' "'" '! grep -q after "$f"'
    _w b19b 'echo "a' 'b <<EOT"' '! grep -q a "$f"'
    _w b20 'foo # see <<EOT' '! grep -q a "$f"' 'cat <<EOT' 'x' 'EOT'
    _w b21 'x=$(cat <<EOT' '! grep -q inbody "$f"' 'EOT' ')' '! grep -q after "$f"'
    _w b22 'cat <<EOT \' '&& true' '! grep -q inbody "$f"' 'EOT'
    _w b23 'foo \' '! grep -q x "$f"'
    _w b24 "cat <<'! grep -q x f'" 'body' '! grep -q x f' '! grep -q after "$f"'
    _w b25 "echo \$'it\\'s' # c \\" '! grep -q a "$f"'
    _w b26 'x=1 # a\' 'run grep -q a "$f"' '[ "$status" -ne 0 ]'
    # R1 rows (#406): each opener level is followed by an N2 pair and a P1 block, T
    local T=('run grep -q a f' '[ "$status" -ne 0 ]' 'if grep -q b f; then fail; fi') q="it's \"q"
    _w r1 'x="$(cat <<EOF' "$q" 'EOF' ')"' "${T[@]}"
    _w r2 'x=$(cat <<EOF' "$q" 'EOF' ')' "${T[@]}"
    _w r3a 'x="`cat <<EOF' "$q" 'EOF' '`"' "${T[@]}"
    _w r3b 'x="`cat <<EOF`"' "${T[@]}"
    _w r4 'x="$( echo $(cat <<A) )"' "$q" 'A' "${T[@]}"
    _w r4b 'x="$( echo $(cat <<A' "$q" 'A' ') )"' "${T[@]}"
    _w r6 'x=$(cat <<EOF)' "$q" 'EOF' "${T[@]}"
    _w r7 'cat <<EOF "a' 'b"' "$q" 'EOF' "${T[@]}"
    _w r8 'cat <<EOF $(echo' ')' "$q" 'EOF' "${T[@]}"
    _w r9 'x="$(cat <<EOF)' "$q" 'EOF' '"' "${T[@]}"
    _w r10 'cat <<EOF' "${T[@]}" 'EOF'
    _w r11 'x=$(echo $((1+2))' ')' '! foo bar'
    _w r12 "cat <<A <<'B'" 'a' 'A' 'x \' 'B' '! grep -q after f'
    _w r13 '# c' '' 'x=$(cat <<EOF' 'b' 'EOF' ')' 'a \' 'b'
    : > "$B/empty"
}

# scan one corpus file (prefix SCAN_DEAD_ASSERTS_TRACE=1 for classes); exit status is always 0
scan_b() {
    write_boundary_corpus
    run --separate-stderr bash "$SCAN" "$B/$1"
    [ "$status" -eq 0 ]
}

# exact stdout: one finding <file>:<line>:<rule>:<text>
out_is() { [ "$output" = "$B/$1:$2:$3:$4" ]; }
has() { [[ "$stderr" == *"$1"* ]]; }
# exact stdout: the N2 pair of T at line $2 and its P1 block two lines later
np1() { scan_b "$1"; [ "$output" = "$B/$1:$2:N2:run grep -q a f"$'\n'"$B/$1:$(($2 + 2)):P1:if grep -q b f; then fail; fi" ]; }
no_unterm() { [[ "$stderr" != *unterminated* ]]; }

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
    [[ "$stderr" == *"heredoc body (line 2): $BATS_TEST_TMPDIR/c.txt:3:N1:"* ]]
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
    [[ "$stderr" == *"heredoc body (line 2): $FX/h2.bats.txt:3:N1:! grep -q a"* ]]
}

@test "S15: a closed <<-'EOT' heredoc is skipped and scanning resumes after it (h3)" {
    run --separate-stderr bash "$SCAN" "$FX/h3.bats.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "$FX/h3.bats.txt:5:N1:! grep -q after \"\$f\"" ]
    [[ "$stderr" != *"unterminated"* ]]
}

@test "S16: a trailing comment ending in a backslash never continues (B1, B1b)" {
    scan_b b1; out_is b1 2 N1 '! grep -q hidden "$f"'
    scan_b b1b; out_is b1b 2 N1 '! grep -q hidden "$f"'
}
@test "S17: an escaped backslash at end of line does not continue (B2)" { scan_b b2; out_is b2 2 N1 '! grep -q a "$f"'; }
@test "S18: an escaped trailing space does not continue (B3)" { scan_b b3; out_is b3 2 N1 '! grep -q a "$f"'; }
@test "S19: backslash then CR does not continue, CR is data (B4)" { scan_b b4; out_is b4 2 N1 '! grep -q b "$f"'$'\r'; }

@test "S20: a CRLF tag keeps its CR, as bash does, so the CRLF terminator closes it (B5)" {
    scan_b b5; out_is b5 4 N1 '! grep -q a "$f"'$'\r'; no_unterm
}

@test "S21: a hash inside single quotes is no comment, the join reaches || false (B6)" { scan_b b6; assert_scanned_clean; }
@test "S22: a hash inside double quotes is no comment, the join reaches || false (B7)" { scan_b b7; assert_scanned_clean; }
@test "S23: a hash inside a word is no comment, the join reaches || false (B8)" { scan_b b8; assert_scanned_clean; }
@test "S24: a hash after a semicolon starts a comment that never continues (B8b)" { scan_b b8b; out_is b8b 2 N1 '! grep -q a "$f"'; }
@test "S25: << inside \$(( )) is no heredoc (B9)" { scan_b b9; out_is b9 2 N1 '! grep -q a "$f"'; no_unterm; }
@test "S26: << inside (( )) is no heredoc (B10)" { scan_b b10; out_is b10 2 N1 '! grep -q a "$f"'; no_unterm; }
@test "S27: << inside nested (( (a) )) is no heredoc (B10b)" { scan_b b10b; out_is b10b 2 N1 '! grep -q a "$f"'; no_unterm; }

@test "S28: a heredoc after a closed \$(( )) on the same line is found (B11)" {
    scan_b b11; out_is b11 4 N1 '! grep -q after "$f"'; has "heredoc body (line 1): $B/b11:2:N1:! grep -q inbody"
}
@test "S29: <<- strips tabs before the terminator compare (B12)" {
    scan_b b12; out_is b12 4 N1 '! grep -q after "$f"'; has "heredoc body (line 1): $B/b12:2:N1:! grep -q inbody"
}
@test "S30: a single-quoted tag is unquoted for the terminator (B13)" {
    scan_b b13; out_is b13 4 N1 '! grep -q after "$f"'; has "heredoc body (line 1): $B/b13:2:N1:! grep -q inbody"
}
@test "S31: a double-quoted tag is unquoted for the terminator (B13b)" {
    scan_b b13b; out_is b13b 4 N1 '! grep -q after "$f"'; has "heredoc body (line 1): $B/b13b:2:N1:! grep -q inbody"
}
@test "S32: a <<< here-string opens no heredoc (B14)" { scan_b b14; out_is b14 2 N1 '! grep -q a "$f"'; no_unterm; }

@test "S33: two openers on one line read their bodies in order (B15)" {
    SCAN_DEAD_ASSERTS_TRACE=1 scan_b b15; out_is b15 6 N1 '! grep -q after "$f"'
    has "heredoc body (line 1): $B/b15:2:N1:"; has "heredoc body (line 1): $B/b15:4:N1:"; has trace:3:term; has trace:5:term
}
@test "S34a: a quoted-tag body line ending in a backslash does not hide the terminator (B16b)" {
    scan_b b16a; out_is b16a 4 N1 '! grep -q after "$f"'; no_unterm
}
@test "S34b: a body line after a body line ending in a backslash is still examined (B16)" {
    scan_b b16; out_is b16 5 N1 '! grep -q after "$f"'; has "heredoc body (line 1): $B/b16:3:N1:! grep -q inbody"
}
@test "S35: an unquoted-tag body joins backslash-newline before the terminator (B16c)" {
    SCAN_DEAD_ASSERTS_TRACE=1 scan_b b16c; out_is b16c 6 N1 '! grep -q after "$f"'
    has trace:3:body; has trace:5:term; has "heredoc body (line 1): $B/b16c:4:N1:"
}
@test "S36: an unterminated heredoc body is still examined (B17)" {
    scan_b b17; [ -z "$output" ]
    has "heredoc body (line 1): $B/b17:2:N1:! grep -q inbody"; has "unterminated heredoc in $B/b17 (opened line 1)"
}
@test "S37: a last line without a newline is examined in full (B18)" { scan_b b18; out_is b18 1 N1 '! grep -q a "$f"'; }
@test "S38: a backslash at EOF still runs the rules and is named (B18b)" {
    scan_b b18b; out_is b18b 1 N1 '! grep -q a "$f" '; has "unterminated quote or continuation in $B/b18b (opened line 1)"
}
@test "S39: a line inside a multi-line single quote goes to stderr as quoted (B19)" {
    scan_b b19; out_is b19 4 N1 '! grep -q after "$f"'; has "quoted (line 1): $B/b19:2:N1:! grep -q inq"
}
@test "S40: << inside a multi-line double quote opens no heredoc (B19b)" { scan_b b19b; out_is b19b 3 N1 '! grep -q a "$f"'; no_unterm; }
@test "S41: << inside a comment opens no heredoc (B20)" { scan_b b20; out_is b20 2 N1 '! grep -q a "$f"'; no_unterm; }
@test "S42: a heredoc opened inside \$( starts at the next newline (B21)" {
    scan_b b21; out_is b21 5 N1 '! grep -q after "$f"'; has "heredoc body (line 1): $B/b21:2:N1:"; no_unterm
}
@test "S43: an opener on a continued line starts the body after the logical line (B22)" {
    SCAN_DEAD_ASSERTS_TRACE=1 scan_b b22
    has trace:2:joined; has trace:3:body; has trace:4:term; has "heredoc body (line 1): $B/b22:3:N1:"
}
@test "S44: a line joined by a real continuation goes to stderr as joined (B23)" {
    scan_b b23; [ -z "$output" ]; has "joined (line 1): $B/b23:2:N1:! grep -q x"
}
@test "S45: a terminator line that is a live assert goes to stderr (B24)" {
    scan_b b24; out_is b24 4 N1 '! grep -q after "$f"'; has "heredoc terminator (line 1): $B/b24:3:N1:! grep -q x f"
}
@test "S46: an ANSI-C quote with an escaped quote, then a comment backslash (B25)" { scan_b b25; out_is b25 2 N1 '! grep -q a "$f"'; }
@test "S47: N2 after a trailing-comment backslash (B26)" { scan_b b26; out_is b26 2 N2 'run grep -q a "$f"'; }

@test "S48: a failing awk is named with its exit status and not counted (B27)" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '%s\n' '#!/bin/sh' "printf 'x:1:N1:! fake\\n'" 'exit 2' > "$BATS_TEST_TMPDIR/bin/awk"
    chmod +x "$BATS_TEST_TMPDIR/bin/awk"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]; has "scan failed: $FX/n1.bats.txt (awk exit 2)"; has "scanned 0 files"
}

@test "S49: scanned N files counts a file read to EOF with an unterminated heredoc (B28)" {
    scan_b b17; has "scanned 1 files"; has "unterminated heredoc"
    grep -q 'counts files that awk read to EOF' "$SCAN"
}

@test "S50: every physical line of every corpus file is traced exactly once (coverage only)" {
    write_boundary_corpus
    local f want got
    for f in "$B"/*; do
        want=$(awk 'END { print NR }' "$f")
        got=$(SCAN_DEAD_ASSERTS_TRACE=1 bash "$SCAN" "$f" 2>&1 >/dev/null | sed -n 's/^trace:\([0-9]*\):[a-z]*$/\1/p' | sort -n)
        [ "$got" = "$(seq 1 "$want")" ] || { echo "coverage: $f want 1..$want got: $got" >&2; return 1; }
    done
}

@test "S51: an operand that looks like an awk assignment is read as a file (B29)" {
    cd "$BATS_TEST_TMPDIR"
    printf '! grep -q a f\n' > 'a=b.bats'
    run --separate-stderr bash "$SCAN" 'a=b.bats'
    [ "$status" -eq 0 ]; [ "$output" = 'a=b.bats:1:N1:! grep -q a f' ]
}

# R1 (#406): a heredoc body starts at the first newline at its opener level
@test "S52: \"\$(cat <<EOF keeps the N2 and P1 after its ) on stdout (R1)" { np1 r1 5; }
@test "S53: \$(cat <<EOF with ) after the terminator keeps N2 and P1 (R2)" { np1 r2 5; }
@test "S54: a backtick opener inside double quotes, multi-line and closed on its line (R3)" { np1 r3a 5; np1 r3b 2; }
@test "S55: nested \"\$( \$(cat <<A) )\" on one line and across lines (R4)" { np1 r4 4; np1 r4b 5; }
@test "S56: opener and ) on one line, the body follows the line (R6)" { np1 r6 4; }
@test "S57: a quote opened after the opener defers the body (R7)" { np1 r7 5; }
@test "S58: a \$( opened after the opener defers the body (R8)" { np1 r8 5; }
@test "S59: a quote enclosing a closed \$( does not defer the body (R9)" { np1 r9 5; }
@test "S60: N2 and P1 inside a heredoc body reach stderr (R10)" {
    scan_b r10; [ -z "$output" ]
    has "heredoc body (line 1): $B/r10:2:N2:run grep -q a f"; has "heredoc body (line 1): $B/r10:4:P1:if grep -q b f;"
}
@test "S61: \$(( )) closes with )) inside \$(, and a bare ! cmd is N1 (R11)" {
    SCAN_DEAD_ASSERTS_TRACE=1 scan_b r11; out_is r11 3 N1 '! foo bar'; has trace:2:quoted
}
@test "S62: the second queued opener keeps its own quoted-tag flag (R12)" { scan_b r12; out_is r12 6 N1 '! grep -q after f'; no_unterm; }
@test "S63: each line gets its expected class (R13)" {
    SCAN_DEAD_ASSERTS_TRACE=1 scan_b r13
    [ "$(printf '%s\n' "$stderr" | grep '^trace:' | tr '\n' ' ')" = "trace:1:comment trace:2:blank trace:3:start trace:4:body trace:5:term trace:6:quoted trace:7:start trace:8:joined " ]
}

@test "S9: the scanner is not referenced from any workflow (advisory only)" {
    run grep -rn 'scan-dead-asserts' "$ROOT/.github"
    [ "$status" -eq 1 ]
}
