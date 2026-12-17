#!/usr/bin/env bash
# gen-ai-context.sh — Validate and auto-update PROJECT.md for AI + human consumption
#
# Modes:
#   --check   Validate only (exit 0 if fresh, 1 if stale/missing)
#   --update  Update AUTO-GEN sections in existing PROJECT.md
#   --init    Create PROJECT.md from template (if not exists)
#
# Usage:
#   gen-ai-context.sh [--check | --update | --init] [--quiet]
#
# Installed by prp-framework. Source: scripts/gen-ai-context.sh

set -euo pipefail

# Find project root (look for .git, fallback to cwd)
find_project_root() {
    local dir="$PWD"
    while [ "$dir" != "/" ]; do
        [ -d "$dir/.git" ] && echo "$dir" && return
        dir=$(dirname "$dir")
    done
    echo "$PWD"
}

PROJECT_DIR=$(find_project_root)
cd "$PROJECT_DIR"

# Parse flags (position-independent)
MODE="--check"
QUIET=false
for arg in "$@"; do
    case "$arg" in
        --quiet) QUIET=true ;;
        --check|--update|--init) MODE="$arg" ;;
    esac
done

PROJECT_NAME=$(basename "$PROJECT_DIR")
PROJECT_MD="$PROJECT_DIR/PROJECT.md"

# Colors — real escape bytes. They are only ever printf FORMAT ARGUMENTS in the log
# helpers below, never part of a message (I-SINK, terminal: #367).
RED=$'\033[0;31m'
GREEN=$'\033[0;32m'
YELLOW=$'\033[1;33m'
NC=$'\033[0m'

# ─────────────────────────────────────────────────
# Sanitizers — the ONLY way scanned bytes reach PROJECT.md or the terminal (#367).
#   one_line STR   one line, no control character: C0, DEL, C1 characters, U+2028/2029
#                  and the Unicode format characters (bidi, zero-width, tags, BOM)
#                  become a space. UTF-8 such as Thai is untouched. No trailing newline.
#   term_clean STR the same, for anything printed to a terminal.
#   emit_line STR  PROJECT.md line from data (one_line).
#   emit_code STR  PROJECT.md line inside a code fence: TAB and ONE trailing CR kept.
#   emit_s LIT     PROJECT.md line from a literal (structure); never pass data.
# Multi-byte characters are matched as BYTE sequences in the C locale (printf-free
# $'' octal literals, so GNU and BSD sed/tr behave the same).
# ─────────────────────────────────────────────────
_mb_strip() {
    LC_ALL=C sed \
        -e $'s/\302[\200-\237\255]/ /g' \
        -e $'s/\330\234/ /g' \
        -e $'s/\341\240\216/ /g' \
        -e $'s/\342\200[\213-\217\250-\256]/ /g' \
        -e $'s/\342\201[\240-\244\246-\257]/ /g' \
        -e $'s/\357\273\277/ /g' \
        -e $'s/\363\240\200\201/ /g' \
        -e $'s/\363\240\200[\240-\277]/ /g' \
        -e $'s/\363\240\201[\200-\277]/ /g'
}
one_line() {
    printf '%s' "$1" | LC_ALL=C tr '\000-\037\177' ' ' | _mb_strip
}
term_clean() { one_line "$1"; }
emit_line() { printf '%s\n' "$(one_line "$1")"; }
emit_code() {
    local s=$1 cr=""
    case "$s" in *$'\r') cr=$'\r'; s=${s%$'\r'} ;; esac
    s=$(printf '%s' "$s" | LC_ALL=C tr '\000-\010\012-\037\177' ' ' | _mb_strip)
    printf '%s%s\n' "$s" "$cr"
}
emit_s() { printf '%s\n' "$1"; }

# Log helpers: data is printed with %s after term_clean, colours are format
# arguments. Invariant W (r4 of #245): every warning reaches stderr because the
# helper itself writes there — no call site adds its own redirect. Fatal refusals
# (log_fatal) write stderr unconditionally: a refusal stays visible under --quiet.
log() { $QUIET || printf '%s\n' "$(term_clean "$1")"; }
log_c() { $QUIET || printf '%s%s%s\n' "$1" "$(term_clean "$2")" "$NC"; }
log_ok() { $QUIET || printf '  %s✓%s %s\n' "$GREEN" "$NC" "$(term_clean "$1")"; }
log_warn() { $QUIET || printf '  %s⚠%s %s\n' "$YELLOW" "$NC" "$(term_clean "$1")" >&2; }
# A scan error (stack, routes, npm scripts, unreadable inputs) is shown even under
# --quiet: --check never turns it into a difference, so the warning is the only
# signal (#247, #248).
log_warn_always() { printf '  %s⚠%s %s\n' "$YELLOW" "$NC" "$(term_clean "$1")" >&2; }
log_warn_inert() { log_warn_always "$1"; }
log_err() { $QUIET || printf '  %s✗%s %s\n' "$RED" "$NC" "$(term_clean "$1")"; }
log_fatal() { printf '  %s✗%s %s\n' "$RED" "$NC" "$(term_clean "$1")" >&2; }

