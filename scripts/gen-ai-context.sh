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

set -Eeuo pipefail
# Fail-closed on a tool failure (#415, I-SUB): a command that fails with the ERR trap live, in the parent
# or in a failing $( ) whose ERR trap fires (statement-initial NAME=$(…), or an argument-position $( )
# inside a statement), makes --update/--init exit 1 with PROJECT.md unchanged (the subshell's ERR trap
# leaves $_GEN_DIR/failed, checked before the write, or signals the run when it cannot). Bash runs no ERR
# trap in a conditional context. X-L7 freezes the allowed shapes: every $( ) line is statement-initial
# NAME=$( or on its allow-list; each allow-listed line either handles its own status or keeps the
# parent ERR trap live (a failed array assignment).
# inherit_errexit (bash >= 4.4) and the temp-file generator form are best effort, not a guarantee.
shopt -s inherit_errexit 2>/dev/null || true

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
# Multi-byte characters are matched as BYTE sequences in the C locale ($'' octal
# literals, so GNU and BSD sed/tr behave the same).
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
# _utf8_clean drops bytes that are not valid UTF-8 (a lone 0x80-0x9F byte is an 8-bit
# C1 control on some terminals). Valid UTF-8, Thai included, passes unchanged. iconv -c
# exits 1 when it dropped something, which is the normal case here, so its status is
# not an error; its presence and behaviour are proven by the self-test below.
_utf8_clean() {
    local rc=0
    iconv -f UTF-8 -t UTF-8 -c 2>/dev/null || rc=$?
    [ "$rc" -le 1 ]   # 1 = invalid bytes dropped (normal); anything else (missing, signal) is a failure
}
# Sanitising sinks (I-SAN, #367): a sink returns non-zero when a stage failed and the
# CALLER (in its own shell, never in a pipe or $( )) records _SINK_FAIL=1. PROJECT.md is
# replaced only when no sink failed and _validate_generated passes.
_SINK_FAIL=0
_TMP_MD=""
_sink_fatal() { # runtime sink failure where no output can be produced (exit 97 -> 1 at EXIT)
    printf 'ERROR: output sanitizer failed at runtime (need iconv, sed, tr); aborting\n' >&2
    exit 97
}
one_line() {
    printf '%s' "$1" | _utf8_clean | LC_ALL=C tr '\000-\037\177' ' ' | _mb_strip
}
term_clean() { one_line "$1"; }
# Invariant (#367 R1): no line a DATA sink writes (emit_line, emit_code) starts with '<!--'
# (marker text is matched at column 1); only emit_s, which prints constants, may.
emit_line() {
    local s
    s=$(one_line "$1") || { _SINK_FAIL=1; return 1; }
    case "$s" in '<!--'*) s=" $s" ;; esac
    printf '%s\n' "$s"
}
emit_code() {
    local s=$1 cr=""
    case "$s" in *$'\r') cr=$'\r'; s=${s%$'\r'} ;; esac
    s=$(printf '%s' "$s" | _utf8_clean | LC_ALL=C tr '\000-\010\012-\037\177' ' ' | _mb_strip) || { _SINK_FAIL=1; return 1; }
    # A route line starts with a scanned file name: keep a marker-shaped name off column 1
    # (autogen_span/autogen_begin_count match the marker there). Only hostile input changes.
    case "$s" in '<!--'*) s=" $s" ;; esac
    printf '%s%s\n' "$s" "$cr"
}
emit_s() { printf '%s\n' "$1"; }

# Self-test: every sink class must work before anything is written. A missing or broken
# iconv/sed/tr would otherwise blank every line and still exit 0. One input holds C0, a raw
# 0x9B, a bidi override, a leading marker and Thai; the expected bytes are pinned.
_sanitizer_selftest() {
    local in want a b c
    in=$'<!--a\001b\233c\342\200\256d\340\270\227'
    want='a bc d'
    a=$(LC_ALL=C one_line "$in") || a=""
    b=$(LC_ALL=C emit_line "$in") || b=""
    c=$(LC_ALL=C emit_code "$in") || c=""
    [ "$a" = "<!--$want"$'\340\270\227' ] && [ "$b" = " <!--$want"$'\340\270\227' ] \
        && [ "$c" = "$b" ] && [ "$_SINK_FAIL" -eq 0 ] || {
        printf 'ERROR: output sanitizer self-test failed (need iconv, sed, tr); nothing written\n' >&2
        exit 1
    }
}
_sanitizer_selftest

# Log helpers: data is printed with %s after term_clean, colours are format
# arguments. Invariant W (r4 of #245): every warning reaches stderr because the
# helper itself writes there — no call site adds its own redirect. Fatal refusals
# (log_fatal) write stderr unconditionally: a refusal stays visible under --quiet.
# A failed term_clean is fatal (_sink_fatal): an empty result must never be printed as if clean.
_tc() { _TC=$(term_clean "$1") || _sink_fatal; }
log() { if $QUIET; then return 0; fi; _tc "$1"; printf '%s\n' "$_TC"; }
log_c() { if $QUIET; then return 0; fi; _tc "$2"; printf '%s%s%s\n' "$1" "$_TC" "$NC"; }
log_ok() { if $QUIET; then return 0; fi; _tc "$1"; printf '  %s✓%s %s\n' "$GREEN" "$NC" "$_TC"; }
log_warn() { if $QUIET; then return 0; fi; _tc "$1"; printf '  %s⚠%s %s\n' "$YELLOW" "$NC" "$_TC" >&2; }
# A scan error (stack, routes, npm scripts) is shown even under --quiet: it never
# changes the --check verdict, so the warning is the only signal (#247, #248).
log_warn_always() { _tc "$1"; printf '  %s⚠%s %s\n' "$YELLOW" "$NC" "$_TC" >&2; }
log_warn_inert() { log_warn_always "$1"; }
log_err() { if $QUIET; then return 0; fi; _tc "$1"; printf '  %s✗%s %s\n' "$RED" "$NC" "$_TC"; }
log_fatal() { _tc "$1"; printf '  %s✗%s %s\n' "$RED" "$NC" "$_TC" >&2; }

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
    # non-zero outcome refuses, at any file size.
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
    tail_out=$(tail -n +"$((b + 1))" -- "$file") || return 3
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

autogen_inner_marker() { # FILE B E -> rc 0 = a marker line sits strictly inside B..E; 1 = none; other = error
    local inner
    inner=$(sed -n "$(($2 + 1)),$(($3 - 1))p" "$1") || return 3
    grep -q '^<!-- AUTO-GEN:' <<< "$inner"
}

