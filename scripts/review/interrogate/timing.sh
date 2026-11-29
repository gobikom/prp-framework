#!/usr/bin/env bash
# Invariant: merge into the requested timing JSON atomically; the first stamp wins.
# Boundaries: only known keys; existing data must be a JSON object; the parent must exist.
# Usage: timing.sh stamp FILE KEY | timing.sh set FILE KEY VALUE
# Exit 0: written (quiet) or kept (prints kept); 2: error on stderr.
set -euo pipefail
umask 077
command -v python3 >/dev/null || { printf 'error: python3 not found\n' >&2; exit 2; }
python3 -I - "$@" <<'PY' || exit 2
import datetime as dt
import fcntl
import json
import math
import os
from pathlib import Path
import re
import sys
import tempfile
import time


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
        deadline = time.monotonic() + 5
        while True:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError as exc:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise OSError('timed out acquiring timing directory lock') from exc
                time.sleep(min(0.1, remaining))
        merge(path, op, key, value, fd)
    except BaseException:
        try:
            os.close(fd)
        except OSError:
            pass  # Keep the original lock or update failure.
        raise
    else:
        os.close(fd)


def merge(path, op, key, value, parent_fd):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError('expected a regular timing file')
    if path.exists():
        data = json.loads(path.read_text(encoding='utf-8'))
        if not isinstance(data, dict):
            raise ValueError('timing JSON must be an object')
    else:
        data = {}
    if op == 'stamp' and key in data:
        print('kept')
        return
    data[key] = value
    tmp = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, encoding='utf-8', delete=False) as f:
            tmp = f.name
            json.dump(data, f, allow_nan=False)
            f.write('\n')
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
        tmp = None
        os.fsync(parent_fd)
    finally:
        if tmp is not None:
            # tmp remains only when an earlier operation raised.
            try:
                os.unlink(tmp)
            except OSError:
                pass


try:
    update(sys.argv[1:])
except (OSError, ValueError, RecursionError) as exc:
    print(f'error: {exc}', file=sys.stderr)
    sys.exit(2)
PY