# ─────────────────────────────────────────────────
# AUTO-GEN marker predicate (Invariant M, r4 of #245): the ONLY place marker
# text is matched. Every decision about marker presence, count or position
# goes through these two helpers, and the extractors use their line numbers.
# No other text-matching command in this script may match AUTO-GEN (test M0).
#   BEGIN = a line starting with '<!-- AUTO-GEN:BEGIN' (anchored at column 1)
#   END   = the first line AFTER that BEGIN that is exactly '<!-- AUTO-GEN:END -->'
# ─────────────────────────────────────────────────
autogen_span() { # FILE -> prints "B E" (1-based line numbers of the first block)
    # rc 0 = BEGIN with an END after it; 1 = no BEGIN; 2 = BEGIN but no END after it
    # (an END only before the BEGIN, mid-line, or with trailing spaces is NOT an END);
    # 3 = cannot read (EACCES/EIO/read races, I-1 of #250 R1) — grep runs unpiped so
    # its rc survives (pipefail would mask it), and never aliases to the rc-1
    # "no markers" branch. R3/R4 design fix (Invariant M, นุด option C 2026-11-06):
    # binary-ness is decided by an EXPLICIT whole-file NUL probe BEFORE any grep —
    # past grep's read buffer (~50–100KB observed on ugrep 7.8.4) the BEGIN match
    # flushes as a normal text line before the NUL is detected, so grep exits 0
    # with usable output and the R2 output-shape arm (rc 0 + empty captured stdout
    # / "Binary file …" → rc 3) never fired. ANY NUL anywhere in the file is now
    # rc 3, marker-ful or not — this supersedes the M-EMPTY-NUL marker-less-NUL
    # decision: a NUL-bearing PROJECT.md refuses in both modes instead of
    # no-op-greening through the rc-1 branch. An empty or clean marker-less file
    # still reads as rc 1.
    local file="$1" b e grc tail_out
    # tr strips NULs to stdout; cmp -s re-reads the original: streams differ ⇒ a
    # NUL is present ⇒ rc 3. Under pipefail a tr/cmp read failure (the same
    # EACCES/EIO/race class as the grep rc-2 arm) is also non-zero — every
    # non-zero outcome refuses, fail-closed, at any file size.
    if ! tr -d '\0' < "$file" | cmp -s - "$file"; then
        return 3
    fi
    grc=0; b=$(grep -n '^<!-- AUTO-GEN:BEGIN' "$file") || grc=$?
    if [ "$grc" -eq 2 ]; then return 3; fi
    b=${b%%$'\n'*}; b=${b%%:*}
    case "$b" in ''|*[!0-9]*)
        if [ "$grc" -eq 0 ]; then return 3; fi
        return 1 ;;
    esac
    tail_out=$(tail -n +"$((b + 1))" "$file") || return 3
    e=$(grep -nxF -- '<!-- AUTO-GEN:END -->' <<< "$tail_out") || true
    e=${e%%$'\n'*}; e=${e%%:*}
    case "$e" in ''|*[!0-9]*) return 2 ;; esac
    echo "$b $((b + e))"
}

autogen_begin_count() { # FILE -> count of anchored BEGIN lines; rc 3 = cannot read
    local n grc
    grc=0; n=$(grep -c '^<!-- AUTO-GEN:BEGIN' "$1") || grc=$?
    if [ "$grc" -eq 2 ]; then return 3; fi
    printf '%s\n' "$n"
}

# ─────────────────────────────────────────────────
# Read helpers (I-READ, #367): every external read inside a generator goes through
# one of these. A failed read warns (stderr, even under --quiet) and returns 2 —
# it is never read as "not found". rc 1 = "none" where a helper has that notion.
# Each generator ORs the 2 into its own _f and returns it; do_update keeps the
# stored AUTO-GEN block when any generator failed.
# ─────────────────────────────────────────────────
EXCL_ARGS=(--exclude-dir=node_modules --exclude-dir=.venv --exclude-dir=venv --exclude-dir=dist --exclude-dir=build --exclude-dir=__pycache__ '--exclude-dir=.sandbox-*')

_first_line() { # STR -> first line of STR (for warnings)
    printf '%s' "${1%%$'\n'*}"
}

scan_jq() { # LABEL FILTER FILE -> jq -r output; rc 2 + warning on a read/parse failure
    local label=$1 filter=$2 file=$3 rc=0 out err first
    out=$(jq -r "$filter" "$file" 2>/dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
        err=$(jq -r "$filter" "$file" 2>&1 >/dev/null) || true
        first=$(_first_line "$err")
        log_warn_always "could not read $label (jq exit $rc)${first:+: $first}"
        return 2
    fi
    printf '%s\n' "$out"
}

scan_has() { # PATTERN FILE -> rc 0 found, 1 none, 2 warned (read failure)
    local rc=0 err first
    err=$(grep -q -- "$1" "$2" 2>&1) || rc=$?
    case "$rc" in
        0) return 0 ;;
        1) return 1 ;;
    esac
    first=$(_first_line "$err")
    log_warn_always "could not read $2 (grep exit $rc)${first:+: $first}"
    return 2
}

