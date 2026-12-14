#!/usr/bin/env bats

ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

setup() { mkdir "$BATS_TEST_TMPDIR/root"; cd "$BATS_TEST_TMPDIR/root"; }
scan() { run python3 -I "$ROOT/tests/helpers/negated-grep-scan.py" .; }
finding() { [[ "$output" == *"f.bats:$1: $2:"* ]]; }

@test "S1: statement negation is reported" {
    cat > f.bats <<'FIX'
! grep -q x f
FIX
    scan; [ "$status" -eq 1 ]; finding 1 negated
}

@test "S2: pipelines ending in grep ignore quoted separators" {
    cat > f.bats <<'FIX'
echo before
! producer | grep -qE 'a|b; c && d'
FIX
    scan; [ "$status" -eq 1 ]; finding 2 negated
}

@test "S3: pipelines ending in a different command are clean" {
    cat > f.bats <<'FIX'
! grep x f | wc -l
FIX
    scan; [ "$status" -eq 0 ]
}

@test "S4: first nonzero status comparisons report the run line" {
    cat > f.bats <<'FIX'
run grep x f; [ "$status" -ne 0 ]
run -1 --separate-stderr egrep x f
# a line between run and its assertion
[[ "${status}" != "0" ]]
run fgrep x f
[ $status -gt 0 ]
FIX
    scan; [ "$status" -eq 1 ]
    finding 1 run-status; finding 2 run-status; finding 5 run-status
}

@test "S5: exact status checks do not report a finding" {
    cat > f.bats <<'FIX'
run grep x f
[ "$status" -eq 1 ]; [ "$status" -ne 0 ]
run grep y f
[ "$status" -eq 1 ] && [ "$output" != 0 ]
FIX
    scan; [ "$status" -eq 0 ]
}

@test "S6: condition negations are not assertions" {
    cat > f.bats <<'FIX'
if ! grep x f; then :
elif ! grep x f; then :; fi
while ! grep x f; do :; done
until ! grep x f; do :; done
FIX
    scan; [ "$status" -eq 0 ]
}

@test "S7: single, double, ANSI-C and multiline quotes mask embedded negations" {
    cat > f.bats <<'FIX'
echo "escaped \"; ! grep x f"
echo '
! grep x f
'
echo $'escaped \'; ! grep x f'
echo "line one
! grep x f
line three"
FIX
    scan; [ "$status" -eq 0 ]
}

@test "S8: comments at a word start are ignored" {
    cat > f.bats <<'FIX'
# ! grep x f
x;# ! grep x f
x # ; ! grep x f
printf thing#literal # 'this quote is a comment
FIX
    scan; [ "$status" -eq 0 ]
}

@test "S9: heredoc bodies are skipped through their own terminators" {
    cat > f.bats <<'FIX'
cat <<EOF <<'QUOTED'
! grep x f
EOF
! grep x f; echo "unclosed in body
QUOTED
cat <<-TABS
! grep x f
	TABS
cat <<~TILDE
! grep x f
TILDE
printf ok <<< '! grep x f'
! grep x f
FIX
    scan; [ "$status" -eq 1 ]; finding 13 negated
    [[ "$output" == *'1 findings'* ]]
}

@test "S10: unterminated quotes and heredocs fail closed" {
    cat > f.bats <<'FIX'
echo "unclosed
FIX
    scan; [ "$status" -eq 2 ]; finding 1 'parse error'
    [[ "$output" == *'unterminated quote'* ]]
    cat > f.bats <<'FIX'
true
cat <<'EOF'
! grep x f
FIX
    scan; [ "$status" -eq 2 ]; finding 2 'parse error'
    [[ "$output" == *'unterminated heredoc'* ]]
}

@test "S11: undecodable input fails closed" {
    printf '\377\n' > f.bats
    scan; [ "$status" -eq 2 ]
    [[ "$output" == *'f.bats: read error:'* ]]
}

@test "S12: a root without shell files fails closed" {
    cat > notes.txt <<'FIX'
! grep x f
FIX
    scan; [ "$status" -eq 2 ]; [[ "$output" == *'scanned 0 files'* ]]
}

@test "S13: continued statements use the first physical line number" {
    cat > f.bats <<'FIX'
! grep -q x \
  f
FIX
    scan; [ "$status" -eq 1 ]; finding 1 negated
}

@test "S14: run with negation is reported" {
    cat > f.bats <<'FIX'
run ! grep x f
FIX
    scan; [ "$status" -eq 1 ]; finding 1 negated
}

@test "S15: assertions after conjunctions, braces and reserved words are reported" {
    cat > f.bats <<'FIX'
x && ! grep x f
x || ! grep x f
{ ! grep x f; }
if x; then ! grep x f; fi
while x; do ( ! grep x f ); done
FIX
    scan; [ "$status" -eq 1 ]
    for n in 1 2 3 4 5; do finding "$n" negated; done
}

@test "S16: only the helper's exact path is excluded" {
    mkdir helpers elsewhere
    cat > helpers/refute-match.bash <<'FIX'
! grep x f
FIX
    cp helpers/refute-match.bash elsewhere/refute-match.bash
    scan; [ "$status" -eq 1 ]
    [[ "$output" == *'elsewhere/refute-match.bash:1: negated:'* ]]
    [[ "$output" == *'scanned 1 files, 1 findings'* ]]
}

@test "S17: egrep, fgrep and command grep count as grep" {
    cat > f.bats <<'FIX'
! egrep x f
! producer | fgrep x
! command grep x f
FIX
    scan; [ "$status" -eq 1 ]
    for n in 1 2 3; do finding "$n" negated; done
}

@test "S18: a new run or test boundary clears a pending grep" {
    cat > f.bats <<'FIX'
run grep x f
run false; [ "$status" -ne 0 ]
run grep y f; run grep z f
[ "$status" -ne 0 ]
run grep x f
}
[ "$status" -ne 0 ]
run grep x f
@test "next test"
    [ "$status" -ne 0 ]
}
FIX
    scan; [ "$status" -eq 1 ]; finding 3 run-status
    [[ "$output" == *'1 findings'* ]]
}

@test "negated-grep-scan: tests/ has no negated grep assertion" {
    local expected
    expected=$(set -o pipefail; find "$ROOT/tests" -type f \( -name '*.bats' -o -name '*.bash' -o -name '*.sh' \) | wc -l)
    run python3 -I "$ROOT/tests/helpers/negated-grep-scan.py" "$ROOT/tests"
    [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; return 1; }
    [[ "$output" =~ scanned\ ([0-9]+)\ files,\ 0\ findings ]]
    [ "${BASH_REMATCH[1]}" -eq "$((expected - 1))" ]
}
