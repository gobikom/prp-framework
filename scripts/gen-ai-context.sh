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

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { $QUIET || echo -e "$@"; }
log_ok() { log "  ${GREEN}✓${NC} $1"; }
# Invariant W (r4 of #245): every warning reaches stderr because log_warn itself
# writes there — no call site adds its own redirect. Fatal refusals (log_fatal)
# write stderr unconditionally: a refusal stays visible under --quiet too.
log_warn() { $QUIET || echo -e "  ${YELLOW}⚠${NC} $1" >&2; }
# A scan error (stack, routes, npm scripts) is shown even under --quiet: it never
# changes the --check verdict, so the warning is the only signal (#247, #248).
log_warn_always() { echo -e "  ${YELLOW}⚠${NC} $1" >&2; }
# Same, but $1 is data (e.g. grep's error text carrying a scanned path): printed
# verbatim with %s, never through echo -e, so a path cannot inject escapes (#248).
log_warn_inert() { printf '  %b⚠%b %s\n' "$YELLOW" "$NC" "$1" >&2; }
log_err() { log "  ${RED}✗${NC} $1"; }
log_fatal() { echo -e "  ${RED}✗${NC} $1" >&2; }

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
# Auto-detect: Stack
# ─────────────────────────────────────────────────
# stack_scan LABEL PATTERN — called only from detect_stack (uses its stack,
# scan_failed and EXCL): a match appends LABEL; a grep error (rc >= 2) warns
# (unconditionally, with grep's own first stderr line) and sets scan_failed,
# never reads as "not found" (#248).
stack_scan() {
    local rc=0 err first
    err=$(grep -rql $EXCL "$2" . --include="*.py" -m1 2>&1 >/dev/null) || rc=$?
    case "$rc" in
        0) stack+=("$1") ;;
        1) ;;
        *) first=${err%%$'\n'*}
           first=$(first_err "$first")
           log_warn_inert "could not scan for $1 (grep exit $rc)${first:+: $first}"
           scan_failed=1 ;;
    esac
}

# strip_unicode_ctl — stdin to stdout: UTF-8 encoded C1 controls (U+0080-U+009F), the
# soft hyphen, the zero-width / bidi / invisible format characters, U+2028/U+2029 and the
# BOM are removed: the same classes the jq filters turn into a space (\p{Cc} \p{Cf} \p{Zl}
# \p{Zp}), for text jq does not read (file names, tool error text) (#367). Byte-level on
# purpose (LC_ALL=C): a non-UTF-8 name passes through untouched.
strip_unicode_ctl() {
    LC_ALL=C sed -E $'s/\xc2[\x80-\x9f\xad]//g; s/\xe2\x80[\x8b-\x8f\xa8-\xae]//g; s/\xe2\x81[\xa0-\xa4\xa6-\xaf]//g; s/\xef\xbb\xbf//g'
}

# first_err TEXT — first line of a tool's stderr with control bytes removed, safe to
# print as data (#367).
first_err() {
    local f=${1%%$'\n'*}
    printf '%s' "$f" | tr -d '\000-\037\177' | strip_unicode_ctl
}

# stack_scan_file LABEL PATTERN FILE — the single-file twin of stack_scan (#367): a
# match appends LABEL; a grep error (rc >= 2) warns with grep's first stderr line and
# sets scan_failed, never reads as "not found". grep -q exits 0 on the first match,
# so "found" wins over a later read error.
stack_scan_file() {
    local rc=0 err first
    err=$(grep -q "$2" "$3" 2>&1 >/dev/null) || rc=$?
    case "$rc" in
        0) stack+=("$1") ;;
        1) ;;
        *) first=$(first_err "$err")
           log_warn_inert "could not scan for $1 (grep exit $rc)${first:+: $first}"
           scan_failed=1 ;;
    esac
}