scan_go_ver() { # FILE -> version of the first "go N" line ('' when none); rc 2 + warning on read failure
    local rc=0 line err first
    line=$(grep -E '^go [0-9.]+' "$1" 2>/dev/null) || rc=$?
    if [ "$rc" -ge 2 ]; then
        err=$(grep -E '^go [0-9.]+' "$1" 2>&1 >/dev/null) || true
        first=$(_first_line "$err")
        log_warn_always "could not read $1 (grep exit $rc)${first:+: $first}"
        return 2
    fi
    line=${line%%$'\n'*}
    if [ -n "$line" ]; then
        grep -oE '[0-9.]+' <<< "$line" || true
    fi
}

scan_pyscripts() { # FILE -> up to 3 [project.scripts] names; rc 2 + warning on read failure
    local rc=0 sect line key n=0 ws=$' \t'
    sect=$(awk '/^\[project\.scripts\]/{found=1; next} found && /^\[/{exit} found' "$1" 2>/dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
        log_warn_always "could not read $1 (awk exit $rc)"
        return 2
    fi
    while IFS= read -r line; do
        case "$line" in *=*) ;; *) continue ;; esac
        key=${line%%=*}
        key=${key//[$ws]/}
        printf '%s\n' "$key"
        n=$((n + 1))
        if [ "$n" -ge 3 ]; then break; fi
    done <<< "$sect"
}

scan_dir() { # DIR -> rc 2 + warning when DIR exists but cannot be listed/entered (0 when absent or fine)
    [ -d "$1" ] || return 0
    if [ -r "$1" ] && [ -x "$1" ]; then return 0; fi
    log_warn_always "could not list '$1/' (not readable)"
    return 2
}

scan_find() { # DEPTH DIR NAME... -> first matching file under DIR (prunes .sandbox-*); rc 2 + log_warn_always on failure
    local depth=$1 d=$2 expr=() n rc=0 out err first fd
    shift 2
    fd=$d
    case $d in -*) fd=./$d ;; esac   # a dir named -x is a path, never a find option
    for n in "$@"; do
        if [ "${#expr[@]}" -gt 0 ]; then expr+=(-o); fi
        expr+=(-name "$n")
    done
    out=$(find "$fd" -maxdepth "$depth" \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( "${expr[@]}" \) -print -quit \) 2>/dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
        err=$(find "$fd" -maxdepth "$depth" \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( "${expr[@]}" \) -print -quit \) 2>&1 >/dev/null) || true
        first=$(_first_line "$err")
        log_warn_always "could not scan '${d}/' (find failed)${first:+: $first}"
        return 2
    fi
    printf '%s\n' "$out"
}

# parse_records N — stdin is `grep -rn --null` output (name NUL lineno:content LF).
# Prints the first N records as "name:lineno:content" (name through one_line, "./"
# dropped unless the cleaned name starts with a character that could open markup
# at column 1 of PROJECT.md). Reads ALL of its input (no SIGPIPE) and skips a record
# that has no NUL terminator.
parse_records() {
    local n=$1 i=0 name rest clean
    while IFS= read -r -d '' name; do
        rest=""
        IFS= read -r rest || true
        if [ "$i" -lt "$n" ]; then
            clean=$(one_line "${name#./}")
            case "$clean" in
                '<'*|'`'*|'#'*|'|'*|'-'*|' '*) printf '%s\n' "./$clean:$rest" ;;
                *) printf '%s\n' "$clean:$rest" ;;
            esac
            i=$((i + 1))
        fi
    done
}

scan_routes() { # LABEL BRE INCLUDE... -> first 20 route lines; rc 2 + warning on a grep error (partial lines still printed)
    local label=$1 pat=$2 incl=() g rc=0 out err first
    shift 2
    for g in "$@"; do incl+=("--include=$g"); done
    out=$(grep -rnI --null "${EXCL_ARGS[@]}" "${incl[@]}" -e "$pat" . 2>/dev/null | parse_records 20) || rc=$?
    if [ "$rc" -ge 2 ]; then
        err=$(grep -rnI --null "${EXCL_ARGS[@]}" "${incl[@]}" -e "$pat" . 2>&1 >/dev/null) || true
        first=$(_first_line "$err")
        log_warn_always "could not scan for $label (grep exit $rc)${first:+: $first}"
        printf '%s\n' "$out"
        return 2
    fi
    printf '%s\n' "$out"
}

first_dir() { # DIR... -> the first of them that exists, by ls order (as before)
    ls -d "$@" 2>/dev/null | head -1 || true
}

first_file() { # GLOB -> the first existing match; rc 1 when none
    local f
    for f in $1; do
        if [ -e "$f" ]; then printf '%s\n' "$f"; return 0; fi
    done
    return 1
}

head_lines() { # N, stdin -> the first N lines (sed reads all input: no SIGPIPE, #247)
    sed -n "1,${1}p"
}

trim_ws() { # STR -> whitespace runs collapsed to one space, ends trimmed
    local IFS=$' \t\n'
    set -f
    set -- $1
    set +f
    printf '%s' "$*"
}

# ─────────────────────────────────────────────────
# Auto-detect: Stack
# ─────────────────────────────────────────────────
# stack_scan LABEL PATTERN — called only from detect_stack (uses its stack, _f):
# a match appends LABEL; a grep error (rc >= 2) warns (unconditionally, with grep's
# own first stderr line) and sets _f, never reads as "not found" (#248).
stack_scan() {
    local rc=0 err first
    err=$(grep -rql "${EXCL_ARGS[@]}" "$2" . --include="*.py" -m1 2>&1 >/dev/null) || rc=$?
    case "$rc" in
        0) stack+=("$1") ;;
        1) ;;
        *) first=$(_first_line "$err")
           log_warn_inert "could not scan for $1 (grep exit $rc)${first:+: $first}"
           _f=2 ;;
    esac
}

