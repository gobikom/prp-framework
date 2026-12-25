#!/usr/bin/env bash
# Print the code-fence layout of every prompt, one line per file:
#   <file name><TAB><token> <token> ...
# A token is one line that starts with three or more backticks at column 0, in file
# order: its backtick run length, then ":<info string>" when text follows (trailing
# whitespace trimmed, blanks replaced with "_"). No line numbers, so prose edits
# outside fences do not change the output.
#
# Usage: tests/helpers/fence-snapshot.sh <prompts dir>
# Update the fixture:
#   tests/helpers/fence-snapshot.sh prompts > tests/fixtures/prompt-fences.tsv
set -euo pipefail
export LC_ALL=C

dir=${1:?usage: fence-snapshot.sh <prompts dir>}

for f in "$dir"/*.md; do
    [ -f "$f" ] || { echo "fence-snapshot: no *.md files in $dir" >&2; exit 1; }
    tokens=$(awk '
        /^```/ {
            match($0, /^`+/); n = RLENGTH
            info = substr($0, n + 1)
            sub(/[[:space:]]+$/, "", info)
            gsub(/[[:space:]]/, "_", info)
            out = out sep n (info == "" ? "" : ":" info)
            sep = " "
        }
        END { print out }
    ' < "$f")
    printf '%s\t%s\n' "${f##*/}" "$tokens"
done
