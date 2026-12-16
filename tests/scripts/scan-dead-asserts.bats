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

# Boundary corpus (#402): the #406 b/r rows verbatim, then the c, NR and red-team rows of the v3 plan.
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
    # c rows (v3 plan): #402 Medium, #403 R2, probes, #406 R2 comments 7780098563 / 7780100289
    _w c1 '# note \' '! grep -q y f'
    _w c2 'x=1 # a\' 'if grep -q a f; then' '  fail' 'fi'
    _w c3 'run grep -q a f' '[ "$output" = "" ]' '[ "$status" -ne 0 ]'
    _w c4 'cat <<EOT' 'run grep -q a f' '[ "$status" -ne 0 ]' 'EOT'
    _w c5 '! run_check "a||b"'
    _w c6a "run grep -q x f \`#'\`" '[ "$status" -ne 0 ] # '"'\`"
    _w c6b "run grep -q x f; echo \"\${m:-\"it's\"}\"" '[ "$status" -ne 0 ]' "# '"
    _w c6c "run grep -q x f; true || echo \$(( ')' ))" '[ "$status" -ne 0 ]' "# '"
    _w c6d 'run grep -q x f; : $[1<<2]' '[ "$status" -ne 0 ]'
    _w c7a 'run grep -q x f`' '[ "$status" -ne 0 ]' '#| `'
    _w c7b 'x=`echo a #c`' '! grep -q x f'
    _w c8 'cat <<A $(cat <<B' 'inB' 'B' ')' 'inA' 'A' '! grep -q x f'
    _w c8b 'cat <<A $(cat <<B' 'inB' 'B' ')' '! grep inA' 'A' '! grep -q x f'
    # NR rows (red team against the net); NR3 and c12 are syntax-error inputs for bash
    printf '!\tgrep -q x f\n' > "$B/nr1"
    _w nr3 '! foo \\' '|| false'
    _w nr6 'run grep -q a f' 'run true' '[ "$status" -ne 0 ]'
    _w nr6b 'run grep -q a f' '}' '@''test "y" {' '[ "$status" -ne 0 ]'
    printf '! foo \xff\xfe bar\n' > "$B/nr9"
    # amendment rows (red team 2026-12-17)
    _w b1t 'echo hi # note \' '! grep -q hidden "$f" || true'
    _w p1t 'x=1 # a\' 'if grep -q a f; then' '  true # no fi yet' '  fail' 'fi'
    _w p1c 'x=1 # a\' 'if grep -q a f; then' '  # see fi below' '  fail' 'fi'
    _w p1c0 'if grep -q a f; then' '  # fi below' '  fail' 'fi'
    _w p1h 'x=1 # a\' 'if grep -q a f; then' '  cat <<EOT' 'fi' 'EOT' '  fail' 'fi'
    _w a10 'if grep -q a f; then' '  if true; then' '    :' '  fi' '  fail' 'fi'
    _w n2h 'x=1 # a\' 'run grep -q a f' 'cat <<EOT' 'run foo' 'EOT' '[ "$status" -ne 0 ]'
    _w n2q 'x=1 # a\' 'run grep -q a f' 'msg="' 'run foo' '"' '[ "$status" -ne 0 ]'
    _w a1 "! foo 'x\\" "|| y'"
    _w a2 '! foo "a\' '|| b"'
    _w a3 '! foo "a\"||b"'
    _w a4 '! foo $(a || b)'
    _w a5 '! [[ $x == a || $x == b ]]'
    _w a6 '! foo # note || x'
    _w a11 '! foo `a || b`'
    _w a12 '! (( a || b ))'
    printf 'run\tgrep -q a f\n[ "$status" -ne 0 ]\n' > "$B/a7"
    printf 'if\tgrep -q a f; then\n  fail\nfi\n' > "$B/a8"
    printf '!\tgrep -q a f || true\n' > "$B/a13"
    _w a9 'run  grep -q a f' '[ "$status" -ne 0 ]'
    _w full '! grep -q a f' 'foo # c \' '! grep -q b f'
    printf '! foo \\\r\n|| false\r\n' > "$B/c12"
    printf 'x=1 # a\\\n!\tgrep -q a f\n' > "$B/t1"
    printf 'x=1 # a\\\nrun\tgrep -q a f\n[ "$status" -ne 0 ]\n' > "$B/t2"
    printf 'x=1 # a\\\nif\tgrep -q a f; then\n  fail\nfi\n' > "$B/t3"
    printf '! foo %s || true\n' "$(printf 'x%.0s' {1..5000})" > "$B/m3b"
    # R1 rows (#408 R1): the net makes no exemption; every open P1 window survives
    _w i2a '! foo; bar || baz'
    _w i2b '! echo ${x:-||}'
    _w i2c '! diff <(a || b) f'
    _w i2d '! { a || b; }'
    _w i2e '! cat f && echo; true || x'
    _w bs '! foo \' '    || return 1'
    _w nest 'if grep a f; then' '  if grep b f; then :; fi' '  false' 'fi'
    _w nest2 'if grep a f; then' '  if grep b f; then' '    false' '  fi' 'fi'
    _w seq 'if grep a f; then' '  false' 'fi' 'if grep b f; then' '  :' 'fi'
    _w p1b 'if grep a f; then :; fi' '}' '@''test "y" {' '  false'
    # E4: review-clone.bats:35 and review-clone-wiring.bats:93, 100, 234, verbatim (real exempt idioms)
    _w e4 '  ! git -C "$root/clone" symbolic-ref -q HEAD || return 1' \
        '    ! prose "$f" | grep -qF '\''review-clone.sh" create'\'' || { echo "prose: $f kept a fenced line" >&2; return 1; }' \
        '    ! text "$f" | grep -nF '\''git worktree'\'' || { echo "b1: $f mentions git worktree" >&2; return 1; }' \
        '    ! prose "$f" all | grep -E '\''\$REVIEW_CLONE([^_]|$)'\'' || { echo "b11: $f prose names a bare \$REVIEW_CLONE" >&2; return 1; }'
    # v4 rows (#402 v4): line 1 opens a test, so the candidate head is on line 2
    local H='@''test a {' i
    _w col0n2 "$H" '  run grep -q s o' '  {' '    :' '}' '  [ "$status" -ne 0 ]' '}'
    _w col0str "$H" '  run grep -q s o' '  msg="' '}"' '  [ "$status" -ne 0 ]' '}'
    _w col0p1 "$H" '  if grep -q s o; then' '    : fi' '    cat <<EOF' '}' 'EOF' '    fail "f"' '  fi' '}'
    _w twotest "$H" '  :' '}' '@''test b {' '  run grep -q a f' '  ! grep -q b f' '}'
    printf '%s\r\n' "$H" '  ! foo \' '  || false' '}' > "$B/crlfn1"
    printf '%s\r\n' "$H" '  if grep a f; then' '    fail' '  fi' '}' > "$B/crlfp1"
    _w tab "$H" $'\t!\tgrep a f' $'\trun\tgrep a f' $'\tif\tgrep a f; then false; fi' '}'
    _w bang_eol "$H" '  !' '}'
    _w hparen "$H" '  !(grep a f)' '}'
    _w hlt "$H" '  !<f grep a' '}'
    _w hgt "$H" '  !>/dev/null grep a f' '}'
    _w hbs "$H" '  !\' ' grep a f' '}'
    _w ifbs "$H" '  if ! \' '    grep a f; then false; fi' '}'
    _w ifnl "$H" '  if' '    grep a f; then false; fi' '}'
    _w runbs "$H" '  run \' '    grep a f' '  [ "$status" -ne 0 ]' '}'
    _w runbs2 "$H" '  run\' ' grep a f' '  [ "$status" -ne 0 ]' '}'
    _w ifbang "$H" '  if ! grep a f; then :; fi' '}'
    _w runbang "$H" '  run ! grep a f' '}'
    # a NUL byte at each position of a head (nul7: two NULs before the head on line 1)
    local nul=('\000  ! grep a f' '  \000! grep a f' '  !\000 grep a f' '  ! gr\000ep a f' '  ru\000n grep a f'
        '  i\000f grep a f; then false; fi' '  ! foo\000 || true')
    for i in 0 1 2 3 4 5 6; do printf "%s\n${nul[i]}\n}\n" "$H" > "$B/nul$i"; done
    printf '\000\000! grep a f\n' > "$B/nul7"
}