# stack_has LABEL PATTERN — package.json framework probe (uses detect_stack's stack, _f)
stack_has() {
    local rc=0
    scan_has "$2" package.json || rc=$?
    case "$rc" in
        0) stack+=("$1") ;;
        1) ;;
        *) _f=2 ;;
    esac
}

# Prints the stack; returns 2 when a scan failed (the warning is already on stderr).
# Callers: --update keeps the stored block; --check skips the Stack comparison.
detect_stack() {
    local stack=() _f=0 node_ver="" go_ver="" s

    if [ -f "package.json" ]; then
        node_ver=$(scan_jq 'package.json engines.node' 'objects | (.engines | objects | .node // "") | tostring' package.json) || _f=2
        node_ver=${node_ver%%$'\n'*}
        stack+=("Node.js $node_ver")
    fi
    if [ -f "requirements.txt" ] || [ -f "pyproject.toml" ] || [ -f "setup.py" ] || first_file 'requirements*.txt' >/dev/null; then
        stack+=("Python")
    fi
    if [ -f "go.mod" ]; then
        go_ver=$(scan_go_ver go.mod) || _f=2
        stack+=("Go${go_ver:+ $go_ver}")
    fi
    [ -f "Cargo.toml" ] && stack+=("Rust")
    [ -f "pom.xml" ] || [ -f "build.gradle" ] && stack+=("Java/Kotlin")

    # Frameworks (an unreadable package.json already warned above)
    if [ -f "package.json" ] && [ -r "package.json" ]; then
        stack_has React '"react"'
        stack_has Next.js '"next"'
        stack_has Vue '"vue"'
        stack_has Fastify '"fastify"'
        stack_has Express '"express"'
    fi
    stack_scan FastAPI "from fastapi"
    stack_scan Flask "from flask"
    stack_scan Django "from django"

    # Build tools
    if [ -f "package.json" ] && [ -r "package.json" ]; then
        stack_has Vite '"vite"'
    fi
    [ -f "tailwind.config" ] || [ -f "tailwind.config.js" ] || [ -f "tailwind.config.ts" ] && stack+=("Tailwind")

    # DB
    [ -d "prisma" ] && stack+=("Prisma")
    stack_scan ChromaDB "chromadb\|from chromadb"
    stack_scan SQLite "sqlite3\|aiosqlite"

    # Clean up empty entries and join
    local result=""
    for s in "${stack[@]}"; do
        s=$(trim_ws "$s")
        [ -n "$s" ] && result="${result:+$result, }$s"
    done
    emit_line "${result:-Unknown}"
    return "$_f"
}

