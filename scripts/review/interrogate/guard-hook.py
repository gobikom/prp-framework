#!/usr/bin/env python3
"""PreToolUse guard for headless interrogate adversaries (agent-devops#1456, PR-B2 v4 + C1).

C1 Invariant: registered with matcher "*", it allows a call only if (a) the tool is one of
Agent, Task, Bash, Read, Grep, Glob, Write, Edit; (b) for Agent/Task the input keys are a subset
of description, prompt, model, effort, subagent_type, the model is allowed, and subagent_type is
absent or exactly general-purpose; (c) for Bash the rules below hold (cargo takes no -- tail, a
git --format=/--pretty= value has no %G); (d) every Agent/Task/Bash allow is logged before exit 0. The log is opened O_NOFOLLOW|O_NONBLOCK
and must be a regular file (fstat) before the allow block; after a complete allow line an
fsync/close error only warns, so a logged allow is never denied.
Every other outcome exits 2 with the deny JSON: a deny, an internal error, the time bound, and
every signal in CAUGHT (all valid signals but KILL/STOP and the non-terminating CHLD/WINCH/URG/CONT).
Read/Grep/Glob/Write/Edit are allowed unlogged (paths: PR-C sandbox), except B8 (agent-devops#1467): a
file_path/path/notebook_path, or the literal dir prefix of each brace alternative of a Glob pattern (cut at the
first of *?[{ and back to its last /; over 64 alternatives denies), that realpaths (or lexically normalises,
since realpath follows /proc magic links) to /proc, under /proc/, under $HOME/.claude, or under the per-run
credential dir beside the guard log denies (logged); for Grep and Glob, which recurse, so does a path that is
an ancestor of one of those trees (/, $HOME, the out dir), and a Grep with no path is checked at its cwd. A file-tool
payload whose tool_input is not an object denies. B8 checks the path when the hook runs, not when the tool
opens it (a racing Bash command can swap a symlink in between): it narrows, it does not close, r7'.

Invariant: a Bash call is allowed only if (a) the argv bash would build for every simple
command is exactly the token list judged here; (b) every command in TABLE has a plain argv
grammar - getopt options (a spaced key consumes exactly the next token, a joined --k= key
never does), then operands it only reads - with no expression or sub-command language
(git <sub>, sed -n Np and date +FMT are fixed shapes checked whole); and (c) every operand
and value is read by the program in the role given here. Anything else, and every internal
failure, denies with exit 2.
  C1 raw rejects anywhere: $ ` \\ newline CR NUL; unquoted: { } * ? [ ] # ! and a ~ where bash
     expands it (word start, after = or :); an operator
     run of ; & | ( ) < > other than && | ; denies. Quoted text is never an operator.
  C2 roles match the program's parser: a token starting with - must equal a table entry
     exactly; a spaced key (-n) consumes the next token as getopt does; a joined key (--x=)
     is one token, never the next (a bare --x= has the value ""); names never start with -;
     no allowed command has an operand it writes (uniq is stdin only).
  C3 a deny is one os.write of the JSON to stdout plus the reason and hint on stderr, exit 2.
Read-only commands only: no directory change and no repo writes (the runner records the
model's scratch work after the child exits, PR-C). Runner rows
(bash/node/python3 -I/bats/cargo/npm) run files from scratch only; their code is accepted
residual r1. This guard is a tripwire; the boundary is PR-C's isolation (P1-P7).
Env: PRP_INTERROGATE_ALLOWED_MODELS (default "opus,sonnet"), PRP_INTERROGATE_GUARD_LOG,
PRP_INTERROGATE_SCRATCH (S), PRP_INTERROGATE_ROOT (R); test-only:
PRP_INTERROGATE_GUARD_TEST_CRASH=1, PRP_INTERROGATE_GUARD_DUMP_TOKENS=1 (tokens on stderr).
"""
import json
import os
import re
import signal
import stat
import sys
import time

