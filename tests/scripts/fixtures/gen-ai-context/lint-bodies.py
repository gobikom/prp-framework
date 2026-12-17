#!/usr/bin/env python3
"""Chokepoint lint for scripts/gen-ai-context.sh generator bodies (#367, RT4).

usage: lint-bodies.py SCRIPT            lint the four generator bodies of SCRIPT
       lint-bodies.py --body FILE       lint FILE as one body (negative self-tests)

Exit 1 and one line per violation:
  L1  a command word in the body that is not on the allow-list (raw reader/printer)
  L2  a scan_* call whose return code is not captured on its own line
  L3  emit_s with a '$' in its argument (data must go through emit_line/emit_code)
"""
import re
import sys

GENERATORS = ("detect_stack", "detect_entry_points", "generate_context_map", "detect_exports")
ALLOW = {
    "emit_s", "emit_line", "emit_code", "first_dir", "first_file", "head_lines",
    "parse_records", "one_line", "trim_ws", "stack_scan", "stack_has", "local", "return",
    "[", "[[", "read", "true", "false", "continue", "break", "log_warn", "log_warn_always",
    "log_warn_inert", ":",
}
PRE = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "time"}
POST = {"fi", "done", "esac", "}"}
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(\[[^\]]*\])?\+?=")


class Tok:
    def __init__(self, kind, text, line):
        self.kind, self.text, self.line = kind, text, line


def tokenize(src, i=0, line=1, sub=False):
    """Return (tokens, i, line, subcommands). WORD/OP tokens; $( ) bodies recurse."""
    toks, subs = [], []
    n = len(src)
    while i < n:
        c = src[i]
        if c == "\n":
            toks.append(Tok("OP", "\n", line)); line += 1; i += 1; continue
        if c in " \t":
            i += 1; continue
        if c == "#":
            while i < n and src[i] != "\n":
                i += 1
            continue
        if c == ")" and sub:
            return toks, i + 1, line, subs
        if c == ";":
            if src.startswith(";;", i):
                toks.append(Tok("OP", ";;", line)); i += 2
            else:
                toks.append(Tok("OP", ";", line)); i += 1
            continue
        if c in "&|" and not (i > 0 and src[i - 1] in "<>") and not src.startswith("&>", i):
            op = src[i:i + 2] if src[i:i + 2] in ("&&", "||") else c
            toks.append(Tok("OP", op, line)); i += len(op); continue
        if c == "(" or c == ")":
            toks.append(Tok("OP", c, line)); i += 1; continue
        # a word
        start, wline, word = i, line, ""
        while i < n:
            c = src[i]
            if c in " \t\n;|()" or (c == "&" and not (i > 0 and src[i - 1] in "<>") and not src.startswith("&>", i)):
                if c == "(" and (word.endswith("=") or word.endswith("+=")):
                    pass  # array literal name+=( ... )
                else:
                    break
            if c == "'":
                j = src.index("'", i + 1); word += src[i:j + 1]; i = j + 1; continue
            if c == "\\":
                word += src[i:i + 2]; i += 2; continue
            if c == '"':
                j = i + 1; buf = '"'
                while src[j] != '"':
                    if src[j] == "\\":
                        buf += src[j:j + 2]; j += 2; continue
                    if src.startswith("$(", j) and not src.startswith("$((", j):
                        st, j, line, s2 = tokenize(src, j + 2, line, True)
                        subs.append((st, s2)); buf += "$(…)"; continue
                    if src[j] == "\n":
                        line += 1
                    buf += src[j]; j += 1
                word += buf + '"'; i = j + 1; continue
            if src.startswith("$'", i):
                j = i + 2
                while src[j] != "'":
                    j += 2 if src[j] == "\\" else 1
                word += src[i:j + 1]; i = j + 1; continue
            if src.startswith("$((", i):
                depth, j = 1, i + 3
                while depth and j < n:
                    if src.startswith("(", j): depth += 1
                    elif src.startswith(")", j): depth -= 1
                    j += 1
                word += src[i:j]; i = j; continue
            if src.startswith("$(", i):
                st, i, line, s2 = tokenize(src, i + 2, line, True)
                subs.append((st, s2)); word += "$(…)"; continue
            if src.startswith("${", i):
                depth, j = 1, i + 2
                while depth and j < n:
                    if src.startswith("${", j): depth += 1; j += 2; continue
                    if src[j] == "'":
                        j = src.index("'", j + 1)
                    elif src[j] == '"':
                        j += 1
                        while src[j] != '"':
                            j += 2 if src[j] == "\\" else 1
                    elif src.startswith("$'", j):
                        j = src.index("'", j + 2)
                    elif src[j] == "}":
                        depth -= 1
                    j += 1
                word += src[i:j]; i = j; continue
            if c == "(" and (word.endswith("=") or word.endswith("+=")):
                depth, j = 1, i + 1
                while depth and j < n:
                    if src[j] == '"':
                        j += 1
                        while src[j] != '"':
                            j += 2 if src[j] == "\\" else 1
                    elif src[j] == "'":
                        j = src.index("'", j + 1)
                    elif src.startswith("$(", j):
                        st, j, line, s2 = tokenize(src, j + 2, line, True)
                        subs.append((st, s2)); continue
                    elif src[j] == "(": depth += 1
                    elif src[j] == ")": depth -= 1
                    j += 1
                word += src[i:j]; i = j; continue
            word += c; i += 1
        toks.append(Tok("WORD", word, wline))
    return toks, i, line, subs


