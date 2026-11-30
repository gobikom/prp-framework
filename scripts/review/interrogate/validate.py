#!/usr/bin/env python3
"""Post-run validity check for an interrogate run (agent-devops#1456, PR-B3 v2 + B3c).

Usage: validate.py <out> [--expect-models opus,sonnet] [--expect-chela <out>/chela]
The default models are the constant opus,sonnet; PRP_INTERROGATE_ALLOWED_MODELS is not read.
With --expect-chela the verdict is valid only if the Claude part is valid and every chela row
CH1-CH9 holds; Claude valid with a failing chela row is partial; Claude void stays void. Chela
files are opened relative to the chela dir's fd (O_DIRECTORY|O_NOFOLLOW), so a symlinked dir or
file, a non-regular file, an over-cap read, a mistyped value or one outside a closed set fails.

Invariant: parsed JSON is read only through take()/take_opt(). take returns obj[key] only if
obj is a dict, key is present, and the value passes the kind's exact check (bool is never an
int); otherwise it raises Void(label). take_opt differs only in that an absent key gives the
row's default. A Void names its Field Contract row (F1-F18 of the PR-B3 v2 plan) and voids
the run. Every top-level Agent/Task call that names a model must complete (F18).
Input-derived tokens reach stdout only if they match MODEL_RE; in reasons they go through
repr() capped at 80 characters.

A stale validity.json is unlinked first; then the full doc, else a minimal void doc, else
one stderr VOID line is written. The process always exits 0. The session binding (F2/F3)
is a consistency check, not a security boundary: that is PR-C precondition P6.
"""
import datetime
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


class Void(Exception):
    def __init__(self, label, detail):
        super().__init__("%s %s" % (label, detail))
        self.label = label


def show(value):
    """An input-derived token for a reason: repr, capped at 80 characters."""
    return repr(value)[:80]


# Kinds: exact checks on a present value (type() is exact, so bool never passes as int).
def k_str(v): return type(v) is str and v != ""
def k_dict(v): return type(v) is dict
def k_list(v): return type(v) is list
def k_parent(v): return v is None or k_str(v)
def k_model(v): return type(v) is str and MODEL_RE.fullmatch(v) is not None
def k_false(v): return v is False
def k_any(v): return True
def one_of(*allowed): return lambda v: type(v) is str and v in allowed
def k_one(v): return type(v) is int and v == 1
def k_zero(v): return type(v) is int and v == 0


# chela @b988c32: WorkerStatus and stop_reason_for; only these two pairs are a success (CH6).
CH_STATUS = ("completed", "stopped", "failed", "context_exhausted", "migrated", "blocked", "error")
CH_REASON = ("done", "done_failure", "assistant_stopped", "context_exhausted", "duplicate_skipped",
             "interrupted")
TIMESTAMP = re.compile(rb"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?"
                       rb"(Z|[+-][0-9]{2}:[0-9]{2})\n?\Z")
MIB = 1 << 20


def take(obj, key, kind, label):
    """The only read of parsed JSON: obj[key] if obj is a dict, key present and kind(value)."""
    if type(obj) is not dict:
        raise Void(label, "not an object")
    if key not in obj:
        raise Void(label, "%s missing" % key)
    value = obj[key]
    if not kind(value):
        raise Void(label, "%s invalid %s" % (key, show(value)))
    return value


def take_opt(obj, key, kind, label, default=None):
    """take(), except that an absent key gives the row's default (present and bad still voids)."""
    if type(obj) is dict and key not in obj:
        return default
    return take(obj, key, kind, label)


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
    return {"verdict": "void", "reasons": [reason], "models_spawned": [], "evidence": {}, "chela": None,
            "guard_denies": {"count": 0, "first": []}, "cost_usd_claude": None,
            "stream_lines": 0, "unparsed_lines": 0}


class OverCap(Exception):
    pass


def open_regular(path, dir_fd=None):
    """F17: open without following a symlink or blocking on a FIFO; regular files only."""
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=dir_fd)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError("%s: not a regular file" % os.path.basename(path))
        return os.fdopen(fd, "rb")
    except BaseException:
        os.close(fd)
        raise


def read_capped(path, cap, dir_fd=None):
    """The whole file as bytes, or OverCap if it holds more than cap bytes (a +1 probe read)."""
    with open_regular(path, dir_fd) as f:
        data = f.read(cap + 1)
    if len(data) > cap:
        raise OverCap(path)
    return data


