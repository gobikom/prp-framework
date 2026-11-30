#!/usr/bin/env bash
# Invariant: merge into the requested timing JSON atomically; the first stamp wins.
# Boundaries: only known keys; existing data must be a JSON object; the parent must exist.
# Usage: timing.sh stamp FILE KEY | timing.sh set FILE KEY VALUE
# Invariant: the exit status comes only from python's `committed` flag, set right after os.replace:
#   not committed => exit 2 and FILE is byte-identical to before (or still absent), one "error:" line;
#   committed (or the stamp already there, which prints kept) => exit 0, whatever happens afterwards.
#   Post-commit diagnostics are best-effort: at most one "warning: written, durability unconfirmed:
#   <first error>" line. A cleanup failure never replaces the primary error. Lock wait <= 5 s.
#   SIGINT/SIGTERM/SIGHUP are blocked from just before the replace until exit. Out of contract:
#   SIGKILL and power loss (after a post-replace SIGKILL the wrapper reports 2, new content in place).
set -euo pipefail
umask 077
command -v python3 >/dev/null || { printf 'error: python3 not found\n' >&2; exit 2; }
# `|| exit 2` covers only a python that fails to start; the body itself exits 0 or 2 via os._exit.
python3 -I - "$@" <<'PY' || exit 2
import datetime as dt
import fcntl
import json
import math
import os
from pathlib import Path
import re
import signal
import sys
import tempfile
import time

LOCK_WAIT = 5.0
STATE = {'committed': False}


def note(fd, text):
    """Best-effort diagnostic: one os.write, never raises (post-commit output must not fail the run)."""
    try:
        os.write(fd, (text + '\n').encode('utf-8', 'replace'))
    except BaseException:
        pass


def _quiet_close(fd):
    try:
        os.close(fd)
    except OSError:
        pass


def acquire(fd):
    deadline = time.monotonic() + LOCK_WAIT
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return
        except BlockingIOError:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise OSError('timed out acquiring timing directory lock') from None
            time.sleep(min(0.1, remaining))


def update(args):
    if len(args) < 3:
        raise ValueError('expected stamp FILE KEY or set FILE KEY VALUE')
    op, name, key, *values = args
    if op == 'stamp' and not values:
        if key not in {'r1_start', 'r1_agents_start', 'r1_end', 'interrogate_start', 'interrogate_end'}:
            raise ValueError('invalid stamp key')
        now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
        value = {'iso': now.isoformat().replace('+00:00', 'Z'), 'epoch': int(now.timestamp())}
    elif op == 'set' and len(values) == 1:
        value = values[0]
        if key == 'cost_usd_claude' and re.fullmatch(r'[0-9]+(?:\.[0-9]+)?', value):
            value = float(value)
            if not math.isfinite(value):
                raise ValueError('cost must be a finite decimal')
        elif key != 'gpt_sol_billing' or value not in {'subscription', 'unknown'}:
            raise ValueError('invalid set key or value')
    else:
        raise ValueError('expected stamp FILE KEY or set FILE KEY VALUE')

    path = Path(name)
    if not path.parent.is_dir():
        raise ValueError('parent directory does not exist')
    # Serialize the read/merge/replace across helpers without leaving a sidecar file.
    fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        acquire(fd)
        written, warning = merge(path, op, key, value, fd)
    except BaseException:
        _quiet_close(fd)  # cleanup never replaces the primary error
        raise
    # Post-commit: the file is in place, so nothing from here on may exit 2.
    try:
        os.close(fd)
    except OSError as exc:
        warning = warning or str(exc)
    if written and warning:
        note(2, f'warning: written, durability unconfirmed: {warning}')


def merge(path, op, key, value, parent_fd):
    """Return (written, first post-commit error or None); raise only before the replace."""
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError('expected a regular timing file')
    if path.exists():
        data = json.loads(path.read_text(encoding='utf-8'))
        if not isinstance(data, dict):
            raise ValueError('timing JSON must be an object')
    else:
        data = {}
    if op == 'stamp' and key in data:
        note(1, 'kept')  # the stamp is already in place, so exit 0 even if stdout fails
        return False, None
    data[key] = value
    payload = (json.dumps(data, allow_nan=False) + '\n').encode('utf-8')
    # Pre-commit: any failure leaves the target untouched. No `with` block: a close error
    # raised from __exit__ would replace the write or fsync error.
    tfd, tmp = tempfile.mkstemp(dir=path.parent)
    try:
        try:
            view = memoryview(payload)
            while view:
                view = view[os.write(tfd, view):]
            os.fsync(tfd)
        finally:
            _quiet_close(tfd)  # the data is fsynced; the write commits only at the replace
        # Blocked until exit, so no signal can land between the replace and the flag.
        signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT, signal.SIGTERM, signal.SIGHUP})
        os.replace(tmp, path)
        STATE['committed'] = True
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    try:
        os.fsync(parent_fd)
    except OSError as exc:
        return True, str(exc)
    return True, None


ok = False
try:
    update(sys.argv[1:])
    ok = True
except BaseException as exc:
    if STATE['committed']:
        note(2, f'warning: written, durability unconfirmed: {exc!r}')
    elif isinstance(exc, (OSError, ValueError, RecursionError)):
        note(2, f'error: {exc}')
    else:
        note(2, f'error: {type(exc).__name__}')
os._exit(0 if ok or STATE['committed'] else 2)
PY