# expect ROW STDOUT STDERR: exit 0, each n:RULE in STDOUT is a stdout finding, each in STDERR a
# lexer-disagreement, and neither stream reports anything else.
expect() {
    local f=$B/$1 k no=0 ne=0
    run --separate-stderr bash "$SCAN" "$f"
    [ "$status" -eq 0 ] && [[ "$stderr" == *"scanned 1 files"* ]] || { echo "$1: status $status: $stderr" >&2; return 1; }
    for k in $2; do
        no=$((no + 1))
        [[ $'\n'"$output" == *$'\n'"$f:${k%%:*}:${k#*:}:"* ]] || { echo "$1: $k not on stdout: $output" >&2; return 1; }
    done
    for k in $3; do
        ne=$((ne + 1))
        [[ "$stderr" == *"lexer-disagreement (line ${k%%:*}): $f:${k%%:*}:${k#*:}:"* ]] || { echo "$1: $k not on stderr: $stderr" >&2; return 1; }
    done
    [ "$(printf '%s' "$output" | grep -cF "$f:")" -eq "$no" ] || { echo "$1: stdout is not exactly '$2': $output" >&2; return 1; }
    [ "$(printf '%s' "$stderr" | grep -c '^lexer-disagreement')" -eq "$ne" ] || { echo "$1: stderr is not exactly '$3': $stderr" >&2; return 1; }
}

