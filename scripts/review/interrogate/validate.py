#!/usr/bin/env python3
"""Post-run validity check for an interrogate run (agent-devops#1456, PR-B3 v2).

Usage: validate.py <out> [--expect-models opus,sonnet] [--expect-chela <out>/chela]
The default models are the constant opus,sonnet; PRP_INTERROGATE_ALLOWED_MODELS is not read.

Invariant: verdict "valid" only if every field the validator consults is present, of the
exact type, and holds a value from the closed set of its Field Contract row (F1-F18 in the
PR-B3 v2 plan; each read below is tagged with its row). Absence, a wrong type or an unlisted
value is never success: it adds a reason naming the file, line and field, and voids the run.
"partial" means only the chela part failed. Input-derived tokens reach stdout only if they
match MODEL_RE; in reasons they go through repr() capped at 80 characters.

A stale validity.json is unlinked first; then the full doc, else a minimal void doc, else
one stderr VOID line is written. The process always exits 0. The session binding (F2/F3)
is a consistency check, not a security boundary: that is PR-C precondition P6.
"""
import json
import math
import os
import re
import stat
import sys

DEFAULT_MODELS = "opus,sonnet"
MODEL_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
AGENT_TOOLS = ("Agent", "Task")
DONE, FAILED = "completed", ("failed", "stopped", "killed")
CAP, READ_CAP = 5, 4096
DENY_KEYS = ("t", "tool", "matched", "match_context", "command")


def say(fd, text):
    try:
        os.write(fd, (text + "\n").encode("utf-8", "replace"))
    except OSError:
        pass


def show(value):
    """An input-derived token for a reason: repr, capped at 80 characters."""
    return repr(value)[:80]


def unlink_quiet(path):
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass


def write_validity(out, doc):
    """Write doc as strict JSON to out/validity.json via a temp file and os.replace."""
    final = os.path.join(out, "validity.json")
    tmp = final + ".tmp"
    data = (json.dumps(doc, indent=2, sort_keys=True, allow_nan=False) + "\n").encode()
    unlink_quiet(tmp)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
    try:
        try:
            view = memoryview(data)
            while view:
                view = view[os.write(fd, view):]
            os.fsync(fd)
        finally:
            os.close(fd)
        os.replace(tmp, final)
    except BaseException:
        try:
            unlink_quiet(tmp)
        except OSError:
            pass
        raise


def void_doc(reason):
    return {"verdict": "void", "reasons": [reason], "models_spawned": [], "evidence": {},
            "guard_denies": {"count": 0, "first": []}, "chela": None,
            "cost_usd_claude": None, "stream_lines": 0, "unparsed_lines": 0}


def open_regular(path):
    """F17: open without following a symlink or blocking on a FIFO; regular files only."""
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)  # F17
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError("%s: not a regular file" % os.path.basename(path))
        return os.fdopen(fd, "rb")
    except BaseException:
        os.close(fd)
        raise


def read_small(path):
    with open_regular(path) as f:
        return f.read(READ_CAP).decode("utf-8")


def file_size(path):
    """Size of a regular non-symlink file, or None if it is missing or not one (F16/F17)."""
    try:
        with open_regular(path) as f:
            return os.fstat(f.fileno()).st_size
    except OSError:
        return None


def file_contains(path, needle):
    needle, tail = needle.encode(), b""
    with open_regular(path) as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                return False
            if needle in tail + chunk:
                return True
            tail = chunk[-(len(needle) - 1):]


def capped(reasons, label, lines, what):
    for n in lines[:CAP]:
        reasons.append("%s line %d: %s" % (label, n, what))
    if len(lines) > CAP:
        reasons.append("%s: (+%d more) lines: %s" % (label, len(lines) - CAP, what))


def jsonl(path, label, reasons):
    """Yield (n, dict or None); F1/F11: a line that is not a JSON object is a reason."""
    bad = []
    with open_regular(path) as f:
        for n, raw in enumerate(f, 1):
            try:
                d = json.loads(raw.decode("utf-8"))
            except (ValueError, RecursionError):
                d = None
            if not isinstance(d, dict):
                bad.append(n)
                d = None
            yield n, d
    capped(reasons, label, bad, "unparseable")


