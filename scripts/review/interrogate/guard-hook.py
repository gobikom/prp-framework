#!/usr/bin/env python3
"""PreToolUse guard for headless interrogate adversaries (agent-devops#1456, PR-B2 v2).

Invariant: a Bash command is allowed only if it parses into simple commands joined
by && | ; that are each on the allowlist below; an Agent/Task call only if its model
is in the allowed set. Every other input (a parse error, a malformed payload whose
tool name is recoverable, an internal exception, a guard-log write failure) is a deny.
git commit / git add are allowed only as the entire command with cwd inside scratch.

Threat model: this guard is a tripwire, not the security boundary. It stops and
logs a cooperative adversary that drifts off-task. The boundary is the runner's
isolation (PR-C), which must provide:
  P1 a private clone as $PRP_INTERROGATE_ROOT and a mode-700 scratch as
     $PRP_INTERROGATE_SCRATCH, with a git clone of the root at scratch/wt;
  P2 the four env vars below, with the guard log outside root and scratch;
  P3 credentials and network stripped from the claude -p child (tokens unset,
     temp HOME, GIT_CONFIG_GLOBAL=/dev/null, GIT_CONFIG_NOSYSTEM=1, pagers=cat,
     hooksPath/fsmonitor off, WebFetch/WebSearch disallowed, blackhole proxy);
  P4 claude -p --add-dir "$PRP_INTERROGATE_SCRATCH";
  P5 a before/after find diff of the author worktree.
Accepted residuals: (r1) code inside a file run by bash/python3/node/bats/cargo/npm
is not inspected; (r2) Write/Edit/NotebookEdit are not path-guarded; (r3) a non-JSON
payload with no recoverable tool name passes; (r4) repo-config exec paths inside
read-only git are neutralised by P3; (r5) false positives: $ or backtick inside
quotes, ||, and loops all deny.

Env: PRP_INTERROGATE_ALLOWED_MODELS (default "opus,sonnet"), PRP_INTERROGATE_GUARD_LOG,
PRP_INTERROGATE_SCRATCH, PRP_INTERROGATE_ROOT. Exit 0 always; a deny is the
PreToolUse JSON on stdout, an allow prints nothing.
"""
import json
import os
import re
import shlex
import sys
import time

HINT = ("allowed: simple commands from the allowlist joined by && | ; — use the Write/Edit "
        "tools for files, run probes as 'nice -n 19 timeout 600 bash <script-in-scratch>'")
RAW_TOOL = re.compile(r'"tool_name"\s*:\s*"([A-Za-z]+)"')
OPS = {"&&", "|", ";"}
OP_CHARS = set(";&|()<>")
ENV_WORD = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
DUR = re.compile(r"^[0-9]+(\.[0-9]+)?[smhd]?$")
ANY_ARGS = {"ls", "cat", "head", "tail", "wc", "cut", "tr", "diff", "echo", "printf", "pwd",
            "nproc", "basename", "dirname", "realpath", "grep"}
GIT_READ = {"log", "show", "diff", "status", "rev-parse", "ls-files", "ls-tree", "grep",
            "blame", "cat-file"}
GIT_BAD_ARG = ("--output", "-O", "--open-files-in-pager", "--exec")
GIT_BAD_EXACT = {"--ext-diff", "--textconv", "--filters"}
FIND_BAD = {"-exec", "-execdir", "-ok", "-okdir", "-delete", "-fprint", "-fprint0",
            "-fprintf", "-fls"}
BATS_FLAGS = {"-r", "--tap", "-t"}


class Deny(Exception):
    def __init__(self, matched, reason):
        super().__init__(reason)
        self.matched, self.reason = matched, reason


def root(name):
    v = os.environ.get(name, "")
    return os.path.realpath(v) if v else None


def within(path, *roots):
    p = os.path.realpath(path)
    return any(r and (p == r or p.startswith(r + os.sep)) for r in roots)


def need_path(arg, cwd, R, S, regular=True):
    if arg.startswith("-"):
        raise Deny(arg, "expected a path, got an option")
    p = os.path.join(cwd, arg)
    if not (R or S) or not within(p, R, S):
        raise Deny(arg, "path is not inside the root or scratch dir")
    if regular and not os.path.isfile(os.path.realpath(p)):
        raise Deny(arg, "not a regular file")