def why(e):
    if isinstance(e, FileNotFoundError):
        return "missing"
    return "over cap" if isinstance(e, OverCap) else "not regular or unreadable"


def file_size(path):
    """Size of a regular non-symlink file, or None if it is missing or not one (F16/F17)."""
    try:
        with open_regular(path) as f:
            return os.fstat(f.fileno()).st_size
    except OSError:
        return None


def jsonl(path, label):
    """Yield (n, value or Void) per line: F1/F11, a line that is not a JSON object is a Void."""
    with open_regular(path) as f:
        for n, raw in enumerate(f, 1):
            try:
                d = json.loads(raw.decode("utf-8"))
            except (ValueError, RecursionError):
                d = None
            yield n, d if k_dict(d) else Void(label, "unparseable")


class Reasons:
    """Collects reasons; at most CAP lines per (file, row) are listed, the rest are counted."""
    def __init__(self):
        self.items, self.seen = [], {}

    def add(self, text):
        self.items.append(text)

    def line(self, name, n, void):
        row = void.label
        count = self.seen[(name, row)] = self.seen.get((name, row), 0) + 1
        if count <= CAP:
            self.items.append("%s line %d: %s" % (name, n, void))
        elif count == CAP + 1:
            self.items.append("%s: more lines with %s" % (name, row))


def walk_stream(out, reasons, info):
    """Return ({tool_use_id: model or None}, {tool_use_id: set(status)}, last result event)."""
    calls, status, last, session, init = {}, {}, None, None, False
    try:
        for n, d in jsonl(os.path.join(out, "stream.jsonl"), "F1"):
            info["stream_lines"] = n
            try:
                if isinstance(d, Void):
                    info["unparsed_lines"] += 1
                    raise d
                sid = take(d, "session_id", k_str, "F2")
                session = session or sid
                if sid != session:
                    raise Void("F2", "session_id differs from the first event")
                kind = take(d, "type", k_str, "F1")
                sub = take_opt(d, "subtype", k_str, "F1")
                if kind == "system" and sub == "init":  # F3
                    init = True
                elif kind == "assistant" and take(d, "parent_tool_use_id", k_parent, "F4") is None:
                    msg = take(d, "message", k_dict, "F5.message")
                    for block in take(msg, "content", k_list, "F5.content"):
                        if take(block, "type", k_str, "F5.content") != "tool_use":
                            continue
                        if take(block, "name", k_str, "F5") not in AGENT_TOOLS:
                            continue
                        tid = take(block, "id", k_str, "F5")
                        if tid in calls:
                            raise Void("F5", "id duplicate %s" % show(tid))
                        inp = take(block, "input", k_dict, "F5.input")
                        calls[tid] = take_opt(inp, "model", k_model, "F6")
                elif kind == "system" and sub == "task_notification":
                    tid = take(d, "tool_use_id", k_str, "F7")
                    st = take(d, "status", one_of(DONE, *FAILED), "F7")
                    status.setdefault(tid, set()).add(st)
                elif kind == "result":  # F9 is checked on the last one only
                    last = d
                # F8: user events (sync results) are never read; completion is F7 only.
            except Void as v:
                reasons.line("stream.jsonl", n, v)
    except FileNotFoundError:
        reasons.add("stream.jsonl: missing")
        return calls, status, last
    except OSError as e:
        reasons.add("stream.jsonl: unreadable (%s)" % e)
    if not init:
        reasons.add("stream.jsonl: F3 no system/init event")
    return calls, status, last


def read_guard(out, reasons):
    allows, denies, count = set(), [], 0
    try:
        for n, r in jsonl(os.path.join(out, "guard.log"), "F11"):
            try:
                if isinstance(r, Void):
                    raise r
                decision = take(r, "decision", one_of("allow", "deny"), "F12")
                if decision == "allow":
                    tool = take(r, "tool", k_str, "F13")
                    if tool in AGENT_TOOLS:
                        allows.add(take(r, "model", k_model, "F13"))
                    elif tool != "Bash":  # Bash allows are logged without a model (C1)
                        raise Void("F13", "allow for tool %s" % show(tool))
                    continue
                count += 1
                if len(denies) < CAP:  # F14: string fields only, each capped at 80
                    fields = {k: take_opt(r, k, k_any, "F14") for k in DENY_KEYS}
                    denies.append({k: text[:80] for k, text in fields.items() if type(text) is str})
            except Void as v:
                reasons.line("guard.log", n, v)
    except FileNotFoundError:
        reasons.add("guard.log: missing")
    except OSError as e:
        reasons.add("guard.log: unreadable (%s)" % e)
    return allows, {"count": count, "first": denies}