def walk_stream(out, reasons, info):
    """Return ({tool_use_id: model or None}, {tool_use_id: set(status)}, last result event)."""
    calls, status, last = {}, {}, None
    session, init = None, False
    bad = {k: [] for k in ("session_id missing", "session_id differs", "parent_tool_use_id missing",
                           "parent_tool_use_id invalid", "tool_use id missing", "tool_use id duplicate",
                           "task_notification tool_use_id or status missing")}
    try:
        for n, d in jsonl(os.path.join(out, "stream.jsonl"), "stream.jsonl", reasons):
            info["stream_lines"] = n
            if d is None:
                info["unparsed_lines"] += 1
                continue
            sid = d["session_id"] if "session_id" in d else None  # F2
            if not isinstance(sid, str) or not sid:
                bad["session_id missing"].append(n)
            elif session is None:
                session = sid
            elif sid != session:
                bad["session_id differs"].append(n)
            kind, sub = d.get("type"), d.get("subtype")  # F1 (event kind; unknown kinds are ignored)
            if kind == "system" and sub == "init":  # F3
                init = True
            elif kind == "assistant":
                if "parent_tool_use_id" not in d:  # F4
                    bad["parent_tool_use_id missing"].append(n)
                    continue
                parent = d["parent_tool_use_id"]  # F4
                if parent is not None and not isinstance(parent, str):
                    bad["parent_tool_use_id invalid"].append(n)
                    continue
                if parent is not None:
                    continue  # nested: only top-level adversaries count
                msg = d.get("message")  # F5 (no message: no call, which fails F18)
                blocks = msg.get("content") if isinstance(msg, dict) else None  # F5
                for b in blocks if isinstance(blocks, list) else []:
                    if not (isinstance(b, dict) and b.get("type") == "tool_use"  # F5
                            and b.get("name") in AGENT_TOOLS):  # F5
                        continue
                    tid = b.get("id")  # F5
                    if not isinstance(tid, str) or not tid:
                        bad["tool_use id missing"].append(n)
                        continue
                    if tid in calls:
                        bad["tool_use id duplicate"].append(n)
                        continue
                    inp = b.get("input")  # F6
                    model = inp["model"] if isinstance(inp, dict) and "model" in inp else None  # F6
                    if model is not None and not (isinstance(model, str) and MODEL_RE.fullmatch(model)):
                        reasons.append("stream.jsonl line %d: model invalid %s" % (n, show(model)))
                        model = None
                    calls[tid] = model
            # F8: user events (sync results) are never read; completion is F7 only.
            elif kind == "system" and sub == "task_notification":  # F7
                tid, st = d.get("tool_use_id"), d.get("status")  # F7
                if not (isinstance(tid, str) and isinstance(st, str)):
                    bad["task_notification tool_use_id or status missing"].append(n)
                elif st != DONE and st not in FAILED:
                    reasons.append("stream.jsonl line %d: unknown status %s" % (n, show(st)))
                else:
                    status.setdefault(tid, set()).add(st)
            elif kind == "result":  # F9
                last = d
    except FileNotFoundError:
        reasons.append("stream.jsonl: missing")
        return calls, status, last
    except (OSError, ValueError) as e:
        reasons.append("stream.jsonl: unreadable (%s)" % e)
    for what, lines in bad.items():
        capped(reasons, "stream.jsonl", lines, what)
    if not init:
        reasons.append("stream.jsonl: no system/init event")
    for tid, seen in status.items():
        if len(seen) > 1 and tid in calls:
            reasons.append("stream.jsonl: conflicting notifications for %s" % show(tid))
    return calls, status, last


def read_guard(out, reasons):
    allows, denies, count = set(), [], 0
    bad = {"unknown decision": [], "model invalid": []}
    try:
        for n, r in jsonl(os.path.join(out, "guard.log"), "guard.log", reasons):  # F11
            if r is None:
                continue
            decision = r.get("decision")  # F12
            if decision == "allow":
                if r.get("tool") in AGENT_TOOLS:  # F13
                    model = r.get("model")  # F13
                    if isinstance(model, str) and MODEL_RE.fullmatch(model):
                        allows.add(model)
                    else:
                        bad["model invalid"].append(n)
            elif decision == "deny":
                count += 1
                if len(denies) < CAP:
                    denies.append({k: r[k][:80] for k in DENY_KEYS  # F14
                                   if k in r and isinstance(r[k], str)})  # F14
            else:
                bad["unknown decision"].append(n)
    except FileNotFoundError:
        reasons.append("guard.log: missing")
    except (OSError, ValueError) as e:
        reasons.append("guard.log: unreadable (%s)" % e)
    for what, lines in bad.items():
        capped(reasons, "guard.log", lines, what)
    return allows, {"count": count, "first": denies}


def check_chela(out, cdir):
    reasons = []
    try:
        if not stat.S_ISREG(os.lstat(os.path.join(cdir, "done")).st_mode):
            raise OSError
    except OSError:
        reasons.append("chela: adversary never finished (no done)")
    try:
        ex = read_small(os.path.join(cdir, "exit.txt")).strip()
    except (OSError, ValueError):
        ex = None
    if ex != "exit=0":
        reasons.append("chela: exit.txt %s" % (show(ex) if ex is not None else "missing or unreadable"))
    try:
        with open_regular(os.path.join(cdir, "result.json")) as f:
            if not isinstance(json.loads(f.read().decode("utf-8")), dict):
                raise ValueError
    except (OSError, ValueError, RecursionError):
        reasons.append("chela: no readable result.json")
    if not file_size(os.path.join(cdir, "findings.md")):
        reasons.append("chela: no findings.md")
    try:
        if not file_contains(os.path.join(out, "interrogate-report.md"), "gpt-sol"):
            reasons.append("chela: report never mentions gpt-sol")
    except OSError:
        reasons.append("chela: report unreadable")
    return {"dir": cdir, "reasons": reasons}