def command_words(toks, subs):
    """[(line, word, [arg words])] for every command-position word, recursing into $( )."""
    out = []
    cmdpos, case_state, skip_for, expect_in = True, [], False, False
    ti = 0
    cur = None
    while ti < len(toks):
        t = toks[ti]; ti += 1
        if t.kind == "OP":
            if case_state and case_state[-1] == "pat":
                if t.text == ")":
                    case_state[-1] = "cmd"; cmdpos = True
                continue
            if t.text == ";;" and case_state:
                case_state[-1] = "pat"; cmdpos = False; continue
            if t.text in ("\n", ";", "&&", "||", "|", "&", "(", ")"):
                cmdpos = True; skip_for = False
            cur = None
            continue
        w = t.text
        if case_state and case_state[-1] == "pat":
            if w == "esac":
                case_state.pop(); cmdpos = False
            continue
        if expect_in:
            if w == "in":
                expect_in = False; case_state.append("pat")
            continue
        if skip_for:
            continue
        if cmdpos:
            if w in PRE:
                continue
            if w in POST:
                cmdpos = False; continue
            if w == "for":
                skip_for = True; continue
            if w == "case":
                expect_in = True; cmdpos = False; continue
            if ASSIGN.match(w):
                continue
            cur = (t.line, w, [])
            out.append(cur); cmdpos = False
        elif cur is not None:
            cur[2].append(w)
    for st, s2 in subs:
        out.extend(command_words(st, s2))
    return out


def lint_body(body, first_line=1):
    toks, _, _, subs = tokenize(body, 0, first_line)
    cmds = command_words(toks, subs)
    lines = body.split("\n")
    bad = []
    for line, word, args in cmds:
        ok = word in ALLOW or word.startswith("scan_")
        if not ok:
            bad.append(f"L1 line {line}: command word '{word}' is not an allowed chokepoint helper")
        if word == "emit_s" and any("$" in a for a in args):
            bad.append(f"L3 line {line}: emit_s argument contains '$' (use emit_line/emit_code for data)")
        if word.startswith("scan_"):
            src = lines[line - first_line].strip()
            if not (re.search(r"\|\| (_f|rc)=", src) or src.startswith(("if ", "elif "))):
                bad.append(f"L2 line {line}: {word} return code not captured on its own line")
    return bad


def functions(script_text):
    for name in GENERATORS:
        m = re.search(r"^%s\(\) \{\n(.*?)^\}\n" % name, script_text, re.S | re.M)
        if not m:
            yield name, None, 0
        else:
            first = script_text[:m.start(1)].count("\n") + 1
            yield name, m.group(1), first


def main(argv):
    if len(argv) == 3 and argv[1] == "--body":
        bad = lint_body(open(argv[2], encoding="utf-8").read())
    elif len(argv) == 2:
        text = open(argv[1], encoding="utf-8").read()
        bad = []
        for name, body, first in functions(text):
            if body is None:
                bad.append(f"L0: function {name} not found")
                continue
            bad += [f"{name}: {b}" for b in lint_body(body, first)]
    else:
        print(__doc__); return 2
    for b in bad:
        print(b)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
