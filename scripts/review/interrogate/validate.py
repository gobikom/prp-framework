#!/usr/bin/env python3
"""Post-run validity check for an interrogate run (agent-devops#1456, PR-B3).

Usage: validate.py <out> [--expect-models opus,sonnet] [--expect-chela <out>/chela]
The default models are the constant opus,sonnet; PRP_INTERROGATE_ALLOWED_MODELS is not read.

Invariant: validity.json says "valid" only on positive evidence. Every stream.jsonl
and guard.log line parsed; each expected model has a top-level Agent/Task tool_use
that completed (a task_notification "completed", or a synchronous tool_result that is
neither an error nor the async-launch stub) and a guard-log "allow"; exit.txt is
exit=0; interrogate-report.md is non-empty; the final result event is not an error.
Otherwise "void", or "partial" when only the chela part fails.

Invariant P: evidence files are opened without following symlinks, and every stream event
carries the one session_id of a stream with a system/init event. That binds the evidence to
one session; the boundary against a forger is PR-C precondition P6 (the child cannot write it).

The stale validity.json is unlinked first, the new one is written to a temp file and
os.replace'd, and the process exits 0 in every case, including a crash. Output goes
through os.write only, so a closed stdout cannot change the exit status.
"""
import json
import math
import os
import re
import stat

DEFAULT_MODELS = "opus,sonnet"
MODEL_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
AGENT_TOOLS = ("Agent", "Task")
STUB_PREFIX = "Async agent launched"
LIST_CAP = 5
READ_CAP = 4096
DENY_KEYS = ("t", "tool", "matched", "match_context", "command")


def say(fd, text):
    try:
        os.write(fd, (text + "\n").encode("utf-8", "replace"))
    except OSError:
        pass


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
                n = os.write(fd, view)
                if n <= 0:
                    raise OSError("short write to %s" % tmp)
                view = view[n:]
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
    """Open path for reading without following a symlink or blocking on a FIFO; refuse
    anything that is not a regular file (Invariant P: a planted link is not evidence)."""
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError("%s is not a regular file" % os.path.basename(path))
        return os.fdopen(fd, "rb")
    except BaseException:
        os.close(fd)
        raise


def read_small(path):
    """First READ_CAP bytes of a regular file as text; raises OSError/ValueError."""
    with open_regular(path) as f:
        return f.read(READ_CAP).decode("utf-8")


def has_text(path):
    """True: a regular non-symlink file with a non-whitespace byte; False: empty; None: unusable."""
    try:
        with open_regular(path) as f:
            while True:
                chunk = f.read(1 << 20)
                if not chunk:
                    return False
                if chunk.strip():
                    return True
    except OSError:
        return None


def is_regular(path):
    try:
        return stat.S_ISREG(os.lstat(path).st_mode)
    except OSError:
        return False


def capped(reasons, label, lines, what):
    for n in lines[:LIST_CAP]:
        reasons.append("%s line %d: %s" % (label, n, what))
    if len(lines) > LIST_CAP:
        reasons.append("%s: (+%d more) lines with %s" % (label, len(lines) - LIST_CAP, what))


def file_contains(path, needle):
    needle = needle.encode()
    tail = b""
    with open_regular(path) as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                return False
            if needle in tail + chunk:
                return True
            tail = chunk[-(len(needle) - 1):]


def jsonl(path, label, reasons):
    """Yield (n, dict) for each line; each unparseable line adds a reason (capped)."""
    bad = 0
    with open_regular(path) as f:
        for n, raw in enumerate(f, 1):
            try:
                d = json.loads(raw.decode("utf-8"))
            except (ValueError, RecursionError):
                d = None
            if not isinstance(d, dict):
                bad += 1
                if bad <= LIST_CAP:
                    reasons.append("%s line %d: unparseable" % (label, n))
                yield n, None
                continue
            yield n, d
    if bad > LIST_CAP:
        reasons.append("%s: (+%d more) unparseable lines" % (label, bad - LIST_CAP))


def text_of(block):
    c = block.get("content")
    if isinstance(c, list):
        c = "".join(b["text"] for b in c if isinstance(b, dict) and isinstance(b.get("text"), str))
    return c.strip() if isinstance(c, str) else ""