def check_chela(out, cdir):
    """CH1-CH9: return ({"ok", "status", "exit_reason"}, reasons). A failure never voids."""
    info, bad = {"ok": False, "status": None, "exit_reason": None}, []
    # CH1: open the last component relative to its parent, O_NOFOLLOW, so a trailing "/" or
    # "/." cannot turn a symlinked chela dir into a followed one.
    parent, base = os.path.split(cdir.rstrip("/"))
    try:
        if base in ("", ".", ".."):
            raise NotADirectoryError("no final component")
        pfd = os.open(parent or ".", os.O_RDONLY | os.O_DIRECTORY)
        try:
            dfd = os.open(base, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=pfd)
        finally:
            os.close(pfd)
    except OSError as e:
        return info, ["chela: CH1 dir missing or not a directory (%s)" % (e.strerror or type(e).__name__)]
    try:
        try:
            stamp = read_capped("done", 4096, dfd)
            if not TIMESTAMP.match(stamp) or not is_time(stamp):
                bad.append("chela: CH2 done not a timestamp")
        except (OSError, OverCap) as e:
            bad.append("chela: CH2 done %s" % why(e))
        try:
            ex = read_capped("exit.txt", 4096, dfd)
            if ex not in (b"exit=0\n", b"exit=0"):
                bad.append("chela: CH3 exit.txt %s" % show(ex.decode("utf-8", "replace")))
        except (OSError, OverCap) as e:
            bad.append("chela: CH3 exit.txt %s" % why(e))
        result = None
        try:
            result = json.loads(read_capped("result.json", 65536, dfd).decode("utf-8"),
                                object_pairs_hook=no_duplicate_keys)
            if type(result) is not dict:
                bad.append("chela: CH4 result.json not an object")
                result = None
        except (OSError, OverCap) as e:
            bad.append("chela: CH4 result.json %s" % why(e))
        except (ValueError, RecursionError):
            bad.append("chela: CH4 result.json unparseable")
        if result is None:
            bad.append("chela: CH5-CH7 not evaluated (CH4 failed)")
        else:
            for label, step in (("CH5", lambda: take(result, "schema", k_one, "CH5")),
                                ("CH6", lambda: chela_pair(result, info)),
                                ("CH7", lambda: take(result, "exit_code", k_zero, "CH7"))):
                try:
                    step()
                except Void as v:
                    bad.append("chela: %s" % v)
        try:
            text = read_capped("findings.md", MIB, dfd).decode("utf-8")
            if not any(c.isprintable() and not c.isspace() for c in text):
                bad.append("chela: CH8 findings.md empty (no printable text)")
        except (OSError, OverCap) as e:
            bad.append("chela: CH8 findings.md %s" % why(e))
        except UnicodeDecodeError:
            bad.append("chela: CH8 findings.md not utf-8")
    finally:
        os.close(dfd)
    try:
        if read_capped(os.path.join(out, "interrogate-report.md"), MIB).find(b"gpt-sol") < 0:
            bad.append("chela: CH9 report never mentions gpt-sol")
    except (OSError, OverCap) as e:
        bad.append("chela: CH9 report %s" % why(e))
    info["ok"] = not bad
    return info, bad


def is_time(stamp):
    """CH2: the shape matched; the date and time must also exist (no 2026-99-99T99:99:99Z)."""
    try:
        datetime.datetime.fromisoformat(stamp.decode("ascii").strip().replace("Z", "+00:00"))
        return True
    except ValueError:
        return False


def no_duplicate_keys(pairs):
    """CH4: a repeated key would let the last value win silently; treat it as unparseable."""
    keys = [k for k, _ in pairs]
    if len(set(keys)) != len(keys):
        raise ValueError("duplicate key")
    return dict(pairs)