# ─────────────────────────────────────────────────
# Auto-detect: Entry points
# ─────────────────────────────────────────────────
detect_entry_points() {
    local entries=() _f=0 main start scr f d

    scan_dir src || _f=2
    if [ -f "package.json" ]; then
        main=$(scan_jq 'package.json main' 'objects | (.main // "") | tostring' package.json) || _f=2
        [ -n "$main" ] && entries+=("$main")
        if [ -r "package.json" ]; then
            start=$(scan_jq 'package.json scripts.start' 'objects | (.scripts | objects | .start // "") | tostring' package.json) || _f=2
            [ -n "$start" ] && entries+=("npm start → $start")
        fi
    fi
    [ -f "main.py" ] && entries+=("main.py")
    [ -f "app.py" ] && entries+=("app.py")
    [ -f "server.py" ] && entries+=("server.py")
    [ -f "src/index.ts" ] && entries+=("src/index.ts")
    [ -f "src/index.js" ] && entries+=("src/index.js")
    [ -f "src/main.py" ] && entries+=("src/main.py")
    # Python: pyproject.toml [project.scripts] (PEP 621)
    if [ -f "pyproject.toml" ]; then
        local pyproject_scripts
        pyproject_scripts=$(scan_pyscripts pyproject.toml) || _f=2
        while IFS= read -r scr; do
            [ -n "$scr" ] && entries+=("pyproject.toml → $scr")
        done <<< "$pyproject_scripts"
    fi
    # Python: */__main__.py (python -m <package>); every dir is listed before it is probed
    for d in */; do
        [ -d "$d" ] || continue
        d="${d%/}"
        scan_dir "$d" || _f=2
        [ -f "$d/__main__.py" ] && entries+=("python -m $d")
    done
    # Go: main.go at root + cmd/*/main.go (standard Go layout)
    [ -f "main.go" ] && entries+=("main.go")
    scan_dir cmd || _f=2
    for f in cmd/*/main.go; do
        [ -f "$f" ] && entries+=("$f")
    done
    # Rust: src/main.rs + src/bin/*.rs
    [ -f "src/main.rs" ] && entries+=("src/main.rs")
    scan_dir src/bin || _f=2
    for f in src/bin/*.rs; do
        [ -f "$f" ] && entries+=("$f")
    done
    # Java/Kotlin: Application.java or Main.java in Maven/Gradle layout.
    # Fail-visible (Invariant S, r3 of #245): a failed scan warns on stderr and
    # reads as no entry — never as "nothing found" through a silenced pipe.
    local java_entry=""
    scan_dir src/main || _f=2
    if [ -d "src/main/java" ]; then
        if ! java_entry=$(scan_find 6 src/main/java 'Application.java' 'Main.java'); then
            java_entry=""
            _f=2
        fi
    fi
    [ -n "$java_entry" ] && entries+=("$java_entry")
    if [ -d "bin" ]; then
        scan_dir bin || _f=2
        for f in bin/*; do
            [ -x "$f" ] && entries+=("$f")
        done
    fi
    # Fallback: language detected but no entry found
    if [ "${#entries[@]}" -eq 0 ]; then
        local has_python=false has_go=false has_rust=false has_java=false
        { [ -f "pyproject.toml" ] || [ -f "requirements.txt" ] || [ -f "setup.py" ]; } && has_python=true
        [ -f "go.mod" ] && has_go=true
        [ -f "Cargo.toml" ] && has_rust=true
        { [ -f "pom.xml" ] || [ -f "build.gradle" ]; } && has_java=true
        [ "$has_python" = true ] && entries+=("Python detected — add entry manually")
        [ "$has_go" = true ]     && entries+=("Go detected — add entry manually")
        [ "$has_rust" = true ]   && entries+=("Rust detected — add entry manually")
        [ "$has_java" = true ]   && entries+=("Java/Kotlin detected — add entry manually")
    fi

    local result="" e
    for e in "${entries[@]}"; do
        result="${result:+$result, }$e"
    done
    emit_line "${result:-(none detected)}"
    return "$_f"
}

# ─────────────────────────────────────────────────
# Auto-detect: Context Map
# ─────────────────────────────────────────────────
generate_context_map() {
    local _f=0 dir dir_scan subdir src_in_map
    emit_s '| Task Type | Read These First |'
    emit_s '|-----------|-----------------|'

    scan_dir src || _f=2
    scan_dir .github || _f=2
    # Common directory patterns → task types (use if/then to avoid operator precedence issues)
    if [ -d "src/routes" ] || [ -d "src/api" ] || [ -d "routes" ]; then
        emit_line "| API/endpoints | \`$(first_dir src/routes src/api routes)/\` |"
    fi
    if [ -d "src/components" ] || [ -d "components" ]; then
        emit_line "| Frontend components | \`$(first_dir src/components components)/\` |"
    fi
    if [ -d "src/services" ] || [ -d "services" ]; then
        emit_line "| Business logic | \`$(first_dir src/services services)/\` |"
    fi
    if [ -d "src/models" ] || [ -d "models" ]; then
        emit_line "| Data models | \`$(first_dir src/models models)/\` |"
    fi
    if [ -d "src/middleware" ] || [ -d "middleware" ]; then
        emit_line "| Middleware | \`$(first_dir src/middleware middleware)/\` |"
    fi
    [ -d "prisma" ] && emit_s '| Database schema | `prisma/` |'
    if [ -d "src/db" ] || [ -d "db" ]; then
        emit_line "| Database | \`$(first_dir src/db db)/\` |"
    fi
    if [ -d "test" ] || [ -d "tests" ] || [ -d "__tests__" ]; then
        emit_line "| Tests | \`$(first_dir test tests __tests__)/\` |"
    fi
    [ -d "docs" ] && emit_s '| Documentation | `docs/` |'
    [ -d "scripts" ] && emit_s '| Scripts/CLI | `scripts/` |'
    [ -d "bin" ] && emit_s '| CLI entry | `bin/` |'
    if [ -d "deploy" ] || [ -d ".github/workflows" ]; then
        emit_line "| Deploy/CI | \`$(first_dir deploy .github/workflows)/\` |"
    fi
    if [ -d "config" ] || [ -d "conf" ]; then
        emit_line "| Configuration | \`$(first_dir config conf)/\` |"
    fi

    # Fallback: if src/ exists but no known sub-patterns matched, add generic src/ entry
    if [ -d "src" ]; then
        src_in_map=false
        for subdir in routes api components services models middleware db; do
            if [ -d "src/$subdir" ]; then
                src_in_map=true
                break
            fi
        done
        if [ "$src_in_map" = false ]; then
            emit_s '| Source code | `src/` |'
        fi
    fi

    # Project-specific directories (any top-level dir with code)
    for dir in */; do
        [ -d "$dir" ] || continue   # unexpanded glob (no non-hidden dirs) is not a dir — never a scan failure
        dir="${dir%/}"
        # Skip common non-code dirs
        case "$dir" in
            node_modules|.git|.prp|.prp-output|.claude|.codex|.opencode|.gemini|.agents|dist|build|__pycache__|.venv|venv|.env|coverage|.nyc_output|logs|output|tmp|temp|backup|old) continue ;;
            src|test|tests|docs|scripts|bin|deploy|config|conf|prisma|public|static|assets) continue ;;  # already handled above
            .sandbox-home|.sandbox-tmp|.sandbox-root|.sandbox-*) continue ;;  # agent sandboxes (chela); defense-in-depth vs dotglob — find below prunes them at depth
            *.backup|*.backup.*|*.bak|*.old|*.orig|*~|*-backup) continue ;;  # backup/stale dir conventions (#72)
        esac
        # Only include if it has code files; a failed scan is visible (stderr),
        # never read as "nothing found"
        if ! dir_scan=$(scan_find 2 "$dir" '*.py' '*.ts' '*.js' '*.go' '*.rs' '*.java' '*.yaml' '*.yml' '*.sh'); then
            _f=2
            continue
        fi
        if [ -n "$dir_scan" ]; then
            emit_line "| ${dir} | \`${dir}/\` |"
        fi
    done
    return "$_f"
}