# Prints the stack; returns 1 when a scan failed (the warning is already on stderr).
# Callers: --update keeps the stored Stack line; --check skips the Stack comparison.
detect_stack() {
    local stack=() scan_failed=0
    # Common exclude dirs for recursive grep (avoid scanning vendored/generated code)
    local EXCL="--exclude-dir=node_modules --exclude-dir=.venv --exclude-dir=venv --exclude-dir=dist --exclude-dir=build --exclude-dir=__pycache__ --exclude-dir=.sandbox-*"

    if [ -f "package.json" ]; then
        # engines.node is data from the scanned repo: control, format and line/paragraph
        # separator characters become a space (the npm-scripts classes, matched by code
        # point so no jq regex support is needed), so nothing but the sanitized value
        # reaches PROJECT.md or the terminal (#367).
        # A jq failure (unreadable / malformed file) warns instead of reading as "none".
        local eng erc=0 eng_err eng_first
        eng=$(jq -r '(.engines.node // "") | if type=="string" then (explode | map(if . < 32 or (. >= 127 and . <= 159) or . == 173 or (. >= 8203 and . <= 8207) or (. >= 8232 and . <= 8238) or (. >= 8288 and . <= 8292) or (. >= 8294 and . <= 8303) or . == 65279 then 32 else . end) | implode) else . end' package.json 2>/dev/null) || erc=$?
        if [ "$erc" -ne 0 ]; then
            eng=""
            eng_err=$(jq -r '.engines.node // ""' package.json 2>&1 >/dev/null) || true
            eng_first=$(first_err "$eng_err")
            log_warn_inert "could not read package.json engines (jq exit $erc)${eng_first:+: $eng_first}"
            scan_failed=1
        fi
        stack+=("Node.js ${eng%%$'\n'*}")
    fi
    if [ -f "requirements.txt" ] || [ -f "pyproject.toml" ] || [ -f "setup.py" ] || ls requirements*.txt 1>/dev/null 2>&1; then
        stack+=("Python")
    fi
    if [ -f "go.mod" ]; then
        local go_ver go_line go_rc=0 go_err go_first
        # rc 1 = no go line (not a failure); rc >= 2 warns (#367). The capture is not a
        # pipe, so grep's own status is kept.
        go_line=$(grep -E '^go [0-9.]+' go.mod 2>/dev/null) || go_rc=$?
        if [ "$go_rc" -ge 2 ]; then
            go_err=$(grep -E '^go [0-9.]+' go.mod 2>&1 >/dev/null) || true
            go_first=$(first_err "$go_err")
            log_warn_inert "could not scan for Go version (grep exit $go_rc)${go_first:+: $go_first}"
            scan_failed=1
        fi
        go_ver=$(printf '%s\n' "$go_line" | head -1 | grep -oE '[0-9.]+' || true)
        stack+=("Go${go_ver:+ $go_ver}")
    fi
    [ -f "Cargo.toml" ] && stack+=("Rust")
    [ -f "pom.xml" ] || [ -f "build.gradle" ] && stack+=("Java/Kotlin")

    # Frameworks
    [ -f "package.json" ] && stack_scan_file React '"react"' package.json
    [ -f "package.json" ] && stack_scan_file Next.js '"next"' package.json
    [ -f "package.json" ] && stack_scan_file Vue '"vue"' package.json
    [ -f "package.json" ] && stack_scan_file Fastify '"fastify"' package.json
    [ -f "package.json" ] && stack_scan_file Express '"express"' package.json
    stack_scan FastAPI "from fastapi"
    stack_scan Flask "from flask"
    stack_scan Django "from django"

    # Build tools
    [ -f "package.json" ] && stack_scan_file Vite '"vite"' package.json
    [ -f "tailwind.config" ] || [ -f "tailwind.config.js" ] || [ -f "tailwind.config.ts" ] && stack+=("Tailwind")

    # DB
    [ -d "prisma" ] && stack+=("Prisma")
    stack_scan ChromaDB "chromadb\|from chromadb"
    stack_scan SQLite "sqlite3\|aiosqlite"

    # Clean up empty entries and join
    # Trim and collapse whitespace like `xargs` did, without its quote / backslash
    # parsing: an unmatched quote in engines.node made xargs fail and drop the entry (#367).
    local result="" IFS=$' \t\n'
    for s in "${stack[@]}"; do
        set -f; set -- $s; set +f
        s="$*"
        [ -n "$s" ] && result="${result:+$result, }$s"
    done
    echo "${result:-Unknown}"
    return "$scan_failed"
}

