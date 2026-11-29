#!/usr/bin/env python3
"""PreToolUse deny-list for headless interrogate adversaries (agent-devops#1456).

Invariant: this hook only takes capabilities away; it never emits "allow". A git
invocation whose subcommand is push, cannot be read, or defines an alias is denied;
a git commit is denied unless its directory is provably inside the scratch dir.
"Cannot read" or "cannot prove" always means deny.
Denies, through the PreToolUse JSON on stdout (the exit code is 0; 2 only when the
deny itself cannot be written):
  - Agent/Task without an explicit model in $PRP_INTERROGATE_ALLOWED_MODELS
    (comma list, default "opus,sonnet");
  - Bash running gh, curl, wget, pkill or killall as a command word;
  - Bash running git push, or git commit outside $PRP_INTERROGATE_SCRATCH;
  - Agent/Task/Bash with a malformed payload, when the tool name can be read
    from the raw text. An unrecoverable payload is logged to stderr only.
Every Agent/Task decision and every deny is appended to $PRP_INTERROGATE_GUARD_LOG
(one JSON line), with "matched" and "match_context" on a deny.
Boundaries: Bash is tokenised with shlex (quotes, backslashes, ;&|()<>), so
"git" push, g\\it push and push>/dev/null are seen. Near-miss words (ghost,
curlew) pass; a token inside a quoted string may be denied, and the log shows it.
Residual, owned by the runner (PR-C): a command word built at run time ($X, an
interpreter string), non-Bash tools, and a planted .git gitlink. This is a
deny-list, not a sandbox: the runner must also strip credentials and network.
"""
import json
import os
import re
import shlex
import sys
import time

GUARDED = ("Agent", "Task", "Bash")
DENY_WORDS = ("pkill", "killall", "gh", "curl", "wget")
BASH_DENY = re.compile(r"(?:^|[\s;&|()`$/'\"\\])(pkill|killall|gh|curl|wget)(?=\s|$|[;&|)'\"`<>])")
GIT_VALUE_OPTS = ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env", "--super-prefix")
GIT_ENV = re.compile(r"\bGIT_(?:DIR|WORK_TREE|COMMON_DIR|INDEX_FILE|OBJECT_DIRECTORY)=")
SCRATCH_VAR = re.compile(r"\$\{PRP_INTERROGATE_SCRATCH\}|\$PRP_INTERROGATE_SCRATCH\b")
RAW_TOOL = re.compile(r'"tool_name".{0,40}?\b(Agent|Task|Bash)\b', re.S)


def tokens(cmd):
    lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
    lex.whitespace_split = True
    lex.commenters = ""
    return list(lex)


def is_op(tok):
    return tok != "" and all(c in "();<>|&" for c in tok)


def expand(arg, scratch):
    """Resolve a cd/-C target, or None when it holds an expansion the hook cannot know."""
    arg = SCRATCH_VAR.sub(lambda _: scratch, arg) if scratch else arg
    if "$" in arg or "`" in arg:
        return None
    return os.path.expanduser(arg)


def inside(path, root):
    path, root = os.path.realpath(path), os.path.realpath(root)
    return os.path.commonpath([path, root]) == root


def deny(matched, context, reason):
    return "deny", matched, context, "prp-interrogate-guard: " + reason


def parse_git(toks, i):
    """Return (subcommand, -C targets, aliased, gitdir_opt) for the git token at i."""
    j, targets, aliased, gitdir = i + 1, [], False, False
    while j < len(toks) and not is_op(toks[j]):
        t = toks[j]
        if t in GIT_VALUE_OPTS:
            val = toks[j + 1] if j + 1 < len(toks) else ""
            if t == "-C":
                targets.append(val)
            aliased = aliased or (t == "-c" and val.startswith("alias."))
            gitdir = gitdir or t in ("--git-dir", "--work-tree")
            j += 2
        elif t.startswith("-"):
            aliased = aliased or t.startswith("--config-env")
            gitdir = gitdir or t.startswith(("--git-dir=", "--work-tree="))
            j += 1
        else:
            return t, targets, aliased, gitdir
    return "", targets, aliased, gitdir