# rows are ROW|STDOUT|STDERR
check_rows() {
    write_boundary_corpus
    local r f o e
    for r in "$@"; do IFS='|' read -r f o e <<< "$r"; expect "$f" "$o" "$e" || return 1; done
}

NP='5:N2 7:P1'
ROWS_B=('b1||2:N1' 'b1b||2:N1' 'b2||2:N1' 'b3||2:N1' 'b4||2:N1' 'b5||4:N1' 'b6||1:N1' 'b7||1:N1' 'b8||1:N1' 'b8b||2:N1'
    'b9||2:N1' 'b10|2:N1|' 'b10b||2:N1' 'b11|4:N1|2:N1' 'b12|4:N1|2:N1' 'b13|4:N1|2:N1' 'b13b|4:N1|2:N1'
    'b14|2:N1|' 'b15|4:N1 6:N1|2:N1' 'b16|5:N1|3:N1' 'b16a|4:N1|' 'b16c|4:N1 6:N1|' 'b17||2:N1' 'b18|1:N1|'
    'b18b|1:N1|' 'b19|2:N1 4:N1|' 'b19b||3:N1' 'b20|2:N1|' 'b21|5:N1|2:N1' 'b22||3:N1' 'b23||2:N1'
    'b24|3:N1 4:N1|' 'b25||2:N1' 'b26||2:N2')
ROWS_R=("r1|$NP|" "r2|$NP|" "r3a|$NP|" 'r3b|2:N2 4:P1|' 'r4|4:N2 6:P1|' "r4b|$NP|" 'r6|4:N2 6:P1|' "r7|$NP|"
    "r8|$NP|" "r9|$NP|" 'r10||2:N2 4:P1' 'r11|3:N1|' 'r12|6:N1|' 'r13||' 'empty||')
ROWS_C=('c1|2:N1|' 'c2||2:P1' 'c3||1:N2' 'c4||2:N2' 'c5||1:N1' 'c6a|1:N2|' 'c6b|1:N2|' 'c6c|1:N2|' 'c6d|1:N2|'
    'c7a|1:N2|' 'c7b|2:N1|' 'c8|7:N1|' 'c8b|7:N1|5:N1' 'nr1||1:N1' 'nr3||1:N1' 'nr6||1:N2' 'nr6b||1:N2' 'nr9|1:N1|')
ROWS_A=('b1t||2:N1' 'p1t||2:P1' 'p1c||2:P1' 'p1c0|1:P1|' 'p1h||2:P1' 'a10||1:P1' 'n2h||2:N2' 'n2q||2:N2'
    'a1||1:N1' 'a2||1:N1' 'a3||1:N1' 'a4||1:N1' 'a5||1:N1' 'a6||1:N1' 'a11||1:N1' 'a12||1:N1'
    'a7||1:N2' 'a8||1:P1' 'a13||1:N1' 'a9||1:N2' 't1||2:N1' 't2||2:N2' 't3||2:P1' 'full|1:N1|3:N1' 'c12||1:N1' 'm3b||1:N1' 'e4||1:N1 2:N1 3:N1 4:N1')
ROWS_R1=('i2a||1:N1' 'i2b||1:N1' 'i2c||1:N1' 'i2d||1:N1' 'i2e||1:N1' 'bs||1:N1'
    'nest||1:P1 2:P1' 'nest2|2:P1|1:P1' 'seq|1:P1|4:P1' 'p1b||1:P1')
