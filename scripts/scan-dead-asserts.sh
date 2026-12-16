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
# Every live line is examined once: comment lines (first non-blank char `#`) and blank lines are
# skipped, and a comment line never joins the next line. Heredoc handling never skips a line: a
# finding on a line the scanner believes is inside a heredoc body goes to stderr as
# `heredoc body (opened line N): path:line:RULE:text` instead of stdout. A wrong belief (an
# unusual quoting shape) can only move a finding from stdout to stderr, never drop it.
# A file that cannot be read is named on stderr as `cannot read: <path>`; a scan that fails is
# `scan failed: <path>`; a heredoc still open at EOF is `unterminated heredoc in <path> (opened line N)`
# (its later lines were still examined). The final `scanned N files` counts files scanned to EOF.
# Caveat: stdout alone is not the full result. Body-routed findings, `cannot read:`,
# `scan failed:`, the unterminated-heredoc note and `scanned N files` all go to stderr, so a
# caller who discards stderr (2>/dev/null) loses them. Keep stderr when reading the scan.
#
# Fix with refute_match (tests/helpers/refute-match.bash), which passes only on grep status 1.

set -u

scan_file() {
    awk -v file="$1" '
    function report(n, rule, text) {
        sub(/^[[:space:]]+/, "", text)
        if (body) { printf "heredoc body (opened line %d): %s:%d:%s:%s\n", open_line, file, n, rule, text > "/dev/stderr" }
        else { printf "%s:%d:%s:%s\n", file, n, rule, text }
    }
    function continues(s) {
        sub(/\r$/, "", s)
        return match(s, /\\+$/) && RLENGTH % 2 == 1
    }
    BEGIN { tag = ""; pend_run = 0; in_if = 0 }
    {
        line = $0
        lineno = NR
        body = 0
        # heredoc body: only the terminator line is consumed; every other body line is still examined
        if (tag != "") {
            t = line
            sub(/^\t+/, "", t)
            if (t == tag) { tag = ""; next }
            body = 1
        }
        # comment or blank line: skipped BEFORE the join, as bash never continues a comment line
        if (line ~ /^[[:space:]]*(#|$)/) { next }
        # join backslash continuations into one logical line (not inside a heredoc body). As in bash,
        # only an ODD run of backslashes at the very end continues the line: `\\` is an escaped
        # backslash and `\ ` an escaped space. A trailing CR (CRLF file) is stripped first.
        while (!body && continues(line) && (getline nxt) > 0) {
            sub(/\r$/, "", line)
            line = substr(line, 1, length(line) - 1) " " nxt
        }
        # heredoc opener: a `<<` outside any quoted span, and not a `<<<` here-string. Walk the line
        # tracking single/double quotes, so prose like "a <<EOF heredoc" or a single-quoted cat <<EOT
        # is not an opener, while a quoted tag right after the << still is. An unquoted `#` at a word
        # start begins a comment, which ends the walk.
        # Arithmetic `$((...))` / `((...))` is tracked by paren depth: a `<<` there is a shift, not an opener.
        q = ""
        ar = 0
        L = body ? 0 : length(line)
        for (i = 1; i <= L; i++) {
            c = substr(line, i, 1)
            if (q != "") { if (c == q) { q = "" } ; continue }
            if (ar) { if (c == "(") { ar++ } else if (c == ")") { ar-- } ; continue }
            if (substr(line, i, 2) == "((") { ar = 2; i += 1; continue }
            if (c == "\"" || c == "\x27") { q = c; continue }
            if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[[:space:]]/)) { break }
            if (c == "<" && substr(line, i, 2) == "<<") {
                if (substr(line, i, 3) == "<<<") { i += 2; continue }
                rest = substr(line, i)
                if (match(rest, /^<<-?[[:space:]]*["\x27]?[A-Za-z_][A-Za-z_0-9]*["\x27]?/)) {
                    h = substr(rest, RSTART, RLENGTH)
                    sub(/^<<-?[[:space:]]*["\x27]?/, "", h)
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
        if (line ~ /^[[:space:]]*run grep/) { pend_run = 1; run_line = lineno; run_text = line }
        # N1
        # A negated grep is dead with or without a `||` tail: `!` maps grep exit 2 to 0, so the tail never runs.
        if (line ~ /^[[:space:]]*! +(grep|egrep|fgrep)([[:space:]]|$)/) { report(lineno, "N1", line) }
        else if (line ~ /^[[:space:]]*! / && line !~ /\|\|/) { report(lineno, "N1", line) }
        # P1: an `if grep` whose body fails; look until the closing fi
        if (line ~ /^[[:space:]]*if (! *)?grep/) {
            in_if = 1; if_line = lineno; if_text = line; if_hit = 0
        }
        if (in_if) {
            if (line ~ /(return 1|[[:space:];]false([[:space:];]|$)|[[:space:];]fail([[:space:];]|$))/) { if_hit = 1 }
            if (line ~ /(^|[[:space:];])fi([[:space:];]|$)/) {
                if (if_hit) { report(if_line, "P1", if_text) }
                in_if = 0
            }
        }
    }
    END {
        if (tag != "") { printf "unterminated heredoc in %s (opened line %d)\n", file, open_line > "/dev/stderr" }
    }' "$1"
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
    scan_file "$f" || { echo "scan failed: $f" >&2; continue; }
    n=$((n + 1))
done
echo "scanned $n files" >&2
(( n )) || echo "warning: no files scanned" >&2
exit 0