def walk_stream(out, reasons, info):
    """Return ({tool_use_id: model}, {tool_use_id: set(status)}, last_result)."""
    calls, status, last = {}, {}, None
    session, init, no_sid, other_sid = None, False, [], []
    path = os.path.join(out, "stream.jsonl")
    try:
        for n, d in jsonl(path, "stream.jsonl", reasons):
            info["stream_lines"] = n
            if d is None:
                info["unparsed_lines"] += 1
                continue
            sid = d.get("session_id")
            if not isinstance(sid, str) or not sid:
                no_sid.append(n)
            elif session is None:
                session = sid
            elif sid != session:
                other_sid.append(n)
            init = init or (d.get("type") == "system" and d.get("subtype") == "init")
            kind, top = d.get("type"), d.get("parent_tool_use_id") is None
            msg = d.get("message") if isinstance(d.get("message"), dict) else {}
            blocks = msg.get("content") if isinstance(msg.get("content"), list) else []
            if kind == "assistant" and top:
                for b in blocks:
                    if not (isinstance(b, dict) and b.get("type") == "tool_use"
                            and b.get("name") in AGENT_TOOLS and isinstance(b.get("id"), str)):
                        continue
                    inp = b.get("input") if isinstance(b.get("input"), dict) else {}
                    model = inp.get("model") if isinstance(inp.get("model"), str) else None
                    if b["id"] in calls and calls[b["id"]] != model:
                        reasons.append("stream.jsonl line %d: tool_use %s repeated with another model"
                                       % (n, b["id"]))
                    calls[b["id"]] = model
            elif kind == "user" and top:
                for b in blocks:
                    if not (isinstance(b, dict) and b.get("type") == "tool_result"
                            and isinstance(b.get("tool_use_id"), str)):
                        continue
                    if b.get("is_error") not in (None, False):
                        status.setdefault(b["tool_use_id"], set()).add("error")
                    elif text_of(b) and not text_of(b).startswith(STUB_PREFIX):
                        status.setdefault(b["tool_use_id"], set()).add("completed")
            elif (kind == "system" and d.get("subtype") == "task_notification"
                  and isinstance(d.get("tool_use_id"), str) and not d.get("owned_by_subagent")):
                st = d.get("status")
                status.setdefault(d["tool_use_id"], set()).add(st if isinstance(st, str) else "?")
            elif kind == "result":
                last = d
    except FileNotFoundError:
        reasons.append("stream.jsonl missing")
        return calls, status, last
    except (OSError, ValueError) as e:
        reasons.append("stream.jsonl unreadable: %s" % type(e).__name__)
    # Invariant P (b): the evidence must come from one Claude session
    capped(reasons, "stream.jsonl", no_sid, "no session_id")
    capped(reasons, "stream.jsonl", other_sid, "session_id differs from the first event")
    if not init:
        reasons.append("stream.jsonl: no system/init event")
    return calls, status, last


def read_guard(out, reasons):
    allows, denies, count = set(), [], 0
    path = os.path.join(out, "guard.log")
    try:
        unknown = []
        for n, r in jsonl(path, "guard.log", reasons):
            if r is None:
                continue
            if r.get("decision") == "allow":
                if r.get("tool") in AGENT_TOOLS and isinstance(r.get("model"), str):
                    allows.add(r["model"])
            elif r.get("decision") == "deny":
                count += 1
                if len(denies) < LIST_CAP:  # str values only: the summary must stay strict JSON
                    denies.append({k: v[:200] for k, v in r.items()
                                   if k in DENY_KEYS and isinstance(v, str)})
            else:
                unknown.append(n)
        capped(reasons, "guard.log", unknown, "unknown decision")
    except FileNotFoundError:
        reasons.append("guard.log missing")
    except (OSError, ValueError) as e:
        reasons.append("guard.log unreadable: %s" % type(e).__name__)
    return allows, {"count": count, "first": denies}