ROWS_V4=('col0n2||2:N2' 'col0str||2:N2' 'col0p1||2:P1' 'twotest|6:N1|5:N2' 'crlfn1||2:N1' 'crlfp1|2:P1|' 'tab||2:N1 3:N2 4:P1'
    'bang_eol||2:N1' 'hparen||2:N1' 'hlt||2:N1' 'hgt||2:N1' 'hbs|2:N1|' 'ifbs|2:P1|' 'ifnl||2:P1' 'runbs||2:N2' 'runbs2||2:N2'
    'ifbang||2:P1' 'runbang||' 'nul0||2:N1' 'nul1||2:N1' 'nul2||2:N1' 'nul3|2:N1|' 'nul4||2:N2' 'nul5||2:P1' 'nul6||2:N1' 'nul7||1:N1')

# a stub awk: STUB_STAGE (lexer|net) exits 3, or with STUB_JUNK=1 prints junk and exits 0
stub_awk() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '%s\n' '#!/bin/sh' 'case "$*" in *"scan-dead-asserts:$STUB_STAGE"*)' \
        '  [ -n "${STUB_JUNK:-}" ] && { echo junk; exit 0; }; exit 3;; esac' 'exec "$REAL_AWK" "$@"' > "$BATS_TEST_TMPDIR/bin/awk"
    chmod +x "$BATS_TEST_TMPDIR/bin/awk"
    export REAL_AWK; REAL_AWK=$(command -v awk)
}

# put awk $1 first on PATH (a symlink), or skip
use_awk() {
    local a; a=$(command -v "$1") || skip "$1 not installed"
    mkdir -p "$BATS_TEST_TMPDIR/$1"; ln -sf "$a" "$BATS_TEST_TMPDIR/$1/awk"
    PATH="$BATS_TEST_TMPDIR/$1:$PATH"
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

@test "S4: a negated non-grep command with || false / || { / || return is not reported on stdout" {
    run --separate-stderr bash "$SCAN" "$FX/clean.bats.txt"
    assert_scanned_clean
    [ "$(printf '%s\n' "$stderr" | sed -n 's/^lexer-disagreement (line \([0-9]*\)): .*/\1/p' | tr '\n' ' ')" = "4 5 6 7 10 12 15 " ]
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

@test "S5: a negated non-grep command guarded by || on a continuation line is not reported on stdout" {
    printf '%s\n' '@test "x" {' '    ! some_cmd "$f" \' '        || false' '}' > "$BATS_TEST_TMPDIR/c.txt"
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/c.txt"
    assert_scanned_clean
    [[ "$stderr" == "lexer-disagreement (line 2): $BATS_TEST_TMPDIR/c.txt:2:N1:"* ]]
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
    [[ "$stderr" == *"lexer-disagreement (line 3): $BATS_TEST_TMPDIR/c.txt:3:N1:"* ]]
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
    [[ "$stderr" == *"lexer-disagreement (line 3): $FX/h2.bats.txt:3:N1:"* ]]
}

@test "S15: a closed <<-'EOT' heredoc is skipped and scanning resumes after it (h3)" {
    run --separate-stderr bash "$SCAN" "$FX/h3.bats.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "$FX/h3.bats.txt:5:N1:! grep -q after \"\$f\"" ]
    [[ "$stderr" != *"unterminated"* ]]
    [[ "$stderr" == *"lexer-disagreement (line 3): $FX/h3.bats.txt:3:N1:"* ]]
}

@test "S16: #406 b rows: every candidate is on stdout or stderr, never silent" { check_rows "${ROWS_B[@]}"; }
@test "S17: #406 r rows and the empty file" { check_rows "${ROWS_R[@]}"; }
@test "S18: c rows and NR rows (#402, #403 R2, #406 R2, red team against the net)" { check_rows "${ROWS_C[@]}"; }
@test "S19: red-team amendment rows (I1 windows, I2 || lines, M4 blanks, L4 CRLF, long lines)" { check_rows "${ROWS_A[@]}"; }

@test "S20: every corpus row gives the same streams under mawk" {
    use_awk mawk
    check_rows "${ROWS_B[@]}" "${ROWS_R[@]}" "${ROWS_C[@]}" "${ROWS_A[@]}" "${ROWS_R1[@]}" "${ROWS_V4[@]}"
}

@test "S21: record text with TABs and a forged record prefix is printed verbatim (NR7)" {
    printf '! foo\tO\t9\tN1\tz\n' > "$BATS_TEST_TMPDIR/nr7"
    run --separate-stderr bash "$SCAN" "$BATS_TEST_TMPDIR/nr7"
    [ "$output" = "$BATS_TEST_TMPDIR/nr7:1:N1:! foo"$'\t'O$'\t'9$'\t'N1$'\t'z ]
    [ "$stderr" = "scanned 1 files" ]
}