def strip_wrappers(words):
    for _ in range(2):
        if not words or words[0] not in ("nice", "timeout"):
            break
        w, rest = words[0], words[1:]
        if w == "nice":
            if rest[:1] == ["-n"] and len(rest) > 1 and re.fullmatch(r"-?[0-9]+", rest[1]):
                rest = rest[2:]
            elif rest and re.fullmatch(r"-n-?[0-9]+|-[0-9]+", rest[0]):
                rest = rest[1:]
        else:
            if rest[:1] == ["-k"] and len(rest) > 1 and DUR.match(rest[1]):
                rest = rest[2:]
            elif rest and rest[0].startswith("--kill-after=") and DUR.match(rest[0][13:]):
                rest = rest[1:]
            if rest[:1] == ["-s"] and len(rest) > 1 and re.fullmatch(r"[A-Z0-9]+", rest[1]):
                rest = rest[2:]
            if not rest or not DUR.match(rest[0]):
                raise Deny("timeout", "timeout needs a duration")
            rest = rest[1:]
        if rest and rest[0].startswith("-"):
            raise Deny(rest[0], "wrapper option not allowed")
        if not rest:
            raise Deny(w, "wrapper with no command")
        words = rest
    return words


def check(words, only, cwd, R, S):
    """Raise Deny unless one simple command (already split) is on the allowlist."""
    if any(ENV_WORD.match(w) for w in words[:1]):
        raise Deny(words[0], "env assignment")
    wrapped = words[0] in ("nice", "timeout")
    words = strip_wrappers(words)
    if ENV_WORD.match(words[0]):
        raise Deny(words[0], "env assignment")
    cmd, args = words[0], words[1:]
    if cmd in ANY_ARGS:
        return
    if cmd == "rg":
        bad = [a for a in args if a == "--pre" or a.startswith(("--pre=", "--pre-glob"))]
    elif cmd == "sort":
        bad = [a for a in args if a.startswith(("-o", "--output", "--compress-program"))]
    elif cmd == "date":
        bad = [a for a in args if a == "-s" or a.startswith("--set")]
    elif cmd == "find":
        bad = [a for a in args if a in FIND_BAD]
    elif cmd == "sed":
        if len(args) < 2 or args[0] != "-n" or not re.fullmatch(r"[0-9]+(,[0-9]+)?p", args[1]) \
                or any(a.startswith("-") for a in args[2:]):
            raise Deny("sed", "only 'sed -n <N[,M]p> <files>' is allowed")
        return
    elif cmd == "git":
        sub = args[0] if args else ""
        if sub in ("commit", "add"):
            if not only:
                raise Deny("git " + sub, "git %s must be the entire command" % sub)
            if not S or not within(cwd, S):
                raise Deny("git " + sub, "git %s is allowed only with cwd inside scratch" % sub)
            bad = [a for a in args[1:] if a.startswith(("--exec", "--template", "-c"))]
        elif sub in GIT_READ:
            bad = [a for a in args[1:] if a.startswith(GIT_BAD_ARG) or a in GIT_BAD_EXACT]
        else:
            raise Deny("git " + sub, "git subcommand not on the read-only list")
    elif cmd == "cd":
        if len(args) != 1 or not only or wrapped:
            raise Deny("cd", "cd must be the entire command, with one path")
        if not within(os.path.join(cwd, args[0]), R, S):
            raise Deny(args[0], "cd target is not inside the root or scratch dir")
        return
    elif cmd in ("bash", "node"):
        if not args:
            raise Deny(cmd, "%s needs a script path" % cmd)
        need_path(args[0], cwd, R, S)
        return
    elif cmd == "python3":
        if len(args) < 2 or args[0] != "-I":
            raise Deny(cmd, "python3 needs '-I <script path>'")
        need_path(args[1], cwd, R, S)
        return
    elif cmd == "bats":
        paths, i = 0, 0
        while i < len(args):
            a = args[i]
            if a in BATS_FLAGS:
                i += 1
            elif a in ("--filter", "-f") and i + 1 < len(args):
                i += 2
            else:
                need_path(a, cwd, R, S, regular=False)
                paths, i = paths + 1, i + 1
        if not paths:
            raise Deny("bats", "bats needs a test path")
        return
    elif cmd == "cargo":
        if not args or args[0] not in ("build", "check", "test"):
            raise Deny("cargo " + (args[0] if args else ""), "cargo subcommand not allowed")
        bad = [a for a in args if a.startswith(("--config", "-Z", "+"))]
    elif cmd == "npm":
        if args != ["test"] and not (len(args) == 2 and args[0] == "run"
                                     and re.fullmatch(r"[A-Za-z0-9:_.-]+", args[1])):
            raise Deny("npm " + " ".join(args[:1]), "only 'npm test' or 'npm run <name>'")
        return
    else:
        raise Deny(cmd, "command not on the allowlist")
    if bad:
        raise Deny(bad[0], "%s option not allowed" % cmd)