def commit_dir(cmd, toks, i, targets, cwd, scratch):
    """The directory the git commit at toks[i] runs in, or None when it cannot be known."""
    if "'$" in cmd or re.search(r"\bPRP_INTERROGATE_SCRATCH=", cmd):
        return None
    d, prev = cwd, None
    for k in range(i):
        t = toks[k]
        if t in ("(", ")", "popd", "env"):
            return None
        if t in ("cd", "pushd") and (prev is None or is_op(prev)):
            nxt = toks[k + 1] if k + 1 < i else None
            if nxt is None or is_op(nxt) or nxt == "-":
                return None
            step = expand(nxt, scratch)
            if step is None:
                return None
            d = os.path.join(d, step)
        prev = t
    for t in targets:
        step = expand(t, scratch)
        if step is None:
            return None
        d = os.path.join(d, step)
    return d


def decide_bash(cmd, cwd):
    m = BASH_DENY.search(cmd)
    try:
        toks = tokens(cmd)
    except ValueError:
        if re.search(r"\bgit\b", cmd) and re.search(r"\b(push|commit)\b", cmd):
            return deny("git", cmd[:200], "unparseable command with git push/commit; denied.")
        toks = []
    word = next((t for t in toks if os.path.basename(t) in DENY_WORDS), None)
    if m or word:
        hit = m.group(1) if m else os.path.basename(word)
        at = m.start() if m else max(0, cmd.find(hit))
        return deny(hit, cmd[max(0, at - 60):at + 60],
                    "'%s' is not allowed (no gh/curl/wget: no network; no pkill/killall: "
                    "kill by captured PID only)." % hit)
    scratch = os.environ.get("PRP_INTERROGATE_SCRATCH", "")
    for i, t in enumerate(toks):
        if os.path.basename(t) != "git":
            continue
        sub, targets, aliased, gitdir = parse_git(toks, i)
        ctx = " ".join(toks[max(0, i - 6):i + 8])[:200]
        if aliased:
            return deny("git alias", ctx, "git aliases are not allowed in an interrogate run.")
        if "$" in sub or "`" in sub:
            return deny("git " + (sub or "?"), ctx, "git subcommand cannot be read; denied.")
        if sub == "push":
            return deny("git push", ctx, "git push is not allowed in an interrogate run.")
        if sub == "commit":
            d = None if gitdir or GIT_ENV.search(cmd) else commit_dir(cmd, toks, i, targets, cwd, scratch)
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
        sys.stderr.write("prp-interrogate-guard: PRP_INTERROGATE_GUARD_LOG unset; decision not logged\n")
        return
    try:
        with open(path, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec) + "\n")
    except OSError as e:
        sys.stderr.write("prp-interrogate-guard: cannot write log: %s\n" % e)


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S")


def emit_deny(reason):
    json.dump({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": reason,
    }}, sys.stdout)
    sys.stdout.flush()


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
        log({"t": now(), "tool": m.group(1), "decision": "deny",
             "matched": m.group(1), "match_context": raw[:200]})
        emit_deny("prp-interrogate-guard: malformed %s payload; denied." % m.group(1))
        return 0
    tool, decision, matched, context, reason = decide(payload)
    if tool in ("Agent", "Task") or decision == "deny":
        inp = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
        rec = {"t": now(), "tool": tool, "decision": decision,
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
        try:
            log({"t": now(), "tool": None, "decision": "deny",
                 "matched": "internal-error", "match_context": str(e)[:200]})
            emit_deny("prp-interrogate-guard: internal error; denied.")
        except Exception as e2:  # the deny JSON itself failed: exit 2 blocks the call
            sys.stderr.write("prp-interrogate-guard: cannot emit deny: %s\n" % e2)
            sys.exit(2)
        sys.exit(0)