# ─────────────────────────────────────────────────
# Auto-detect: Entry points
# ─────────────────────────────────────────────────
detect_entry_points() {
    local entries=()
    [ -f "package.json" ] && {
        local main=$(jq -r '.main // ""' package.json 2>/dev/null)
        [ -n "$main" ] && entries+=("$main")
        local start=$(jq -r '.scripts.start // ""' package.json 2>/dev/null)
        [ -n "$start" ] && entries+=("npm start → $start")
    }
    [ -f "main.py" ] && entries+=("main.py")
    [ -f "app.py" ] && entries+=("app.py")
    [ -f "server.py" ] && entries+=("server.py")
    [ -f "src/index.ts" ] && entries+=("src/index.ts")
    [ -f "src/index.js" ] && entries+=("src/index.js")
    [ -f "src/main.py" ] && entries+=("src/main.py")
    # Python: pyproject.toml [project.scripts] (PEP 621)
    if [ -f "pyproject.toml" ]; then
        local pyproject_scripts
        pyproject_scripts=$(awk '/^\[project\.scripts\]/{found=1; next} found && /^\[/{exit} found' \
            pyproject.toml 2>/dev/null \
            | grep '=' | awk -F'=' '{gsub(/[ \t]/, "", $1); print $1}' | head -3 \
            || true)
        while IFS= read -r scr; do
            [ -n "$scr" ] && entries+=("pyproject.toml → $scr")
        done <<< "$pyproject_scripts"
    fi
    # Python: */__main__.py (python -m <package>)
    for f in */__main__.py; do
        [ -f "$f" ] && entries+=("python -m $(dirname "$f")")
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
    echo "${result:-(none detected)}"
}

# ─────────────────────────────────────────────────
# Auto-detect: Context Map
# ─────────────────────────────────────────────────
generate_context_map() {
    echo "| Task Type | Read These First |"
    echo "|-----------|-----------------|"

    # Common directory patterns → task types (use if/then to avoid operator precedence issues)
    if [ -d "src/routes" ] || [ -d "src/api" ] || [ -d "routes" ]; then
        echo "| API/endpoints | \`$(ls -d src/routes src/api routes 2>/dev/null | head -1)/\` |"
    fi
    if [ -d "src/components" ] || [ -d "components" ]; then
        echo "| Frontend components | \`$(ls -d src/components components 2>/dev/null | head -1)/\` |"
    fi
    if [ -d "src/services" ] || [ -d "services" ]; then
        echo "| Business logic | \`$(ls -d src/services services 2>/dev/null | head -1)/\` |"
    fi
    if [ -d "src/models" ] || [ -d "models" ]; then
        echo "| Data models | \`$(ls -d src/models models 2>/dev/null | head -1)/\` |"
    fi
    if [ -d "src/middleware" ] || [ -d "middleware" ]; then
        echo "| Middleware | \`$(ls -d src/middleware middleware 2>/dev/null | head -1)/\` |"
    fi
    [ -d "prisma" ] && echo "| Database schema | \`prisma/\` |"
    if [ -d "src/db" ] || [ -d "db" ]; then
        echo "| Database | \`$(ls -d src/db db 2>/dev/null | head -1)/\` |"
    fi
    if [ -d "test" ] || [ -d "tests" ] || [ -d "__tests__" ]; then
        echo "| Tests | \`$(ls -d test tests __tests__ 2>/dev/null | head -1)/\` |"
    fi
    [ -d "docs" ] && echo "| Documentation | \`docs/\` |"
    [ -d "scripts" ] && echo "| Scripts/CLI | \`scripts/\` |"
    [ -d "bin" ] && echo "| CLI entry | \`bin/\` |"
    if [ -d "deploy" ] || [ -d ".github/workflows" ]; then
        echo "| Deploy/CI | \`$(ls -d deploy .github/workflows 2>/dev/null | head -1)/\` |"
    fi
    if [ -d "config" ] || [ -d "conf" ]; then
        echo "| Configuration | \`$(ls -d config conf 2>/dev/null | head -1)/\` |"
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
            echo "| Source code | \`src/\` |"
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
        if ! dir_scan=$(find "$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.java" -o -name "*.yaml" -o -name "*.yml" -o -name "*.sh" \) -print -quit \)); then
            log_warn_inert "could not scan '${dir}/' (find failed)"
            continue
        fi
        if [ -n "$dir_scan" ]; then
            echo "| ${dir} | \`${dir}/\` |"
        fi
    done
}

