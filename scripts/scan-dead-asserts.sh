#!/usr/bin/env bash
# scan-dead-asserts.sh - list negative bats assertions that can pass for the wrong reason.
#
# ADVISORY ONLY - never wire into CI (นุด 2026-12-14: no stricter gate). Always exits 0.
#
# Usage: scripts/scan-dead-asserts.sh [FILE...]
#   With no arguments, scans every *.bats file under tests/.
#
# Output, one line per finding, on stdout:  path:line:RULE:text
#   N1  a `! grep|egrep|fgrep ...` line, with or without a `|| tail` (`!` maps grep exit 2 to
#       0, so the tail never runs), or any other bare `! cmd` with no `||` on the (continued)
#       line. bats ignores a failing `!` that is not the last command. A negated non-grep
#       command followed by `|| false` is the one exempt idiom.
#   N2  `run grep ...` followed by `[ "$status" -ne 0 ]` (or `!= 0`): passes on exit 2.
#   P1  `if grep ...; then <fail>`: the failing branch is skipped on grep exit 2.
#
# One single-pass lexer decides comment, quote, continuation and heredoc state together, so a
# line is joined only where bash joins it. Invariant: every physical line is reported in exactly
# one place (stdout, an embedded-line finding on stderr, or not a finding); no line is consumed
# by a join it does not belong to, so no N1, N2 or P1 line vanishes from both stdout and stderr.
# Lines inside an embedded span are matched for N1, N2 and P1 on their own (N2/P1 pair only
# within one span) and reported on stderr as `<kind> (line N): path:line:RULE:text`, N being the
# opener or the logical-line start:
#   heredoc body        a line of a heredoc body
#   heredoc terminator  the line that closes a heredoc
#   quoted              a line inside a multi-line quote or $(...)
#   joined              a line after a backslash continuation
# stdout alone is not the full result; keep stderr.
# Other stderr notes: `cannot read: <path>`; `scan failed: <path> (awk exit N)`;
# `unterminated heredoc in <path> (opened line N)`; `unterminated quote or continuation in <path>
# (opened line N)`. `scanned N files` counts files that awk read to EOF; a file with an
# unterminated heredoc, quote or continuation is counted and also named on stderr.
# Known limitation: a `case` pattern `)` inside $(...) may move a later finding to stderr.
# SCAN_DEAD_ASSERTS_TRACE=1 prints `trace:<line>:<class>` on stderr for every line.
#
# Fix with refute_match (tests/helpers/refute-match.bash), which passes only on grep status 1.
# Not examined: comment and blank lines only.

set -u

