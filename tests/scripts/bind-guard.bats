#!/usr/bin/env bats
# Unit tests for scripts/review/bind-guard.sh (prp-framework#377, invariant BIND-SRC-SAFE).

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
GUARD="$REPO_ROOT/scripts/review/bind-guard.sh"

setup() {
  TEST_TMPDIR="$(cd "$(mktemp -d)" && pwd -P)"
  export HOME="$TEST_TMPDIR/home"
  mkdir -p "$HOME" "$TEST_TMPDIR/real"
  ln -s real "$TEST_TMPDIR/link"
}
teardown() { rm -rf -- "$TEST_TMPDIR" 2>/dev/null || true; }

# _g <bash code>: run the code with bind-guard.sh sourced and bwrap_args=().
_g() { run bash -c 'source "$1"; bwrap_args=(); eval "$2"' _ "$GUARD" "$1"; }

@test "BG-audit: a raw --ro-bind of \$HOME that skipped _bind is refused" {
  _g 'bwrap_args=(--ro-bind "$HOME" /x); _audit_binds'
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing to bind \$HOME or an ancestor"* ]]
}

@test "BG-audit: a logical (symlinked) bind source is refused" {
  run bash -c 'source "$1"; bwrap_args=(--ro-bind "$2" /x); _audit_binds' _ "$GUARD" "$TEST_TMPDIR/link"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not physical"* ]]
}

@test "BG-audit: unknown and forbidden flags, and a truncated triple, fail closed" {
  local f
  for f in --bind-try --ro-bind-try --dev-bind --file --bind-data --chdir --new-flag; do
    run bash -c 'source "$1"; bwrap_args=("$2" /usr /x); _audit_binds' _ "$GUARD" "$f"
    [ "$status" -eq 1 ] || { echo "$f accepted"; false; }
  done
  _g 'bwrap_args=(--die-with-parent --ro-bind /usr); _audit_binds'
  [ "$status" -eq 1 ]
}

@test "BG-audit: the real argv shape passes" {
  run bash -c 'source "$1"; bwrap_args=(--unshare-pid --unshare-cgroup-try --clearenv --setenv PATH /usr/bin
    --die-with-parent --ro-bind /usr /usr --symlink /usr/bin /bin --dev /dev --proc /proc --tmpfs /tmp
    --tmpfs "$HOME" --bind "$2" /work --unshare-all); _audit_binds' _ "$GUARD" "$TEST_TMPDIR/real"
  [ "$status" -eq 0 ]
}

@test "BG-src: physical output; refuses /, HOME, HOME ancestors, missing and newline paths" {
  run bash -c 'source "$1"; _src "$2"' _ "$GUARD" "$TEST_TMPDIR/link"
  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_TMPDIR/real" ]
  local p
  for p in / "$HOME" "$TEST_TMPDIR" "$HOME/sub/.." "$TEST_TMPDIR/missing" "$TEST_TMPDIR/a
b"; do
    mkdir -p "$p" 2>/dev/null || true
    [[ "$p" == */missing ]] && rmdir "$p"
    run bash -c 'source "$1"; _src "$2"' _ "$GUARD" "$p"
    [ "$status" -eq 1 ] || { echo "accepted: $p"; false; }
    [[ "$output" == error:* ]]
  done
}

@test "BG-src: an unresolvable source reports realpath's reason, not a blanket 'not found'" {
  run bash -c 'source "$1"; _src "$2"' _ "$GUARD" "$TEST_TMPDIR/missing"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot resolve bind source $TEST_TMPDIR/missing: No such file or directory"* ]]
  ln -s loop "$TEST_TMPDIR/loop"
  run bash -c 'source "$1"; _src "$2"' _ "$GUARD" "$TEST_TMPDIR/loop"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Too many levels of symbolic links"* ]]
}

@test "BG-src: a symlinked HOME is guarded by its physical path too" {
  mkdir -p "$TEST_TMPDIR/phys/h"
  run env HOME="$TEST_TMPDIR/link2" bash -c 'ln -s phys/h "$2"; source "$1"; _src "$3"' _ "$GUARD" "$TEST_TMPDIR/link2" "$TEST_TMPDIR/phys"
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing to bind \$HOME or an ancestor"* ]]
}

@test "BG-home: empty, relative and / HOME are refused; trailing slashes are stripped" {
  local h
  for h in "" rel/home / //; do
    run env HOME="$h" bash -c 'source "$1"; _bind_guard_home' _ "$GUARD"
    [ "$status" -eq 1 ] || { echo "accepted HOME=[$h]"; false; }
  done
  run env HOME="$HOME//" bash -c 'source "$1"; _bind_guard_home && printf "%s\n" "$BG_HOME"' _ "$GUARD"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME" ]
}

@test "BG-bind: _bind appends the physical source and the given destination" {
  run bash -c 'source "$1"; bwrap_args=(); _bind --ro-bind "$2" /dst && printf "%s\n" "${bwrap_args[@]}"' _ "$GUARD" "$TEST_TMPDIR/link"
  [ "$status" -eq 0 ]
  [ "$output" = "--ro-bind
$TEST_TMPDIR/real
/dst" ]
}