# ─────────────────────────────────────────────────
# Auto-detect: Exports (API endpoints, CLI commands)
# ─────────────────────────────────────────────────
# route_scan PATTERN INCLUDE... — `grep -rnZ` over the tree, NUL → \001 (a command
# substitution drops NULs) after the real \001 bytes became \002: \001 then marks, and only
# marks, the end of the file name. grep's rc is the pipeline's (pipefail). Not an Invariant M
# site: the pattern is a route regex, never marker text.
route_scan() {
    local pat=$1; shift
    grep -rnZ $EXCL "$pat" "$@" . 2>/dev/null | LC_ALL=C tr '\001\000' '\002\001'
}

# route_lines — stdin: route_scan output; prints the first 20 route lines as ./path:N:text.
# A file or directory name holding a newline spills its path over several physical lines,
# and a later piece can start with "./" and look like a route (so `./<marker text>` could
# become a column-1 line in PROJECT.md): the shape alone cannot tell, so a path piece with
# no \001 starts a "name" state and every line up to and including the next \001 line is
# dropped. Control bytes (TAB kept: indented source; CR kept in the source text, as before,
# but not in the path) and the
# Unicode control, format and separator characters are removed (#367). No marker text is
# matched here (Invariant M).
route_lines() {
    LC_ALL=C awk '
        inname { if (index($0, "\001")) inname = 0; next }
        /^\.\/[^\001]*\001[0-9]+:/ { i = index($0, "\001"); p = substr($0, 1, i - 1); gsub(/\r/, "", p); print p ":" substr($0, i + 1); next }
        /^\.\// { inname = 1 }
    ' | LC_ALL=C sed $'s/[\x01-\x08\x0b\x0c\x0e-\x1f\x7f]//g' | strip_unicode_ctl | sed -n '1,20p'
}