# ─────────────────────────────────────────────────
# Auto-detect: Stack
# ─────────────────────────────────────────────────
# stack_scan LABEL PATTERN — called only from detect_stack (uses its stack and EXCL):
# a match appends LABEL; a grep error (rc >= 2) warns (unconditionally, with grep's own
# first stderr line) and sets the global STACK_SCAN_FAILED, never reads as "not found" (#248).
stack_scan() {
    local rc=0 err first
    err=$(grep -rql $EXCL "$2" . --include="*.py" -m1 2>&1 >/dev/null) || rc=$?
    case "$rc" in
        0) stack+=("$1") ;;
        1) ;;
        *) first=${err%%$'\n'*}
           first=$(printf '%s' "$first" | tr -d '\000-\037\177')
           log_warn_inert "could not scan for $1 (grep exit $rc)${first:+: $first}"
           STACK_SCAN_FAILED=1 ;;
    esac
}

# _read_fail FILE RC [TOOL]: a manifest read failed — warn (also under --quiet), never "absent" (#367).
_read_fail() { log_warn_always "could not read $1 (${3:-exit} $2)"; }
# _pkg_has PATTERN LABEL — called only from detect_stack (uses its stack): rc 0 appends LABEL,
# 1 is none, anything else warns and sets STACK_READ_FAILED (read as a failed read, never "absent").
_pkg_has() {
    local rc=0
    grep -q -- "$1" package.json 2>/dev/null || rc=$?
    case "$rc" in
        0) stack+=("$2") ;;
        1) ;;
        *) _read_fail package.json "$rc" "grep exit"; STACK_READ_FAILED=1 ;;
    esac
}

# Prints the stack; a failed scan sets the global STACK_SCAN_FAILED=1 (the warning is already
# on stderr) and the function still returns 0. A tool failure is not the scan flag: it is
# I-SUB (#415). Callers: --update keeps the stored Stack line; --check skips
# the Stack comparison.
STACK_SCAN_FAILED=0
STACK_READ_FAILED=0   # a package.json read failed (jq or grep): --update keeps the stored Stack line (#367)
ENTRY_READ_FAILED=0   # detect_entry_points could not read package.json: --update keeps the stored Entry points line (#419)
EXPORTS_READ_FAILED=0 # detect_exports could not read package.json scripts: --update keeps the stored Exports section (#419)
detect_stack() {
    local stack=() node_ver jrc rc
    # Common exclude dirs for recursive grep (avoid scanning vendored/generated code)
    local EXCL="--exclude-dir=node_modules --exclude-dir=.venv --exclude-dir=venv --exclude-dir=dist --exclude-dir=build --exclude-dir=__pycache__ --exclude-dir=.sandbox-*"

    if [ -f "package.json" ]; then
        node_ver=""; jrc=0
        node_ver=$(jq -r '.engines.node? // ""' package.json 2>/dev/null) || jrc=$?
        # a failed read (unreadable file, malformed JSON) warns and is never "no version" (#367); valid JSON whose
        # "engines" is not an object is readable, it simply has no version, as at ed85121
        if [ "$jrc" -ne 0 ]; then _read_fail package.json "$jrc"; STACK_READ_FAILED=1; node_ver=""; fi
        node_ver=${node_ver%%$'\n'*}
        stack+=("Node.js $node_ver")
    fi
    if [ -f "requirements.txt" ] || [ -f "pyproject.toml" ] || [ -f "setup.py" ] || ls requirements*.txt 1>/dev/null 2>&1; then
        stack+=("Python")
    fi
    if [ -f "go.mod" ]; then
        local go_ver
        # fails closed (the ERR trap aborts the run, PROJECT.md unchanged) but names the file first
        go_ver=$(awk '/^go [0-9.]+/ { if (match($0, /[0-9.]+/)) print substr($0, RSTART, RLENGTH); exit }' go.mod) || { rc=$?; _read_fail go.mod "$rc"; return "$rc"; }
        stack+=("Go${go_ver:+ $go_ver}")
    fi
    [ -f "Cargo.toml" ] && stack+=("Rust")
    [ -f "pom.xml" ] || [ -f "build.gradle" ] && stack+=("Java/Kotlin")

    # Frameworks
    if [ -f "package.json" ]; then
        _pkg_has '"react"' React
        _pkg_has '"next"' Next.js
        _pkg_has '"vue"' Vue
        _pkg_has '"fastify"' Fastify
        _pkg_has '"express"' Express
    fi
    stack_scan FastAPI "from fastapi"
    stack_scan Flask "from flask"
    stack_scan Django "from django"

    # Build tools
    if [ -f "package.json" ]; then _pkg_has '"vite"' Vite; fi
    [ -f "tailwind.config" ] || [ -f "tailwind.config.js" ] || [ -f "tailwind.config.ts" ] && stack+=("Tailwind")

    # DB
    [ -d "prisma" ] && stack+=("Prisma")
    stack_scan ChromaDB "chromadb\|from chromadb"
    stack_scan SQLite "sqlite3\|aiosqlite"

    # Clean up empty entries and join
    local result=""
    for s in "${stack[@]}"; do
        s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"  # trim (pure bash)
        if [ -n "$s" ]; then result="${result:+$result, }$s"; fi
    done
    emit_line "${result:-Unknown}"
    return 0
}