# bytes; seconds before the guard denies on its own. SIGALRM cannot interrupt a syscall blocked
# in the kernel (e.g. an fsync on a hung filesystem): that stall is out of contract.
MAX_COMMAND, TIME_BOUND = 16384, 10
HINT = ("allowed: read-only commands from the table, absolute paths, joined by && | ; — "
        "write files with Write/Edit; run probes as 'timeout 600 bash <script in scratch>'")
RAW_TOOL = re.compile(r'"tool_name"\s*:\s*"((?:[^"\\]|\\.)*)"')
RAW_REJECT, UNQUOTED_REJECT, OP_CHARS = set("$`\\\n\r\x00"), set("{}*?[]#!"), set(";&|()<>")

def rx(p):
    return re.compile(p + r"\Z")

INT, DUR, FMT = rx(r"[0-9]{1,6}"), rx(r"[0-9]+(\.[0-9]+)?[smh]?"), rx(r"[^\x00-\x1f]{0,200}")
# %G* (also with git's %+ %- "% " modifiers) makes git run gpg on the PR's signature data
GFMT = rx(r"(?!.*%[-+ ]?G)[^\x00-\x1f]{0,200}")
# Signal coverage is derived, never listed: every valid signal except those whose default action
# neither ends nor stops the guard (CHLD/WINCH/URG are ignored, CONT continues) and KILL/STOP,
# which cannot be caught; glibc's reserved 32/33 are outside valid_signals() and cannot be caught
# either (C2 keeps the guard out of reach of sandboxed code). A real interpreter
# fault (SEGV/BUS/FPE/ILL raised by the guard itself) re-faults after the C handler and is out of
# contract, like a kernel-blocked fsync; an externally sent one is caught and denies.
EXCLUDED = frozenset((signal.SIGKILL, signal.SIGSTOP, signal.SIGCHLD, signal.SIGWINCH,
                      signal.SIGURG, signal.SIGCONT))
CAUGHT = frozenset(signal.valid_signals()) - EXCLUDED
TOOLS = ("Agent", "Task", "Bash", "Read", "Grep", "Glob", "Write", "Edit")
AGENT_KEYS = ("description", "prompt", "model", "effort", "subagent_type")
NAME, GLOB, CH = rx(r"[A-Za-z0-9:_.][A-Za-z0-9:_.-]{0,63}"), rx(r"[A-Za-z0-9*?._/-]{1,100}"), rx(r".")
LIST, SIG, RANGE = rx(r"[0-9,-]{1,20}"), rx(r"[A-Z0-9]{1,10}"), rx(r"[0-9]+,[0-9]+")
NUMOPT = rx(r"-[0-9]{1,6}")
SED_SCRIPT = rx(r"[0-9]{1,6}(,[0-9]{1,6})?p")

def flags(*names, **valued):
    """An option table: flag -> None, 'opt VALUE' -> regex; '--x=' keys take a joined value."""
    table = dict.fromkeys(names)
    table.update({k.replace("_", "-"): v for k, v in valued.items()})
    return table

