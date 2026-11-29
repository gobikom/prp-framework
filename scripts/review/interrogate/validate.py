#!/usr/bin/env python3
"""Post-run validity check for an interrogate run (agent-devops#1456).

Usage: validate.py <out> --expect-models opus,sonnet [--expect-chela <out>/chela]
Reads <out>/{stream.jsonl,exit.txt,interrogate-report.md,guard.log} and, with
--expect-chela, <chela>/{done,exit.txt,result.json,findings.md}.
Writes <out>/validity.json: {verdict, reasons, chela, models_spawned, spawns,
guard_denies, cost_usd_claude}, then prints one summary line.
Verdict: "void" when the Claude part failed; "partial" when only the chela part
failed; "valid" otherwise. Invariant: exit 0 always; the verdict lives in the
file and the caller reads it (no file means void).
"""
import json
import os
import sys
import tempfile

USAGE = "usage: validate.py <out> --expect-models a,b [--expect-chela <dir>]"


def lines(path):
    """Yield each JSON object line of path; skip lines that are not objects."""
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if isinstance(d, dict):
                yield d


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def is_file(path):
    return os.path.isfile(path) and not os.path.islink(path)


def scan_stream(path, reasons):
    spawns, result = [], None
    try:
        for d in lines(path):
            msg = d.get("message")
            if d.get("type") == "assistant" and isinstance(msg, dict):
                content = msg.get("content")
                for b in content if isinstance(content, list) else []:
                    if isinstance(b, dict) and b.get("type") == "tool_use" \
                            and b.get("name") in ("Agent", "Task"):
                        i = b.get("input") if isinstance(b.get("input"), dict) else {}
                        spawns.append({"model": i.get("model"), "effort": i.get("effort"),
                                       "description": i.get("description")})
            elif d.get("type") == "result":
                result = d  # the final result event wins
    except OSError as e:
        reasons.append("no readable stream.jsonl (%s)" % e.strerror)
    return spawns, result


def scan_guard(path):
    """Return (deny records, True when an Agent/Task deny was never followed by an allow)."""
    denies, pending = [], False
    try:
        for r in lines(path):
            agent = r.get("tool") in ("Agent", "Task")
            if r.get("decision") == "deny":
                denies.append(r)
                pending = pending or agent
            elif agent and r.get("decision") == "allow":
                pending = False
    except OSError:
        pass
    return denies, pending


def check_chela(cd, report):
    chela = {"dir": cd, "exit": None, "status": None, "duration": None, "cost": None, "reasons": []}
    why = chela["reasons"]
    ex = read_text(os.path.join(cd, "exit.txt"))
    chela["exit"] = ex.strip() if ex is not None else None
    if chela["exit"] != "exit=0":
        why.append("chela: %s" % (chela["exit"] or "no exit.txt"))
    if not os.path.exists(os.path.join(cd, "done")):
        why.append("chela: adversary never finished (no done)")
    try:
        r = json.loads(read_text(os.path.join(cd, "result.json")) or "")
        if not isinstance(r, dict):
            raise ValueError
        chela.update(status=r.get("status"), duration=r.get("duration_secs"), cost=r.get("cost"))
    except ValueError:
        why.append("chela: no readable result.json")
    if not is_file(os.path.join(cd, "findings.md")):
        why.append("chela: no findings.md")
    if report is not None and "gpt-sol" not in report:
        why.append("chela: report never mentions gpt-sol (findings not merged)")
    return chela


def validate(out, expect, chela_dir):
    reasons = []
    spawns, result = scan_stream(os.path.join(out, "stream.jsonl"), reasons)
    used = sorted({s["model"] for s in spawns if isinstance(s["model"], str) and s["model"]})
    missing = [m for m in expect if m not in used]
    if missing:
        reasons.append("expected models not spawned: %s" % ",".join(missing))
    rep_path = os.path.join(out, "interrogate-report.md")
    report = read_text(rep_path) if is_file(rep_path) else None
    if not report:
        reasons.append("no non-empty interrogate-report.md")
    ex = (read_text(os.path.join(out, "exit.txt")) or "").strip()
    if ex != "exit=0":
        reasons.append("claude run: %s" % (ex or "no exit.txt"))
    if result is None or result.get("is_error"):
        reasons.append("no successful result event")
    denies, pending = scan_guard(os.path.join(out, "guard.log"))
    if pending:
        reasons.append("guard denied an Agent call that was never retried with an allowed model")
    cost = result.get("total_cost_usd") if result else None
    if isinstance(cost, bool) or not isinstance(cost, (int, float)):
        cost = None
    chela = check_chela(chela_dir, report) if chela_dir else None
    verdict = "void" if reasons else ("partial" if chela and chela["reasons"] else "valid")
    return {"verdict": verdict, "reasons": reasons, "chela": chela, "models_spawned": used,
            "spawns": spawns, "guard_denies": denies, "cost_usd_claude": cost}


def write(out, v):
    fd, tmp = tempfile.mkstemp(dir=out, prefix=".validity.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(v, f, indent=2)
        os.replace(tmp, os.path.join(out, "validity.json"))
    except BaseException:
        os.unlink(tmp)
        raise


def parse(argv):
    if len(argv) < 1 or argv[0].startswith("--"):
        raise ValueError("missing <out>")
    out, expect, chela, rest = argv[0], None, None, argv[1:]
    while rest:
        if rest[0] in ("--expect-models", "--expect-chela") and len(rest) >= 2:
            if rest[0] == "--expect-models":
                expect = [m for m in rest[1].split(",") if m]
            else:
                chela = rest[1]
            rest = rest[2:]
        else:
            raise ValueError("bad argument %r" % rest[0])
    if not expect:
        raise ValueError("--expect-models needs at least one model")
    return out, expect, chela


def main(argv):
    try:
        out, expect, chela = parse(argv)
    except ValueError as e:
        print("validate.py: %s\n%s" % (e, USAGE), file=sys.stderr)
        return 0
    if not os.path.isdir(out):
        print("validate.py: no out dir %s; verdict void (no validity.json)" % out, file=sys.stderr)
        return 0
    v = validate(out, expect, chela)
    try:
        write(out, v)
    except OSError as e:
        print("validate.py: cannot write validity.json: %s" % e, file=sys.stderr)
        return 0
    why = v["reasons"] + ((v["chela"] or {}).get("reasons") or [])
    print("%s models=%s denies=%d cost=%s%s" % (
        v["verdict"], ",".join(v["models_spawned"]) or "-", len(v["guard_denies"]),
        v["cost_usd_claude"], ("  reasons: " + "; ".join(why)) if why else ""))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as e:  # never let a crash become a nonzero exit
        print("validate.py: internal error: %s" % e, file=sys.stderr)
        sys.exit(0)
