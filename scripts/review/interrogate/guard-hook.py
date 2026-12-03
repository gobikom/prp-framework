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
Read/Grep/Glob/Write/Edit are allowed unlogged (paths: PR-C sandbox), except B8 (agent-devops#1467, r7).

B8 Invariant: for a Read/Grep/Glob/Write/Edit path the verdict does not depend on which PID or mount
namespace resolves it. The hook runs inside tool-ns.sh (its own /proc), the tool runs in claude's; the two
differ only at /proc, $HOME/.claude and the per-run credential dir beside the guard log, and those are the
protected roots. So the path is walked component by component with lstat/readlink, every symlink is
followed as a string by this code (never by the kernel), and the walk denies the moment it enters a root,
before anything inside one is looked up: /proc/<pid>/cwd and friends are never resolved here. A path
that cannot be walked (a loop, over 40 links, an unreadable component) denies; a missing component ends
the walk with allow (nothing to open yet). Keys: file_path, path, notebook_path; for Glob each brace
alternative's literal dir prefix (over 64 alternatives denies; a '..' after a wildcard denies); a Grep
with no path is checked at its cwd. Grep and Glob recurse, so their search root must not be an ancestor of
a root, and a no-follow scan of it (at most SCAN_MAX entries) denies on any symlink whose walk enters or
holds a root. A non-object tool_input, or no usable guard log path, denies.
Each path is checked in two readings, and either one denying denies: the raw walk above (the kernel's
"l/.." = the parent of l's target) and its normpath (claude's file tools resolve "X/.." lexically before
they open). A path key that is present but not a non-empty string, a Read/Write/Edit with no path key, a
Glob without a string pattern, or a relative path without an absolute cwd denies (malformed payload).
B8 checks the path when the hook runs, not when the tool opens it: a racing Bash command can swap a
symlink between the two (residual r7'). The scan checks each link's own target, not the tree behind a
benign directory link (repos carry links such as .prp); ripgrep does not follow links by default, and a
Read of any name found that way is walked again here.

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
GLOB_MAX_ALTS, WALK_MAX_LINKS, SCAN_MAX = 64, 40, 200000

class B8(Exception):
    """A B8 deny: reason text."""

def denied_roots():
    """B8: the protected roots, each in its lexical and its resolved form (neither form passes /proc, and
    $HOME/.claude and the credential dir are directories at the same path in both namespaces). None when
    the guard log path is unset or not absolute: the credential dir cannot be named, so the caller denies."""
    log = os.environ.get("PRP_INTERROGATE_GUARD_LOG", "")
    if not log.startswith("/") or os.path.dirname(log) in ("", "/"):
        return None
    roots = {"/proc"}
    for r in (os.path.join(os.path.expanduser("~"), ".claude"), os.path.join(os.path.dirname(log), "cred")):
        if not r.startswith("/"):
            return None
        roots.update((os.path.normpath(r), os.path.realpath(r)))
    return sorted(roots)

def in_root(p, roots):
    return next((r for r in roots if p == r or p.startswith(r.rstrip("/") + "/")), None)

def holds_root(p, roots):
    """p is a strict ancestor of a root (a recursive search from p reaches it)."""
    return next((r for r in roots if r.startswith(p.rstrip("/") + "/")), None)

def parts(p):
    return [c for c in p.split("/") if c not in ("", ".")]

def walk(path, roots):
    """Resolve an absolute path the way the kernel would, but follow each symlink as a string here.
    Returns (resolved path, exists); raises B8 when the walk enters a root or cannot be completed."""
    todo, cur, links = parts(path), "/", 0
    while todo:
        c = todo.pop(0)
        if c == "..":
            cur = os.path.dirname(cur)
            continue
        cand = os.path.join(cur, c)
        r = in_root(cand, roots)
        if r:
            raise B8("file path into a protected tree (%s)" % r)
        try:
            st = os.lstat(cand)
        except (FileNotFoundError, NotADirectoryError):
            return os.path.join(cand, *todo), False  # nothing to open yet; the rest is lexical (r7')
        except OSError as e:
            raise B8("file path cannot be walked (%s)" % type(e).__name__)
        if stat.S_ISLNK(st.st_mode):
            links += 1
            if links > WALK_MAX_LINKS:
                raise B8("file path has too many links")
            try:
                t = os.readlink(cand)
            except OSError as e:
                raise B8("file path cannot be walked (%s)" % type(e).__name__)
            if t.startswith("/"):
                cur = "/"
            todo = parts(t) + todo
        else:
            cur = cand
    return cur, True

def scan(root, roots):
    """Grep/Glob recurse: deny a search root that holds a protected root, then a no-follow scan of it that
    finds a symlink whose walk enters or holds one."""
    real, exists = walk(root, roots)
    r = holds_root(real, roots)
    if r:
        raise B8("search path holds a protected tree (%s)" % r)
    def fail(e):
        raise B8("search tree cannot be scanned (%s)" % type(e).__name__)
    def is_link(p):
        try:
            return stat.S_ISLNK(os.lstat(p).st_mode)
        except OSError as e:
            fail(e)
    if not exists:
        return
    try:
        if not stat.S_ISDIR(os.lstat(real).st_mode):
            return
    except OSError as e:
        fail(e)
    n = 0
    for d, dirs, files in os.walk(real, onerror=fail, followlinks=False):
        for name in dirs + files:
            n += 1
            if n > SCAN_MAX:
                raise B8("search tree too large to check (over %d entries)" % SCAN_MAX)
            p = os.path.join(d, name)
            if is_link(p):
                try:
                    t, _ = walk(p, roots)
                except B8 as e:
                    raise B8("search tree holds a link into a protected tree: %s" % e)
                r = holds_root(t, roots)
                if r:
                    raise B8("search tree holds a link to an ancestor of a protected tree (%s)" % r)

def brace_alts(s):
    """Expand {a,b} groups (nested too) into their alternatives; more than GLOB_MAX_ALTS raises B8.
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
            raise B8("Glob pattern has too many brace alternatives")
    return out

def glob_prefix(alt):
    """The literal directory part of one Glob alternative: cut at the first wildcard, then back to its last
    '/'. A '..' segment after the cut denies (a matched dir could be a link, then '..' leaves it)."""
    cut = min([i for i in (alt.find(c) for c in "*?[{") if i >= 0], default=-1)
    if cut < 0:
        return alt
    if ".." in alt[cut:].split("/"):
        raise B8("Glob pattern climbs after a wildcard")
    pre = alt[:cut]
    return pre[:pre.rfind("/") + 1]

def file_tool(tool, inp, cwd):
    """B8 for Read/Grep/Glob/Write/Edit (see the module docstring); None = not denied."""
    if not isinstance(inp, dict):
        return tool, True, "tool_input", "malformed payload: tool_input", {}
    # a shape the guard does not recognise is never allowed (R1 #319): a path key must be a non-empty str
    bad = next((k for k in FILE_KEYS if k in inp and not (isinstance(inp[k], str) and inp[k])), None)
    if bad:
        return tool, True, bad, "malformed payload: %s" % bad, {}
    paths = [inp[k] for k in FILE_KEYS if k in inp]
    if tool in ("Read", "Write", "Edit") and not paths:
        return tool, True, "tool_input", "malformed payload: no file path", {}
    if tool == "Glob" and not (isinstance(inp.get("pattern"), str) and inp["pattern"]):
        return tool, True, "pattern", "malformed payload: pattern", {}
    base = cwd if isinstance(cwd, str) and cwd.startswith("/") else None
    def full(p):
        # never normpath before the walk: "l/.." is the parent of l's target, not l's parent (#314 R2 payload)
        p = os.path.expanduser(p)
        if not p.startswith("/") and base is None:
            raise B8("malformed payload: cwd")
        return os.path.join(base or "/", p)
    roots = denied_roots()
    if roots is None:
        return tool, True, "guard-log", "B8 guard log path unavailable", {}
    cur = (paths or [str(base)])[0]
    try:
        searches = []
        if tool == "Glob":
            anchor = full(inp["path"] if "path" in inp else ".")  # Glob with no path searches its cwd
            for alt in brace_alts(inp["pattern"]):
                cur = alt
                searches.append(os.path.join(anchor, os.path.expanduser(glob_prefix(alt))))
        elif tool == "Grep" and not paths:
            searches.append(full("."))  # Grep with no path searches its cwd
        for p in paths + searches:
            cur = p
            # D1: the kernel reading (raw walk) and the lexical reading (claude's path.resolve, then the
            # kernel) are both checked; either one denying denies
            for f in dict.fromkeys((full(p), os.path.normpath(full(p)))):
                r = in_root(os.path.normpath(f), roots)  # the lexical form ("/proc/x", "~/.claude") first
                if r:
                    raise B8("file path into a protected tree (%s)" % r)
                if tool in ("Grep", "Glob"):
                    scan(f, roots)
                else:
                    walk(f, roots)
    except B8 as e:
        return tool, True, str(cur)[:80], str(e), {"match_context": str(cur)[:200]}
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
            warn("internal-error record not logged")
        deny("internal error (%s)" % type(e).__name__, "internal-error")
    os._exit(0)