def chela_pair(result, info):
    """CH6: status and exit_reason from the closed sets, and one of the two success pairs."""
    status = take(result, "status", one_of(*CH_STATUS), "CH6")
    reason = take(result, "exit_reason", one_of(*CH_REASON), "CH6")
    info["status"], info["exit_reason"] = status, reason
    if (status, reason) not in (("completed", "done"), ("stopped", "assistant_stopped")):
        raise Void("CH6", "(%s, %s) not a success" % (status, reason))


def parse_args(argv):
    """Return (expected models, chela dir or None); raise ValueError with a usage reason."""
    found, rest = {}, list(argv)
    while rest:
        flag = rest.pop(0)
        if flag not in ("--expect-models", "--expect-chela") or flag in found or not rest:
            raise ValueError("usage: bad or repeated argument %s" % show(flag))
        found[flag] = rest.pop(0)
    models = found.get("--expect-models", DEFAULT_MODELS)
    names = models.split(",")
    if not all(MODEL_RE.fullmatch(m) for m in names):
        raise ValueError("usage: bad --expect-models %s" % show(models))
    if found.get("--expect-chela") == "":
        raise ValueError("usage: empty --expect-chela")
    return list(dict.fromkeys(names)), found.get("--expect-chela")


def validate(out, argv):
    reasons = Reasons()
    try:
        unlink_quiet(os.path.join(out, "validity.json"))
    except OSError as e:
        reasons.add("stale validity.json not removed: %s" % type(e).__name__)
    try:
        expect, chela_dir = parse_args(argv)
    except ValueError as e:
        doc = void_doc(str(e))
        doc["reasons"] = reasons.items + doc["reasons"]
        return doc
    info = {"stream_lines": 0, "unparsed_lines": 0}
    calls, status, last = walk_stream(out, reasons, info)
    allows, denies = read_guard(out, reasons)
    for tid, model in calls.items():  # F18: every top-level call that names a model completes
        if model is not None and status.get(tid) != {DONE}:
            seen = ",".join(sorted(status.get(tid, ()))) or "no completion"
            reasons.add("F18 call %s (%s): %s" % (show(tid), model, seen))
    evidence = {}
    for m in expect:  # F18
        ids = [i for i, model in calls.items() if model == m]
        done = bool(ids) and all(status.get(i) == {DONE} for i in ids)
        evidence[m] = {"tool_use": bool(ids), "completed": done, "guard_allow": m in allows}
        if not ids:
            reasons.add("%s: no top-level Agent/Task call" % m)
        if m not in allows:
            reasons.add("%s: no guard allow" % m)
    try:  # F15: the same exact-bytes contract as CH3, no strip, no truncation
        ex = read_capped(os.path.join(out, "exit.txt"), READ_CAP)
        if ex not in (b"exit=0\n", b"exit=0"):
            reasons.add("exit.txt: F15 %s" % show(ex.decode("utf-8", "replace")))
    except OverCap:
        reasons.add("exit.txt: F15 over cap")
    except OSError:
        reasons.add("exit.txt: F15 missing or unreadable")
    size = file_size(os.path.join(out, "interrogate-report.md"))  # F16
    if not size:
        reasons.add("report: F16 %s" % ("missing or not a regular file" if size is None else "empty"))
    cost = None
    if last is None:
        reasons.add("final result: F9 missing")
    else:
        try:
            take(last, "subtype", one_of("success"), "F9")
            take(last, "is_error", k_false, "F9")
        except Void as v:
            reasons.add("final result: %s" % v)
        cost = take_opt(last, "total_cost_usd", k_any, "F10")
        try:  # F10: informational, never voids
            if type(cost) not in (int, float) or not math.isfinite(cost):
                cost = None
        except OverflowError:
            cost = None
    verdict, chela = "void" if reasons.items else "valid", None
    if chela_dir is not None:  # chela never voids the Claude part: that is the partial arm
        try:
            chela, chela_bad = check_chela(out, chela_dir)
        except Exception as e:  # keep the Claude verdict; a chela crash is a failing row
            chela, chela_bad = {"ok": False, "status": None, "exit_reason": None}, [
                "chela: internal error (%s)" % type(e).__name__]
        verdict = "partial" if verdict == "valid" and chela_bad else verdict
        for text in chela_bad:
            reasons.add(text)
    doc = {"verdict": verdict, "reasons": reasons.items,
           "models_spawned": sorted({m for m in calls.values() if m}), "chela": chela,
           "evidence": evidence, "guard_denies": denies, "cost_usd_claude": cost}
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
