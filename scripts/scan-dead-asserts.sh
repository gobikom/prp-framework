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
# Two awk stages per file. The lexer joins continuations, skips comments and heredoc bodies,
# and emits its findings as records; the net prints them. The net never lexes: in END it re-reads
# the file one physical line at a time, applies the same rules without joins, quotes or heredoc
# state, and prints every candidate the lexer did not report on stderr as
#   lexer-disagreement (line N): path:N:RULE:text
# Guarantee: every candidate line appears on stdout or stderr, or the file is named as failed.
# Comment lines and heredoc bodies are never reported on stdout, but their candidates reach stderr.
# Other stderr lines: `cannot read: <path>`; `scan failed: <path> (lexer|net awk exit N)`;
# `lexer-output: <line>` (a lexer line that is not a record); `unterminated heredoc in <path>
# (opened line N)`. The final `scanned N files` counts files where both stages exited 0.
#
# Fix with refute_match (tests/helpers/refute-match.bash), which passes only on grep status 1.

set -u

# shellcheck disable=SC2016  # awk program text, not shell expansions
lexer='# scan-dead-asserts:lexer
    function report(n, rule, text) {
        sub(/^[ \t]+/, "", text)
        printf "%d\t%s\t%s\n", n, rule, text
    }
    BEGIN { file = ENVIRON["SCAN_FILE"]; tag = ""; pend_run = 0; in_if = 0 }
    {
        line = $0
        lineno = NR
        # heredoc body: skip until the terminator
        if (tag != "") {
            t = line
            sub(/^\t+/, "", t)
            if (t == tag) { tag = "" }
            next
        }
        # a full-line comment never continues (bash ends a comment at the newline)
        if (line ~ /^[ \t]*(#|$)/) { next }
        # join backslash continuations; strip and test only the newest piece, stop past 8192 chars
        piece = line
        acc = ""
        while (length(acc) <= 8192 && piece ~ /\\[ \t]*$/ && (getline nxt) > 0) {
            sub(/\\[ \t]*$/, "", piece)
            acc = acc piece " "
            piece = nxt
        }
        line = acc piece
        # heredoc opener: a `<<` outside any quoted span, and not a `<<<` here-string. Walk the line
        # tracking single/double quotes, so prose like "a <<EOF heredoc" or a single-quoted cat <<EOT
        # is not an opener, while a quoted tag right after the << still is.
        q = ""
        L = length(line)
        for (i = 1; i <= L; i++) {
            c = substr(line, i, 1)
            if (q != "") { if (c == q) { q = "" } ; continue }
            if (c == "\"" || c == "\x27") { q = c; continue }
            # an unquoted word-start # begins a comment: no opener after it
            if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;&|()]/)) break
            if (c == "<" && substr(line, i, 2) == "<<") {
                if (substr(line, i, 3) == "<<<") { i += 2; continue }
                rest = substr(line, i)
                if (match(rest, /^<<-?[ \t]*["\x27]?[A-Za-z_][A-Za-z_0-9]*["\x27]?/)) {
                    h = substr(rest, RSTART, RLENGTH)
                    sub(/^<<-?[ \t]*["\x27]?/, "", h)
                    sub(/["\x27]$/, "", h)
                    tag = h
                    open_line = lineno
                    break
                }
                i += 1
            }
        }
        # N2: previous line was run grep, this line tests status for non-zero
        if (pend_run) {
            if (line ~ /\[ "\$status" (-ne|!=) 0 \]/) { report(run_line, "N2", run_text) }
            pend_run = 0
        }
        if (line ~ /^[ \t]*run[ \t]+grep/) { pend_run = 1; run_line = lineno; run_text = line }
        # N1
        # A negated grep is dead with or without a `||` tail: `!` maps grep exit 2 to 0, so the tail never runs.
        if (line ~ /^[ \t]*![ \t]+(grep|egrep|fgrep)([ \t]|$)/) { report(lineno, "N1", line) }
        else if (line ~ /^[ \t]*![ \t]/ && line !~ /\|\|/) { report(lineno, "N1", line) }
        # P1: an `if grep` whose body fails; look until the closing fi
        if (line ~ /^[ \t]*if[ \t]+(![ \t]*)?grep/) {
            in_if = 1; if_line = lineno; if_text = line; if_hit = 0
        }
        if (in_if) {
            if (line ~ /(return 1|[ \t;]false([ \t;]|$)|[ \t;]fail([ \t;]|$))/) { if_hit = 1 }
            if (line ~ /(^|[ \t;])fi([ \t;]|$)/) {
                if (if_hit) { report(if_line, "P1", if_text) }
                in_if = 0
            }
        }
    }
    END {
        if (tag != "") { printf "unterminated heredoc in %s (opened line %d)\n", file, open_line > "/dev/stderr" }
    }'

# The net: prints the lexer records, then reports every unseen candidate. It must not lex: a rule
# that needs bash syntax may only add candidates, except exempt(), which says "exempt" only on
# positive evidence (an unquoted || before any stopper).
# shellcheck disable=SC2016
net='# scan-dead-asserts:net
    # 0 = candidate, 1 = exempt, 2 = exempt only if the next line starts with ||. Builds no string.
    function exempt(l,   L, i, c, q, p) {
        L = length(l)
        if (L > 4096) return 0
        q = ""
        for (i = 1; i <= L; i++) {
            c = substr(l, i, 1)
            if (q == "\x27") { if (c == q) q = ""; continue }
            if (c == "\\") return (q == "" && i == L) ? 2 : 0
            if (c == "`" || (c == "$" && substr(l, i + 1, 1) == "(")) return 0
            if (q != "") { if (c == q) q = ""; continue }
            if (c == "\"" || c == "\x27") { q = c; continue }
            p = (i == 1) ? " " : substr(l, i - 1, 1)
            if (c == "#" && p ~ /[ \t;&|()]/) return 0
            if ((c == "[" || c == "(") && substr(l, i + 1, 1) == c) return 0
            if (c == "|" && substr(l, i + 1, 1) == "|") return 1
        }
        return 0
    }
    function cand(n, k,   s) {
        if ((n, k) in seen) return
        s = txt[n]
        sub(/^[ \t]+/, "", s)
        printf "lexer-disagreement (line %d): %s:%d:%s:%s\n", n, F, n, k, s > "/dev/stderr"
    }
    BEGIN { F = ENVIRON["SCAN_FILE"] }
    {
        if (match($0, /^[0-9]+\t(N1|N2|P1)\t/)) {
            split(substr($0, 1, RLENGTH), h, "\t")
            printf "%s:%d:%s:%s\n", F, h[1], h[2], substr($0, RLENGTH + 1)
            seen[h[1] + 0, h[2]] = 1
            next
        }
        print "lexer-output: " $0 > "/dev/stderr"
    }
    END {
        f = F
        if (f !~ /^\//) f = "./" f
        n = 0; pn1 = 0; nrun = 0; pif = 0
        while ((r = (getline l < f)) > 0) {
            n++
            if (pn1) { if (l !~ /^[ \t]*\|\|/) cand(pn1, "N1"); pn1 = 0 }
            if (l ~ /^[ \t]*![ \t]+(grep|egrep|fgrep)([ \t]|$)/) { txt[n] = l; cand(n, "N1") }
            else if (l ~ /^[ \t]*![ \t]/) {
                e = exempt(l)
                if (e != 1) txt[n] = l
                if (e == 0) cand(n, "N1"); else if (e == 2) pn1 = n
            }
            # N2: every pending run grep, until the next } or @test line
            if (l ~ /^}/ || l ~ /^[ \t]*@test[ \t]/) nrun = 0
            else if (nrun && l ~ /\[ "\$status" (-ne|!=) 0 \]/) { for (i = 1; i <= nrun; i++) cand(run[i], "N2"); nrun = 0 }
            if (l ~ /^[ \t]*run[ \t]+grep/) { run[++nrun] = n; txt[n] = l }
            # P1: fi is ignored; the window ends at the next if-grep, } or EOF
            isif = (l ~ /^[ \t]*if[ \t]+(![ \t]*)?grep/)
            if (pif && (isif || l ~ /^}/)) { if (phit) cand(pif, "P1"); pif = 0 }
            if (isif) { pif = n; phit = 0; txt[n] = l }
            if (pif && l ~ /(return 1|[ \t;]false([ \t;]|$)|[ \t;]fail([ \t;]|$))/) phit = 1
        }
        if (pn1) cand(pn1, "N1")
        if (pif && phit) cand(pif, "P1")
        if (r < 0) exit 2
    }'

scan_file() {
    # shellcheck disable=SC2094  # both stages only read "$1"
    SCAN_FILE="$1" awk "$lexer" < "$1" | SCAN_FILE="$1" awk "$net"
    local -a rc=("${PIPESTATUS[@]}")
    local ok=0
    [ "${rc[0]}" -eq 0 ] || { echo "scan failed: $1 (lexer awk exit ${rc[0]})" >&2; ok=1; }
    [ "${rc[1]}" -eq 0 ] || { echo "scan failed: $1 (net awk exit ${rc[1]})" >&2; ok=1; }
    return "$ok"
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
    scan_file "$f" || continue
    n=$((n + 1))
done
echo "scanned $n files" >&2
(( n )) || echo "warning: no files scanned" >&2
exit 0