scan_file() {
    # shellcheck disable=SC2094 # SCAN_FILE= is an env assignment, not a write to "$1"
    SCAN_FILE="$1" awk '
    function trace(cls, n) { if (TRACE) printf "trace:%d:%s\n", n, cls > "/dev/stderr" }
    function isn1(t) {
        return t ~ /^[[:space:]]*! +(grep|egrep|fgrep)([[:space:]]|$)/ || (t ~ /^[[:space:]]*! / && t !~ /\|\|/)
    }
    # an embedded line runs the same rules in its own slot "e"; findings go to stderr
    function emb(kind, anchor, n, t) { rules("e", n, t, kind " (line " anchor "): ") }
    function report(pre, n, rule, text) {
        sub(/^[[:space:]]+/, "", text)
        if (pre == "") printf "%s:%d:%s:%s\n", file, n, rule, text
        else printf "%s%s:%d:%s:%s\n", pre, file, n, rule, text > "/dev/stderr"
    }
    function top() { return substr(st, length(st), 1) }
    # sid[d]: push number of the context at depth d (a heredoc body waits for contexts opened later)
    function push(x) { st = st x; sid[length(st)] = ++gen }
    function pop() { st = substr(st, 1, length(st) - 1) }
    # heredoc word at position p of s, quotes and backslashes removed: sets HW (tag), HE (end)
    function hword(s, p,   c, w, q) {
        w = ""; q = ""
        for (; p <= length(s); p++) {
            c = substr(s, p, 1)
            if (q != "") { if (c == q) q = ""; else w = w c; continue }
            if (c == "\x27" || c == "\"") { q = c; continue }
            if (c == "\\") { w = w substr(s, p + 1, 1); p++; continue }
            if (c ~ /[ \t;&|()<>]/ || (c == "`" && top() == "B")) break
            w = w c
        }
        HW = w; HE = p - 1
        return w != ""
    }
    # the N2, N1 and P1 rules on line t at n; slot k "o" (logical lines, stdout) or "e" (embedded)
    function rules(k, n, t, pre) {
        if (pend_run[k]) {
            if (t ~ /\[ "\$status" (-ne|!=) 0 \]/) { report(run_pre[k], run_line[k], "N2", run_text[k]) }
            pend_run[k] = 0
        }
        if (t ~ /^[[:space:]]*run grep/) { pend_run[k] = 1; run_line[k] = n; run_text[k] = t; run_pre[k] = pre }
        # A negated grep is dead with or without a `||` tail: `!` maps grep exit 2 to 0.
        if (isn1(t)) { report(pre, n, "N1", t) }
        if (t ~ /^[[:space:]]*if (! *)?grep/) { in_if[k] = 1; if_line[k] = n; if_text[k] = t; if_hit[k] = 0; if_pre[k] = pre }
        if (in_if[k]) {
            if (t ~ /(return 1|[[:space:];]false([[:space:];]|$)|[[:space:];]fail([[:space:];]|$))/) { if_hit[k] = 1 }
            if (t ~ /(^|[[:space:];])fi([[:space:];]|$)/) {
                if (if_hit[k]) { report(if_pre[k], if_line[k], "P1", if_text[k]) }
                in_if[k] = 0
            }
        }
    }
    function endlogical() {
        if (lstart) rules("o", lstart, ltext, "")
        lstart = 0; ltext = ""; pend_run["e"] = in_if["e"] = 0
    }
    # start the next pending heredoc body (bash reads bodies in opener order)
    function nextbody(   k) {
        if (np == 0) return
        tag = ptag[1]; strip = pstrip[1]; unq = punq[1]; open_line = popen[1]
        for (k = 1; k < np; k++) { ptag[k] = ptag[k+1]; pstrip[k] = pstrip[k+1]; punq[k] = punq[k+1]; popen[k] = popen[k+1]; pgen[k] = pgen[k+1] }
        np--; inbody = 1; bodyjoin = 0
    }
    BEGIN { file = ENVIRON["SCAN_FILE"]; TRACE = ENVIRON["SCAN_DEAD_ASSERTS_TRACE"] == "1"; st = ""; np = 0 }
    {
        line = $0; n = NR
        if (inbody) {
            t = line
            if (strip) sub(/^\t+/, "", t)
            if (!bodyjoin && t == tag) {
                trace("term", n); emb("heredoc terminator", open_line, n, line)
                inbody = 0; pend_run["e"] = in_if["e"] = 0; nextbody()
                next
            }
            trace("body", n); emb("heredoc body", open_line, n, line)
            # unquoted tag: bash removes \<newline> in the body, so the next line is no terminator
            bodyjoin = unq && match(line, /\\+$/) && RLENGTH % 2 == 1
            next
        }
        if (!cont) {
            if (line ~ /^[[:space:]]*(#|$)/) { trace(line ~ /#/ ? "comment" : "blank", n); next }
            cls = "start"; lstart = n
        } else {
            cls = st == "" ? "joined" : "quoted"
            emb(cls, lstart, n, line)
        }
        trace(cls, n)
        # stack st: S single quote, D double, A ANSI-C quote, C $(, R (( or $((, P paren in R, B backtick
        code = ""; bs = 0; L = length(line)
        for (i = 1; i <= L; i++) {
            c = substr(line, i, 1); tp = top()
            if (tp == "S") { if (c == "\x27") pop(); code = code c; continue }
            if (tp == "A") {
                if (c == "\\") { code = code c substr(line, i + 1, 1); i++; continue }
                if (c == "\x27") pop()
                code = code c; continue
            }
            if (c == "\\") {
                if (i == L) { bs = 1; break }
                code = code c substr(line, i + 1, 1); i++; continue
            }
            if (tp == "D") {
                if (c == "\"") pop()
                else if (substr(line, i, 3) == "$((") { push("R"); code = code "$(("; i += 2; continue }
                else if (substr(line, i, 2) == "$(") { push("C"); code = code "$("; i++; continue }
                else if (c == "`") push("B")
                code = code c; continue
            }
            if (tp == "R" || tp == "P") {
                if (c == "(") push("P")
                else if (c == ")") {
                    pop()
                    if (tp == "R" && substr(line, i + 1, 1) == ")") { code = code c; i++ }
                }
                code = code c; continue
            }
            # top level, C or B: a comment runs to the end of the record and never continues
            if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[[:space:];&|()<>]/)) break
            # bash reads a heredoc opened in backticks from the backtick text only: drop it on close
            if (tp == "B" && c == "`") { while (np && pgen[np] >= sid[length(st)]) np--; pop(); code = code c; continue }
            if (tp == "C" && c == ")") { pop(); code = code c; continue }
            if (c == "$" && substr(line, i + 1, 1) == "\x27") { push("A"); code = code "$\x27"; i++; continue }
            if (c == "\x27") { push("S"); code = code c; continue }
            if (c == "\"") { push("D"); code = code c; continue }
            if (substr(line, i, 3) == "$((") { push("R"); code = code "$(("; i += 2; continue }
            if (substr(line, i, 2) == "$(") { push("C"); code = code "$("; i++; continue }
            if (substr(line, i, 2) == "((") { push("R"); code = code "(("; i++; continue }
            if (c == "`") { push("B"); code = code c; continue }
            if (substr(line, i, 3) == "<<<") { code = code "<<<"; i += 2; continue }
            if (substr(line, i, 2) == "<<") {
                p = i + 2; s = 0
                if (substr(line, p, 1) == "-") { s = 1; p++ }
                while (substr(line, p, 1) ~ /[ \t]/) p++
                if (hword(line, p)) {
                    np++; ptag[np] = HW; pstrip[np] = s; popen[np] = n; pgen[np] = gen
                    punq[np] = substr(line, p, HE - p + 1) !~ /[\x27"\\]/
                    code = code substr(line, i, HE - i + 1); i = HE; continue
                }
            }
            code = code c
        }
        # capped: an unterminated quote must not grow ltext without bound (quadratic time)
        ltext = cls == "start" ? code : (length(ltext) < 8192 ? ltext " " code : ltext)
        cont = bs || st != ""
        if (!cont) endlogical()
        # a heredoc body starts at the first unescaped newline at the opener level: not
        # inside a quote, $( or backtick pushed after the opener (enclosing contexts do not count)
        if (!bs && (st == "" || sid[length(st)] <= pgen[1])) nextbody()
    }
    END {
        if (cont) printf "unterminated quote or continuation in %s (opened line %d)\n", file, lstart > "/dev/stderr"
        if (lstart) endlogical()
        if (inbody) printf "unterminated heredoc in %s (opened line %d)\n", file, open_line > "/dev/stderr"
    }' < "$1"
}

if (( $# )); then
    files=("$@")
else
    files=()
    while IFS= read -r f; do files+=("$f"); done < <(find tests -name '*.bats' -type f | sort)
fi

n=0
for f in ${files[@]+"${files[@]}"}; do
    [ -r "$f" ] && [ -f "$f" ] || { echo "cannot read: $f" >&2; continue; }
    scan_file "$f"; rc=$?
    [ "$rc" -eq 0 ] || { echo "scan failed: $f (awk exit $rc)" >&2; continue; }
    n=$((n + 1))
done
echo "scanned $n files" >&2
(( n )) || echo "warning: no files scanned" >&2
exit 0