# command -> (options, operand rule, numeric -N allowed, -- allowed)
TABLE = {
    "cat": (flags("-n", "-A"), "any", False, False),
    "head": (flags("-q", **{"-n": INT, "-c": INT}), "any", True, False),
    "tail": (flags("-q", **{"-n": INT, "-c": INT}), "any", True, False),
    "wc": (flags("-l", "-c", "-w"), "any", False, False),
    "ls": (flags("-l", "-a", "-la", "-al", "-lh", "-1", "-R", "-d", "-t", "-r"), "any", False, False),
    "grep": (flags("-n", "-r", "-R", "-i", "-l", "-c", "-v", "-w", "-x", "-E", "-F", "-o", "-h", "-H",
                   "-s", "-q", "-rn", "-rl", "-in", "-nE",
                   **{"-A": INT, "-B": INT, "-C": INT, "-m": INT, "-e": FMT, "--include=": GLOB,
                      "--exclude=": GLOB, "--exclude-dir=": GLOB}), "any", False, False),
    "cut": (flags(**{"-d": CH, "-f": LIST, "-c": LIST}), "any", False, False),
    "tr": (flags("-d", "-s"), "any", False, False),
    "sort": (flags("-n", "-r", "-u", "-rn", "-nr", **{"-k": FMT, "-t": CH}), "any", False, False),
    "uniq": (flags("-c"), "none", False, False),  # stdin only: uniq IN OUT writes OUT
    "diff": (flags("-u", "-r", "-q"), "any", False, False),
    "echo": (flags("-n"), "any", False, False),
    "printf": (flags(), "any", False, False),
    "pwd": (flags(), "none", False, False),
    "nproc": (flags(), "none", False, False),
    "date": (flags("-u", "-I", "-Iseconds"), "date", False, False),
    "basename": (flags(), "any", False, False),
    "dirname": (flags(), "any", False, False),
    "realpath": (flags("-e", "-m"), "any", False, False),
}
GIT = {
    "status": (flags("-s", "--short", "-b", "-sb", "--porcelain", "-uno"), "none", False, False),
    "log": (flags("--oneline", "--stat", "--name-only", "--name-status", "-p", "--graph", "--all",
                  "--decorate", "--reverse", "--first-parent", "--no-merges", "--follow",
                  **{"-n": INT, "--format=": GFMT, "--pretty=": GFMT, "--since=": FMT, "--until=": FMT,
                     "--author=": FMT, "--grep=": FMT}), "any", True, True),
    "show": (flags("--stat", "--name-only", "--name-status", "--oneline", "-s", "--no-patch",
                   **{"--format=": GFMT, "--pretty=": GFMT}), "any", False, True),
    "diff": (flags("--stat", "--name-only", "--name-status", "--cached", "--staged", "--numstat",
                   "--shortstat", "--no-color", "-w", **{"--unified=": INT}), "any", False, True),
    "rev-parse": (flags("--abbrev-ref", "--short", "--show-toplevel", "--verify"), "any", False, False),
    "ls-files": (flags("-m", "-o", "--others", "--exclude-standard"), "any", False, False),
    "ls-tree": (flags("-r", "--name-only"), "any", False, False),
    "blame": (flags("-w", "-s", **{"-L": RANGE}), "any", False, False),
}
WRAPPERS = {"nice": flags(**{"-n": INT}), "timeout": flags(**{"-k": DUR, "-s": SIG})}
CARGO = flags("--lib", "--tests", "-q", "--release", "--no-run", **{"-p": NAME})

class Deny(Exception):
    def __init__(self, matched, reason):
        super().__init__(reason)
        self.matched, self.reason = matched[:80], reason

def lex(cmd):
    """C1: split into simple commands of quote-removed words, or raise Deny."""
    for c in cmd:
        if c in RAW_REJECT:
            raise Deny(repr(c), "raw character not allowed")
    cmds, words, word, quote, i = [], [], None, None, 0
    while i < len(cmd):
        c = cmd[i]
        if quote:
            if c == quote:
                quote = None
            else:
                word.append(c)
        elif c in "'\"":
            quote, word = c, word if word is not None else []
        elif c in " \t":
            if word is not None:
                words.append("".join(word))
            word = None
        elif c in OP_CHARS:
            j = i
            while j < len(cmd) and cmd[j] in OP_CHARS:
                j += 1
            op = cmd[i:j]
            if op not in ("&&", "|", ";"):
                raise Deny(op, "operator not allowed")
            if word is not None:
                words.append("".join(word))
            if not words:
                raise Deny(op, "empty simple command")
            cmds.append(words)
            words, word, i = [], None, j
            continue
        elif c in UNQUOTED_REJECT or (c == "~" and (word is None or word[-1:] in (["="], [":"]))):
            raise Deny(c, "unquoted shell expansion character")
        else:
            word = word if word is not None else []
            word.append(c)
        i += 1
    if quote:
        raise Deny("unparseable", "unterminated quote")
    if word is not None:
        words.append("".join(word))
    if not words:
        raise Deny("empty", "empty simple command")
    return cmds + [words]

