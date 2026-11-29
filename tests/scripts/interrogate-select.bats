#!/usr/bin/env bats
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SELECT="$REPO_ROOT/scripts/review/interrogate/select.sh"
setup() {
  cd "$BATS_TEST_TMPDIR"
  git init -q
  git config user.name Fixture
  git config user.email fixture@example.invalid
  printf 'fn step() {}\n' > removed.rs
  commit base
  BASE=$(git rev-parse HEAD)
}
commit() { git add -A; git commit -qm "$1"; }
put() { mkdir -p "$(dirname -- "$1")"; printf '%s\n' "$2" > "$1"; }
select_diff() { run bash "$SELECT" --repo "$PWD" --base "$BASE" --head "$(git rev-parse HEAD)" "$@"; }
expect() { [[ "$status" -eq "$1" && "$output" = "$2" ]]; }
@test 'B1: generated paths are excluded' {
  put gate.gen.ts 'const x = 1'; put schema.gen.go 'package x'; put openapi/gate.json '{}'
  commit change; select_diff; expect 1 'SKIP no-hit'
}
@test 'B2: lockfiles are excluded' {
  put auth/Cargo.lock 'Mutex'; put gate.lock 'Mutex'; put security/package-lock.json '{}'
  commit change; select_diff; expect 1 'SKIP no-hit'
}
@test 'B3: docs are excluded' {
  put auth/README.md 'Mutex'; put docs/gate.txt 'Command::new'
  commit change; select_diff; expect 1 'SKIP no-hit'
}
@test 'B4: added state machine fires' {
  put crates/x/src/outcome.rs 'enum RunPhase {'; commit change
  select_diff; expect 0 'FIRE content:state-machine'
}
@test 'B5: subprocess markers inside tests fire' {
  put scripts/gen-api.test.ts 'spawn("git", args)'; commit change
  select_diff; expect 0 'FIRE content:subprocess'
}
@test 'B6: concurrency markers fire' {
  put source.rs 'let x = Mutex::new(0);'; commit change
  select_diff; expect 0 'FIRE content:concurrency'
}
@test 'B7: parser markers fire' {
  put input.js 'const x = JSON.parse(text);'; commit change
  select_diff; expect 0 'FIRE content:parser'
}
@test 'B8: path hits fire without content and are case-insensitive' {
  put modules/Validation.js 'const x = 1'; commit change
  select_diff; expect 0 'FIRE path:valid'
}
@test 'B9: removed lines do not fire' {
  put removed.rs 'const x = 1;'; commit change
  select_diff; expect 1 'SKIP no-hit'
}
@test 'B10: generated markers do not leak into a kept file scan' {
  put risk.gen.ts 'Promise.all([])'; put source.ts 'const x = 1'; commit change
  select_diff; expect 1 'SKIP no-hit'
}
@test 'B11: invalid object reports a diff error' {
  run bash "$SELECT" --repo "$PWD" --base 1111111111111111111111111111111111111111 --head "$BASE"
  [ "$status" -eq 2 ]; [[ "$output" == 'error: git diff failed: '* ]]
}
@test 'B12: over cap truncates even on a path hit; exact bound scans' {
  put gate.js $'one\ntwo\nthree\nfour\nfive'; commit change
  select_diff --max-added 3; expect 3 truncated
  select_diff --max-added 5; expect 0 'FIRE path:gate'
}
@test 'B13: force fires an otherwise quiet diff' {
  select_diff --interrogate; expect 0 'FIRE forced'
}
@test 'B14: force-off skips a hit' {
  put gate.js 'Mutex'; commit change
  select_diff --no-interrogate; expect 1 'SKIP forced-off'
}
@test 'B14: conflicting overrides are rejected' {
  select_diff --interrogate --no-interrogate
  [ "$status" -eq 2 ]; [[ "$output" == *'mutually exclusive'* ]]
}
@test 'B22: literal paths preserve spaces, percent and glob characters' {
  put 'a b%c[x].rs' 'Mutex'; commit change
  select_diff; expect 0 'FIRE content:concurrency'
}
@test 'a hunk line beginning with two plus signs is still added content' {
  put source '++Mutex'; commit change
  select_diff; expect 0 'FIRE content:concurrency'
}
@test 'non-text diff attributes do not suppress added content' {
  put .gitattributes 'source.rs -diff'; put source.rs 'Mutex'; commit change
  select_diff; expect 0 'FIRE content:concurrency'
}
@test 'workflow path fires without content markers' {
  put .github/workflows/foo.yml 'name: foo'; commit change
  select_diff; expect 0 'FIRE path:^\.github/workflows/'
}
@test 'configured patch indicators do not alter added-line detection' {
  git config diff.noprefix true
  git config diff.colorMoved plain
  put source.rs 'Mutex'; commit change
  select_diff; expect 0 'FIRE content:concurrency'
}
@test 'rename settings cannot hide lines of a newly named file' {
  git config diff.renames true
  git mv removed.rs moved.rs; commit change
  select_diff --max-added 0; expect 3 truncated
}
@test 'literal pathspec does not omit a file named with pathspec syntax' {
  put ':(exclude)source.rs' 'Mutex'; commit change
  select_diff; expect 0 'FIRE content:concurrency'
}
@test 'unwritable output is an error rather than a clean skip' {
  run bash -c 'exec bash "$@" >/dev/full' _ "$SELECT" --repo "$PWD" --base "$BASE" --head "$BASE"
  [ "$status" -eq 2 ]; [[ "$output" == *'error: selector failed'* ]]
}