detect_exports() {
    local found=false route_failed=0
    local EXCL="--exclude-dir=node_modules --exclude-dir=.venv --exclude-dir=venv --exclude-dir=dist --exclude-dir=build --exclude-dir=__pycache__ --exclude-dir=.sandbox-*"

    # Scans capture full output, then keep the first lines with sed on a
    # here-string: no `| head` pipe, so no SIGPIPE; a scan error warns (#247).
    local rc

    # FastAPI routes
    local fastapi_routes
    local err first
    rc=0; fastapi_routes=$(route_scan '@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)' --include="*.py") || rc=$?
    if [ "$rc" -ge 2 ]; then
        # second read for grep's own message (as stack_scan); no temp file
        err=$(grep -rn $EXCL '@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)' --include="*.py" . 2>&1 >/dev/null) || true
        first=${err%%$'\n'*}
        first=$(first_err "$first")
        log_warn_inert "could not scan for FastAPI routes (grep exit $rc)${first:+: $first}"
        route_failed=1
    fi
    fastapi_routes=$(route_lines <<< "$fastapi_routes")
    if [ -n "$fastapi_routes" ]; then
        echo "### API Endpoints"
        echo ""
        echo '```'
        echo "$fastapi_routes" | sed 's|^\./||' | while IFS= read -r line; do
            echo "$line"
        done
        echo '```'
        echo ""
        found=true
    fi

    # Express routes
    local express_routes
    rc=0; express_routes=$(route_scan 'app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' --include="*.ts" --include="*.js") || rc=$?
    if [ "$rc" -ge 2 ]; then
        err=$(grep -rn $EXCL 'app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' --include="*.ts" --include="*.js" . 2>&1 >/dev/null) || true
        first=${err%%$'\n'*}
        first=$(first_err "$first")
        log_warn_inert "could not scan for Express routes (grep exit $rc)${first:+: $first}"
        route_failed=1
    fi
    express_routes=$(route_lines <<< "$express_routes")
    if [ -n "$express_routes" ] && [ "$found" = false ]; then
        echo "### API Endpoints"
        echo ""
        echo '```'
        echo "$express_routes" | sed 's|^\./||'
        echo '```'
        echo ""
        found=true
    fi

    # CLI commands (from bin/)
    if [ -d "bin" ]; then
        echo "### CLI Commands"
        echo ""
        for f in bin/*; do
            [ -x "$f" ] && echo "- \`$(basename "$f")\`"
        done
        echo ""
        found=true
    fi

    # Package.json scripts
    if [ -f "package.json" ]; then
        local scripts
        # Control characters and Unicode line/paragraph separators in a key or
        # value become a space, so a script can never add its own line (marker,
        # heading, fence) to PROJECT.md; a backtick in a key becomes ' so it
        # cannot close the inline code span.
        # shellcheck disable=SC2016  # a jq program: its $ and backticks are not shell expansions
        local npm_filter='.scripts // {} | to_entries[] | "- `npm run \(.key | tostring | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " ") | gsub("`"; "\u0027"))` → \(.value | tostring | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " "))"'
        rc=0; scripts=$(jq -r "$npm_filter" package.json 2>/dev/null) || rc=$?
        if [ "$rc" -ne 0 ]; then
            # second read for jq's own message (no temp file); first line, control bytes removed
            err=$(jq -r "$npm_filter" package.json 2>&1 >/dev/null) || true
            first=$(first_err "$err")
            log_warn_inert "could not read package.json scripts (jq exit $rc)${first:+: $first}"
            route_failed=1   # a failed read must not replace the stored Exports with a partial list
        fi
        scripts=$(sed -n '1,10p' <<< "$scripts")
        if [ -n "$scripts" ]; then
            echo "### npm Scripts"
            echo ""
            echo "$scripts"
            echo ""
            found=true
        fi
    fi

    $found || echo "(no exports detected — add manually)"
    # non-zero: a route scan failed, the list may be partial; do_update keeps the stored block (#367)
    return "$route_failed"
}

# ─────────────────────────────────────────────────
# Mode: --init
# ─────────────────────────────────────────────────
do_init() {
    if [ -f "$PROJECT_MD" ]; then
        log "${YELLOW}PROJECT.md already exists. Use --update to refresh AUTO-GEN sections.${NC}"
        exit 0
    fi

    # Find template
    local tmpl=""
    [ -f "$PROJECT_DIR/.prp/templates/PROJECT.md.tmpl" ] && tmpl="$PROJECT_DIR/.prp/templates/PROJECT.md.tmpl"
    [ -f "$PROJECT_DIR/templates/PROJECT.md.tmpl" ] && tmpl="$PROJECT_DIR/templates/PROJECT.md.tmpl"

    if [ -z "$tmpl" ]; then
        log "${RED}Template not found. Expected .prp/templates/PROJECT.md.tmpl${NC}"
        exit 1
    fi

    # Copy template and replace project name (escape sed metacharacters in name)
    local safe_name
    safe_name=$(printf '%s\n' "$PROJECT_NAME" | sed 's/[&/\\]/\\&/g')
    sed "s/{PROJECT_NAME}/$safe_name/g" "$tmpl" > "$PROJECT_MD" || {
        log "${RED}Failed to create PROJECT.md from template${NC}"
        exit 1
    }

    # Now update AUTO-GEN sections
    do_update

    log ""
    log "${GREEN}✅ Created PROJECT.md for $PROJECT_NAME${NC}"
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
        log "${YELLOW}No AUTO-GEN markers found in PROJECT.md. Skipping update.${NC}"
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

    # Generate new AUTO-GEN content
    local stack entry_points context_map exports stack_failed=0
    stack=$(detect_stack) || stack_failed=1   # a failed scan already warned on stderr (#248)
    if [ "$stack_failed" -eq 1 ]; then
        # The partial result could drop a correct entry: keep the stored line
        # (the template placeholder is not a stored line); exit stays 0.
        local old_block old_line stack_prefix='- **Stack:** '
        old_block=$(sed -n "${begin},${end}p" "$PROJECT_MD")
        old_line=$(grep -m1 -- '^- \*\*Stack:\*\* ' <<< "$old_block") || old_line=""
        case "$old_line" in
            "$stack_prefix"*)
                if [ "${old_line#"$stack_prefix"}" != "(auto-detected)" ]; then
                    stack=${old_line#"$stack_prefix"}
                    log_warn_always "Stack scan failed — kept the existing Stack line unchanged"
                fi ;;
        esac
    fi
    entry_points=$(detect_entry_points)
    context_map=$(generate_context_map)
    local exports_failed=0
    exports=$(detect_exports) || exports_failed=1   # a failed route scan already warned on stderr
    if [ "$exports_failed" -eq 1 ]; then
        # A partial list must not replace a stored one: keep the stored body. The body
        # is read by the span's line numbers (Invariant M), from the header line the
        # generator writes. A missing header or a placeholder body is not a stored value:
        # the detected (partial) list is written then.
        local ex_block ex_hdr ex_lines ex_old
        ex_block=$(sed -n "${begin},${end}p" "$PROJECT_MD")
        ex_lines=$((end - begin + 1))
        ex_hdr=$(grep -n -m1 -x -- '## Exports' <<< "$ex_block" | cut -d: -f1) || ex_hdr=""
        if [ -n "$ex_hdr" ] && [ "$((ex_hdr + 2))" -le "$((ex_lines - 1))" ]; then
            ex_old=$(sed -n "$((ex_hdr + 2)),$((ex_lines - 1))p" <<< "$ex_block")
            case "$ex_old" in
                ""|"(auto-generated from code — endpoints, public functions, CLI commands)"|"(no exports detected — add manually)") ;;
                *) exports=$ex_old
                   log_warn_always "Exports scan failed — kept the existing Exports block unchanged" ;;
            esac
        fi
    fi

    # Rebuild PROJECT.md atomically (write to temp, then move)
    local tmp_md
    tmp_md=$(mktemp "${PROJECT_MD}.tmp.XXXXXX")
    {
        echo "$before"
        echo "<!-- AUTO-GEN:BEGIN — Do not edit manually. Run: gen-ai-context.sh --update -->"
        echo "## Architecture (Brief)"
        echo ""
        echo "- **Stack:** $stack"
        echo "- **Entry points:** $entry_points"
        echo ""
        echo "## Context Map"
        echo ""
        echo "$context_map"
        echo ""
        echo "## Exports"
        echo ""
        echo "$exports"
        echo "<!-- AUTO-GEN:END -->"
        echo "$after"
    } > "$tmp_md" && mv "$tmp_md" "$PROJECT_MD" || {
        log_fatal "Failed to write PROJECT.md — original preserved"
        rm -f "$tmp_md"
        exit 1
    }

    log "${GREEN}✅ Updated AUTO-GEN sections in PROJECT.md${NC}"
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
            elif grep -qxF -- "- **Stack:** $current_stack" <<< "$autogen_block"; then
                log_ok "Stack is up-to-date"
            else
                # $current_stack is data (engines.node): printed verbatim, not through echo -e;
                # --quiet still suppresses it, as log_warn did (#367)
                $QUIET || log_warn_inert "Stack may be outdated (current: $current_stack)"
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
            if ! dir_scan=$(find "$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.sh" -o -name "*.yaml" \) -print -quit \)); then
                log_warn_inert "could not scan '${dir}/' (find failed)"
                stale=1
                continue
            fi
            # Fixed-string match: a dir name is data, never a regex (#247)
            if [ -n "$dir_scan" ] && ! grep -qF -- "${dir}/" "$PROJECT_MD" 2>/dev/null; then
                log_warn_inert "Directory '$dir/' not in Context Map"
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
                        log_warn_inert "Context Map entry '$entry/' matches backup-dir skip pattern — run --update to remove"
                        stale=1
                        ;;
                esac
            done < <(printf '%s\n' "$autogen_block" | awk '/^```/ { f = !f; next } !f && /^\| [^|]+ \| `[^`]+\/` \|$/' | grep -oE '`[^`]+/`' | tr -d '`' | sed 's|/$||')
        fi
    fi

    # Summary
    log ""
    if [ "$stale" -eq 1 ]; then
        log "${YELLOW}⚠ PROJECT.md is STALE — run: gen-ai-context.sh --update${NC}"
        exit 1
    elif [ "$issues" -gt 0 ]; then
        log "${YELLOW}⚠ PROJECT.md has $issues issue(s) — review manually${NC}"
        exit 0  # issues but not stale (human needs to fill TODOs)
    else
        log "${GREEN}✅ PROJECT.md is up-to-date${NC}"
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