def parse(args, opts, numeric, dashdash):
    """C2: exact-token options; returns the operands."""
    out, i = [], 0
    while i < len(args):
        a = args[i]
        if a == "--" and dashdash:
            return out + args[i + 1:]
        if not a.startswith("-"):
            out.append(a)
        elif a in opts and opts[a] is None:
            pass
        elif a in opts and not a.endswith("="):  # a joined key never takes the next token
            if i + 1 >= len(args) or not opts[a].match(args[i + 1]):
                raise Deny(a, "option value not allowed")
            i += 1
        elif a.startswith("--") and "=" in a and (a.split("=", 1)[0] + "=") in opts:
            if not opts[a.split("=", 1)[0] + "="].match(a.split("=", 1)[1]):
                raise Deny(a, "option value not allowed")
        elif not (numeric and NUMOPT.match(a)):
            raise Deny(a, "option not allowed")
        i += 1
    return out

def strip_wrappers(words):
    for _ in range(2):
        if words[0] not in WRAPPERS:
            break
        name, rest, i = words[0], words[1:], 0
        while i < len(rest) and rest[i].startswith("-"):
            if rest[i] not in WRAPPERS[name] or i + 1 >= len(rest) or not WRAPPERS[name][rest[i]].match(rest[i + 1]):
                raise Deny(rest[i], "%s option not allowed" % name)
            i += 2
        if name == "timeout":
            if i >= len(rest) or not DUR.match(rest[i]):
                raise Deny("timeout", "timeout needs a duration")
            i += 1
        if i >= len(rest):
            raise Deny(name, "wrapper without a command")
        words = rest[i:]
    return words

def env_root(name):
    v = os.environ.get(name, "")
    return os.path.realpath(v) if v else None

def inside(path, cwd, *roots):
    p = os.path.realpath(os.path.join(cwd, path))
    return any(r and (p == r or p.startswith(r + os.sep)) for r in roots) and p

def runner(cmd, args, cwd):
    S, R = env_root("PRP_INTERROGATE_SCRATCH"), env_root("PRP_INTERROGATE_ROOT")
    if cmd == "python3":
        if not args or args[0] != "-I":
            raise Deny(args[0] if args else cmd, "python3 must start with -I")
        args = args[1:]
    if cmd in ("bash", "node", "python3"):
        if not args or args[0].startswith("-"):
            raise Deny(args[0] if args else cmd, "%s takes a script file first" % cmd)
        p = inside(args[0], cwd, S)
        if not p or not os.path.isfile(p):
            raise Deny(args[0], "script must be a regular file inside scratch")
    elif cmd == "bats":
        operands = parse(args, flags("-r", "--tap"), False, False)
        bad = [a for a in operands if not inside(a, cwd, R, S)] or ([] if operands else [cmd])
        if bad:
            raise Deny(bad[0], "bats needs paths inside the root or scratch")
    elif cmd == "cargo":
        if not args or args[0] not in ("test", "check", "build"):
            raise Deny(args[0] if args else cmd, "cargo subcommand not allowed")
        if "--" in args:  # the libtest tail (--logfile PATH, ...) is never judged
            raise Deny("--", "cargo: no -- tail")
        operands = parse(args[1:], CARGO, False, False)
        if operands:
            raise Deny(operands[0], "cargo operand not allowed")
    elif args != ["test"] and not (len(args) == 2 and args[0] == "run" and NAME.match(args[1])):
        raise Deny(" ".join(args)[:80] or cmd, "npm: only 'test' or 'run NAME'")

def check(words, cwd):
    words = strip_wrappers(words)
    cmd, args = words[0], words[1:]
    if cmd in ("bash", "node", "python3", "bats", "cargo", "npm"):
        return runner(cmd, args, cwd)
    if cmd == "sed":
        if len(args) < 2 or args[0] != "-n" or not SED_SCRIPT.match(args[1]) \
                or any(a.startswith("-") for a in args[2:]):
            raise Deny("sed", "only 'sed -n <N[,M]p> <files>' is allowed")
        return
    if cmd == "git":
        if not args or args[0] not in GIT:
            raise Deny(args[0] if args else "git", "git subcommand not allowed")
        cmd, args, row = "git " + args[0], args[1:], GIT[args[0]]
    elif cmd in TABLE:
        row = TABLE[cmd]
    else:
        raise Deny(cmd, "command not in the table")
    opts, rule, numeric, dashdash = row
    operands = parse(args, opts, numeric, dashdash)
    if rule == "none" and operands:
        raise Deny(operands[0], "%s takes no operands" % cmd)
    if rule == "date" and (len(operands) > 1 or any(not o.startswith("+") for o in operands)):
        raise Deny(operands[0], "date takes only a +FORMAT operand")