def check_chela(out, cdir):
    reasons = []
    if not is_regular(os.path.join(cdir, "done")):
        reasons.append("chela: adversary never finished (no done)")
    try:
        ex = read_small(os.path.join(cdir, "exit.txt")).strip()
    except (OSError, ValueError):
        ex = None
    if ex != "exit=0":
        reasons.append("chela: %s" % ("exit.txt is %r" % ex[:40] if ex is not None
                                      else "no readable exit.txt"))
    try:
        with open_regular(os.path.join(cdir, "result.json")) as f:
            if not isinstance(json.loads(f.read().decode("utf-8")), dict):
                raise ValueError
    except (OSError, ValueError, RecursionError):
        reasons.append("chela: no readable result.json")
    if not has_text(os.path.join(cdir, "findings.md")):
        reasons.append("chela: no findings.md")
    try:
        if not file_contains(os.path.join(out, "interrogate-report.md"), "gpt-sol"):
            reasons.append("chela: report never mentions gpt-sol")
    except OSError:
        reasons.append("chela: report unreadable")
    return {"dir": cdir, "reasons": reasons}


def parse_args(argv):
    """Return (models, chela_dir); raise ValueError with a usage reason."""
    models, chela, seen = DEFAULT_MODELS, None, set()
    rest = list(argv)
    while rest:
        flag = rest.pop(0)
        if flag not in ("--expect-models", "--expect-chela") or flag in seen or not rest:
            raise ValueError("usage: bad or repeated argument %r" % flag[:40])
        seen.add(flag)
        val = rest.pop(0)
        if flag == "--expect-models":
            models = val
        else:
            chela = val
    names = models.split(",")
    if not all(MODEL_RE.fullmatch(m) for m in names):
        raise ValueError("usage: bad --expect-models %r" % models[:80])
    if chela is not None and not chela:
        raise ValueError("usage: empty --expect-chela")
    return list(dict.fromkeys(names)), chela


def validate(out, argv):
    reasons = []
    try:
        unlink_quiet(os.path.join(out, "validity.json"))
    except OSError as e:
        reasons.append("stale validity.json not removed: %s" % type(e).__name__)
    if os.environ.get("PRP_INTERROGATE_VALIDATE_TEST_CRASH") == "1":
        raise RuntimeError("forced crash (test hook)")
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
    for m in expect:
        ids = [i for i, model in calls.items() if model == m]
        done = any(status.get(i) == {"completed"} for i in ids)
        evidence[m] = {"tool_use": bool(ids), "completed": done, "guard_allow": m in allows}
        if not ids:
            reasons.append("%s: no top-level Agent/Task tool_use" % m)
        elif not done:
            reasons.append("%s: adversary did not complete" % m)
        if m not in allows:
            reasons.append("%s: no guard allow" % m)
    try:
        ex = read_small(os.path.join(out, "exit.txt")).strip()
        if ex != "exit=0":
            reasons.append("exit.txt is %r, not exit=0" % ex[:40])
    except (OSError, ValueError):
        reasons.append("exit.txt missing or unreadable")
    report = has_text(os.path.join(out, "interrogate-report.md"))
    if not report:
        reasons.append("interrogate-report.md %s" % ("missing or not a regular file" if report is None
                                                     else "empty"))
    sub = last.get("subtype") if last else None
    if last is None:
        reasons.append("no result event")
    elif last.get("is_error") not in (None, False) or (isinstance(sub, str) and sub.startswith("error")):
        reasons.append("final result event is an error")
    cost = last.get("total_cost_usd") if last else None
    try:
        if isinstance(cost, bool) or not isinstance(cost, (int, float)) or not math.isfinite(cost):
            cost = None
    except OverflowError:  # an int too large for a float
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
    except BaseException as e:  # Invariant A: leave a void file rather than none
        doc = void_doc("validity.json not written: %s" % type(e).__name__)
        try:
            write_validity(out, doc)
        except BaseException as e2:
            say(2, "VOID validity.json not written: %s" % type(e2).__name__)
            return 0
    say(1, "%s models=%s denies=%d cost=%s%s" % (
        doc["verdict"].upper(), ",".join(doc["models_spawned"]) or "-",
        doc["guard_denies"]["count"], doc["cost_usd_claude"],
        ("  reasons: " + "; ".join(doc["reasons"])) if doc["reasons"] else ""))
    return 0


if __name__ == "__main__":
    import sys
    try:
        main(sys.argv)
    finally:
        os._exit(0)