@test "S22: a lexer crash is named, not counted, and every candidate still reaches stderr (NR5)" {
    stub_awk
    STUB_STAGE=lexer PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]; [ -z "$output" ]
    [[ "$stderr" == *"scan failed: $FX/n1.bats.txt (lexer awk exit 3)"* ]]
    [[ "$stderr" == *"lexer-disagreement (line 2): $FX/n1.bats.txt:2:N1:! grep -q forbidden"* ]]
    [[ "$stderr" == *"scanned 0 files"* ]]
}

@test "S23: a net crash is named and not counted" {
    stub_awk
    STUB_STAGE=net PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"scan failed: $FX/n1.bats.txt (net awk exit 3)"* ]]
    [[ "$stderr" == *"scanned 0 files"* ]]
}

@test "S24: a lexer line that is not a record is passed to stderr, never dropped" {
    stub_awk
    STUB_STAGE=lexer STUB_JUNK=1 PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr bash "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]; [ -z "$output" ]
    [[ "$stderr" == *"lexer-output: junk"* ]]
    [[ "$stderr" == *"lexer-disagreement (line 2): $FX/n1.bats.txt:2:N1:"* ]]
    [[ "$stderr" == *"scanned 1 files"* ]]
}

@test "S25: a stdout write failure is a net failure, not a silent success (NR4)" {
    [ -w /dev/full ] || skip "no /dev/full"
    run --separate-stderr bash -c 'bash "$1" "$2" > /dev/full' _ "$SCAN" "$FX/n1.bats.txt"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"scan failed: $FX/n1.bats.txt (net awk exit "* ]]
    [[ "$stderr" == *"scanned 0 files"* ]]
}

@test "S26: operands that look like awk assignments, stdin or options are read as files (NR8)" {
    cd "$BATS_TEST_TMPDIR"
    local f
    for f in 'a=b.bats' 'x y.bats' '-n.bats'; do printf '! grep -q a f\n' > "./$f"; done
    printf 'x=1 # a\\\n! grep -q a f\n' > ./-
    run --separate-stderr bash "$SCAN" 'a=b.bats' - 'x y.bats' '-n.bats'
    [ "$status" -eq 0 ]
    [ "$output" = "a=b.bats:1:N1:! grep -q a f"$'\n'"x y.bats:1:N1:! grep -q a f"$'\n'"-n.bats:1:N1:! grep -q a f" ]
    [ "$stderr" = "lexer-disagreement (line 2): -:2:N1:! grep -q a f"$'\n'"scanned 4 files" ]
}

@test "S27a: a frozen fixture tree: stdout is byte-identical to main and stderr is exactly the measured lines" {
    mkdir -p "$BATS_TEST_TMPDIR/ft"; cd "$BATS_TEST_TMPDIR/ft"
    local src; for src in "$FX"/*.bats.txt; do cp "$src" "./$(basename "$src" .txt)"; done
    run --separate-stderr bash "$SCAN" *.bats
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | sha256sum | cut -d' ' -f1)" = c719f0824b5d900373a70ca6e9f2b74898d5a346787544dd3fa3d5a3339c752f ]
    [ "$stderr" = 'lexer-disagreement (line 4): clean.bats:4:N1:! some_cmd "$FILE" || false
lexer-disagreement (line 5): clean.bats:5:N1:! some_cmd "$FILE" || { echo "leaked" >&2; return 1; }
lexer-disagreement (line 6): clean.bats:6:N1:! some_cmd "$FILE" || return 1
lexer-disagreement (line 7): clean.bats:7:N1:! some_cmd "$FILE" \
lexer-disagreement (line 10): clean.bats:10:N2:run grep -q forbidden "$FILE"
lexer-disagreement (line 12): clean.bats:12:P1:if grep -q forbidden "$FILE"; then echo "just a note"; fi
lexer-disagreement (line 15): clean.bats:15:N1:! grep -q inside-heredoc "$FILE"
unterminated heredoc in h2.bats (opened line 2)
lexer-disagreement (line 3): h2.bats:3:N1:! grep -q a "$f"
lexer-disagreement (line 3): h3.bats:3:N1:! grep -q inside "$f"
scanned 8 files' ]
}

@test "S27b: the live repo tree is scanned to the end with no failed file" {
    cd "$ROOT"
    run --separate-stderr bash "$SCAN"
    [ "$status" -eq 0 ]
    [ "${stderr##*$'\n'}" = "scanned $(find tests -name '*.bats' -type f | wc -l | tr -d ' ') files" ]
    [[ "$stderr" != *"scan failed"* ]]
}

@test "S32: v4 rows: every head line is on stdout or stderr, with no window (col0 }, NUL, CRLF, TAB, split heads)" {
    check_rows "${ROWS_V4[@]}"
}

@test "S33: the net reads the file with one getline and its loop keeps no state beyond n, l, txt" {
    local net body
    net=$(sed -n "/^net='/,/^    }'\$/p" "$SCAN")
    [ "$(printf '%s\n' "$net" | grep -c getline)" -eq 1 ]
    body=$(printf '%s\n' "$net" | sed -n '/while ((r = (getline l < f)) > 0) {/,/^        }$/p' | sed '1d;$d')
    [ "$(printf '%s\n' "$body" | sed 's#/[^/]*/##g; s/"[^"]*"//g' | grep -oE '[A-Za-z_]+' | sort -u | tr '\n' ' ')" = "cand gsub if l n txt " ]
}