FILE_KEYS = ("file_path", "path", "notebook_path")

def denied_roots():
    """B8: the trees an in-process file tool must never touch (realpaths).
    The credential dir is found from the guard log path; when that path is unset or not absolute the
    dir cannot be named, so this returns None and the caller denies (same rule as tool-ns.sh)."""
    log = os.environ.get("PRP_INTERROGATE_GUARD_LOG", "")
    if not log.startswith("/") or os.path.dirname(log) in ("", "/"):
        return None
    return ["/proc", os.path.realpath(os.path.join(os.path.expanduser("~"), ".claude")),
            os.path.realpath(os.path.join(os.path.dirname(log), "cred"))]

GLOB_MAX_ALTS = 64

def brace_alts(s):
    """Expand {a,b} groups (nested too) into their alternatives; more than GLOB_MAX_ALTS raises ValueError.
    An unbalanced '{' is left in place (the prefix cut stops at it)."""
    out, todo = [], [s]
    while todo:
        cur = todo.pop()
        start = cur.find("{")
        depth, end, commas = 0, -1, []
        for i in range(start, len(cur)) if start >= 0 else ():
            if cur[i] == "{":
                depth += 1
            elif cur[i] == "}":
                depth -= 1
                if depth == 0:
                    end = i
                    break
            elif cur[i] == "," and depth == 1:
                commas.append(i)
        if start < 0 or end < 0:
            out.append(cur)
        else:
            cuts = [start] + commas + [end]
            for a, b in zip(cuts, cuts[1:]):
                todo.append(cur[:start] + cur[a + 1:b] + cur[end + 1:])
        if len(out) + len(todo) > GLOB_MAX_ALTS:
            raise ValueError("too many brace alternatives")
    return out

def glob_prefix(alt):
    """The literal directory part of one Glob alternative: cut at the first wildcard, then back to its last '/'."""
    cut = min([i for i in (alt.find(c) for c in "*?[{") if i >= 0], default=-1)
    if cut < 0:
        return alt
    pre = alt[:cut]
    return pre[:pre.rfind("/") + 1]

def file_tool(tool, inp, cwd):
    """B8: deny a Read/Grep/Glob/Write/Edit path that realpaths into a denied root; else not guarded."""
    if not isinstance(inp, dict):
        return tool, True, "tool_input", "malformed payload: tool_input", {}
    paths = [inp[k] for k in FILE_KEYS if isinstance(inp.get(k), str) and inp[k]]
    base = cwd if isinstance(cwd, str) and cwd.startswith("/") else "/"
    pat = inp.get("pattern")
    if tool == "Glob" and isinstance(pat, str):
        # each brace alternative's literal dir prefix, anchored at the Glob path (or cwd) when relative ("../x/*")
        anchor = inp["path"] if isinstance(inp.get("path"), str) and inp["path"] else base
        try:
            alts = brace_alts(pat)
        except ValueError:
            return tool, True, pat[:80], "Glob pattern has too many brace alternatives", {"match_context": pat[:200]}
        for alt in alts:
            paths.append(os.path.join(base, os.path.expanduser(anchor), os.path.expanduser(glob_prefix(alt))))
    if tool == "Grep" and not (isinstance(inp.get("path"), str) and inp["path"]):
        paths.append(base)  # Grep with no path searches the cwd (interrogate F5)
    roots = denied_roots()
    if roots is None:
        return tool, True, "guard-log", "B8 guard log path unavailable", {}
    for p in paths:
        full = os.path.join(base, os.path.expanduser(p))
        # the lexical form first: realpath follows /proc magic links (/proc/<pid>/cwd, fd/N) out of /proc,
        # and can raise on one it may not read (/proc/1/root); a path that cannot be resolved denies
        try:
            forms = (os.path.normpath(full), os.path.realpath(full))
        except (OSError, ValueError) as e:
            return tool, True, p[:80], "file path cannot be resolved (%s)" % type(e).__name__, {"match_context": p[:200]}
        for real in forms:
            for root in roots:
                if real == root or real.startswith(root.rstrip("/") + "/"):
                    return tool, True, p[:80], "file path into a protected tree (%s)" % root, {"match_context": p[:200]}
                if tool in ("Grep", "Glob") and root.startswith(real.rstrip("/") + "/"):
                    return tool, True, p[:80], "search path holds a protected tree (%s)" % root, {"match_context": p[:200]}
    return tool, None, None, "", {}

