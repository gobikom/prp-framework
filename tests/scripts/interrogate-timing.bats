#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
TIMING="$REPO_ROOT/scripts/review/interrogate/timing.sh"
setup() { cd "$BATS_TEST_TMPDIR"; mkdir 'a b%c'; FILE='a b%c/timing.json'; }
@test 'first stamp writes matching UTC and integer epoch fields' {
  run bash "$TIMING" stamp "$FILE" r1_start
  [ "$status" -eq 0 ]
  python3 -I - "$FILE" <<'PY'
import datetime, json, sys
with open(sys.argv[1]) as f:
    stamp = json.load(f)['r1_start']
assert type(stamp['epoch']) is int
assert datetime.datetime.fromisoformat(stamp['iso'].replace('Z', '+00:00')).timestamp() == stamp['epoch']
PY
}
@test 're-stamp preserves the first value and file bytes' {
  printf '{"r1_start":{"iso":"2000-01-01T00:00:00Z","epoch":946684800}}\n' > "$FILE"
  cp "$FILE" before
  run bash "$TIMING" stamp "$FILE" r1_start
  [ "$status" -eq 0 ]; [ "$output" = kept ]; cmp before "$FILE"
}
@test 'unknown stamp is refused' {
  run bash "$TIMING" stamp "$FILE" unknown
  [ "$status" -eq 2 ]; [ ! -e "$FILE" ]
}
@test 'missing parent is refused' {
  run bash "$TIMING" stamp missing/timing.json r1_start
  [ "$status" -eq 2 ]; [ ! -e missing ]
}
@test 'invalid cost and billing do not create a result' {
  run bash "$TIMING" set "$FILE" cost_usd_claude NaN
  [ "$status" -eq 2 ]; [ ! -e "$FILE" ]
  run bash "$TIMING" set "$FILE" gpt_sol_billing metered
  [ "$status" -eq 2 ]; [ ! -e "$FILE" ]
}
@test 'set merges typed fields without replacing stamps' {
  bash "$TIMING" stamp "$FILE" r1_agents_start
  bash "$TIMING" set "$FILE" cost_usd_claude 1.54
  bash "$TIMING" set "$FILE" gpt_sol_billing subscription
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["cost_usd_claude"] == 1.54 and d["gpt_sol_billing"] == "subscription" and "r1_agents_start" in d' "$FILE"
}
@test 'concurrent stamps preserve distinct keys and keep exactly one repeat' {
  bash "$TIMING" stamp "$FILE" r1_start > first & first=$!
  bash "$TIMING" stamp "$FILE" r1_start > second & second=$!
  bash "$TIMING" stamp "$FILE" r1_end & third=$!
  wait "$first"; wait "$second"; wait "$third"
  [ "$(cat first second)" = kept ]
  python3 -I -c 'import json,sys; assert set(json.load(open(sys.argv[1]))) == {"r1_start", "r1_end"}' "$FILE"
}
@test 'malformed JSON is not silently overwritten' {
  printf 'invalid\n' > "$FILE"
  run bash "$TIMING" stamp "$FILE" r1_end
  [ "$status" -eq 2 ]; [ "$(cat "$FILE")" = invalid ]
}
@test 'deeply nested JSON reports an error without touching the file' {
  python3 -I -c 'print("[" * 2000 + "0" + "]" * 2000)' > "$FILE"
  cp "$FILE" before
  run bash "$TIMING" stamp "$FILE" r1_end
  [ "$status" -eq 2 ]; [[ "$output" == 'error: '* ]]; cmp before "$FILE"
}

# harness KEY SETUP: run the timing.sh python body in-process, with os functions patched as
# SETUP defines (it fills `patches`; `real`, `calls`, `is_dir` and `target` are in scope).
harness() {
  python3 -I - "$TIMING" "$FILE" "$1" "$2" <<'PY'
import errno, json, os, stat, sys, tempfile
from contextlib import ExitStack
from pathlib import Path
from unittest.mock import patch

script, target, key, setup = sys.argv[1:]
source = Path(script).read_text().split("<<'PY'", 1)[1].split('\n', 1)[1].rsplit('\nPY', 1)[0]
real = {n: getattr(os, n) for n in ('fsync', 'replace', 'unlink', 'close', 'write')}
calls, patches = [], {}

class Exit(BaseException):
    pass

def fake_exit(code):  # the body ends in os._exit; turn it into an exception the harness can catch
    raise Exit(code)

def is_dir(fd):
    return stat.S_ISDIR(os.fstat(fd).st_mode)

exec(setup)
tempfile.gettempdir()  # warm tempfile's directory cache before os is patched
with ExitStack() as stack:
    for name, fn in patches.items():
        stack.enter_context(patch.object(os, name, side_effect=fn))
    stack.enter_context(patch.object(sys, 'argv', [script, 'stamp', target, key]))
    stack.enter_context(patch.object(os, '_exit', side_effect=fake_exit))
    try:
        exec(compile(source, script, 'exec'), {})
        code = None  # the body must always end in os._exit
    except Exit as e:
        code = e.args[0]
if calls:
    print('calls=' + ','.join(calls), flush=True)
sys.exit(3 if code is None else code)
PY
}
no_tmp() { ! ls -A "$(dirname -- "$FILE")" | grep -q '^tmp'; }
has_key() { python3 -I -c 'import json,sys; assert sys.argv[2] in json.load(open(sys.argv[1]))' "$FILE" "$1"; }
FILE_SYNC_FAILS='
def fsync(fd):
    if not is_dir(fd):
        raise OSError("primary sync failure")
    real["fsync"](fd)