def parse_args(argv):
    """Return (models, chela_dir); raise ValueError with a usage reason."""
    models, chela, seen, rest = DEFAULT_MODELS, None, set(), list(argv)
    while rest:
        flag = rest.pop(0)
        if flag not in ("--expect-models", "--expect-chela") or flag in seen or not rest:
            raise ValueError("usage: bad or repeated argument %s" % show(flag))
        seen.add(flag)
        val = rest.pop(0)
        if flag == "--expect-models":
            models = val
        else:
            chela = val
    names = models.split(",")
    if not all(MODEL_RE.fullmatch(m) for m in names):
        raise ValueError("usage: bad --expect-models %s" % show(models))
    if chela is not None and not chela:
        raise ValueError("usage: empty --expect-chela")
    return list(dict.fromkeys(names)), chela


def validate(out, argv):
    reasons = []
    try:
        unlink_quiet(os.path.join(out, "validity.json"))
    except OSError as e:
        reasons.append("stale validity.json not removed: %s" % type(e).__name__)
    try:
        expect, chela_dir = parse_args(argv)
    except ValueError as e:
        doc = void_doc(str(e))
        doc["reasons"] = reasons + doc["reasons"]
        return doc
    info = {"stream_lines": 0, "unparsed_lines": 0}
    calls, status, last = walk_stream(out, reasons, info)
    allows, denies = read_guard(out, reasons)
    evidence = {}
    for m in expect:  # F18
        ids = [i for i, model in calls.items() if model == m]
        done = any(status.get(i) == {DONE} for i in ids)
        evidence[m] = {"tool_use": bool(ids), "completed": done, "guard_allow": m in allows}
        if not ids:
            reasons.append("%s: no top-level Agent/Task call" % m)
        elif not done:
            reasons.append("%s: no completion" % m)
        if m not in allows:
            reasons.append("%s: no guard allow" % m)
    try:
        ex = read_small(os.path.join(out, "exit.txt")).strip()  # F15
        if ex != "exit=0":
            reasons.append("exit.txt: %s" % show(ex))
    except (OSError, ValueError):
        reasons.append("exit.txt: missing or unreadable")
    size = file_size(os.path.join(out, "interrogate-report.md"))  # F16
    if not size:
        reasons.append("report %s" % ("missing or not a regular file" if size is None else "empty"))
    if last is None:  # F9
        reasons.append("final result: missing")
    elif not ("subtype" in last and last["subtype"] == "success"  # F9
              and "is_error" in last and last["is_error"] is False):  # F9
        reasons.append("final result: subtype/is_error not success")
    cost = last["total_cost_usd"] if last is not None and "total_cost_usd" in last else None  # F10
    try:
        if isinstance(cost, bool) or not isinstance(cost, (int, float)) or not math.isfinite(cost):
            cost = None
    except OverflowError:
        cost = None
    chela = check_chela(out, chela_dir) if chela_dir is not None else None
    verdict = "void" if reasons else ("partial" if chela and chela["reasons"] else "valid")
    if chela:
        reasons.extend(chela["reasons"])
    doc = {"verdict": verdict, "reasons": reasons,
           "models_spawned": sorted({m for m in calls.values() if m}),
           "evidence": evidence, "guard_denies": denies, "chela": chela,
           "cost_usd_claude": cost}
    doc.update(info)
    return doc


def main(argv):
    if len(argv) < 2 or not os.path.isdir(argv[1]) or not os.access(argv[1], os.W_OK | os.X_OK):
        say(2, "VOID usage: validate.py <writable out dir> [--expect-models a,b] [--expect-chela dir]")
        return 0
    out = argv[1]
    try:
        doc = validate(out, argv[2:])
    except BaseException as e:  # the run must never look valid because the validator broke
        doc = void_doc("validator crashed: %s" % type(e).__name__)
    try:
        write_validity(out, doc)
    except BaseException as e:
        doc = void_doc("validity.json not written: %s" % type(e).__name__)
        try:
            write_validity(out, doc)
        except BaseException as e2:
            say(2, "VOID validity.json not written: %s" % type(e2).__name__)
            return 0
    try:  # models_spawned holds MODEL_RE tokens only, so the line has no CR/LF from input
        print("%s models=%s reasons=%d" % (doc["verdict"].upper(), ",".join(doc["models_spawned"]) or "-",
                                           len(doc["reasons"])), flush=True)
    except BaseException as e:
        say(2, "VOID verdict line not printed: %s" % type(e).__name__)
    return 0


if __name__ == "__main__":
    try:
        main(sys.argv)
    finally:
        os._exit(0)