def decide(payload):
    """Return (tool, denied: None=not guarded / False / True, matched, reason, record extra)."""
    if os.environ.get("PRP_INTERROGATE_GUARD_TEST_CRASH") == "1":
        raise RuntimeError("forced test crash")
    tool, inp = payload.get("tool_name"), payload.get("tool_input")
    if not isinstance(tool, str):
        return str(tool), True, "tool_name", "malformed payload: tool_name", {}
    if tool not in TOOLS:
        return tool, True, tool[:80] or "tool_name", "tool not allowed", {}
    if tool not in ("Agent", "Task", "Bash"):
        return file_tool(tool, inp, payload.get("cwd"))
    if not isinstance(inp, dict):
        return tool, True, "tool_input", "malformed payload: tool_input", {}
    if tool in ("Agent", "Task"):
        extra_keys = sorted(k for k in inp if k not in AGENT_KEYS)
        if extra_keys:
            return tool, True, str(extra_keys[0])[:80], "Agent/Task input key not allowed", {}
        if "subagent_type" in inp and inp["subagent_type"] != "general-purpose":
            return tool, True, "subagent_type", "subagent_type must be general-purpose", {}
        allowed = {m.strip() for m in os.environ.get(
            "PRP_INTERROGATE_ALLOWED_MODELS", "opus,sonnet").split(",") if m.strip()}
        model = inp.get("model")
        extra = {"model": model, "effort": inp.get("effort"), "description": inp.get("description")}
        if isinstance(model, str) and model in allowed:
            return tool, False, None, "", extra
        return tool, True, "model=%r" % (model,), "model not in the allowed set", extra
    cmd, cwd = inp.get("command"), payload.get("cwd")
    if not isinstance(cmd, str) or not isinstance(cwd, str):
        return tool, True, "command", "malformed payload: command or cwd", {}
    extra = {"command": cmd[:200], "match_context": cmd[:200]}
    try:
        if len(cmd.encode("utf-8", "surrogatepass")) > MAX_COMMAND:
            raise Deny("length", "command too long (over %d bytes)" % MAX_COMMAND)
        cmds = lex(cmd)
        if os.environ.get("PRP_INTERROGATE_GUARD_DUMP_TOKENS") == "1":
            warn(json.dumps(cmds))
        for words in cmds:
            check(words, cwd)
    except Deny as d:
        return tool, True, d.matched, d.reason, extra
    return tool, None, None, "", extra

def warn(msg):
    try:
        os.write(2, ("prp-interrogate-guard: %s\n" % msg).encode("utf-8", "replace"))
    except OSError:
        pass

def open_log():
    """A link, a reader-less FIFO or a directory fails the open; any other non-regular file, or a
    hard link (more than one link: the line would reach another file), fails the fstat. Never waits on another process, so it is safe to call with CAUGHT blocked."""
    path = os.environ.get("PRP_INTERROGATE_GUARD_LOG", "")
    if not path:
        raise OSError("PRP_INTERROGATE_GUARD_LOG is unset")
    fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK
                 | os.O_CLOEXEC, 0o600)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise OSError("guard log is not a regular file")
        if st.st_nlink != 1:
            raise OSError("guard log has more than one link")
    except BaseException:
        os.close(fd)
        raise
    return fd

