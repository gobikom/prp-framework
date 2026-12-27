#!/usr/bin/env bats
# scripts/review/shared-tests.sh (agent-devops#1325): the shared test run of one review round.
# Invariant: a shared test result is never hidden and never stands for another commit.
# T1-T9 run the real script on a real review clone made by review-clone.sh.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$ROOT/scripts/review/shared-tests.sh"
CLONER="$ROOT/scripts/review/review-clone.sh"
load ../helpers/refute-match

setup() {
  export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
  export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
  unset PRP_SHARED_TESTS_SECS
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q "$REPO"
  cd "$REPO"
  echo one > tracked.txt
  git add tracked.txt
  git commit -q -m one
  HEAD1=$(git rev-parse HEAD)
  local out
  out=$(bash "$CLONER" create 7 "$HEAD1")
  CLONE=$(printf '%s\n' "$out" | sed -n 's/^REVIEW_CLONE=//p')
  CLONE_ID=$(printf '%s\n' "$out" | sed -n 's/^REVIEW_CLONE_ID=//p')
  LOG="${CLONE%/clone}/shared-tests.log"
}

# probe <body...>: a test command on PATH-independent disk, outside the clone
probe() {
  PROBE="$BATS_TEST_TMPDIR/probe"
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$PROBE"
  chmod +x "$PROBE"
}

shared() { run bash "$SCRIPT" "$CLONE" "$HEAD1" -- "$@"; }

# the one printed line, exactly one
one_line() {
  [ "$(printf '%s\n' "$output" | wc -l)" -eq 1 ] || { echo "not one line: $output" >&2; return 1; }
  [[ $output == "SHARED-TESTS head=$HEAD1 "* ]] || { echo "no result line: $output" >&2; return 1; }
}

field() { # field <cmd|summary>
  case "$1" in
    cmd) v=${output#* cmd=}; v=${v% summary=*} ;;
    summary) v=${output#* summary=}; v=${v% log=*} ;;
  esac
  printf '%s' "$v"
}

@test "T1: a passing command prints one line with exit=0 and its last output line" {
  probe 'echo first; echo "3 tests, 0 failures"; echo'
  shared "$PROBE"
  [ "$status" -eq 0 ]
  one_line
  [ "$output" = "SHARED-TESTS head=$HEAD1 exit=0 cmd=$PROBE summary=3 tests, 0 failures log=$LOG" ]
  grep -qx first "$LOG"
}

@test "T2: a failing command keeps its exit status and summary, and the script exits 0" {
  probe 'echo "2 tests, 1 failure"; exit 3'
  shared "$PROBE"
  [ "$status" -eq 0 ]
  one_line
  [[ $output == *" exit=3 cmd="* ]]
  [ "$(field summary)" = "2 tests, 1 failure" ]
}

@test "T3: an unfinished command is exit=124 unfinished, with nothing that voids a pass body" {
  probe 'echo started; sleep 60'
  PRP_SHARED_TESTS_SECS=2 shared "$PROBE"
  [ "$status" -eq 0 ]
  one_line
  [[ $output == *" exit=124 unfinished cmd="* ]]
  [ "$(field summary)" = started ]
  printf '%s\n' "$output" > "$BATS_TEST_TMPDIR/body"
  bash "$ROOT/scripts/review/pass-budget.sh" check-body "$BATS_TEST_TMPDIR/body"
  bash "$ROOT/scripts/review/pass-budget.sh" check-body "$LOG"
}

@test "T4: a missing command is exit=127, never a pass" {
  shared "$BATS_TEST_TMPDIR/no-such-runner"
  [ "$status" -eq 0 ]
  one_line
  [[ $output == *" exit=127 cmd="* ]]
}