@test "S29: R1 rows: the net makes no exemption (#408 R1)" { check_rows "${ROWS_R1[@]}"; }

@test "S30: a stdin alias redirected from a file and a symlink are read through the canonical path (#408 R1)" {
    write_boundary_corpus
    local p
    for p in /dev/stdin /dev/fd/0 /proc/self/fd/0; do
        [ -e "$p" ] || continue
        run --separate-stderr bash "$SCAN" "$p" < "$B/nest"
        [ "$stderr" = "lexer-disagreement (line 1): $p:1:P1:if grep a f; then"$'\n'"lexer-disagreement (line 2): $p:2:P1:if grep b f; then :; fi"$'\n'"scanned 1 files" ]
    done
    ln -s "$B/nest2" "$B/lnk.bats"
    run --separate-stderr bash "$SCAN" "$B/lnk.bats"
    [ "$output" = "$B/lnk.bats:2:P1:if grep b f; then" ]
    [ "$stderr" = "lexer-disagreement (line 1): $B/lnk.bats:1:P1:if grep a f; then"$'\n'"scanned 1 files" ]
}

@test "S31: a stdin alias on a pipe is named and not counted" {
    run --separate-stderr bash -c 'printf "x\n" | bash "$1" /dev/stdin' _ "$SCAN"
    [ "$status" -eq 0 ]
    [ "$stderr" = "cannot read: /dev/stdin"$'\n'"scanned 0 files"$'\n'"warning: no files scanned" ]
}

@test "S28: big inputs finish in time under gawk and mawk (C10big, M3, c9, c11)" {
    command -v timeout > /dev/null && command -v gawk > /dev/null && command -v mawk > /dev/null || skip "needs timeout, gawk, mawk"
    local P=$BATS_TEST_TMPDIR/p a r
    mkdir -p "$P"
    awk 'BEGIN { x = "xxxxxxxxxx"; x = x x x x x x x; for (i = 0; i < 20000; i++) print "echo " x " \\"; print "true" }' > "$P/c10big"
    awk 'BEGIN { printf "! foo"; for (i = 0; i < 100000; i++) printf " abcde"; print "" }' > "$P/m3"
    awk 'BEGIN { printf "cat"; for (i = 0; i < 2000; i++) printf " <<a"; print ""; for (i = 0; i < 2000; i++) print "a" }' > "$P/c9"
    awk 'BEGIN { for (i = 0; i < 100000; i++) printf "abcde "; print "" }' > "$P/c11"
    for a in gawk mawk; do
        ( use_awk "$a"
          for r in c10big:15:0 m3:10:1 c9:15:0 c11:10:0; do
              run --separate-stderr timeout "$(echo "$r" | cut -d: -f2)" bash "$SCAN" "$P/${r%%:*}"
              [ "$status" -eq 0 ] && [ "$stderr" = "scanned 1 files" ] && [ "$(printf '%s' "$output" | grep -c ':N1:')" -eq "${r##*:}" ] ||
                  { echo "$a ${r%%:*}: status $status: $stderr" >&2; exit 1; }
          done ) || return 1
    done
}

@test "S9: the scanner is not referenced from any workflow (advisory only)" {
    run grep -rn 'scan-dead-asserts' "$ROOT/.github"
    [ "$status" -eq 1 ]
}