# ─────────────────────────────────────────────────
# Auto-detect: Exports (API endpoints, CLI commands)
# ─────────────────────────────────────────────────
detect_exports() {
    local found=false _f=0 line f routes scripts

    # FastAPI routes
    routes=$(scan_routes "FastAPI routes" '@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)' '*.py') || _f=2
    if [ -n "$routes" ]; then
        emit_s '### API Endpoints'
        emit_s ''
        emit_s '```'
        while IFS= read -r line; do
            emit_code "$line"
        done <<< "$routes"
        emit_s '```'
        emit_s ''
        found=true
    fi

    # Express routes (listed only when no FastAPI routes were)
    routes=$(scan_routes "Express routes" 'app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' '*.ts' '*.js') || _f=2
    if [ -n "$routes" ] && [ "$found" = false ]; then
        emit_s '### API Endpoints'
        emit_s ''
        emit_s '```'
        while IFS= read -r line; do
            emit_code "$line"
        done <<< "$routes"
        emit_s '```'
        emit_s ''
        found=true
    fi

    # CLI commands (from bin/)
    if [ -d "bin" ]; then
        scan_dir bin || _f=2
        emit_s '### CLI Commands'
        emit_s ''
        for f in bin/*; do
            [ -x "$f" ] && emit_line "- \`${f##*/}\`"
        done
        emit_s ''
        found=true
    fi

    # Package.json scripts. Control characters and Unicode line/paragraph
    # separators in a key or value become a space, so a script can never add its
    # own line (marker, heading, fence) to PROJECT.md; a backtick in a key becomes '
    # so it cannot close the inline code span.
    if [ -f "package.json" ] && [ -r "package.json" ]; then
        scripts=$(scan_jq 'package.json scripts' '(objects | .scripts | objects) // {} | to_entries[] | "- `npm run \(.key | tostring | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " ") | gsub("`"; "\u0027"))` → \(.value | tostring | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " "))"' package.json) || _f=2
        scripts=$(head_lines 10 <<< "$scripts")
        if [ -n "$scripts" ]; then
            emit_s '### npm Scripts'
            emit_s ''
            while IFS= read -r line; do
                emit_line "$line"
            done <<< "$scripts"
            emit_s ''
            found=true
        fi
    elif [ -f "package.json" ]; then
        scan_jq 'package.json scripts' '.' package.json >/dev/null || _f=2
    fi

    [ "$found" = true ] || emit_s '(no exports detected — add manually)'
    return "$_f"
}

# ─────────────────────────────────────────────────
# Mode: --init
# ─────────────────────────────────────────────────
do_init() {
    if [ -f "$PROJECT_MD" ]; then
        log_c "$YELLOW" "PROJECT.md already exists. Use --update to refresh AUTO-GEN sections."
        exit 0
    fi

    # Find template
    local tmpl=""
    [ -f "$PROJECT_DIR/.prp/templates/PROJECT.md.tmpl" ] && tmpl="$PROJECT_DIR/.prp/templates/PROJECT.md.tmpl"
    [ -f "$PROJECT_DIR/templates/PROJECT.md.tmpl" ] && tmpl="$PROJECT_DIR/templates/PROJECT.md.tmpl"

    if [ -z "$tmpl" ]; then
        log_c "$RED" "Template not found. Expected .prp/templates/PROJECT.md.tmpl"
        exit 1
    fi

    # Copy template and replace project name (escape sed metacharacters in name)
    local safe_name
    safe_name=$(one_line "$PROJECT_NAME" | sed 's/[&/\\]/\\&/g')
    sed "s/{PROJECT_NAME}/$safe_name/g" "$tmpl" > "$PROJECT_MD" || {
        log_c "$RED" "Failed to create PROJECT.md from template"
        exit 1
    }

    # Now update AUTO-GEN sections
    do_update

    log ""
    log_c "$GREEN" "✅ Created PROJECT.md for $PROJECT_NAME"
    log "   Review and edit the {TODO} sections (What & Why, Problem, Requirements, Key Decisions)"
}

# ─────────────────────────────────────────────────
# Mode: --update
# ─────────────────────────────────────────────────
do_update() {
    if [ ! -f "$PROJECT_MD" ]; then
        log_fatal "PROJECT.md not found. Use --init to create it first."
        exit 1
    fi

    # Invariant M: marker presence and position come only from autogen_span —
    # marker text in prose cannot pass or fail these gates; rc 3 (cannot read) is fatal — never the no-markers branch
    local span rc begin end nblocks
    rc=0; span=$(autogen_span "$PROJECT_MD") || rc=$?
    if [ "$rc" -eq 3 ]; then
        log_fatal "cannot read $PROJECT_MD — refusing to update"
        exit 1
    fi
    if [ "$rc" -eq 1 ]; then
        log_c "$YELLOW" "No AUTO-GEN markers found in PROJECT.md. Skipping update."
        exit 0
    fi
    if [ "$rc" -eq 2 ]; then
        log_fatal "AUTO-GEN:BEGIN found but AUTO-GEN:END missing — refusing to update (would lose content)"
        exit 1
    fi
    read -r begin end <<< "$span"

    # Only the first AUTO-GEN block is maintained; extra ones survive in $after — say so
    nblocks=$(autogen_begin_count "$PROJECT_MD") || { log_fatal "cannot read $PROJECT_MD — refusing to update"; exit 1; }
    if [ "$nblocks" -gt 1 ]; then
        log_warn "extra AUTO-GEN block(s) found; only the first is maintained"
    fi

    # Extract by the helper's line numbers: before = 1..B-1 (empty when B=1),
    # after = E+1..$ — body content below the block can never be lost to a
    # pattern match.
    local before after
    if [ "$begin" -gt 1 ]; then
        before=$(sed -n "1,$((begin - 1))p" "$PROJECT_MD")
    else
        before=""
    fi
    after=$(sed -n "$((end + 1)),\$p" "$PROJECT_MD")

    # Generate new AUTO-GEN content. Every generator reports a failed scan through its
    # rc (the warning is already on stderr); this is the single decision point (#367).
    local stack entry_points context_map exports f=0
    stack=$(detect_stack) || f=1
    entry_points=$(detect_entry_points) || f=1
    context_map=$(generate_context_map) || f=1
    exports=$(detect_exports) || f=1
    if [ "$f" -ne 0 ]; then
        # A partial result could drop correct entries: keep the whole stored block.
        # Only the template placeholder block (--init) is replaced.
        local old_block old_line
        old_block=$(sed -n "${begin},${end}p" "$PROJECT_MD")
        old_line=$(grep -m1 -- '^- \*\*Stack:\*\* ' <<< "$old_block") || old_line=""
        if [ "$old_line" != '- **Stack:** (auto-detected)' ]; then
            log_warn_always "a scan failed — kept the existing block unchanged (PROJECT.md not modified)"
            log_c "$YELLOW" "Skipping update."
            exit 0
        fi
    fi

    # Rebuild PROJECT.md atomically (write to temp, then move)
    local tmp_md
    tmp_md=$(mktemp "${PROJECT_MD}.tmp.XXXXXX")
    {
        printf '%s\n' "$before"
        emit_s '<!-- AUTO-GEN:BEGIN — Do not edit manually. Run: gen-ai-context.sh --update -->'
        emit_s '## Architecture (Brief)'
        emit_s ''
        emit_line "- **Stack:** $stack"
        emit_line "- **Entry points:** $entry_points"
        emit_s ''
        emit_s '## Context Map'
        emit_s ''
        printf '%s\n' "$context_map"
        emit_s ''
        emit_s '## Exports'
        emit_s ''
        printf '%s\n' "$exports"
        emit_s '<!-- AUTO-GEN:END -->'
        printf '%s\n' "$after"
    } > "$tmp_md" && mv "$tmp_md" "$PROJECT_MD" || {
        log_fatal "Failed to write PROJECT.md — original preserved"
        rm -f "$tmp_md"
        exit 1
    }

    log_c "$GREEN" "✅ Updated AUTO-GEN sections in PROJECT.md"
}

# ─────────────────────────────────────────────────
# Mode: --check
# ─────────────────────────────────────────────────
do_check() {
    local stale=0
    local issues=0

    log "=== PROJECT.md Health Check: $PROJECT_NAME ==="
    log ""

    # 1. Check PROJECT.md exists
    if [ ! -f "$PROJECT_MD" ]; then
        log_fatal "PROJECT.md does not exist (run: gen-ai-context.sh --init)"
        exit 1
    fi
    local md_lines
    md_lines=$(wc -l < "$PROJECT_MD" 2>/dev/null) || md_lines="?"
    log_ok "PROJECT.md exists ($md_lines lines)"

    # 2. Check required sections
    for section in "What & Why" "Problem" "Requirements" "Key Decisions" "Constraints"; do
        if grep -q "## $section" "$PROJECT_MD"; then
            log_ok "$section section present"
        else
            log_warn "$section section MISSING"
            issues=$((issues + 1))
        fi
    done

    # 3. Check AUTO-GEN markers exist (Invariant M: only autogen_span decides —
    # a BEGIN without its END after it is not "present"; rc 3, cannot read, is fatal — never marker-less or up-to-date)
    local span rc begin end nblocks
    rc=0; span=$(autogen_span "$PROJECT_MD") || rc=$?
    if [ "$rc" -eq 3 ]; then
        log_fatal "cannot read $PROJECT_MD — refusing to check"
        exit 1
    fi
    if [ "$rc" -eq 0 ]; then
        log_ok "AUTO-GEN markers present"
    else
        log_warn "AUTO-GEN markers missing (auto-update won't work)"
        issues=$((issues + 1))
    fi

    # 4. Check for unfilled TODOs
    local todo_count
    todo_count=$(grep -c '{TODO' "$PROJECT_MD" 2>/dev/null || true)
    if [ "$todo_count" -gt 0 ]; then
        log_warn "$todo_count unfilled {TODO} placeholders"
        issues=$((issues + 1))
    else
        log_ok "No unfilled {TODO} placeholders"
    fi

    # 5. Staleness check — compare current auto-gen vs what's in file.
    # (Invariant M: the block is read by autogen_span's line numbers; rc 2 —
    # BEGIN without an END after it — fails closed as stale, A2's intent now
    # actually reachable: marker text in prose cannot satisfy any of this.)
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
        local current_stack autogen_block
        local stack_failed=0
        # A failed scan already warned on stderr (#248); the Stack comparison is
        # skipped below, never read as a difference.
        current_stack=$(detect_stack) || stack_failed=1
        autogen_block=""
        if [ "$rc" -eq 2 ]; then
            # A missing END must never read as "up-to-date": do_update refuses
            # this file (would lose content); do_check marks it stale instead,
            # so body prose below the dangling BEGIN cannot satisfy the check.
            log_warn "AUTO-GEN:BEGIN found but AUTO-GEN:END missing"
            stale=1
        else
            read -r begin end <<< "$span"
            autogen_block=$(sed -n "${begin},${end}p" "$PROJECT_MD")
            if [ "$stack_failed" -eq 1 ]; then
                log_warn_always "Stack not compared: a stack scan failed (see warnings above)"
            elif grep -qxF -- "- **Stack:** $(one_line "$current_stack")" <<< "$autogen_block"; then
                log_ok "Stack is up-to-date"
            else
                log_warn "Stack may be outdated (current: $current_stack)"
                stale=1
            fi
        fi
        nblocks=$(autogen_begin_count "$PROJECT_MD") || { log_fatal "cannot read $PROJECT_MD — refusing to check"; exit 1; }
        if [ "$nblocks" -gt 1 ]; then
            log_warn "extra AUTO-GEN block(s) found; only the first is maintained"
            stale=1
        fi

        # Check if new directories appeared that aren't in Context Map
        for dir in */; do
            [ -d "$dir" ] || continue   # unexpanded glob (no non-hidden dirs) is not a dir — never a scan failure
            dir="${dir%/}"
            case "$dir" in
                node_modules|.git|.prp|.prp-output|.claude|.codex|.opencode|.gemini|.agents|dist|build|__pycache__|.venv|venv|.env|coverage|.nyc_output|logs|output|tmp|temp|.claude-plugin|public|static|assets|backup|old|.sandbox-home|.sandbox-tmp|.sandbox-root|.sandbox-*) continue ;;  # .sandbox-* = agent sandboxes (chela), defense-in-depth vs dotglob — find below prunes them at depth
                *.backup|*.backup.*|*.bak|*.old|*.orig|*~|*-backup) continue ;;  # backup/stale dir conventions (#72)
            esac
            local dir_scan
            if ! dir_scan=$(scan_find 2 "$dir" '*.py' '*.ts' '*.js' '*.go' '*.rs' '*.sh' '*.yaml'); then
                stale=1
                continue
            fi
            # Fixed-string match: a dir name is data, never a regex (#247); compared
            # as --update writes it (one_line), so update then check agree (#367)
            if [ -n "$dir_scan" ] && ! grep -qF -- "$(one_line "$dir")/" "$PROJECT_MD" 2>/dev/null; then
                log_warn "Directory '$dir/' not in Context Map"
                stale=1
            fi
        done

        # Reverse scan: Context Map entries pointing at backup/stale dirs
        # Uses process substitution (not pipe) so stale=1 propagates to parent
        # shell; reads the first block by the helper's line numbers (rc 0 only).
        if [ "$rc" -eq 0 ]; then
            while IFS= read -r entry; do
                local base
                base=$(basename "$entry")
                case "$base" in
                    *.backup|*.backup.*|*.bak|*.old|*.orig|*~|*-backup|backup|old)
                        log_warn "Context Map entry '$entry/' matches backup-dir skip pattern — run --update to remove"
                        stale=1
                        ;;
                esac
            done < <(printf '%s\n' "$autogen_block" | grep -oE '`[^`]+/`' | tr -d '`' | sed 's|/$||')
        fi
    fi

    # Summary
    log ""
    if [ "$stale" -eq 1 ]; then
        log_c "$YELLOW" "⚠ PROJECT.md is STALE — run: gen-ai-context.sh --update"
        exit 1
    elif [ "$issues" -gt 0 ]; then
        log_c "$YELLOW" "⚠ PROJECT.md has $issues issue(s) — review manually"
        exit 0  # issues but not stale (human needs to fill TODOs)
    else
        log_c "$GREEN" "✅ PROJECT.md is up-to-date"
        exit 0
    fi
}

# ─────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────
case "$MODE" in
    --init)   do_init ;;
    --update) do_update ;;
    --check)  do_check ;;
    *)
        echo "Usage: gen-ai-context.sh [--check | --update | --init] [--quiet]"
        echo ""
        echo "  --check   Validate PROJECT.md (default)"
        echo "  --update  Update AUTO-GEN sections"
        echo "  --init    Create PROJECT.md from template"
        echo "  --quiet   Suppress output (for CI/hooks)"
        exit 1
        ;;
esac