patches["fsync"] = fsync'
DIR_SYNC_FAILS='
def fsync(fd):
    if is_dir(fd):
        raise OSError("dir sync failure")
    real["fsync"](fd)
patches["fsync"] = fsync'

@test 'B1 happy path: file sync, then replace, then directory sync, data flushed first' {
  run --separate-stderr harness r1_end '
def fsync(fd):
    if is_dir(fd):
        assert "r1_end" in json.loads(Path(target).read_text())
        calls.append("directory sync")
    else:
        assert "r1_end" in json.loads(Path(f"/proc/self/fd/{fd}").read_text())
        calls.append("file sync")
    real["fsync"](fd)
def replace(src, dst):
    calls.append("replace")
    real["replace"](src, dst)
patches.update(fsync=fsync, replace=replace)'
  [ "$status" -eq 0 ]; [ "$output" = 'calls=file sync,replace,directory sync' ]; [ -z "$stderr" ]
  run --separate-stderr bash "$TIMING" stamp "$FILE" r1_start
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -z "$stderr" ]; has_key r1_start; no_tmp
}

@test 'B2 temp file sync fails: exit 2, file unchanged, no temp left' {
  printf '{}\n' > "$FILE"; cp "$FILE" before
  run --separate-stderr harness r1_end "$FILE_SYNC_FAILS"
  [ "$status" -eq 2 ]; [ "$stderr" = 'error: primary sync failure' ]; cmp before "$FILE"; no_tmp
}

@test 'B3 temp sync and cleanup both fail: the primary error is the one printed' {
  printf '{}\n' > "$FILE"; cp "$FILE" before
  run --separate-stderr harness r1_end "$FILE_SYNC_FAILS"'
def unlink(path, *a, **k):
    raise OSError("secondary unlink failure")
def close(fd):
    real["close"](fd)
    raise OSError("secondary close failure")
patches.update(unlink=unlink, close=close)'
  [ "$status" -eq 2 ]; [ "$stderr" = 'error: primary sync failure' ]; cmp before "$FILE"
}

@test 'B4 replace fails: exit 2, file unchanged, no temp left' {
  printf '{}\n' > "$FILE"; cp "$FILE" before
  run --separate-stderr harness r1_end '
def replace(src, dst):
    raise OSError("primary replace failure")
patches["replace"] = replace'
  [ "$status" -eq 2 ]; [ "$stderr" = 'error: primary replace failure' ]; cmp before "$FILE"; no_tmp
}

@test 'B5 temp write fails with ENOSPC: exit 2, file unchanged, no temp left' {
  printf '{}\n' > "$FILE"; cp "$FILE" before
  run --separate-stderr harness r1_end '
def write(fd, data):
    if fd > 2:
        raise OSError(errno.ENOSPC, "No space left on device")
    return real["write"](fd, data)
patches["write"] = write'
  [ "$status" -eq 2 ]; [ "$stderr" = 'error: [Errno 28] No space left on device' ]; cmp before "$FILE"; no_tmp
}

@test 'B6 directory sync fails after replace: exit 0 with one warning, new content in place' {
  printf '{}\n' > "$FILE"
  run --separate-stderr harness r1_end "$DIR_SYNC_FAILS"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ "$stderr" = 'warning: written, durability unconfirmed: dir sync failure' ]; has_key r1_end; no_tmp
}

@test 'B7 directory sync and lock close both fail after replace: exactly one warning line' {
  printf '{}\n' > "$FILE"
  run --separate-stderr harness r1_end "$DIR_SYNC_FAILS"'
def close(fd):
    d = is_dir(fd)
    real["close"](fd)
    if d:
        raise OSError("lock close failure")
patches["close"] = close'
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ "$stderr" = 'warning: written, durability unconfirmed: dir sync failure' ]; has_key r1_end
}