# ─────────────────────────────────────────────────
# Auto-detect: Entry points
# ─────────────────────────────────────────────────
detect_entry_points() {
    local entries=() main start jrc
    if [ -f "package.json" ]; then
        main=""; start=""; jrc=0
        main=$(jq -r '.main // ""' package.json 2>/dev/null) || jrc=$?
        if [ "$jrc" -eq 0 ]; then
            start=$(jq -r '.scripts.start // ""' package.json 2>/dev/null) || jrc=$?
        fi
        if [ "$jrc" -ne 0 ]; then
            log_warn_always "could not read package.json entry points (jq exit $jrc)"
            main=""; start=""
            ENTRY_READ_FAILED=1
        fi
        if [ -n "$main" ]; then entries+=("$main"); fi
        if [ -n "$start" ]; then entries+=("npm start → $start"); fi
    fi
    [ -f "main.py" ] && entries+=("main.py")
    [ -f "app.py" ] && entries+=("app.py")
    [ -f "server.py" ] && entries+=("server.py")
    [ -f "src/index.ts" ] && entries+=("src/index.ts")
    [ -f "src/index.js" ] && entries+=("src/index.js")
    [ -f "src/main.py" ] && entries+=("src/main.py")
    # Python: pyproject.toml [project.scripts] (PEP 621)
    if [ -f "pyproject.toml" ]; then
        local pyproject_scripts rc
        # fails closed (ERR trap, PROJECT.md unchanged) but names the file first (#367)
        pyproject_scripts=$(awk '/^\[project\.scripts\]/{found=1; next} found && /^\[/{exit} found && /=/ { k=$0; sub(/=.*/, "", k); gsub(/[ \t]/, "", k); print k; if (++n == 3) exit }' \
            pyproject.toml) || { rc=$?; _read_fail pyproject.toml "$rc"; return "$rc"; }
        while IFS= read -r scr; do
            if [ -n "$scr" ]; then entries+=("pyproject.toml → $scr"); fi
        done <<< "$pyproject_scripts"
    fi
    # Python: */__main__.py (python -m <package>)
    for f in */__main__.py; do
        [ -f "$f" ] && entries+=("python -m $(dirname -- "$f")")
    done
    # Go: main.go at root + cmd/*/main.go (standard Go layout)
    [ -f "main.go" ] && entries+=("main.go")
    for f in cmd/*/main.go; do
        [ -f "$f" ] && entries+=("$f")
    done
    # Rust: src/main.rs + src/bin/*.rs
    [ -f "src/main.rs" ] && entries+=("src/main.rs")
    for f in src/bin/*.rs; do
        [ -f "$f" ] && entries+=("$f")
    done
    # Java/Kotlin: Application.java or Main.java in Maven/Gradle layout.
    # Fail-visible (Invariant S, r3 of #245): a failed scan warns on stderr and
    # reads as no entry — never as "nothing found" through a silenced pipe.
    # Mirrors the Context Map scan pattern below (find … -prune … -print -quit).
    local java_entry=""
    if [ -d "src/main/java" ]; then
        if ! java_entry=$(find src/main/java -maxdepth 6 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "Application.java" -o -name "Main.java" \) -print -quit \)); then
            log_warn "could not scan 'src/main/java/' (find failed)"
            java_entry=""
        fi
    fi
    [ -n "$java_entry" ] && entries+=("$java_entry")
    [ -d "bin" ] && {
        for f in bin/*; do
            [ -x "$f" ] && entries+=("$f")
        done
    }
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

    local result=""
    for e in "${entries[@]}"; do
        result="${result:+$result, }$e"
    done
    emit_line "${result:-(none detected)}"
    return 0
}

# ─────────────────────────────────────────────────
# Auto-detect: Context Map
# ─────────────────────────────────────────────────
# _first_dir DIR...: the first of the existing DIRs in `ls -d` order (what `ls -d ... | head -1`
# printed). Only existing candidates reach ls, so any ls failure is real (EACCES/EIO/race): warn and
# return non-zero — the caller's fd=$(…) then trips the ERR trap and PROJECT.md is not changed (#426).
_first_dir() {
    local c out rc=0
    local -a have=()
    for c in "$@"; do if [ -d "$c" ]; then have+=("$c"); fi; done
    [ "${#have[@]}" -gt 0 ] || return 1
    out=$(ls -d -- "${have[@]}") || rc=$?
    out=${out%%$'\n'*}
    if [ "$rc" -ne 0 ] || [ -z "$out" ]; then
        log_warn "could not list ${have[*]} (exit $rc from ls -d)"
        return $(( rc ? rc : 1 ))
    fi
    printf '%s\n' "$out"
}

generate_context_map() {
    local fd
    emit_s '| Task Type | Read These First |'
    emit_s '|-----------|-----------------|'

    # Common directory patterns → task types (use if/then to avoid operator precedence issues)
    if [ -d "src/routes" ] || [ -d "src/api" ] || [ -d "routes" ]; then
        fd=$(_first_dir src/routes src/api routes)
        emit_line "| API/endpoints | \`$fd/\` |"
    fi
    if [ -d "src/components" ] || [ -d "components" ]; then
        fd=$(_first_dir src/components components)
        emit_line "| Frontend components | \`$fd/\` |"
    fi
    if [ -d "src/services" ] || [ -d "services" ]; then
        fd=$(_first_dir src/services services)
        emit_line "| Business logic | \`$fd/\` |"
    fi
    if [ -d "src/models" ] || [ -d "models" ]; then
        fd=$(_first_dir src/models models)
        emit_line "| Data models | \`$fd/\` |"
    fi
    if [ -d "src/middleware" ] || [ -d "middleware" ]; then
        fd=$(_first_dir src/middleware middleware)
        emit_line "| Middleware | \`$fd/\` |"
    fi
    [ -d "prisma" ] && emit_s '| Database schema | `prisma/` |'
    if [ -d "src/db" ] || [ -d "db" ]; then
        fd=$(_first_dir src/db db)
        emit_line "| Database | \`$fd/\` |"
    fi
    if [ -d "test" ] || [ -d "tests" ] || [ -d "__tests__" ]; then
        fd=$(_first_dir test tests __tests__)
        emit_line "| Tests | \`$fd/\` |"
    fi
    [ -d "docs" ] && emit_s '| Documentation | `docs/` |'
    [ -d "scripts" ] && emit_s '| Scripts/CLI | `scripts/` |'
    [ -d "bin" ] && emit_s '| CLI entry | `bin/` |'
    if [ -d "deploy" ] || [ -d ".github/workflows" ]; then
        fd=$(_first_dir deploy .github/workflows)
        emit_line "| Deploy/CI | \`$fd/\` |"
    fi
    if [ -d "config" ] || [ -d "conf" ]; then
        fd=$(_first_dir config conf)
        emit_line "| Configuration | \`$fd/\` |"
    fi

    # Fallback: if src/ exists but no known sub-patterns matched, add generic src/ entry
    if [ -d "src" ]; then
        local src_in_map=false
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
        local dir_scan
        if ! dir_scan=$(find "./$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.java" -o -name "*.yaml" -o -name "*.yml" -o -name "*.sh" \) -print -quit \)); then
            log_warn "could not scan '${dir}/' (find failed)"
            continue
        fi
        if [ -n "$dir_scan" ]; then
            emit_line "| ${dir} | \`${dir}/\` |"
        fi
    done
    return 0
}

# ─────────────────────────────────────────────────
# Auto-detect: Exports (API endpoints, CLI commands)
# ─────────────────────────────────────────────────
detect_exports() {
    local found=false line
    local EXCL="--exclude-dir=node_modules --exclude-dir=.venv --exclude-dir=venv --exclude-dir=dist --exclude-dir=build --exclude-dir=__pycache__ --exclude-dir=.sandbox-*"

    # Scans capture full output, then keep the first lines with sed on a
    # here-string: no `| head` pipe, so no SIGPIPE; a scan error warns (#247).
    local rc erc

    # FastAPI routes
    local fastapi_routes
    local err first
    rc=0; fastapi_routes=$(grep -rn $EXCL '@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)' --include="*.py" . 2>/dev/null) || rc=$?
    if [ "$rc" -ge 2 ]; then
        # second read for grep's own message (as stack_scan); no temp file
        err=$(grep -rn $EXCL '@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)' --include="*.py" . 2>&1 >/dev/null) || erc=$?
        first=${err%%$'\n'*}
        first=$(printf '%s' "$first" | tr -d '\000-\037\177')
        log_warn_inert "could not scan for FastAPI routes (grep exit $rc)${first:+: $first}"
    fi
    fastapi_routes=$(sed -n '1,20p' <<< "$fastapi_routes")
    if [ -n "$fastapi_routes" ]; then
        emit_s '### API Endpoints'
        emit_s ''
        emit_s '```'
        fastapi_routes=$(sed 's|^\./||' <<< "$fastapi_routes")
        while IFS= read -r line; do
            emit_code "$line"
        done <<< "$fastapi_routes"
        emit_s '```'
        emit_s ''
        found=true
    fi

    # Express routes
    local express_routes
    rc=0; express_routes=$(grep -rn $EXCL 'app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' --include="*.ts" --include="*.js" . 2>/dev/null) || rc=$?
    if [ "$rc" -ge 2 ]; then
        err=$(grep -rn $EXCL 'app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' --include="*.ts" --include="*.js" . 2>&1 >/dev/null) || erc=$?
        first=${err%%$'\n'*}
        first=$(printf '%s' "$first" | tr -d '\000-\037\177')
        log_warn_inert "could not scan for Express routes (grep exit $rc)${first:+: $first}"
    fi
    express_routes=$(sed -n '1,20p' <<< "$express_routes")
    if [ -n "$express_routes" ] && [ "$found" = false ]; then
        emit_s '### API Endpoints'
        emit_s ''
        emit_s '```'
        express_routes=$(sed 's|^\./||' <<< "$express_routes")
        while IFS= read -r line; do
            emit_code "$line"
        done <<< "$express_routes"
        emit_s '```'
        emit_s ''
        found=true
    fi

    # CLI commands (from bin/)
    if [ -d "bin" ]; then
        emit_s '### CLI Commands'
        emit_s ''
        for f in bin/*; do
            [ -x "$f" ] && emit_line "- \`${f##*/}\`"
        done
        emit_s ''
        found=true
    fi

    # Package.json scripts
    if [ -f "package.json" ]; then
        local scripts
        # Control characters and Unicode line/paragraph separators in a key or
        # value become a space, so a script can never add its own line (marker,
        # heading, fence) to PROJECT.md; a backtick in a key becomes ' so it
        # cannot close the inline code span.
        rc=0; scripts=$(jq -r '.scripts // {} | to_entries[] | "- `npm run \(.key | tostring | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " ") | gsub("`"; "\u0027"))` → \(.value | tostring | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " "))"' package.json 2>/dev/null) || rc=$?
        if [ "$rc" -ne 0 ]; then
            log_warn_always "could not read package.json scripts (jq exit $rc)"
            EXPORTS_READ_FAILED=1
        fi
        scripts=$(sed -n '1,10p' <<< "$scripts")
        if [ -n "$scripts" ]; then
            emit_s '### npm Scripts'
            emit_s ''
            while IFS= read -r line; do
                emit_line "$line"
            done <<< "$scripts"
            emit_s ''
            found=true
        fi
    fi

    if [ "$found" = false ]; then emit_s '(no exports detected — add manually)'; fi
    return 0
}

# ─────────────────────────────────────────────────
# Generation into temp files, then validate, then mv (I-SAN, I-VAL, #367)
# ─────────────────────────────────────────────────
_GEN_DIR=""
_INIT_TMP=""
_GEN_NAME=""
_WRITTEN=0   # 1 right after the mv that replaces or creates PROJECT.md
_WRITE_MODE=0   # 1 in --init/--update (set before _mk_gen_dir): only then does a subshell failure refuse the write
# ERR trap (set -E): any command that fails with errexit live aborts the run here, before anything
# can replace PROJECT.md. A failing sink (emit_*) is named as such; _GEN_NAME names the generator.
# In a subshell ($( ), <( )) the exit only leaves the subshell. In a write mode it also leaves the
# sentinel $_GEN_DIR/failed, which _build_project_md checks before the write (#415); when the
# sentinel cannot be written it signals the run (SIGUSR1 to $$), whose _on_abort exits 1 first.
# A write mode starts only when a startup self-signal reached a handler (_USR1_OK, checked by _require_usr1).
_on_err() { # LINENO
    local rc=$? suffix='; PROJECT.md not changed'
    trap - ERR
    if [ "${BASH_SUBSHELL:-0}" -gt 0 ]; then
        if [ "$_WRITE_MODE" -eq 1 ]; then suffix=' inside a subshell; the run will refuse the write'; else suffix=''; fi
    fi
    if [ "$_WRITTEN" -eq 1 ]; then
        printf 'ERROR: a command failed (exit %s, line %s) after PROJECT.md was written\n' "$rc" "$1" >&2
    elif [ "$_SINK_FAIL" -eq 1 ]; then
        printf 'ERROR: output sanitizer failed while generating %s; PROJECT.md not changed\n' "${_GEN_NAME:-output}" >&2
    else
        printf 'ERROR: a command failed (exit %s, line %s)%s%s\n' "$rc" "$1" "${_GEN_NAME:+ while generating $_GEN_NAME}" "$suffix" >&2
    fi
    if [ "${BASH_SUBSHELL:-0}" -gt 0 ] && [ "$_WRITE_MODE" -eq 1 ]; then
        if [ -z "$_GEN_DIR" ] || [ ! -d "$_GEN_DIR" ] || ! { : > "$_GEN_DIR/failed"; } 2> /dev/null; then
            printf 'ERROR: could not record a subshell failure; aborting the run\n' >&2
            # a signal needs no disk: the run's _on_abort exits 1 before any write. A kill to $$ from the
            # same user fails only when the run is already gone, so no write can follow; say so anyway.
            kill -USR1 "$$" 2> /dev/null || printf 'ERROR: could not signal the run\n' >&2
        fi
    fi
    exit 1
}
# _on_abort: SIGUSR1 from a subshell whose failure could not be recorded in the sentinel (#415, I-SUB)
_on_abort() {
    trap - ERR
    if [ "$_WRITTEN" -eq 1 ]; then
        printf 'ERROR: a command failed inside a subshell after PROJECT.md was written\n' >&2
    else
        printf 'ERROR: a command failed inside a subshell and the failure could not be recorded; PROJECT.md not changed\n' >&2
    fi
    exit 1
}
# _require_usr1: --init/--update refuse before any temp dir or generator when the startup self-signal
# reached no handler (e.g. the parent ran trap '' USR1): a subshell failure could then not stop the write (I-SUB).
_require_usr1() {
    [ "$_USR1_OK" -eq 1 ] && return 0
    log_fatal "SIGUSR1 cannot be delivered to this run (ignored by the parent?); a subshell failure could not stop the write — PROJECT.md not changed"
    exit 1
}
_rm_tmp() { # FILE...: remove the script's own temp files; a failure is shown, never silent
    local f
    for f in "$@"; do
        [ -z "$f" ] || rm -f -- "$f" || printf 'WARNING: could not remove temp file %s\n' "$f" >&2
    done
}
_on_exit() {
    local rc=$?
    trap - ERR
    _rm_tmp "$_TMP_MD" "$_INIT_TMP"
    if [ -n "$_GEN_DIR" ]; then
        _rm_tmp "$_GEN_DIR/stack" "$_GEN_DIR/entry" "$_GEN_DIR/map" "$_GEN_DIR/exports" "$_GEN_DIR/keep.entry" "$_GEN_DIR/keep.exports" "$_GEN_DIR/keep.meta" "$_GEN_DIR/failed"
        rmdir -- "$_GEN_DIR" || printf 'WARNING: could not remove temp directory %s\n' "$_GEN_DIR" >&2
    fi
    if [ "$rc" -eq 97 ]; then exit 1; fi
    return 0
}
trap _on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# A signal ignored when bash started cannot be trapped, and bash says nothing (I-SUB). Probe by
# behaviour, not by reading trap text: send ourselves one SIGUSR1 under a marker trap. Bash runs the
# handler before the next command, so _USR1_OK is 1 only when a SIGUSR1 to $$ really reaches a handler
# here; when it was ignored at entry both trap calls do nothing and the signal is discarded.
_USR1_OK=0
trap '_USR1_OK=1' USR1
kill -USR1 "$$" 2> /dev/null || true # a failed self-signal leaves _USR1_OK=0: write modes refuse (fail-closed)
trap _on_abort USR1
trap '_on_err $LINENO' ERR

# _mk_gen_dir: a private temp directory next to PROJECT.md (hidden: the Context Map never lists it)
_mk_gen_dir() { # [check]: --check never needs the project dir writable: TMPDIR first, then the project dir
    _GEN_DIR=""
    if [ "${1:-}" = "check" ]; then
        _GEN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/.PROJECT.md.gen.XXXXXX" 2> /dev/null) || _GEN_DIR=""
    fi
    if [ -z "$_GEN_DIR" ]; then
        _GEN_DIR=$(mktemp -d "$PROJECT_DIR/.PROJECT.md.gen.XXXXXX") || { _GEN_DIR=""; log_fatal "cannot create a temp directory next to PROJECT.md"; exit 1; }
    fi
}
# _sub_check: refuse the write when a subshell's ERR trap left the sentinel (#415, I-SUB)
_sub_check() {
    # Reached only in write modes, after _mk_gen_dir: without the temp dir no sentinel can be read, so refuse
    if [ -z "$_GEN_DIR" ] || [ ! -d "$_GEN_DIR" ]; then
        log_fatal "no temp directory for the subshell sentinel"
        exit 1
    fi
    if [ -e "$_GEN_DIR/failed" ]; then
        printf 'ERROR: a command failed inside a subshell (see above); PROJECT.md not changed\n' >&2
        exit 1
    fi
}
# _run_gens: each generator writes to a temp file as a plain statement (best effort; see the header).
_run_gens() {
    [ -n "$_GEN_DIR" ] || _mk_gen_dir   # do_init/do_update made it first, so the sentinel reaches every command substitution
    STACK_SCAN_FAILED=0
    STACK_READ_FAILED=0
    ENTRY_READ_FAILED=0
    EXPORTS_READ_FAILED=0
    _GEN_NAME="Stack"; detect_stack > "$_GEN_DIR/stack"
    _GEN_NAME="Entry points"; detect_entry_points > "$_GEN_DIR/entry"
    _GEN_NAME="Context Map"; generate_context_map > "$_GEN_DIR/map"
    _GEN_NAME="Exports"; detect_exports > "$_GEN_DIR/exports"
    _GEN_NAME=""
}

# Test-only fault injection (GEN_AI_CONTEXT_TEST=1 AND GEN_AI_CONTEXT_TEST_CORRUPT=a|b|c|d|e);
# fixed payloads, right before the validator, ignored otherwise. Never document as a feature.
_test_corrupt() { # TMP
    [ "${GEN_AI_CONTEXT_TEST:-}" = "1" ] || return 0
    local arm="${GEN_AI_CONTEXT_TEST_CORRUPT:-}" payload="" sp b e
    case "$arm" in
        a) _SINK_FAIL=1; return 0 ;;
        b) payload=$'x\001y' ;;
        c) payload=$'x\300y' ;;
        d) payload='<!-- AUTO-GEN:BEGIN injected -->' ;;
        e) printf 'appended\n' >> "$1"; return 0 ;;
        *) return 0 ;;
    esac
    sp=$(autogen_span "$1") || return 0
    read -r b e <<< "$sp"
    P=$payload LC_ALL=C awk -v e="$e" 'NR==e{print ENVIRON["P"]} {print}' "$1" > "$1.c" && mv -- "$1.c" "$1"
}

# _validate_generated TMP BEFORE AFTER NBLOCKS — the whole temp file must be sound before it
# replaces PROJECT.md. Explicit status codes only (no set -e, no bare `if grep`): grep rc 0 =
# found, 1 = clean, anything else is a failure. On failure: ERROR naming the check, the
# script's own temp file removed, return 1 (the caller exits). Checks:
#   (a) no sink failed  (b) no C0/DEL in the block  (c) the block is strict UTF-8
#   (d) BEGIN count equals the original's and the block holds no other marker line
#   (e) non-empty, and the text before BEGIN / after END equals the original byte for byte
_vg_fail() { # CHECK DETAIL TMP
    printf 'ERROR: generated PROJECT.md failed check (%s): %s; PROJECT.md not changed\n' "$1" "$2" >&2
    _rm_tmp "$3"
    _TMP_MD=""
    return 1
}
_validate_generated() {
    local tmp=$1 before=$2 after=$3 want_blocks=$4
    local span rc=0 b e blk got
    [ "$_SINK_FAIL" -eq 0 ] || { _vg_fail a "a sanitizer stage failed" "$tmp"; return 1; }
    [ -s "$tmp" ] || { _vg_fail e "generated file is empty" "$tmp"; return 1; }
    if [ "$want_blocks" = "plain" ]; then
        # --init with a markerless template: the whole file is the content (no block, no before/after)
        rc=0; LC_ALL=C grep -q $'[\001-\010\013\014\016-\037\177]' "$tmp" || rc=$?
        [ "$rc" -eq 1 ] || { _vg_fail b "control character in the file" "$tmp"; return 1; }
        rc=0; iconv -f UTF-8 -t UTF-8 < "$tmp" > /dev/null 2>&1 || rc=$?
        [ "$rc" -eq 0 ] || { _vg_fail c "invalid UTF-8 in the file" "$tmp"; return 1; }
        rc=0; got=$(autogen_begin_count "$tmp") || rc=$?
        { [ "$rc" -eq 0 ] && [ "$got" = "0" ]; } || { _vg_fail d "AUTO-GEN marker in a file that had none" "$tmp"; return 1; }
        return 0
    fi
    span=$(autogen_span "$tmp") || rc=$?
    [ "$rc" -eq 0 ] || { _vg_fail d "no readable AUTO-GEN block in the generated file" "$tmp"; return 1; }
    read -r b e <<< "$span"
    blk=$(sed -n "${b},${e}p" "$tmp") || { _vg_fail b "cannot read the generated block" "$tmp"; return 1; }
    rc=0; LC_ALL=C grep -q $'[\001-\010\013\014\016-\037\177]' <<< "$blk" || rc=$?
    [ "$rc" -eq 1 ] || { _vg_fail b "control character in the generated block" "$tmp"; return 1; }
    rc=0; iconv -f UTF-8 -t UTF-8 <<< "$blk" > /dev/null 2>&1 || rc=$?
    [ "$rc" -eq 0 ] || { _vg_fail c "invalid UTF-8 in the generated block" "$tmp"; return 1; }
    rc=0; got=$(autogen_begin_count "$tmp") || rc=$?
    { [ "$rc" -eq 0 ] && [ "$got" = "$want_blocks" ]; } || { _vg_fail d "AUTO-GEN BEGIN count changed" "$tmp"; return 1; }
    rc=0; autogen_inner_marker "$tmp" "$b" "$e" || rc=$?
    [ "$rc" -eq 1 ] || { _vg_fail d "marker line inside the generated block" "$tmp"; return 1; }
    if [ "$b" -gt 1 ]; then got=$(sed -n "1,$((b - 1))p" "$tmp") || got="?"; else got=""; fi
    [ "$got" = "$before" ] || { _vg_fail e "text before the block changed" "$tmp"; return 1; }
    got=$(sed -n "$((e + 1)),\$p" "$tmp") || got="?"
    [ "$got" = "$after" ] || { _vg_fail e "text after the block changed" "$tmp"; return 1; }
    return 0
}

# ─────────────────────────────────────────────────
# Mode: --init
# ─────────────────────────────────────────────────
do_init() {
    if [ -L "$PROJECT_MD" ]; then
        log_fatal "PROJECT.md is a symlink — refusing to create it (replace it with a regular file first)"
        exit 1
    fi
    if [ -f "$PROJECT_MD" ]; then
        log_c "$YELLOW" "PROJECT.md already exists. Use --update to refresh AUTO-GEN sections."
        exit 0
    fi
    _require_usr1
    _WRITE_MODE=1
    _mk_gen_dir   # before the first command substitution: a subshell failure below leaves the sentinel (#415)

    # Find template
    local tmpl=""
    [ -f "$PROJECT_DIR/.prp/templates/PROJECT.md.tmpl" ] && tmpl="$PROJECT_DIR/.prp/templates/PROJECT.md.tmpl"
    [ -f "$PROJECT_DIR/templates/PROJECT.md.tmpl" ] && tmpl="$PROJECT_DIR/templates/PROJECT.md.tmpl"

    if [ -z "$tmpl" ]; then
        log_c "$RED" "Template not found. Expected .prp/templates/PROJECT.md.tmpl"
        exit 1
    fi

    # Template with the project name goes to a TEMP file (I-VAL): PROJECT.md is created only by the
    # final mv of a validated file, so a failed generation leaves no PROJECT.md behind.
    local safe_name
    safe_name=$(one_line "$PROJECT_NAME") || _sink_fatal
    safe_name=$(printf '%s' "$safe_name" | sed 's/[&/\\]/\\&/g')
    _INIT_TMP=$(mktemp "${PROJECT_MD}.init.XXXXXX") || { _INIT_TMP=""; log_fatal "cannot create a temp file next to PROJECT.md"; exit 1; }
    sed "s/{PROJECT_NAME}/$safe_name/g" "$tmpl" > "$_INIT_TMP" || {
        log_c "$RED" "Failed to create PROJECT.md from template"
        exit 1
    }

    _build_project_md "$_INIT_TMP" "the PROJECT.md template"

    log ""
    log_c "$GREEN" "✅ Created PROJECT.md for $PROJECT_NAME"
    log "   Review and edit the {TODO} sections (What & Why, Problem, Requirements, Key Decisions)"
}

# ─────────────────────────────────────────────────
# Mode: --update
# ─────────────────────────────────────────────────
do_update() {
    if [ -L "$PROJECT_MD" ]; then
        log_fatal "PROJECT.md is a symlink — refusing to update it (replace it with a regular file first)"
        exit 1
    fi
    if [ ! -f "$PROJECT_MD" ]; then
        log_fatal "PROJECT.md not found. Use --init to create it first."
        exit 1
    fi
    _require_usr1
    _WRITE_MODE=1
    _mk_gen_dir   # before the first command substitution (#415)
    _build_project_md "$PROJECT_MD" "$PROJECT_MD"
}

# _keep_sections SRC BEGIN END — after _run_gens with a failed package.json read (already
# warned), keep the stored Entry points line and the stored Exports section instead of writing
# partial data (#419, I-KEEP v2, I-ONE-READ v3 scope). Inside this function the stored block is
# read by exactly ONE command, the awk pass below (the Stack keep in _build_project_md keeps its
# own rc-guarded sed+grep read, out of scope, and runs only when a Stack scan or read failed).
# That awk pass over lines BEGIN..END of SRC writes the kept bytes into files in $_GEN_DIR and
# a two-token keep.meta (entry, exports: K kept, P placeholder, N nothing); its status is never
# part of an ||, &&, ;-list, pipeline or $(...).
# Each token is validated; a failed read, a missing or unreadable output file, or a bad meta
# token aborts through the ERR trap, rc 1 and PROJECT.md unchanged — never read as "nothing
# stored". Assigns the caller's entry_points and exports_kept (dynamic scope, as _pkg_has uses
# stack); the caller reads a kept Exports body from $_GEN_DIR/keep.exports.
_keep_sections() {
    local src=$1 begin=$2 end=$3 k_entry="" k_exports=""
    # Test-only: skips the keep, so a test can prove the comparison catches a missing keep.
    if [ "${GEN_AI_CONTEXT_TEST:-}" = "1" ] && [ "${GEN_AI_CONTEXT_TEST_NOKEEP:-}" = "1" ]; then return 0; fi
    exports_kept=0
    KD=$_GEN_DIR LC_ALL=C awk -v keepmode=1 -v b="$begin" -v e="$end" '
BEGIN {
  d = ENVIRON["KD"]
  if (d == "") exit 3
  fe = 0; fx = 0; found_e = 0; found_x = 0; nx = 0
  entry = "N"; exports = "N"
  ep = "- **Entry points:** "
  tmpl = "(auto-generated from code — endpoints, public functions, CLI commands)"
}
NR < b + 0 { next }
NR > e + 0 { exit 0 }
{
  if (!found_x && !found_e && index($0, ep) == 1) {
    found_e = 1
    rem = substr($0, length(ep) + 1)
    print rem > (d "/keep.entry")
    fe = 1
    if (rem == "(auto-detected)") entry = "P"; else entry = "K"
    next
  }
  if (!found_x && $0 == "## Exports") { found_x = 1; next }
  if (found_x && NR < e + 0) {
    print $0 > (d "/keep.exports")
    fx = 1
    nx++
    if (nx == 1) x1 = $0
    if (nx == 2) x2 = $0
  }
}
END {
  if (found_x) {
    if (nx == 0) exports = "N"
    else if (nx == 1 && x1 == tmpl) exports = "P"
    else if (nx == 2 && x1 == "" && x2 == tmpl) exports = "P"
    else exports = "K"
  }
  if (fe) { r = close(d "/keep.entry"); if (r != 0) exit 3 }
  if (fx) { r = close(d "/keep.exports"); if (r != 0) exit 3 }
  printf "%s %s\n", entry, exports > (d "/keep.meta")
  r = close(d "/keep.meta"); if (r != 0) exit 3
}
' "$src"
    read -r k_entry k_exports < "$_GEN_DIR/keep.meta"
    case "$k_entry" in K|P|N) ;; *) log_fatal "keep: bad meta"; exit 1 ;; esac
    case "$k_exports" in K|P|N) ;; *) log_fatal "keep: bad meta"; exit 1 ;; esac
    if [ "$ENTRY_READ_FAILED" -eq 1 ]; then
        if [ "$k_entry" = K ]; then
            entry_points=$(cat -- "$_GEN_DIR/keep.entry")
            log_warn_always "package.json read failed — kept the existing Entry points line unchanged"
        else
            log_warn_always "package.json read failed — no stored Entry points line to keep"
        fi
    fi
    if [ "$EXPORTS_READ_FAILED" -eq 1 ]; then
        if [ "$k_exports" = K ]; then
            exports_kept=1
            log_warn_always "package.json read failed — kept the existing Exports section unchanged"
        else
            log_warn_always "package.json read failed — no stored Exports section to keep"
        fi
    fi
}

# _build_project_md SRC LABEL — regenerate the AUTO-GEN block of SRC (PROJECT.md itself, or the
# --init template temp file) into a temp file, validate the whole file, and only then mv it to
# PROJECT.md. LABEL names SRC in messages.
_build_project_md() {
    local src=$1 label=$2
    # Invariant M: marker presence and position come only from autogen_span —
    # marker text in prose cannot pass or fail these gates; rc 3 (cannot read) is fatal — never the no-markers branch
    local span rc begin end nblocks
    rc=0; span=$(autogen_span "$src") || rc=$?
    if [ "$rc" -eq 3 ]; then
        log_fatal "cannot read $label — refusing to update"
        exit 1
    fi
    if [ "$rc" -eq 1 ]; then
        if [ "$src" != "$PROJECT_MD" ]; then   # --init: the markerless template becomes PROJECT.md as is
            _TMP_MD=$src
            _sub_check
            _validate_generated "$src" "" "" plain || exit 1
            chmod 0644 -- "$src" || { log_fatal "cannot set the mode of the new PROJECT.md"; exit 1; }
            mv -- "$src" "$PROJECT_MD" || { log_fatal "Failed to write PROJECT.md"; exit 1; }
            _WRITTEN=1
            _TMP_MD=""; _INIT_TMP=""
            log_c "$YELLOW" "Template has no AUTO-GEN markers — created PROJECT.md without generated sections"
            return 0   # do_init prints its Created line (#417)
        fi
        log_c "$YELLOW" "No AUTO-GEN markers found in PROJECT.md. Skipping update."
        exit 0
    fi
    if [ "$rc" -eq 2 ]; then
        log_fatal "AUTO-GEN:BEGIN found but AUTO-GEN:END missing — refusing to update (would lose content)"
        exit 1
    fi
    read -r begin end <<< "$span"

    # Only the first AUTO-GEN block is maintained; extra ones survive in $after — say so
    nblocks=$(autogen_begin_count "$src") || { log_fatal "cannot read $label — refusing to update"; exit 1; }
    if [ "$nblocks" -gt 1 ]; then
        log_warn "extra AUTO-GEN block(s) found; only the first is maintained"
    fi

    # Extract by the helper's line numbers: before = 1..B-1 (empty when B=1),
    # after = E+1..$ — body content below the block can never be lost to a
    # pattern match.
    local before after
    if [ "$begin" -gt 1 ]; then
        before=$(sed -n "1,$((begin - 1))p" "$src")
    else
        before=""
    fi
    after=$(sed -n "$((end + 1)),\$p" "$src")

    # Generate new AUTO-GEN content (plain statements, errexit live: a failure aborts here)
    local stack entry_points context_map exports exports_kept=0
    _SINK_FAIL=0   # reset once, BEFORE the generators, so a generator-phase sink failure reaches check (a)
    _run_gens
    stack=$(cat -- "$_GEN_DIR/stack")
    entry_points=$(cat -- "$_GEN_DIR/entry")
    context_map=$(cat -- "$_GEN_DIR/map")
    exports=$(cat -- "$_GEN_DIR/exports")
    # I-ONE-READ (v3 scope): inside _keep_sections (the Entry points / Exports keep), the stored block is read
    # by ONE command, the awk pass. The Stack keep below (plan §3.6, out of scope) keeps its own rc-guarded
    # sed+grep read and runs ONLY when a Stack scan or read failed — so an Entry/Exports-only keep reads the
    # block once.
    local old_block old_line stack_prefix='- **Stack:** '
    if [ "$STACK_SCAN_FAILED" -eq 1 ] || [ "$STACK_READ_FAILED" -eq 1 ]; then
        # A failed scan or manifest read (already warned on stderr, #248, #367): the partial result could drop a correct
        # entry, so keep the stored line (the template placeholder is not a stored line); exit stays 0.
        old_block=$(sed -n "${begin},${end}p" "$src")
        rc=0; old_line=$(grep -m1 -- '^- \*\*Stack:\*\* ' <<< "$old_block") || rc=$?
        [ "$rc" -le 1 ] || { log_fatal "could not read the stored Stack line (grep exit $rc)"; return "$rc"; }
        case "$old_line" in
            "$stack_prefix"*)
                if [ "${old_line#"$stack_prefix"}" != "(auto-detected)" ]; then
                    stack=${old_line#"$stack_prefix"}
                    log_warn_always "Stack scan or manifest read failed — kept the existing Stack line unchanged"
                fi ;;
        esac
    fi
    if [ "$ENTRY_READ_FAILED" -eq 1 ] || [ "$EXPORTS_READ_FAILED" -eq 1 ]; then
        _keep_sections "$src" "$begin" "$end"
    fi

    # Rebuild atomically (write to temp, validate the whole file, then move). The group is a plain
    # statement: a failing printf aborts the run (errexit live), no status is read from only its last command.
    local tmp_md
    tmp_md=$(mktemp "${PROJECT_MD}.tmp.XXXXXX") || { log_fatal "cannot create a temp file next to PROJECT.md"; exit 1; }
    _TMP_MD=$tmp_md
    _GEN_NAME="PROJECT.md"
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
        if [ "${exports_kept:-0}" -eq 1 ]; then cat -- "$_GEN_DIR/keep.exports"; else emit_s ''; printf '%s\n' "$exports"; fi
        emit_s '<!-- AUTO-GEN:END -->'
        printf '%s\n' "$after"
    } > "$tmp_md"
    _GEN_NAME=""
    _test_corrupt "$tmp_md"
    _sub_check
    if ! _validate_generated "$tmp_md" "$before" "$after" "$nblocks"; then
        exit 1
    fi
    if [ "$src" != "$PROJECT_MD" ]; then   # --init: 0644, not mktemp's 0600
        chmod 0644 -- "$tmp_md" || { log_fatal "cannot set the mode of the new PROJECT.md"; exit 1; }
    fi
    _sub_check   # again directly before the mv: a subshell in the validator or chmod step is covered too
    if ! mv -- "$tmp_md" "$PROJECT_MD"; then
        log_fatal "Failed to write PROJECT.md — original preserved"
        exit 1
    fi
    _WRITTEN=1
    _TMP_MD=""
    _rm_tmp "$_INIT_TMP"   # --init: the template temp was only the source; PROJECT.md holds the result
    _INIT_TMP=""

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

    # 1. Check PROJECT.md exists. A symlink gets its own message (#424): --init refuses one, so
    # "run --init" would loop. Exit codes are unchanged (a link that is not a regular file was exit 1).
    if [ -L "$PROJECT_MD" ] && [ ! -f "$PROJECT_MD" ]; then
        log_fatal "PROJECT.md is a symlink that does not resolve to a regular file — replace it with a regular file (--init refuses a symlink)"
        exit 1
    fi
    if [ -L "$PROJECT_MD" ]; then
        log_warn_always "PROJECT.md is a symlink — --update and --init refuse it; checked through the link"
    fi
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
        local stack_failed=0 cur_line
        # A failed scan already warned on stderr (#248); the Stack comparison is
        # skipped below, never read as a difference. Any command or sink failure aborts.
        _mk_gen_dir check
        STACK_SCAN_FAILED=0
        STACK_READ_FAILED=0
        ENTRY_READ_FAILED=0
        EXPORTS_READ_FAILED=0
        _GEN_NAME="Stack"; detect_stack > "$_GEN_DIR/stack"; _GEN_NAME=""
        current_stack=$(cat -- "$_GEN_DIR/stack")
        stack_failed=$STACK_SCAN_FAILED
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
            elif cur_line=$(one_line "$current_stack") || _sink_fatal
                 grep -qxF -- "- **Stack:** $cur_line" <<< "$autogen_block"; then
                log_ok "Stack is up-to-date"
            else
                log_warn "Stack may be outdated (current: $current_stack)"
                stale=1
            fi
            # --check keeps its verdict (compared as before); a failed package.json read is only noted
            if [ "$stack_failed" -eq 0 ] && [ "$STACK_READ_FAILED" -eq 1 ]; then
                log_warn_always "Stack compared on partial data: a manifest read failed (see warnings above)"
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
            local dir_scan dir_line
            if ! dir_scan=$(find "./$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.sh" -o -name "*.yaml" \) -print -quit \)); then
                log_warn "could not scan '${dir}/' (find failed)"
                stale=1
                continue
            fi
            # Fixed-string match: a dir name is data, never a regex (#247); compared
            # as --update writes it (one_line), so update then check agree (#367)
            dir_line=$(one_line "$dir") || _sink_fatal
            if [ -n "$dir_scan" ] && ! grep -qF -- "$dir_line/" "$PROJECT_MD" 2>/dev/null; then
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
                base=$(basename -- "$entry")
                case "$base" in
                    *.backup|*.backup.*|*.bak|*.old|*.orig|*~|*-backup|backup|old)
                        log_warn "Context Map entry '$entry/' matches backup-dir skip pattern — run --update to remove"
                        stale=1
                        ;;
                esac
            # grep rc 1 = no entry (#417); rc >= 2 prints ERROR once; --check's exit code is unchanged
            # (a <( ) status is not visible to the loop)
            done < <(printf '%s\n' "$autogen_block" | { grep -oE '`[^`]+/`' || { r=$?; [ "$r" -eq 1 ] || exit "$r"; }; } | tr -d '`' | sed 's|/$||')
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
