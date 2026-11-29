#!/usr/bin/env python3
"""PreToolUse deny-list for headless interrogate adversaries (agent-devops#1456).

Invariant: this hook only takes capabilities away; it never emits "allow".
Denies, through the PreToolUse JSON on stdout (the exit code is always 0):
  - Agent/Task without an explicit model in $PRP_INTERROGATE_ALLOWED_MODELS
    (comma list, default "opus,sonnet");
  - Bash running gh, curl, wget, pkill or killall as a command word;
  - Bash running git push, or git commit outside $PRP_INTERROGATE_SCRATCH;
  - Agent/Task/Bash with a malformed payload, when the tool name can be read
    from the raw text. An unrecoverable payload is logged to stderr only.
Every Agent/Task decision and every deny is appended to $PRP_INTERROGATE_GUARD_LOG
(one JSON line), with "matched" and "match_context" on a deny.
Boundaries: a best-effort deny-list, not a sandbox. Near-miss words (ghost,
curlew) pass; a token inside a quoted string may be denied, and the log shows it.
"""
import json
import os
import re
import sys
import time

GUARDED = ("Agent", "Task", "Bash")
SEP = r"(?:^|[\s;&|()`$/'\"\\])"
END = r"(?=\s|$|[;&|)'\"`])"
BASH_DENY = re.compile(SEP + r"(pkill|killall|gh|curl|wget)" + END)
ARG = r"(?:\"[^\"]*\"|'[^']*'|[^\s;&|()]+)"
GIT_SUB = re.compile(
    SEP + r"git((?:\s+(?:-C|-c)\s+" + ARG + r"|\s+--?[A-Za-z][\w-]*(?:=" + ARG + r")?)*)"
    r"\s+(push|commit)" + END)
GIT_C = re.compile(r"-C\s+(" + ARG + r")")
GIT_ENV = re.compile(r"\bGIT_(?:DIR|WORK_TREE)=|--git-dir|--work-tree")
CD = re.compile(SEP + r"(?:cd|pushd)\s+(" + ARG + r")")
RAW_TOOL = re.compile(r'"tool_name"\s*:\s*"(Agent|Task|Bash)"')


def unquote(arg):
    if len(arg) >= 2 and arg[0] == arg[-1] and arg[0] in "'\"":
        arg = arg[1:-1]
    return os.path.expanduser(os.path.expandvars(arg))


def inside(path, root):
    path, root = os.path.realpath(path), os.path.realpath(root)
    return os.path.commonpath([path, root]) == root


def commit_dir(cmd, m, cwd):
    """The directory a matched git commit runs in, or None when it cannot be known."""
    d = cwd
    for c in CD.finditer(cmd, 0, m.start()):
        d = os.path.join(d, unquote(c.group(1)))
    for c in GIT_C.finditer(m.group(1)):
        d = os.path.join(d, unquote(c.group(1)))
    return None if re.search(r"[$`]", d) or GIT_ENV.search(cmd) else d


def deny(matched, context, reason):
    return "deny", matched, context, "prp-interrogate-guard: " + reason


def decide_bash(cmd, cwd):
    m = BASH_DENY.search(cmd)
    if m:
        return deny(m.group(1), cmd[max(0, m.start() - 60):m.end() + 60],
                    "'%s' is not allowed (no gh/curl/wget: no network; no pkill/killall: "
                    "kill by captured PID only)." % m.group(1))
    scratch = os.environ.get("PRP_INTERROGATE_SCRATCH", "")
    for m in GIT_SUB.finditer(cmd):
        ctx = cmd[max(0, m.start() - 60):m.end() + 60]
        if m.group(2) == "push":
            return deny("git push", ctx, "git push is not allowed in an interrogate run.")
        d = commit_dir(cmd, m, cwd)
        if not scratch or d is None or not inside(d, scratch):
            return deny("git commit", ctx,
                        "git commit is allowed only inside $PRP_INTERROGATE_SCRATCH.")
    return None, None, None, ""


def decide(payload):
    """Return (tool, decision, matched, match_context, reason)."""
    tool = payload.get("tool_name")
    inp = payload.get("tool_input")
    if tool not in GUARDED:
        return tool, None, None, None, ""
    if not isinstance(inp, dict):
        return (tool,) + deny(tool, repr(inp)[:200], "malformed tool_input; denied.")
    if tool in ("Agent", "Task"):
        allowed = set(filter(None, os.environ.get(
            "PRP_INTERROGATE_ALLOWED_MODELS", "opus,sonnet").split(",")))
        model = inp.get("model")
        if not isinstance(model, str) or model not in allowed:
            return (tool,) + deny("model=%r" % (model,), str(inp.get("description"))[:200],
                                  "every adversary needs an explicit model in %s; retry with one."
                                  % ",".join(sorted(allowed)))
        return tool, "allow", None, None, ""
    cmd = inp.get("command")
    if not isinstance(cmd, str):
        return (tool,) + deny(tool, repr(cmd)[:200], "malformed Bash command; denied.")
    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else os.getcwd()
    return (tool,) + decide_bash(cmd, cwd)


def log(rec):
    path = os.environ.get("PRP_INTERROGATE_GUARD_LOG")
    if not path:
        return
    try:
        with open(path, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec) + "\n")
    except OSError as e:
        sys.stderr.write("prp-interrogate-guard: cannot write log: %s\n" % e)


def emit_deny(reason):
    json.dump({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": reason,
    }}, sys.stdout)


def main():
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw)
        if not isinstance(payload, dict):
            raise ValueError("payload is not an object")
    except ValueError as e:
        m = RAW_TOOL.search(raw)
        if not m:
            sys.stderr.write("prp-interrogate-guard: unreadable payload, no guarded tool: %s\n" % e)
            return 0
        reason = "prp-interrogate-guard: malformed %s payload; denied." % m.group(1)
        log({"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "tool": m.group(1), "decision": "deny",
             "matched": m.group(1), "match_context": raw[:200]})
        emit_deny(reason)
        return 0
    tool, decision, matched, context, reason = decide(payload)
    if tool in ("Agent", "Task") or decision == "deny":
        inp = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
        rec = {"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "tool": tool, "decision": decision,
               "model": inp.get("model"), "effort": inp.get("effort"),
               "description": inp.get("description")}
        if tool == "Bash":
            rec["command"] = str(inp.get("command"))[:200]
        if decision == "deny":
            rec.update(matched=matched, match_context=context)
        log(rec)
    if decision == "deny":
        emit_deny(reason)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:  # a crash would let the call through: deny instead
        sys.stderr.write("prp-interrogate-guard: internal error: %s\n" % e)
        emit_deny("prp-interrogate-guard: internal error; denied.")
        sys.exit(0)
