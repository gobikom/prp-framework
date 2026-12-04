#!/usr/bin/env bats
# agent-devops#1467 (operator Option B, 2026-12-04): review is static-only. The interrogate entrypoints that
# executed PR code or launched tools are retired: each prints one fixed line, then exits 3. Since PR 3a their old
# bodies are deleted: each file is only its shebang, comment lines and that fixed line (R8). Since PR 3b the
# retired selector and timing helpers are deleted too (R9).
# These tests only read the files and invoke them with an empty PATH (every invocation, R5 and R7 included), so any
# external command would fail loudly on stderr; nothing here starts a sandbox, a model, a namespace or a tool.
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
D="$REPO_ROOT/scripts/review/interrogate"
RETIRED="run chela-adversary tool-ns"
line_for() { printf 'echo "INTERROGATE: void — %s retired, review is static-only (agent-devops#1467)"; exit 3' "$1"; }
# First command line of a script: skips line 1 (the shebang), comment lines and blank lines.
first_cmd() { awk 'NR > 1 && $0 !~ /^[[:space:]]*(#|$)/ { print; exit }' "$1"; }
# Invoke with an empty PATH: echo and exit are builtins, so the fixed response needs no external command.
call() { local s=$1; shift; run --separate-stderr env -i HOME="$BATS_TEST_TMPDIR" PATH="$BATS_TEST_TMPDIR/empty" \
  PRP_INTERROGATE=1 PRP_INTERROGATE_FORCE=1 PRP_INTERROGATE_NET_SECS=1 /bin/bash "$D/$s.sh" "$@"; }
setup() { mkdir -p "$BATS_TEST_TMPDIR/empty"; }

@test 'R1 the first command after the shebang of each retired entrypoint is the fixed line' {
  for s in $RETIRED; do
    [ "$(first_cmd "$D/$s.sh")" = "$(line_for "$s")" ] || { echo "$s: $(first_cmd "$D/$s.sh")"; return 1; }
  done
}

@test 'R2 run.sh with a full argument list prints the fixed line, exits 3 and creates no output dir' {
  out="$BATS_TEST_TMPDIR/out"
  call run --pr 7 --repo "$BATS_TEST_TMPDIR" --base "$(printf 'a%.0s' {1..40})" --head "$(printf 'b%.0s' {1..40})" --out "$out"
  [ "$status" -eq 3 ]; [ "$output" = "INTERROGATE: void — run retired, review is static-only (agent-devops#1467)" ]
  [ -z "$stderr" ]; [ ! -e "$out" ]
}

@test 'R3 chela-adversary.sh start prints the fixed line, exits 3 and creates no work or out dir' {
  call chela-adversary start --src "$BATS_TEST_TMPDIR" --head h --base b --work "$BATS_TEST_TMPDIR/work" --dir "$BATS_TEST_TMPDIR/dir"
  [ "$status" -eq 3 ]; [ "$output" = "INTERROGATE: void — chela-adversary retired, review is static-only (agent-devops#1467)" ]
  [ -z "$stderr" ]; [ ! -e "$BATS_TEST_TMPDIR/work" ]; [ ! -e "$BATS_TEST_TMPDIR/dir" ]
}

@test 'R4 tool-ns.sh never runs the command it is given' {
  call tool-ns "/usr/bin/touch $BATS_TEST_TMPDIR/ran"
  [ "$status" -eq 3 ]; [ "$output" = "INTERROGATE: void — tool-ns retired, review is static-only (agent-devops#1467)" ]
  [ -z "$stderr" ]; [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test 'R5 no arguments and no environment give the same fixed response' {
  for s in $RETIRED; do
    run --separate-stderr env -i PATH="$BATS_TEST_TMPDIR/empty" /bin/bash "$D/$s.sh"
    [ "$status" -eq 3 ] && [ "$output" = "INTERROGATE: void — $s retired, review is static-only (agent-devops#1467)" ] \
      && [ -z "$stderr" ] || { echo "$s: rc=$status out=$output err=$stderr"; return 1; }
  done
}

@test 'R7 tool-ns.sh run directly through its shebang and exec bit never runs the command it is given' {
  [ -x "$D/tool-ns.sh" ]; [ "$(head -n1 "$D/tool-ns.sh")" = '#!/usr/bin/bash' ]
  run --separate-stderr env -i PATH="$BATS_TEST_TMPDIR/empty" "$D/tool-ns.sh" "/usr/bin/touch $BATS_TEST_TMPDIR/ran"
  [ "$status" -eq 3 ]; [ "$output" = "INTERROGATE: void — tool-ns retired, review is static-only (agent-devops#1467)" ]
  [ -z "$stderr" ]; [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test 'R6 the runner test suite and its claude/chela stubs are gone' {
  [ ! -e "$REPO_ROOT/tests/scripts/interrogate-run.bats" ]
  [ ! -e "$REPO_ROOT/tests/scripts/fixtures/interrogate/claude" ]
  [ ! -e "$REPO_ROOT/tests/scripts/fixtures/interrogate/chela" ]
}

@test 'R8 each retired entrypoint is only its shebang, comments and the fixed line, and the adversary brief is gone' {
  for s in $RETIRED; do
    body=$(awk 'NR > 1 && $0 !~ /^[[:space:]]*(#|$)/' "$D/$s.sh")
    [ "$body" = "$(line_for "$s")" ] || { echo "$s has more than the fixed line: $body"; return 1; }
    head -n1 "$D/$s.sh" | grep -qE '^#!/usr/bin/(env )?bash$' || { echo "$s: bad shebang"; return 1; }
  done
  [ ! -e "$D/brief.md" ] || { echo "brief.md is back"; return 1; }
}

@test 'R9 the retired selector and timing helpers are gone' {
  for f in select.sh timing.sh; do
    [ ! -e "$D/$f" ] && [ ! -L "$D/$f" ] || { echo "$f is back"; return 1; }
  done
}