@test "T5: a clone at another head exits 1 and never starts the command" {
  echo two >> "$CLONE/tracked.txt"
  git -C "$CLONE" commit -q -am two
  probe "touch '$BATS_TEST_TMPDIR/ran'"
  shared "$PROBE"
  [ "$status" -eq 1 ]
  [[ $output == *"was not run"* ]]
  [[ $output != *"SHARED-TESTS head="* ]]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "T5b: a directory that is not a review clone exits 1, runs nothing and resets nothing" {
  echo uncommitted >> "$REPO/tracked.txt"
  probe "touch '$BATS_TEST_TMPDIR/ran'"
  run bash "$SCRIPT" "$REPO" "$HEAD1" -- "$PROBE"
  [ "$status" -eq 1 ]
  [[ $output == *"not a review clone"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  grep -qx uncommitted "$REPO/tracked.txt"
}

@test "T5c: without a timeout command it exits 1 and reports no exit status" {
  probe "touch '$BATS_TEST_TMPDIR/ran'"
  mkdir "$BATS_TEST_TMPDIR/empty"
  local sh; sh=$(command -v bash)
  run env PATH="$BATS_TEST_TMPDIR/empty" "$sh" "$SCRIPT" "$CLONE" "$HEAD1" -- "$PROBE"
  [ "$status" -eq 1 ]
  [[ $output == *"no timeout command"* ]]
  [[ $output != *"SHARED-TESTS head="* ]]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "T6: tracked changes and a moved HEAD are restored, and clone verify still passes" {
  probe 'echo dirty >> tracked.txt; git add tracked.txt; git commit -q -m dirty; echo again >> tracked.txt; echo done'
  shared "$PROBE"
  [ "$status" -eq 0 ]
  one_line
  [[ $output == *" exit=0 restored=yes cmd="* ]]
  [ "$(git -C "$CLONE" rev-parse HEAD)" = "$HEAD1" ]
  [ "$(cat "$CLONE/tracked.txt")" = one ]
  cd "$REPO"
  run bash "$CLONER" verify 7 "$CLONE_ID" "$HEAD1"
  [ "$status" -eq 0 ]
}

@test "T6b: an untracked file is left alone and nothing is reported as restored" {
  probe 'echo x > untracked.txt'
  shared "$PROBE"
  [ "$status" -eq 0 ]
  [[ $output != *restored=* ]]
  [ -f "$CLONE/untracked.txt" ]
}

@test "T6c: a clone that cannot be restored exits 1 and still names the command's status" {
  probe 'rm -rf .git; exit 5'
  shared "$PROBE"
  [ "$status" -eq 1 ]
  [[ $output == *"could not restore"*"exit status was 5"* ]]
  [[ $output != *"SHARED-TESTS head="* ]]
}

@test "T7: hostile output is one clean line of at most 200 characters" {
  probe 'printf "ok\n"; printf "a\033[31mb\`c\"d|e\tf\342\200\250g "; head -c 600 /dev/zero | tr "\0" z; printf "\n"'
  shared "$PROBE"
  [ "$status" -eq 0 ]
  one_line
  local s; s=$(field summary)
  [[ $s == "a[31mbcde fg zzz"* ]]
  [ "${#s}" -eq 200 ]
  printf '%s' "$output" | LC_ALL=C refute_match '[^ -~]'
  [[ $output != *'`'* && $output != *'"'* && $output != *'|'* ]]
}

@test "T7b: a summary or command that would make a pass body unpostable is omitted" {
  local word
  for word in 'Pass time-boxed' 'PASS-TIMEBOXED: cut' 'TIME, BOX' 'a safe-merge-review marker'; do
    probe "printf '%s\n' '$word'"
    shared "$PROBE" "$word"
    [ "$status" -eq 0 ]
    one_line
    [ "$(field summary)" = "(omitted)" ] || { echo "summary kept for $word: $output" >&2; return 1; }
    [ "$(field cmd)" = "(omitted)" ] || { echo "cmd kept for $word: $output" >&2; return 1; }
  done
}

@test "T8: bad arguments exit 2 and run nothing" {
  probe "touch '$BATS_TEST_TMPDIR/ran'"
  local rc
  refused() { rc=0; bash "$SCRIPT" "$@" >/dev/null 2>&1 || rc=$?; [ "$rc" -eq 2 ] || { echo "rc=$rc for: $*" >&2; return 1; }; }
  refused "$CLONE" "$HEAD1" "$PROBE" x
  refused "$CLONE" "$HEAD1" --
  refused "$CLONE" "$HEAD1" -- ''
  refused "$CLONE" abc123 -- "$PROBE"
  refused "../clone" "$HEAD1" -- "$PROBE"
  PRP_SHARED_TESTS_SECS=0 refused "$CLONE" "$HEAD1" -- "$PROBE"
  PRP_SHARED_TESTS_SECS='9+1' refused "$CLONE" "$HEAD1" -- "$PROBE"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "T9: shell operators in an argument stay plain text" {
  probe 'printf "%s\n" "$@"'
  shared "$PROBE" 'a; touch pwned' '$(touch pwned2)' '&&'
  [ "$status" -eq 0 ]
  one_line
  grep -qxF 'a; touch pwned' "$LOG"
  grep -qxF '$(touch pwned2)' "$LOG"
  [ ! -e "$CLONE/pwned" ]
  [ ! -e "$CLONE/pwned2" ]
}