@test 'B8 a lock held past the bound: exit 2 within 10 s, file unchanged' {
  printf '{}\n' > "$FILE"; cp "$FILE" before
  exec {held}<"$(dirname -- "$FILE")"
  flock -x "$held"
  start=$SECONDS
  run --separate-stderr timeout 12 bash "$TIMING" stamp "$FILE" r1_end
  exec {held}<&-
  [ "$status" -eq 2 ]; [ "$stderr" = 'error: timed out acquiring timing directory lock' ]
  (( SECONDS - start < 10 )); cmp before "$FILE"
}

@test 'B9 a lock released inside the bound: the stamp is written' {
  dir=$(dirname -- "$FILE")
  ( flock -x 9; sleep 1 ) 9<"$dir" &
  sleep 0.2
  run --separate-stderr timeout 12 bash "$TIMING" stamp "$FILE" r1_end
  wait
  [ "$status" -eq 0 ]; [ -z "$stderr" ]; has_key r1_end
}

@test 'B10 kept stamp never reaches the write path, even with faults armed' {
  bash "$TIMING" stamp "$FILE" r1_start
  cp "$FILE" before
  run --separate-stderr harness r1_start '
def boom(*a, **k):
    raise OSError("write path reached")
patches.update(fsync=boom, replace=boom)'
  [ "$status" -eq 0 ]; [ "$output" = kept ]; [ -z "$stderr" ]; cmp before "$FILE"
}

@test 'B7b only the lock close fails after replace: exit 0 with one warning line' {
  printf '{}\n' > "$FILE"
  run --separate-stderr harness r1_end '
def close(fd):
    d = is_dir(fd)
    real["close"](fd)
    if d:
        raise OSError("lock close failure")
patches["close"] = close'
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ "$stderr" = 'warning: written, durability unconfirmed: lock close failure' ]; has_key r1_end
}

@test 'B11 stderr is /dev/full and the directory sync fails after replace: still exit 0' {
  printf '{}\n' > "$FILE"
  run harness r1_end "$DIR_SYNC_FAILS" 2>/dev/full
  [ "$status" -eq 0 ]; has_key r1_end
  run bash -c 'bash "$1" stamp "$2" r1_start 2>/dev/full; echo "rc=$?"' _ "$TIMING" "$FILE"
  [ "$output" = rc=0 ]; has_key r1_start
}

@test 'B12 KeyboardInterrupt inside the directory sync: exit 0, new content in place' {
  printf '{}\n' > "$FILE"
  run --separate-stderr harness r1_end '
def fsync(fd):
    if is_dir(fd):
        raise KeyboardInterrupt
    real["fsync"](fd)
patches["fsync"] = fsync'
  [ "$status" -eq 0 ]; has_key r1_end
  [ "$stderr" = 'warning: written, durability unconfirmed: KeyboardInterrupt()' ]
}

@test 'B13 SIGTERM during the post-replace phase is blocked: exit 0, new content in place' {
  printf '{}\n' > "$FILE"; mkfifo ready
  harness r1_end '
def fsync(fd):
    if is_dir(fd):
        with open("ready", "w") as f:
            f.write("%d\n" % os.getpid())
        import time
        time.sleep(1)
    real["fsync"](fd)
patches["fsync"] = fsync' > out.txt 2> err.txt & pid=$!
  read -r py < ready
  kill -TERM "$py"
  rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 0 ]; [ ! -s err.txt ]; has_key r1_end
}

@test 'B14 through the real wrapper, SystemExit(3) after the commit point exits 0' {
  printf '{}\n' > "$FILE"; mkdir shim
  cat > shim/python3 <<'SH'
#!/bin/bash
exec /usr/bin/env -S "PATH=$REAL_PATH" python3 -I -c '
import os, stat, sys
real = os.fsync
def fsync(fd):
    if stat.S_ISDIR(os.fstat(fd).st_mode):
        raise SystemExit(3)
    real(fd)
os.fsync = fsync
exec(compile(sys.stdin.read(), "timing.sh", "exec"))' "${@:3}"
SH
  chmod +x shim/python3
  REAL_PATH="$PATH" PATH="$PWD/shim:$PATH" run --separate-stderr bash "$TIMING" stamp "$FILE" r1_end
  [ "$status" -eq 0 ]; [ "$stderr" = 'warning: written, durability unconfirmed: SystemExit(3)' ]; has_key r1_end
}