def classify(cmd, cwd):
    """Raise Deny unless the whole Bash command is allowed."""
    for ch in ("\n", "\r", "$", "`", "\0"):
        if ch in cmd:
            raise Deny(ch, "character not allowed")
    lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
    lex.whitespace_split = True
    lex.commenters = ""
    try:
        toks = list(lex)
    except ValueError as e:
        raise Deny("unparseable", "cannot parse: %s" % e)
    segs, cur = [], []
    for t in toks:
        if t and set(t) <= OP_CHARS:
            if t not in OPS:
                raise Deny(t, "operator not allowed")
            segs.append(cur)
            cur = []
        else:
            cur.append(t)
    segs.append(cur)
    if any(not s for s in segs):
        raise Deny(cmd[:40], "empty command around an operator")
    R, S = root("PRP_INTERROGATE_ROOT"), root("PRP_INTERROGATE_SCRATCH")
    for s in segs:
        check(s, len(segs) == 1, cwd, R, S)


def decide(payload):
    """Return (tool, deny-or-None, matched, reason, record-extra)."""
    if os.environ.get("PRP_INTERROGATE_GUARD_TEST_CRASH") == "1":
        raise RuntimeError("forced test crash")
    tool, inp = payload.get("tool_name"), payload.get("tool_input")
    if not isinstance(tool, str):
        return str(tool), True, "tool_name", "malformed payload: tool_name", {}
    if tool not in ("Agent", "Task", "Bash"):
        return tool, None, None, "", {}
    if not isinstance(inp, dict):
        return tool, True, "tool_input", "malformed payload: tool_input", {}
    if tool in ("Agent", "Task"):
        allowed = {m.strip() for m in os.environ.get(
            "PRP_INTERROGATE_ALLOWED_MODELS", "opus,sonnet").split(",") if m.strip()}
        model = inp.get("model")
        extra = {"model": model, "effort": inp.get("effort"), "description": inp.get("description")}
        if isinstance(model, str) and model in allowed:
            return tool, False, None, "", extra
        return tool, True, "model=%r" % (model,), "model not in the allowed set %s" % (
            ",".join(sorted(allowed)) or "(empty)"), extra
    cmd, cwd = inp.get("command"), payload.get("cwd", os.getcwd())
    if not isinstance(cmd, str) or not isinstance(cwd, str):
        return tool, True, "command", "malformed payload: command or cwd", {}
    extra = {"command": cmd[:200]}
    try:
        classify(cmd, cwd)
    except Deny as d:
        extra["match_context"] = cmd[:200]
        return tool, True, d.matched, d.reason, extra
    return tool, None, None, "", extra


def log(rec):
    path = os.environ.get("PRP_INTERROGATE_GUARD_LOG", "")
    if not path:
        raise OSError("PRP_INTERROGATE_GUARD_LOG is unset")
    with open(path, "a", encoding="utf-8") as f:
        f.write(json.dumps(rec) + "\n")
        f.flush()
        os.fsync(f.fileno())


def emit_deny(reason):
    sys.stdout.write(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse", "permissionDecision": "deny",
        "permissionDecisionReason": "prp-interrogate-guard: %s\n%s" % (reason, HINT)}}))
    sys.stdout.flush()


def record(tool, decision, matched, extra):
    rec = {"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "tool": tool, "decision": decision}
    rec.update({k: v for k, v in extra.items() if k != "match_context"})
    if decision == "deny":
        rec.update(matched=matched, match_context=extra.get("match_context", "")[:200])
    log(rec)


def main():
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw)
        if not isinstance(payload, dict):
            raise ValueError("payload is not an object")
    except ValueError as e:
        m = RAW_TOOL.search(raw)
        if not m:
            sys.stderr.write("prp-interrogate-guard: unreadable payload, no tool name: %s\n" % e)
            return
        try:
            record(m.group(1), "deny", "malformed payload", {"match_context": raw[:200]})
        except OSError as e:
            sys.stderr.write("prp-interrogate-guard: guard log unwritable: %s\n" % e)
        emit_deny("malformed payload")
        return
    tool, denied, matched, reason, extra = decide(payload)
    if denied is None:
        return
    try:
        record(tool, "deny" if denied else "allow", matched, extra)
    except OSError as e:
        sys.stderr.write("prp-interrogate-guard: guard log unwritable: %s\n" % e)
        emit_deny("guard log unwritable" + ("" if not denied else "; " + reason))
        return
    if denied:
        emit_deny(reason)


if __name__ == "__main__":
    try:
        main()
    except BaseException as e:  # any failure is a deny, never an allow
        try:
            sys.stderr.write("prp-interrogate-guard: internal error: %s: %s\n" % (type(e).__name__, e))
            emit_deny("internal error (%s)" % type(e).__name__)
        except BaseException:
            sys.exit(2)
    sys.exit(0)