def write_record(fd, rec, durable):
    """One O_APPEND write; a failed or short write raises OSError. Once the line is complete, an
    fsync/close error raises only if durable (a deny); for an allow it is warned, never silent."""
    data = (json.dumps(rec) + "\n").encode("utf-8")
    try:
        if os.write(fd, data) != len(data):
            raise OSError("short write")
    except BaseException:
        os.close(fd)
        raise
    errs = []
    for step in (os.fsync, os.close):
        try:
            step(fd)
        except OSError as e:
            errs.append(e)
    if errs and durable:
        raise errs[0]
    if errs:
        warn("guard log fsync/close failed after a complete allow line: %s" % errs[0])

def deny(reason, matched):
    """C3: one write of the deny JSON, the reason on stderr, exit 2 whatever happens."""
    signal.alarm(0)  # a deny in progress is never re-entered by the time bound or a signal
    for sig in CAUGHT:
        signal.signal(sig, signal.SIG_IGN)
    text = "prp-interrogate-guard: %s (matched: %s)\n%s" % (reason, matched, HINT)
    data = json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                       "permissionDecision": "deny", "permissionDecisionReason": text}}).encode()
    try:
        os.write(1, data)
    except BaseException as e:
        warn("cannot write the deny: %s" % type(e).__name__)
    warn("%s (matched: %s)\n%s" % (reason, matched, HINT))  # exit 2 shows stderr, not stdout
    os._exit(2)

def record(fd, tool, decision, matched, extra):
    rec = {"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "tool": tool, "decision": decision}
    rec.update({k: v for k, v in extra.items() if k != "match_context"})
    if decision == "deny":
        rec.update(matched=matched, match_context=extra.get("match_context", ""))
    write_record(fd, rec, durable=(decision == "deny"))

def main():
    # Bounds every step before the allow block (the read, the decision, the log open); after the
    # block only a write to a checked regular file remains. Past the bound, deny.
    for sig in CAUGHT - {signal.SIGALRM}:  # a signalled guard must not fail open
        signal.signal(sig, lambda *_: deny("guard interrupted by signal", "signal"))
    signal.signal(signal.SIGALRM, lambda *_: deny("guard took too long", "timeout"))
    signal.alarm(TIME_BOUND)
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw)
        if not isinstance(payload, dict):
            raise ValueError("payload is not an object")
    except ValueError as e:
        m = RAW_TOOL.search(raw)  # with matcher "*" every unreadable payload denies (was r3)
        try:
            record(open_log(), m.group(1) if m else None, "deny", "malformed payload", {"match_context": raw[:200]})
        except OSError as e2:
            warn("guard log unwritable: %s" % e2)
        deny("malformed payload", "payload")
    tool, denied, matched, reason, extra = decide(payload)
    if denied is None and tool != "Bash":
        return
    decision = "deny" if denied else "allow"
    try:  # (d): every Agent/Task/Bash decision, allows included, is logged before exit
        fd = open_log()  # opened and checked while the alarm and the signal handlers are live
        if not denied:  # blocked before the allow line is written: no signal can then turn it into a deny
            signal.pthread_sigmask(signal.SIG_BLOCK, CAUGHT)
        record(fd, tool, decision, matched, extra)
    except OSError as e:  # a denied call keeps its own reason and token; an allow denies as guard-log
        deny("%s; guard log unwritable: %s" % (reason, e) if denied else "guard log unwritable: %s" % e,
             matched or "guard-log")
    if denied:
        deny(reason, matched)

if __name__ == "__main__":
    try:
        main()
    except BaseException as e:  # any failure is a deny, never an allow
        try:
            write_record(open_log(), {"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "tool": None,
                         "decision": "deny", "matched": "internal-error",
                         "match_context": type(e).__name__}, True)
        except BaseException:
            pass
        deny("internal error (%s)" % type(e).__name__, "internal-error")
    os._exit(0)
