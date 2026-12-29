#!/bin/bash
# PRP Framework Installation Script
# Supports symlinks (preferred) with fallback to hard copy

set -e

echo "🚀 Installing PRP Framework..."
echo ""

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# Get absolute path to framework directory
FRAMEWORK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Parse arguments
SKIP_INJECT=false
PRESET_ARG=""
for arg in "$@"; do
    case "$arg" in
        --no-inject) SKIP_INJECT=true ;;
        --minimal)   PRESET_ARG="minimal" ;;
        --standard)  PRESET_ARG="standard" ;;
        --full)      PRESET_ARG="full" ;;
        -*) ;; # ignore unknown flags
        *)  PROJECT_DIR_ARG="$arg" ;;
    esac
done

# PROJECT_DIR: accept as positional arg (for symlink installs), env var, or derive from parent
if [ -n "$PROJECT_DIR_ARG" ]; then
    PROJECT_DIR="$(cd "$PROJECT_DIR_ARG" && pwd)"
elif [ -z "$PROJECT_DIR" ]; then
    PROJECT_DIR="$(cd "$FRAMEWORK_DIR/.." && pwd)"
fi

# Resolve preset: explicit flag > saved preset > auto-detect > minimal
if [ -n "$PRESET_ARG" ]; then
    PRESET="$PRESET_ARG"
elif [ -f "$PROJECT_DIR/.claude/prp-preset" ]; then
    PRESET=$(cat "$PROJECT_DIR/.claude/prp-preset" 2>/dev/null)
    echo "Using saved preset: $PRESET (from .claude/prp-preset)"
else
    PRESET="standard"
fi

echo "Framework directory: $FRAMEWORK_DIR"
echo "Project directory: $PROJECT_DIR"
echo "Install preset: $PRESET"

# Detect version from CHANGELOG
CURRENT_VERSION=$(grep -oP '## \[\K[0-9]+\.[0-9]+\.[0-9]+' "$FRAMEWORK_DIR/CHANGELOG.md" 2>/dev/null | head -1)
if [ -n "$CURRENT_VERSION" ]; then
    echo "Framework version: v${CURRENT_VERSION}"
fi

# Check for previous install version
PREV_VERSION=""
if [ -f "$PROJECT_DIR/.claude/prp-version" ]; then
    PREV_VERSION=$(cat "$PROJECT_DIR/.claude/prp-version" 2>/dev/null)
fi

if [ -n "$PREV_VERSION" ] && [ "$PREV_VERSION" != "$CURRENT_VERSION" ] && [ -n "$CURRENT_VERSION" ]; then
    echo -e "${YELLOW}Upgrading from v${PREV_VERSION} → v${CURRENT_VERSION}${NC}"
    # Check for migration guide
    MIGRATION_FILE="$FRAMEWORK_DIR/docs/migration/v${PREV_VERSION%%.*}.${PREV_VERSION#*.}-to-v${CURRENT_VERSION}.md"
    if [ -f "$MIGRATION_FILE" ]; then
        echo -e "  Migration guide: ${GREEN}${MIGRATION_FILE}${NC}"
    fi
fi
echo ""

# Auto-recover: restore agent files if a previous buggy install converted
# them from blobs to self-referencing symlinks (bash || && precedence bug).
# Safe to run always — no-op if files are clean.
for _dir in "adapters/claude-code-agents"; do
    if git -C "$FRAMEWORK_DIR" status --short "$_dir" 2>/dev/null | grep -q " T "; then
        echo -e "${YELLOW}⚠️  Restoring damaged files in $_dir (typechange detected)...${NC}"
        git -C "$FRAMEWORK_DIR" checkout -- "$_dir"
        echo -e "${GREEN}  ✅ Restored${NC}"
    fi
done

# FS-WRITE-VERIFIED (#137): every write under $PROJECT_DIR goes through _ensure_dir /
# _remove_path / _place. Each checks the END STATE after the write and keeps stderr. A path
# that misses its end state is one ledger entry, the caller skips only the dependent
# step, and the script exits 1 iff the ledger is non-empty.
# set -e is suspended inside functions called from if/||: statuses are explicit.
LEDGER_N=0
LEDGER_PATHS=""

_path_state() {
    local p=$1
    if [ -L "$p" ]; then
        if [ -d "$p" ]; then echo "symlink to directory → $(readlink "$p")"
        elif [ -e "$p" ]; then echo "symlink to file → $(readlink "$p")"
        else echo "dangling symlink → $(readlink "$p")"; fi
    elif [ -d "$p" ]; then echo "directory"
    elif [ -e "$p" ]; then echo "regular file"
    else echo "absent"; fi
}

# _ledger_add <path> <actual state> <skipped step>: one entry per path
_ledger_add() {
    if [[ $'\n'$LEDGER_PATHS$'\n' != *$'\n'"$1"$'\n'* ]]; then
        LEDGER_PATHS="${LEDGER_PATHS:+$LEDGER_PATHS$'\n'}$1"
        LEDGER_N=$((LEDGER_N + 1))
    fi
    printf '%b  ❌ %s: %s — %s%b\n' "$RED" "$1" "$2" "$3" "$NC" >&2
}

# _ensure_dir <path> <skipped step> [allow-link-dir]: 0 iff <path> is a directory
# (a symlink to a directory only with allow-link-dir)
_ensure_dir() {
    local p=$1 step=$2 err=""
    if [ -L "$p" ]; then
        if [ -d "$p" ] && [ "${3:-}" = "allow-link-dir" ] && _contained "$p"; then
            _OUTSIDE_OK="${_OUTSIDE_OK:+$_OUTSIDE_OK$'\n'}$p"; return 0
        fi
        _ledger_add "$p" "$(_path_state "$p")" "$step"; return 1
    fi
    if [ -e "$p" ] && [ ! -d "$p" ]; then
        _ledger_add "$p" "$(_path_state "$p")" "$step"; return 1
    fi
    if ! _contained "$p"; then
        _ledger_add "$p" "parent resolves outside the project" "$step"; return 1
    fi
    if [ ! -d "$p" ]; then
        err=$(mkdir -p -- "$p" 2>&1) || true
        if [ ! -d "$p" ] || [ -L "$p" ]; then
            _ledger_add "$p" "$(_path_state "$p")${err:+ ($err)}" "$step"; return 1
        fi
    fi
    return 0
}

# _remove_path <path> <skipped step> [dir]: 0 iff gone; a real dir only when told (dir)
_remove_path() {
    local p=$1 step=$2 err=""
    if [ ! -e "$p" ] && [ ! -L "$p" ]; then return 0; fi
    if ! _contained "$p"; then
        _ledger_add "$p" "parent resolves outside the project" "$step"; return 1
    fi
    if [ -d "$p" ] && [ ! -L "$p" ]; then
        if [ "${3:-}" != "dir" ]; then _ledger_add "$p" "is a directory" "$step"; return 1; fi
        err=$(rm -rf -- "$p" 2>&1) || true
    else
        err=$(rm -f -- "$p" 2>&1) || true
    fi
    if [ -e "$p" ] || [ -L "$p" ]; then
        _ledger_add "$p" "still present ($(_path_state "$p"))${err:+: $err}" "$step"; return 1
    fi
    return 0
}

# Resolved project root, for the parent-containment check below.
_PROJECT_REAL=$(cd -P -- "$PROJECT_DIR" 2>/dev/null && pwd -P) || _PROJECT_REAL=$PROJECT_DIR

# Directories that a named opt-in (allow-link-dir: .claude, .claude/agents, .prp)
# accepted as symlinks. Paths below them may resolve outside the project on purpose.
_OUTSIDE_OK=""

# _contained <path>: 0 iff the nearest existing ancestor of <path> resolves inside the project, or
# <path> lies below a named opt-in. A committed parent symlink must not carry a write or a removal out.
_contained() {
    local a o
    while IFS= read -r o; do
        [ -n "$o" ] || continue
        case "$1/" in "$o"/*) return 0 ;; esac
    done <<<"$_OUTSIDE_OK"
    a=$(dirname -- "$1")
    while [ ! -e "$a" ] && [ "$a" != "/" ] && [ "$a" != "." ]; do a=$(dirname -- "$a"); done
    a=$(cd -P -- "$a" 2>/dev/null && pwd -P) || return 1
    case "$a/" in "$_PROJECT_REAL"/*) return 0 ;; esac
    return 1
}

# _write_file <target> <skipped step>: content on stdin. Runs in the CALLER's shell: never put it
# on the right of a pipe (a pipeline subshell would lose the ledger). Never follows a symlink leaf:
# a link (live or dangling) or non-regular leaf is refused and left unchanged. The content goes to
# a temp file beside the target, is moved over it with mv -T (replaces a link, never follows it) and
# is verified afterwards with cmp against the exact bytes. The mode of an existing file is kept.
# Every failure, including a failed temp cleanup, is a ledger entry.
_write_file() {
    local t=$1 step=$2 d tmp err="" mode="" content why
    d=$(dirname -- "$t")
    content=$(cat; printf x) || content=x
    content=${content%x}
    _wf_fail() { # <why>: clean our temp, then ledger the target (and the temp if it could not be removed)
        if [ -n "$tmp" ] && { [ -e "$tmp" ] || [ -L "$tmp" ]; }; then
            rm -f -- "$tmp" 2>/dev/null # fs-ok: our own temp file
            if [ -e "$tmp" ] || [ -L "$tmp" ]; then _ledger_add "$tmp" "temp file left behind" "cleanup of $step"; fi
        fi
        _ledger_add "$t" "$(_path_state "$t")${1:+ ($1)}" "$step not written"
        return 1
    }
    if [ -L "$t" ] || { [ -e "$t" ] && [ ! -f "$t" ]; }; then _wf_fail ""; return 1; fi
    if ! _contained "$t"; then _wf_fail "parent resolves outside the project"; return 1; fi
    tmp=""
    if ! tmp=$(mktemp "$d/.prp-tmp.XXXXXX" 2>&1); then why=$tmp; tmp=""; _wf_fail "$why"; return 1; fi
    if ! err=$(printf '%s' "$content" 2>&1 >"$tmp"); then _wf_fail "$err"; return 1; fi # fs-ok: our own temp file
    if [ -f "$t" ]; then mode=$(stat -c %a -- "$t" 2>/dev/null || stat -f %Lp -- "$t" 2>/dev/null) || mode=""; fi
    [ -n "$mode" ] || mode=$(printf '%o' $((0666 & ~$(umask))))
    if ! err=$(chmod "$mode" -- "$tmp" 2>&1); then _wf_fail "chmod: $err"; return 1; fi
    if ! err=$(mv -f -T -- "$tmp" "$t" 2>&1); then # fs-ok: atomic temp-and-rename, the leaf was checked above
        # mv without -T (BSD/macOS): safe only because the leaf is no link and no directory
        if [ -L "$t" ] || [ -d "$t" ] || ! err=$(mv -f -- "$tmp" "$t" 2>&1); then # fs-ok: same, leaf re-checked
            _wf_fail "$err"; return 1
        fi
    fi
    tmp=""
    if [ -L "$t" ] || [ ! -f "$t" ] || ! printf '%s' "$content" | cmp -s -- - "$t"; then
        _ledger_add "$t" "$(_path_state "$t") (content differs from what was written)" "$step not written"; return 1
    fi
    return 0
}

# _place <src> <dst> <name> <file|dir|link>: 0 symlinked, 1 copied, 2 not delivered
# (ledgered). kind=link repoints a dangling dst in place (ln -sfn), never copies.
_place() {
    local src=$1 dst=$2 name=$3 kind=$4 err="" cerr=""
    if ! _contained "$dst"; then
        _ledger_add "$dst" "parent resolves outside the project" "$name not installed"; return 2
    fi
    if [ -e "$dst" ] || { [ -L "$dst" ] && [ "$kind" != "link" ]; }; then
        _ledger_add "$dst" "$(_path_state "$dst")" "$name not installed"; return 2
    fi
    if [ "$kind" = "link" ]; then err=$(ln -sfn -- "$src" "$dst" 2>&1) || true
    else err=$(ln -s -- "$src" "$dst" 2>&1) || true; fi
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then return 0; fi
    if [ "$kind" = "link" ]; then
        _ledger_add "$dst" "$(_path_state "$dst")${err:+ ($err)}" "$name not installed"; return 2
    fi
    printf '%b  ⚠️  Symlink failed for %s, copying instead (%s)%b\n' "$YELLOW" "$name" "$err" "$NC" >&2
    _remove_path "$dst" "$name not installed" || return 2
    if [ "$kind" = "dir" ]; then cerr=$(cp -r -- "$src" "$dst" 2>&1) || true
    else cerr=$(cp -- "$src" "$dst" 2>&1) || true; fi
    if [ -L "$dst" ] ||
        { [ "$kind" = "dir" ] && { [ ! -d "$dst" ] || ! diff -rq "$src" "$dst" >/dev/null 2>&1; }; } ||
        { [ "$kind" = "file" ] && { [ ! -f "$dst" ] || ! cmp -s "$src" "$dst"; }; }; then
        _ledger_add "$dst" "$(_path_state "$dst")${cerr:+ ($cerr)}" "$name not installed (copy failed)"; return 2
    fi
    return 1
}

_note() {
    case $1 in 0) USED_SYMLINKS=true ;; 1) USED_COPY=true ;; esac
}
_deliver() {
    local rc=0
    "$@" || rc=$?
    _note "$rc"
}

# Function: Try symlink, fallback to copy
# Safe: skips if already correct symlink, removes only PRP-owned symlinks/dirs
install_directory() {
    local source=$1
    local target=$2
    local name=$3
    local rc=0

    # Skip if already a correct symlink (idempotent fast path)
    if [ -L "$target" ] && [ "$(readlink "$target")" = "$source" ]; then
        echo -e "${GREEN}  ✅ Already up-to-date: $name${NC}"
        return 0
    fi

    if [ ! -L "$target" ] && [ -e "$target" ]; then
        # It's a real directory — warn before removing
        echo -e "${YELLOW}  ⚠️  Removing existing directory: $target${NC}"
    fi
    _remove_path "$target" "$name not installed" dir || return 2

    _place "$source" "$target" "$name" dir || rc=$?
    case $rc in
        0) echo -e "${GREEN}  ✅ Symlinked: $name${NC}" ;;
        1) echo -e "${GREEN}  ✅ Copied: $name${NC}" ;;
    esac
    return $rc
}

# Function: Install individual files into a shared directory (preserves non-PRP files)
# Use for shared dirs like .claude/agents/ that may contain custom files
install_files_into_dir() {
    local source_dir=$1
    local target_dir=$2
    local name=$3
    local used_symlink=true failed=false rc

    # Migrate from old whole-directory symlink to real directory with per-file symlinks
    if [ -L "$target_dir" ]; then
        echo -e "${YELLOW}  ⚠️  Migrating from directory symlink to per-file symlinks: $name${NC}"
        _remove_path "$target_dir" "$name not installed" || return 2
    fi

    _ensure_dir "$target_dir" "$name not installed" || return 2

    for source_file in "$source_dir"/*; do
        [ -e "$source_file" ] || continue
        local filename
        filename=$(basename "$source_file")
        local target_file="$target_dir/$filename"

        # Skip if already a correct symlink
        if [ -L "$target_file" ] && [ "$(readlink "$target_file")" = "$source_file" ]; then
            continue
        fi

        _remove_path "$target_file" "$name: $filename not installed" || { failed=true; continue; }
        rc=0
        _place "$source_file" "$target_file" "$name: $filename" file || rc=$?
        case $rc in 1) used_symlink=false ;; 2) failed=true ;; esac
    done

    if $failed; then
        return 2
    elif $used_symlink; then
        echo -e "${GREEN}  ✅ Symlinked files: $name${NC}"
        return 0
    else
        echo -e "${GREEN}  ✅ Copied files: $name${NC}"
        return 1
    fi
}

# Function: Install file symlink
install_file() {
    local source=$1
    local target=$2
    local name=$3
    local rc=0 old_note=''

    # Skip if already a correct symlink
    if [ -L "$target" ] && [ "$(readlink "$target")" = "$source" ]; then
        echo -e "${GREEN}  ✅ Already up-to-date: $name${NC}"
        return 0
    fi

    if [ -L "$target" ]; then
        if [ -e "$target" ]; then old_note=" (replaced target → $(readlink "$target"))"
        else old_note=" (was dangling → $(readlink "$target"))"; fi
    fi
    _remove_path "$target" "$name not installed" || return 2

    _place "$source" "$target" "$name" file || rc=$?
    case $rc in
        0) printf '%b%s%b\n' "${GREEN}  ✅ Symlinked: " "$name$old_note" "$NC" ;;
        1) printf '%b%s%b\n' "${GREEN}  ✅ Copied: " "$name$old_note" "$NC" ;;
    esac
    return $rc
}

USED_SYMLINKS=false
USED_COPY=false

# Preset command definitions
MINIMAL_CMDS="prp-plan prp-implement prp-review prp-review-agents prp-review-fix prp-commit prp-pr prp-run-all prp-cleanup"
STANDARD_EXTRA="prp-debug prp-rollback prp-verify prp-done prp-prd prp-design prp-issue-investigate prp-issue-fix prp-qa prp-feature-review prp-project-context"

# Build install list based on preset
CORE_CMDS="$MINIMAL_CMDS"
if [[ "$PRESET" == "standard" || "$PRESET" == "full" ]]; then
    CORE_CMDS="$MINIMAL_CMDS $STANDARD_EXTRA"
fi

# .claude may be a named symlink to a shared directory (the same opt-in the stamp step uses).
if [ -L "$PROJECT_DIR/.claude" ] && [ -d "$PROJECT_DIR/.claude" ]; then
    _OUTSIDE_OK="$PROJECT_DIR/.claude"
fi

echo "📦 Installing adapters ($PRESET preset)..."
echo ""

# Install Claude Code Commands (selective per preset)
echo "→ Claude Code Commands (.claude/commands/prp-core/)"
# SAFETY: if prp-core is a directory symlink (from older install versions),
# remove the symlink itself — NOT its contents. A directory symlink makes
# rm/write operations reach the SOURCE files in prp-framework, causing
# cross-repo corruption. Per-file symlinks are safe; directory symlinks are not.
# Ref: agent-devops incident 2026-06-14 — circular symlinks + source deletion.
if [ -L "$PROJECT_DIR/.claude/commands/prp-core" ]; then
    echo -e "${YELLOW}  ⚠️  Replacing directory symlink with per-file symlinks (safety fix)${NC}"
    _remove_path "$PROJECT_DIR/.claude/commands/prp-core" "Claude Code Commands not installed" || true
fi
CORE_LIST=$CORE_CMDS
_ensure_dir "$PROJECT_DIR/.claude/commands/prp-core" "Claude Code Commands not installed" || CORE_LIST=""
CORE_COUNT=0
for cmd in $CORE_LIST; do
    source_file="$FRAMEWORK_DIR/adapters/claude-code/${cmd}.md"
    target_file="$PROJECT_DIR/.claude/commands/prp-core/${cmd}.md"
    if [ -f "$source_file" ]; then
        # Skip if already correct symlink
        if [ -L "$target_file" ] && [ "$(readlink "$target_file")" = "$source_file" ]; then
            CORE_COUNT=$((CORE_COUNT + 1))
            continue
        fi
        _remove_path "$target_file" "${cmd}.md not installed" || continue
        _rc=0
        _place "$source_file" "$target_file" "${cmd}.md" file || _rc=$?
        _note "$_rc"
        [ "$_rc" -ne 2 ] || continue
        CORE_COUNT=$((CORE_COUNT + 1))
    fi
done
# Remove commands not in current preset (clean downgrade)
# SAFETY: only remove if prp-core is a real directory (not a symlink to source)
if [ -d "$PROJECT_DIR/.claude/commands/prp-core" ] && [ ! -L "$PROJECT_DIR/.claude/commands/prp-core" ]; then
    for existing in "$PROJECT_DIR/.claude/commands/prp-core"/prp-*.md; do
        [ -e "$existing" ] || continue
        cmd_name=$(basename "$existing" .md)
        if ! echo "$CORE_CMDS" | grep -qw "$cmd_name"; then
            _remove_path "$existing" "stale $cmd_name not removed" || true
        fi
    done
fi
if [ -n "$CORE_LIST" ]; then
    echo -e "${GREEN}  ✅ Installed $CORE_COUNT core commands ($PRESET)${NC}"
fi

# Remove the command namespaces dropped in v4.0.0 (#457), for every preset. An earlier symlink
# install leaves a dangling link here, so test -L as well as -e.
for _ns in prp-mkt prp-bot; do
    _old="$PROJECT_DIR/.claude/commands/$_ns"
    if [ -e "$_old" ] || [ -L "$_old" ]; then
        if _remove_path "$_old" "stale $_ns not removed" dir; then
            echo -e "${YELLOW}  ⏭ Removed $_ns (removed in v4.0.0)${NC}"
        fi
    fi
done

# Install Claude Code Agents (per-file install to preserve custom agents)
echo "→ Claude Code Agents (.claude/agents/)"
# Where a linked .claude/agents points, read now: the delivery below replaces the link with a real
# directory, and the cut-agent cleanup below must still know that it was one.
_AGENTS_LINK_DIR=""
if [ -L "$PROJECT_DIR/.claude/agents" ]; then
    _AGENTS_LINK_DIR=$(cd -P -- "$PROJECT_DIR/.claude/agents" 2>/dev/null && pwd -P) || _AGENTS_LINK_DIR=""
fi
if _ensure_dir "$PROJECT_DIR/.claude/agents" "Claude Code Agents not installed" allow-link-dir; then
    _deliver install_files_into_dir "$FRAMEWORK_DIR/adapters/claude-code-agents" "$PROJECT_DIR/.claude/agents" "Claude Code Agents"
fi

# Install Claude Code Skills
echo "→ Claude Code Skills (.claude/skills/)"
_dir_ok=true
_ensure_dir "$PROJECT_DIR/.claude/skills" "Claude Code Skills not installed" || _dir_ok=false
for skill_dir in "$FRAMEWORK_DIR/adapters/claude-code-skills"/*; do
    $_dir_ok || break
    if [ -d "$skill_dir" ]; then
        skill_name=$(basename "$skill_dir")
        # Skip prp-core-runner if already installed globally (avoid double-skill)
        if [ "$skill_name" = "prp-core-runner" ] && [ -d "$HOME/.claude/skills/prp-core-runner" ]; then
            echo -e "${GREEN}  ✅ Skipping prp-core-runner — already installed globally.${NC}"
            continue
        fi
        _deliver install_directory "$skill_dir" "$PROJECT_DIR/.claude/skills/$skill_name" "Claude Code Skill: $skill_name"
    fi
done

# Remove the retired prp-ralph artefacts from an earlier install (prp-framework#209).
# Only these exact paths are touched; every other hook, settings key and file is left as is.
# Each action is logged; a failure is a ledger entry (never silent).
# Order matters: the .claude/settings.local.json Stop entry is handled FIRST. The retired hook
# script is deleted only when no entry in .claude/settings.local.json or .claude/settings.json still
# names it (Step 1b). If an entry could not be removed the script is KEPT, so it never dangles.
echo "→ Removing retired prp-ralph artefacts"
_RALPH_HOOK_REL=".claude/hooks/prp-ralph-stop.sh"
_RALPH_HOOK="$PROJECT_DIR/$_RALPH_HOOK_REL"
SETTINGS_FILE="$PROJECT_DIR/.claude/settings.local.json"
_ralph_found=false    # a retired artefact was present
_ralph_removed=false  # at least one was removed
_ralph_failed=false   # a retired artefact was present and is still there because of a failure
_hook_present=false
if [ -e "$_RALPH_HOOK" ] || [ -L "$_RALPH_HOOK" ]; then _hook_present=true; fi

# Step 1: settings.local.json. _ref = grep status: 0 names the hook, 1 does not, 2 unreadable.
_ref=1
_settings_ok=true     # false: the Stop entry could not be removed, so the hook script stays
_settings_why=""
if [ -f "$SETTINGS_FILE" ]; then
    if grep -qF -- "$_RALPH_HOOK_REL" "$SETTINGS_FILE" 2>/dev/null; then _ref=0; else _ref=$?; fi
fi
if [ -L "$SETTINGS_FILE" ]; then
    # A link (live or dangling) is never written through or replaced
    if [ "$_ref" -ne 1 ]; then _settings_ok=false; _settings_why=$(_path_state "$SETTINGS_FILE"); fi
elif [ "$_ref" -eq 2 ]; then
    _settings_ok=false; _settings_why="$(_path_state "$SETTINGS_FILE") (not readable: cannot tell whether it names the retired hook)"
elif [ "$_ref" -eq 0 ]; then
    if ! command -v jq &>/dev/null; then
        echo -e "${YELLOW}  ⚠️  jq not found — remove the ${_RALPH_HOOK_REL} Stop hook from .claude/settings.local.json by hand${NC}" >&2
        _settings_ok=false; _settings_why="$(_path_state "$SETTINGS_FILE") (jq not found)"
    else
        _jq_ok=true
        _has=$(jq -r --arg cmd "$_RALPH_HOOK_REL" '
            if type == "object" and (.hooks | type) == "object" and (.hooks.Stop | type) == "array"
               and any(.hooks.Stop[]; type == "object" and (.hooks | type) == "array"
                       and any(.hooks[]; type == "object" and .command == $cmd))
            then "yes" else "no" end
        ' "$SETTINGS_FILE" 2>&1) || _jq_ok=false
        if ! $_jq_ok; then
            _settings_ok=false; _settings_why="$(_path_state "$SETTINGS_FILE") (not valid JSON: ${_has})"
        elif [ "$_has" = "yes" ]; then
            # Only containers this filter itself empties are dropped; a pre-existing empty one stays.
            _merged=$(jq --arg cmd "$_RALPH_HOOK_REL" '
                .hooks.Stop |= [ .[]
                    | if type == "object" and (.hooks | type) == "array"
                         and any(.hooks[]; type == "object" and .command == $cmd)
                      then (.hooks |= map(select((type == "object" and .command == $cmd) | not)))
                           | select((.hooks | length) > 0)
                      else . end ]
                | if (.hooks.Stop | length) == 0 then del(.hooks.Stop) else . end
                | if (.hooks | length) == 0 then del(.hooks) else . end
            ' "$SETTINGS_FILE" 2>&1) || _jq_ok=false
            jq -e 'type == "object"' >/dev/null 2>&1 <<<"$_merged" || _jq_ok=false
            if ! $_jq_ok; then
                _settings_ok=false; _settings_why="$(_path_state "$SETTINGS_FILE") (jq: ${_merged})"
            elif _write_file "$SETTINGS_FILE" "ralph stop hook removal" <<<"$_merged"; then
                echo -e "${YELLOW}  🧹 Removed ralph Stop hook entry from .claude/settings.local.json${NC}"
                _ralph_found=true; _ralph_removed=true
            else
                _settings_ok=false; _settings_why="write failed (see above)"
            fi
        else
            : # names the path, but no Stop entry has exactly that command: not ours to edit; Step 1b reports it
        fi
    fi
fi
if ! $_settings_ok; then
    _ralph_found=true; _ralph_failed=true
    if $_hook_present; then
        _ledger_add "$SETTINGS_FILE" "$_settings_why" "ralph stop hook entry not removed; retired hook ${_RALPH_HOOK_REL} kept"
    else
        _ledger_add "$SETTINGS_FILE" "$_settings_why" "ralph stop hook entry not removed"
    fi
fi

# Step 1b (#391): read .claude/settings.local.json (after the write above) and .claude/settings.json
# (never written) for any remaining mention of the hook's file name, in any case, in any string
# value or object key (jq decodes \u escapes), or, if jq cannot parse the file, as raw text or any
# \u escape. Each one is printed on stderr and keeps the hook script (Step 2). Warn only: nothing
# here is a ledger entry, so the exit status is unchanged. Known limitation: when jq fails on a
# file (invalid JSON, a later document of a multi-document file, or a jq without paths(f)) the
# forms it had already printed are dropped and the file is reported as "not valid JSON".
_RALPH_NAME="prp-ralph-stop.sh"
_ralph_left=""
for _sf in "$SETTINGS_FILE" "$PROJECT_DIR/.claude/settings.json"; do
    [ "$_sf" = "$SETTINGS_FILE" ] && ! $_settings_ok && continue   # Step 1 already kept the script and said why
    [ -f "$_sf" ] || continue                                        # absent, a directory or a dangling link
    _rel=${_sf#"$PROJECT_DIR"/}
    _g=0; grep -qiF -- "$_RALPH_NAME" "$_sf" 2>/dev/null || _g=$?
    if [ "$_g" -ge 2 ]; then
        _ralph_left+="${_rel}: not readable — cannot tell whether it names ${_RALPH_NAME}"$'\n'; continue
    fi
    _forms=""; _why=""
    if ! command -v jq &>/dev/null; then
        _why="jq not found"
    elif ! _forms=$(jq -r --arg n "$_RALPH_NAME" '
            (paths, []) as $p | getpath($p) as $v
            | if ($v | type) == "string" and ($v | ascii_downcase | contains($n)) then "\($p | tojson) = \($v | @json)"
              elif ($p[-1] | type) == "string" and ($p[-1] | ascii_downcase | contains($n)) then "\($p | tojson) (key)"
              else empty end' "$_sf" 2>/dev/null); then
        _forms=""; _why="not valid JSON"
    fi
    if [ -n "$_forms" ]; then
        _n=0
        while IFS= read -r _l; do
            _n=$((_n + 1)); [ "$_n" -le 20 ] && _ralph_left+="${_rel}: ${_l}"$'\n'
        done <<<"$_forms"
        [ "$_n" -le 20 ] || _ralph_left+="${_rel}: and $((_n - 20)) more"$'\n'
    elif [ "$_g" -eq 0 ]; then
        _ralph_left+="${_rel}: names ${_RALPH_NAME} (${_why:-outside any string value}; entry form not parsed)"$'\n'
    elif [ -n "$_why" ] && grep -qF -- '\u' "$_sf" 2>/dev/null; then   # unparseable: a \uXXXX escape may spell the name
        _ralph_left+="${_rel}: cannot rule out an escaped mention of ${_RALPH_NAME} (${_why})"$'\n'
    fi
done
if [ -n "$_ralph_left" ]; then
    _ralph_found=true
    while IFS= read -r _l; do
        [ -n "$_l" ] && { printf '%b  ⚠️  still names %s: %s%b\n' "$YELLOW" "$_RALPH_NAME" "$_l" "$NC" >&2 || true; }
    done <<<"$_ralph_left"
fi

# Step 2: the retired hook script, only when no settings entry still points at it
if $_hook_present; then
    _ralph_found=true
    if ! $_settings_ok; then
        echo -e "${YELLOW}  ⚠️  Kept ${_RALPH_HOOK_REL}: its settings.local.json Stop entry could not be removed${NC}" >&2
    elif [ -n "$_ralph_left" ]; then
        # found and not removed, so the summary line below is true; with no script there is no such line
        _ralph_failed=true
        echo -e "${YELLOW}  ⚠️  Kept ${_RALPH_HOOK_REL}: a settings file above still names it or could not be read — fix that file by hand, then re-run${NC}" >&2 || true
    elif ! _contained "$_RALPH_HOOK"; then
        # e.g. .claude/hooks is a link to a shared directory outside the project (accepted by earlier installs)
        echo -e "${YELLOW}  ⚠️  skipped: .claude/hooks resolves outside the project (shared dir) — retired ralph hook not removed${NC}" >&2
    elif _remove_path "$_RALPH_HOOK" "retired ralph artefact not removed" dir; then
        echo -e "${YELLOW}  🧹 Removed retired ralph artefact: ${_RALPH_HOOK_REL}${NC}"
        _ralph_removed=true
    else
        _ralph_failed=true
    fi
fi
if ! $_hook_present && [ -n "$_ralph_left" ]; then
    echo -e "${YELLOW}  ⚠️  ${_RALPH_HOOK_REL} is already gone: remove the settings entries above by hand${NC}" >&2 || true
fi

# Step 3: the old per-file link to the framework's hooks README, only that exact link
_rd="$PROJECT_DIR/.claude/hooks/README.md"
if [ -L "$_rd" ]; then
    _rt=$(readlink "$_rd")
    _rsrc="$FRAMEWORK_DIR/adapters/claude-code-hooks/README.md"
    _rreal=$(cd -P -- "$FRAMEWORK_DIR" 2>/dev/null && printf '%s' "$(pwd -P)/adapters/claude-code-hooks/README.md") || _rreal=$_rsrc
    if [ "$_rt" = "$_rsrc" ] || [ "$_rt" = "$_rreal" ]; then
        _ralph_found=true
        if ! _contained "$_rd"; then
            echo -e "${YELLOW}  ⚠️  skipped: .claude/hooks resolves outside the project (shared dir) — retired hooks README link not removed${NC}" >&2
        elif _remove_path "$_rd" "retired hooks README link not removed"; then
            echo -e "${YELLOW}  🧹 Removed retired ralph artefact: .claude/hooks/README.md${NC}"
            _ralph_removed=true
        else
            _ralph_failed=true
        fi
    fi
fi

# Step 4: the installed ralph command/skill files, by exact name
for _rp in \
    "$PROJECT_DIR/.claude/commands/prp-core/prp-ralph.md" \
    "$PROJECT_DIR/.claude/commands/prp-core/prp-ralph-cancel.md" \
    "$PROJECT_DIR/.codex/skills/prp-ralph" \
    "$PROJECT_DIR/.codex/skills/prp-ralph-cancel" \
    "$PROJECT_DIR/.thclaws/skills/prp-ralph" \
    "$PROJECT_DIR/.thclaws/skills/prp-ralph-cancel"; do
    if [ -e "$_rp" ] || [ -L "$_rp" ]; then
        _ralph_found=true
        if _remove_path "$_rp" "retired ralph artefact not removed" dir; then
            echo -e "${YELLOW}  🧹 Removed retired ralph artefact: ${_rp#"$PROJECT_DIR"/}${NC}"
            _ralph_removed=true
        else
            _ralph_failed=true
        fi
    fi
done
if $_ralph_failed; then
    echo -e "${YELLOW}  ⚠️  Retired ralph artefacts were found but not all removed (see above)${NC}" >&2 || true
elif ! $_ralph_found; then
    echo -e "${GREEN}  ✅ No retired ralph artefacts found${NC}"
fi

# Install Claude Code Plugin metadata
echo "→ Claude Code Plugin (.claude-plugin/)"
if _ensure_dir "$PROJECT_DIR/.claude-plugin" "Plugin metadata not installed"; then
    _deliver install_file "$FRAMEWORK_DIR/adapters/claude-code-plugin/marketplace.json" "$PROJECT_DIR/.claude-plugin/marketplace.json" "Plugin metadata"
fi

# _remove_old_target <path relative to the project> <reason> [dir]: remove one target an earlier
# install left behind, when it exists. A target whose parent is a symlink, or resolves into the
# framework's adapters, is kept and named: removing through it could delete files in the framework
# checkout. _remove_path refuses a parent that resolves outside the project.
_remove_old_target() {
    local rel=$1 reason=$2 p parent real adapters_real
    p="$PROJECT_DIR/$rel"
    if [ ! -e "$p" ] && [ ! -L "$p" ]; then return 0; fi
    adapters_real=$(cd -P -- "$FRAMEWORK_DIR/adapters" 2>/dev/null && pwd -P) || adapters_real="$FRAMEWORK_DIR/adapters"
    parent=$(dirname -- "$p")
    real=$(cd -P -- "$parent" 2>/dev/null && pwd -P) || real=""
    if [ -L "$parent" ] || [[ "$real/" == "$adapters_real"/* ]]; then
        printf '%b  ⚠️  Kept %s: its parent directory is a link — remove it by hand (%s)%b\n' "$YELLOW" "$rel" "$reason" "$NC" >&2
        return 0
    fi
    if _remove_path "$p" "stale $rel not removed" "${3:-}"; then
        echo -e "${YELLOW}  ⏭ Removed $rel ($reason)${NC}"
    fi
}

# PRP_CODEX_TIMEOUT sets the plugin check's timeout in seconds (default: 10).
_codex_has_prp_plugin() {
    command -v codex >/dev/null 2>&1 || return 1
    local limit=${PRP_CODEX_TIMEOUT:-10} tmp pid ticks=0 elapsed=0 grace rc=0 matched=1
    local warning="" fallback="Installing shared skills into .agents/skills; Codex will list each skill twice if its prp-core plugin is installed."
    limit=${limit#"${limit%%[!0]*}"}
    [[ $limit =~ ^[1-9][0-9]*$ ]] || limit=10

    if ! tmp=$(mktemp "${TMPDIR:-/tmp}/prp-codex.XXXXXXXX" 2>/dev/null); then # fs-ok: private temp file outside the project
        printf '%b  ⚠️  Codex plugin check could not create a temporary file. %s%b\n' "$YELLOW" "$fallback" "$NC" >&2
        return 1
    fi

    # Poll a PID, not a pipe: a surviving descendant may still hold stdout open.
    # Discard Bash's asynchronous job messages as well as Codex's stderr.
    {
        codex plugin list -m prp-marketplace </dev/null >"$tmp" 2>/dev/null & # fs-ok: our own temp file
        pid=$!
        while kill -0 "$pid"; do
            if [[ $elapsed == "$limit" ]]; then
                kill -TERM "$pid" || true
                for ((grace = 0; grace < 5; grace++)); do
                    kill -0 "$pid" || break
                    sleep 0.2
                done
                if kill -0 "$pid"; then kill -KILL "$pid" || true; fi
                warning="timed out after ${limit}s"
                break
            fi
            sleep 0.2
            if ((++ticks == 5)); then ticks=0; elapsed=$((elapsed + 1)); fi
        done
        wait "$pid" || rc=$?
    } 2>/dev/null

    if [ -z "$warning" ]; then
        if [ "$rc" -ne 0 ]; then
            warning="exited with code $rc"
        elif grep -Eq '^[[:space:]]*prp-core@prp-marketplace[[:space:]]+installed' "$tmp"; then
            matched=0
        fi
    fi
    rm -f -- "$tmp" # fs-ok: our own temp file outside the project
    if [ -n "$warning" ]; then
        printf '%b  ⚠️  Codex plugin check %s. %s%b\n' "$YELLOW" "$warning" "$fallback" "$NC" >&2
    fi
    return "$matched"
}

# Install the shared skill set (Codex + Antigravity) into .agents/skills/
# Skip if the Codex prp-core plugin is already installed — avoids duplicate skills
# (agent-devops#237). PRP_AGENTS_SKILLS=1 installs them anyway: Antigravity does not read
# Codex plugins. .agents/plugins/ belongs to the Codex plugin package: never touched here.
_codex_plugin_installed=false
if [ -d "$HOME/.codex/plugins/cache/prp-marketplace/prp-core" ]; then
    _codex_plugin_installed=true
elif _codex_has_prp_plugin; then
    _codex_plugin_installed=true
fi

if $_codex_plugin_installed && [ "${PRP_AGENTS_SKILLS:-}" != "1" ]; then
    echo "→ Codex + Antigravity (.agents/skills/) — skipped: Codex prp-core plugin already installed (set PRP_AGENTS_SKILLS=1 to install them for Antigravity as well; Codex will then list each skill twice)"
    # Clean up per-project skills left by previous installs: exact framework names only
    for skill_dir in "$FRAMEWORK_DIR/adapters/codex"/prp-*; do
        [ -d "$skill_dir" ] || continue
        _remove_old_target ".agents/skills/$(basename "$skill_dir")" "now via plugin" dir
    done
else
    echo "→ Codex + Antigravity (.agents/skills/)"
    _dir_ok=true
    _ensure_dir "$PROJECT_DIR/.agents/skills" "shared skills not installed" || _dir_ok=false
    for skill_dir in "$FRAMEWORK_DIR/adapters/codex"/prp-*; do
        $_dir_ok || break
        if [ -d "$skill_dir" ]; then
            skill_name=$(basename "$skill_dir")
            _deliver install_directory "$skill_dir" "$PROJECT_DIR/.agents/skills/$skill_name" "Skill: $skill_name"
        fi
    done
fi

# Install OpenCode
echo "→ OpenCode (.opencode/commands/prp/)"
if _ensure_dir "$PROJECT_DIR/.opencode/commands" "OpenCode not installed"; then
    _deliver install_directory "$FRAMEWORK_DIR/adapters/opencode" "$PROJECT_DIR/.opencode/commands/prp" "OpenCode"
fi

# Install Gemini
echo "→ Gemini (.gemini/commands/prp/)"
if _ensure_dir "$PROJECT_DIR/.gemini/commands" "Gemini not installed"; then
    _deliver install_directory "$FRAMEWORK_DIR/adapters/gemini" "$PROJECT_DIR/.gemini/commands/prp" "Gemini"
fi

# Install thClaws (directory structure, same as codex)
echo "→ thClaws (.thclaws/skills/)"
_dir_ok=true
_ensure_dir "$PROJECT_DIR/.thclaws/skills" "thClaws skills not installed" || _dir_ok=false
for skill_dir in "$FRAMEWORK_DIR/adapters/thclaws"/prp-*; do
    $_dir_ok || break
    if [ -d "$skill_dir" ]; then
        skill_name=$(basename "$skill_dir")
        _deliver install_directory "$skill_dir" "$PROJECT_DIR/.thclaws/skills/$skill_name" "thClaws: $skill_name"
    fi
done

# Remove the per-tool targets of the commands dropped in v4.0.0 (#457). Only these exact names
# are touched. A target whose parent is a symlink, or resolves into the framework's adapters,
# is kept and named: removing through it could delete files in the framework checkout.
_remove_v4_commands() {
    local n rel p parent real adapters_real kind
    adapters_real=$(cd -P -- "$FRAMEWORK_DIR/adapters" 2>/dev/null && pwd -P) || adapters_real="$FRAMEWORK_DIR/adapters"
    for n in landing demo pitch competitor intent flow prompt-eng voice-ux integration; do
        for rel in ".codex/skills/prp-$n" ".thclaws/skills/prp-$n" ".opencode/commands/prp/$n.md" \
            ".gemini/commands/prp/$n.toml" ".agents/workflows/prp/prp-$n.md"; do
            p="$PROJECT_DIR/$rel"
            if [ ! -e "$p" ] && [ ! -L "$p" ]; then continue; fi
            parent=$(dirname -- "$p")
            real=$(cd -P -- "$parent" 2>/dev/null && pwd -P) || real=""
            if [ -L "$parent" ] || [[ "$real/" == "$adapters_real"/* ]]; then
                printf '%b  ⚠️  Kept %s: its parent directory is a link — remove it by hand (command removed in v4.0.0)%b\n' "$YELLOW" "$rel" "$NC" >&2
                continue
            fi
            # Only a skill target is a directory; the command targets are single files.
            kind=""
            case $rel in */skills/*) kind=dir ;; esac
            if _remove_path "$p" "stale $rel not removed" "$kind"; then
                echo -e "${YELLOW}  ⏭ Removed $rel (removed in v4.0.0)${NC}"
            fi
        done
    done
}
_remove_v4_commands

# v4.0.0 moved the Codex and Antigravity skills to .agents/skills/: remove the framework's own
# names (only those) from the two old targets. The user's other files stay, and so do
# .codex/skills and .agents/workflows themselves.
_remove_v4_layout() {
    local moved="moved to .agents/skills in v4.0.0" prp="$PROJECT_DIR/.agents/workflows/prp"
    local skill_dir n err=""
    # A v3 link install: .agents/workflows/prp is itself a link to the removed adapter. Remove the
    # link only, and before the per-name pass, which would otherwise report every name under it.
    if [ -L "$prp" ]; then
        if _remove_path "$prp" "stale .agents/workflows/prp link not removed"; then
            echo -e "${YELLOW}  ⏭ Removed .agents/workflows/prp ($moved)${NC}"
        fi
    fi
    for skill_dir in "$FRAMEWORK_DIR/adapters/codex"/prp-*; do
        [ -d "$skill_dir" ] || continue
        n=$(basename "$skill_dir")
        # .codex/skills can be the same directory as .agents/skills through a link: removing
        # there would delete what was just installed.
        # The old Codex copy goes only once its replacement is in place (the new skill file, or
        # the Codex plugin): a failed install must not leave Codex without the skill.
        if ! [ "$PROJECT_DIR/.codex/skills" -ef "$PROJECT_DIR/.agents/skills" ] &&
            { [ -e "$PROJECT_DIR/.agents/skills/$n/SKILL.md" ] ||
                { $_codex_plugin_installed && [ "${PRP_AGENTS_SKILLS:-}" != "1" ]; }; }; then
            _remove_old_target ".codex/skills/$n" "$moved" dir
        fi
        if [ ! -L "$prp" ]; then
            _remove_old_target ".agents/workflows/prp/$n.md" "$moved"
        fi
    done
    # Drop the prp/ directory once empty; a user's own workflows keep it.
    if [ -d "$prp" ] && [ ! -L "$prp" ] && _contained "$prp" && [ -z "$(ls -A -- "$prp" 2>/dev/null)" ]; then
        err=$(rmdir -- "$prp" 2>&1) || _ledger_add "$prp" "still present${err:+ ($err)}" "empty directory not removed"
    fi
}
_remove_v4_layout

# v4.0.0 merged feature-review-agents into feature-review: remove the targets an earlier install
# left for the old name, by exact name only. A symlink install leaves dangling links here, and a
# copy install leaves the skill directories behind (no later step visits a name that is gone).
_remove_v4_merged_commands() {
    local merged="merged into feature-review in v4.0.0" rel
    _remove_old_target ".claude/commands/prp-core/prp-feature-review-agents.md" "$merged"
    for rel in ".agents/skills" ".codex/skills" ".thclaws/skills"; do
        _remove_old_target "$rel/prp-feature-review-agents" "$merged" dir
    done
    _remove_old_target ".opencode/commands/prp/feature-review-agents.md" "$merged"
    _remove_old_target ".gemini/commands/prp/feature-review-agents.toml" "$merged"
}
_remove_v4_merged_commands

# Remove the installed copies of the 15 business agents dropped from the framework. A name is not
# proof: an entry goes only when it is the framework's own delivery (a link to that file in the
# framework's agents directory, or a copy with the cksum of the last shipped version). Anything
# else is kept and named, and so is everything behind a linked .claude/agents.
_remove_cut_agents() {
    local why="agent removed in this release" name crc size rel p target sum c s _rest
    local src="$FRAMEWORK_DIR/adapters/claude-code-agents" src_real fw_real dir_real keep
    src_real=$(cd -P -- "$src" 2>/dev/null && pwd -P) || src_real=$src
    fw_real=$(cd -P -- "$FRAMEWORK_DIR" 2>/dev/null && pwd -P) || fw_real=$FRAMEWORK_DIR
    dir_real=$(cd -P -- "$PROJECT_DIR/.claude/agents" 2>/dev/null && pwd -P) || dir_real=""
    # name, then the cksum (crc, size) of the last shipped adapters/claude-code-agents/<name>.md
    while read -r name crc size; do
        rel=".claude/agents/$name.md"
        p="$PROJECT_DIR/$rel"
        if [ -n "$_AGENTS_LINK_DIR" ]; then
            if [ -e "$_AGENTS_LINK_DIR/$name.md" ] || [ -L "$_AGENTS_LINK_DIR/$name.md" ]; then
                printf '%b  ⚠️  Kept %s in %s: .claude/agents was a link — remove it by hand (%s)%b\n' "$YELLOW" "$name.md" "$_AGENTS_LINK_DIR" "$why" "$NC" >&2
            fi
            continue
        fi
        if [ ! -e "$p" ] && [ ! -L "$p" ]; then continue; fi
        keep=""
        if [[ "$dir_real/" == "$fw_real"/* ]]; then
            keep="its directory resolves inside the framework — remove it by hand"
        elif [ -L "$p" ]; then
            target=$(readlink "$p" 2>/dev/null) || target=""
            if [ "$target" != "$src/$name.md" ] && [ "$target" != "$src_real/$name.md" ]; then
                keep="not a link to the framework's agent — delete it by hand if unwanted"
            fi
        elif [ -f "$p" ]; then
            sum=$(cksum < "$p" 2>/dev/null) || sum=""
            read -r c s _rest <<<"$sum" || true
            if [ -z "$sum" ]; then
                keep="cannot read its checksum — delete it by hand if unwanted"
            elif [ "$c $s" != "$crc $size" ]; then
                keep="edited copy kept — delete it by hand if unwanted"
            fi
        else
            keep="not a file — delete it by hand if unwanted"
        fi
        if [ -n "$keep" ]; then
            printf '%b  ⚠️  %s: %s%b\n' "$YELLOW" "$rel" "$keep" "$NC" >&2
            continue
        fi
        _remove_old_target "$rel" "$why"
    done <<'CUT_AGENTS'
automation-agent 3193397730 8848
business-context-agent 144192040 12460
case-study-agent 1680657234 9169
content-marketing-agent 3684902517 8000
customer-discovery-agent 1397360673 7533
customer-success-agent 2865446261 11043
financial-agent 4229649114 9779
outreach-agent 3952085110 9251
partnership-agent 2464383085 11531
personal-brand-agent 2440886635 11377
positioning-strategy-agent 3915536792 9293
pricing-strategy-agent 2731366687 10161
proposal-agent 59270013 8741
sales-enablement-agent 3607780881 10675
seo-sem-agent 951796182 9266
CUT_AGENTS
}
_remove_cut_agents

# Install Generic (single file)
# Exception: soul-orchestra-generated agent homes own root AGENTS.md
# (parallel to auto-generated CLAUDE.md — same identity content for codex).
# Detect via the HTML-comment header emitted at the top of every generated
# CLAUDE.md. Anchoring the marker to `<!--` dramatically reduces false
# positives (hand-written project CLAUDE.md that mentions the generator by
# name in prose won't trigger). Skipping here prevents prp-install-all from
# overwriting the agent's identity-AGENTS.md on every run.
#
# Fail-safe design: grep exit 2 (permission denied / I/O error / stale
# filesystem) is treated identically to exit 0 (match) — we skip the
# install rather than risk silently overwriting a CLAUDE.md-marked identity
# file that we just couldn't read. An install-not-done is recoverable with
# a re-run; an overwrite is destructive without git history.
SOUL_ORCHESTRA_MARKER="<!-- Generated by soul-orchestra generate-claude-md.py"
_skip_agents_md=false
if [ -f "$PROJECT_DIR/CLAUDE.md" ]; then
    grep -qF "$SOUL_ORCHESTRA_MARKER" "$PROJECT_DIR/CLAUDE.md" && _grep_exit=0 || _grep_exit=$?
    if [ "$_grep_exit" -eq 0 ]; then
        _skip_agents_md=true
    elif [ "$_grep_exit" -eq 2 ]; then
        echo -e "${YELLOW}  ⚠️  Cannot read $PROJECT_DIR/CLAUDE.md (grep exit 2) — skipping AGENTS.md install to avoid overwriting a possible soul-orchestra agent identity file.${NC}" >&2
        _skip_agents_md=true
    fi
    # exit 1 (no match) → _skip_agents_md stays false → install proceeds
fi
# Codex-only agent homes (targets: [codex]) have NO generated CLAUDE.md, so the
# CLAUDE.md marker above misses them and install_file would replace their
# committed AGENTS.md with a symlink to the shared adapter; a later generator
# deploy then wrote THROUGH that symlink into the shared file (agent-devops#1337).
# Also skip when AGENTS.md is a REGULAR file (not a symlink) carrying the
# generate-agents-md.py marker. Same fail-safe: grep exit 2 => skip.
AGENTS_MD_MARKER="<!-- Generated by soul-orchestra generate-agents-md.py"
_skip_reason="CLAUDE.md marker"
if ! $_skip_agents_md && [ -f "$PROJECT_DIR/AGENTS.md" ] && [ ! -L "$PROJECT_DIR/AGENTS.md" ]; then
    grep -qF "$AGENTS_MD_MARKER" "$PROJECT_DIR/AGENTS.md" && _ag_exit=0 || _ag_exit=$?
    if [ "$_ag_exit" -eq 0 ] || [ "$_ag_exit" -eq 2 ]; then
        _skip_agents_md=true
        _skip_reason="AGENTS.md marker"
    fi
fi
if $_skip_agents_md; then
    echo "→ Generic (AGENTS.md) — skipped: soul-orchestra agent home (owns root AGENTS.md, $_skip_reason)"
else
    echo "→ Generic (AGENTS.md)"
    _deliver install_file "$FRAMEWORK_DIR/adapters/generic/AGENTS.md" "$PROJECT_DIR/AGENTS.md" "AGENTS.md"
fi

# Install gen-ai-context.sh (PROJECT.md validator/updater)
echo "→ AI Context Generator (scripts/gen-ai-context.sh)"
if _ensure_dir "$PROJECT_DIR/scripts" "gen-ai-context.sh not installed"; then
    _deliver install_file "$FRAMEWORK_DIR/scripts/gen-ai-context.sh" "$PROJECT_DIR/scripts/gen-ai-context.sh" "AI Context Generator"
    if [ -e "$PROJECT_DIR/scripts/gen-ai-context.sh" ] && ! chmod +x "$PROJECT_DIR/scripts/gen-ai-context.sh" 2>/dev/null; then
        echo -e "${YELLOW}  ⚠️  Could not set executable permission on gen-ai-context.sh${NC}"
    fi
fi

echo ""
echo "📁 Creating runtime artifact directories..."
_n0=$LEDGER_N
for _d in prds/drafts designs plans/completed reports reviews debug issues/completed; do
    _ensure_dir "$PROJECT_DIR/.prp-output/$_d" ".prp-output/$_d not created" || true
done
if [ "$LEDGER_N" -eq "$_n0" ]; then
    echo -e "${GREEN}  ✅ Created .prp-output/ structure${NC}"
fi

# Install helper scripts (prp-validate, prp-diff, prp-state)
echo ""
echo "🔧 Installing helper scripts..."
_n0=$LEDGER_N
PRP_PATH="$PROJECT_DIR/.prp"
PRP_LINK_TARGET=$(readlink -f "$PRP_PATH" 2>/dev/null || true)
if [ "$PRP_LINK_TARGET" = "$(readlink -f "$FRAMEWORK_DIR")" ]; then
    echo -e "${GREEN}  ✅ .prp is a symlink to framework — helper scripts already accessible${NC}"
elif [ -L "$PRP_PATH" ] && [ ! -e "$PRP_PATH" ]; then
    # Dangling .prp: repoint in place (never copy the framework), naming the old target
    _dead=$(readlink "$PRP_PATH")
    _rc=0
    _place "$FRAMEWORK_DIR" "$PRP_PATH" "helper scripts (.prp)" link || _rc=$?
    if [ "$_rc" -eq 0 ]; then
        printf '  ✅ Repointed dangling .prp (dead target: %s) → %s\n' "$_dead" "$FRAMEWORK_DIR"
    fi
else
    if [ -L "$PRP_PATH" ] && [ -d "$PRP_PATH" ]; then
        printf '  ⚠️  .prp points to %s, not %s — helper scripts installed there\n' "$PRP_LINK_TARGET" "$FRAMEWORK_DIR" >&2
    fi
    if _ensure_dir "$PRP_PATH" "helper scripts not installed" allow-link-dir &&
        _ensure_dir "$PRP_PATH/scripts" "helper scripts not installed"; then
        for script in prp-validate.sh prp-diff.sh prp-state.sh; do
            _src="$FRAMEWORK_DIR/scripts/$script"
            _dst="$PRP_PATH/scripts/$script"
            [ -f "$_src" ] || continue
            if [ -L "$_dst" ] && [ "$(readlink "$_dst")" = "$_src" ]; then continue; fi
            _remove_path "$_dst" ".prp/scripts/$script not installed" || continue
            _rc=0
            _place "$_src" "$_dst" ".prp/scripts/$script" file || _rc=$?
            if [ "$_rc" -eq 1 ] && ! chmod +x "$_dst" 2>/dev/null; then
                echo -e "${YELLOW}  ⚠️  Could not set executable permission on .prp/scripts/$script${NC}"
            fi
        done
    fi
    if [ "$LEDGER_N" -eq "$_n0" ]; then
        echo -e "${GREEN}  ✅ Installed helper scripts to .prp/scripts/${NC}"
    fi
fi

# Configure ignore rules with one append (a git-tracked .gitignore is never edited: its rules go to the
# repo-local exclude, agent-devops#1521), preserving existing bytes, mode and inode.
# Refuse symlinks and non-regular files without reading them. An unsuccessful
# append rolls back to the original byte count or reports the recovery offset.
# None of these failures aborts the rest of installation (PR #253, Invariant B).
echo ""
echo "📝 Configuring .gitignore..."
GITIGNORE_FILE="$PROJECT_DIR/.gitignore"
_GITIGNORE_WARN=""
_gitignore_fail() {
    _GITIGNORE_WARN="${_GITIGNORE_WARN:+$_GITIGNORE_WARN; }$1"
    _ledger_add "$GITIGNORE_FILE" "$(_path_state "$GITIGNORE_FILE")" ".gitignore PRP rules not added"
    printf '%b%s%b\n' "$YELLOW" "  ⚠️  .gitignore not updated: $1" "$NC" >&2
}
# Where the rules are written. A tracked .gitignore is never edited (agent-devops#1521):
# its rules go to the repo-local exclude instead.
_GI_TARGET="$GITIGNORE_FILE"
_gi_size() { wc -c < "$_GI_TARGET"; }
_gi_append() {
    local LC_ALL=C before=0 after expected
    if [ -f "$_GI_TARGET" ]; then
        before=$(_gi_size) || { _gitignore_fail "cannot measure $_GI_TARGET before appending"; return 1; }
    fi
    expected=$((before + ${#1}))
    # Turn a file-size signal into a write error without changing the installer's traps.
    # the one .gitignore append: leaf checked above, size verified after, rolled back below
    if (trap '' XFSZ; printf '%s' "$1" >> "$_GI_TARGET") 2>/dev/null && # fs-ok: the .gitignore append with rollback
        after=$(_gi_size) && [ "$after" -eq "$expected" ]; then
        return 0
    fi
    if { [ ! -e "$_GI_TARGET" ] && [ "$before" -eq 0 ]; } ||
        { after=$(_gi_size) && [ "$after" -eq "$before" ]; } ||
        { truncate -s "$before" -- "$_GI_TARGET" 2>/dev/null && after=$(_gi_size) && [ "$after" -eq "$before" ]; } || # fs-ok: rollback to the original byte count
        { perl -e 'truncate($ARGV[0], $ARGV[1]) or exit 1' -- "$_GI_TARGET" "$before" 2>/dev/null &&
            after=$(_gi_size) && [ "$after" -eq "$before" ]; }; then
        _gitignore_fail "could not append the PRP rules to $_GI_TARGET — original bytes preserved"
    else
        _gitignore_fail "could not append the PRP rules to $_GI_TARGET and could not roll back — partial block starts at byte offset $((before))"
    fi
    return 1
}

_gi_block=''
_gi_flags=''
_gi_migrating=false
_gi_tracked=false
_gi_v1_tracked=false
_gi_sentinels=''
_gi_unresolved=false
_gi_pfx=''
EXCLUDE_FILE=""

# _gi_scan <file>: print the PRP rule flags found in one file (2 = v2, 1 = v1, 3 = complete
# v3 scratch block, ! = truncated scratch block, p = local clone rule)
_gi_scan() {
    awk '
        /# PRP artifacts/ { v2 = 1 }
        /# PRP Framework/ { v1 = 1 }
        $0 == "# PRP review scratch (v3)" { scratch = 1; complete = 0 }
        scratch && $0 == ".prp-output/reviews/pr-*-rounds.err" { complete = 1 }
        $0 == ".prp/" { local_clone = 1 }
        END {
            printf "%s%s%s", (v2 ? "2" : v1 ? "1" : ""),
                (scratch ? (complete ? "3" : "!") : ""), (local_clone ? "p" : "")
        }
    ' "$1"
}

# Is PROJECT_DIR inside a git work tree? Decided without trusting a failing git call: walk up
# from PROJECT_DIR to / looking for a .git entry (dir, file or symlink); GIT_DIR / GIT_WORK_TREE
# set also means "in a repo". rev-parse exit 128 means "not a repo" AND "a repo git cannot read"
# (corrupt HEAD, dubious ownership), so its status alone never decides (agent-devops#1521).
#   walk found a repo + rev-parse ok            -> normal tracked/untracked path
#   walk found a repo + rev-parse failed        -> unresolved: nothing is written
#   walk found nothing + rev-parse failed       -> not a git dir (the old behaviour)
#   walk found nothing + rev-parse ok (GIT_DIR) -> trust git
_gi_unres_msg=""
_gi_walk=false
# _gi_git <var> <git args...>: run git in $_gi_dir, stdout into <var>. On failure the first line of
# git's own stderr line 1 is left in _gi_err, taken from that one run (git is never run twice).
_gi_err=""
_gi_git() {
    local _gi_v=$1 _gi_o _gi_r=0 _gi_ef
    shift
    _gi_err=""
    if _gi_ef=$(mktemp "${TMPDIR:-/tmp}/prp-gi-err.XXXXXX" 2>/dev/null); then
        _gi_o=$(git -C "$_gi_dir" "$@" 2>"$_gi_ef") || _gi_r=$?
        if [ "$_gi_r" -ne 0 ]; then
            IFS= read -r _gi_err < "$_gi_ef" || :
        fi
        rm -f -- "$_gi_ef"  # fs-ok: mktemp file in TMPDIR, outside the project
    else
        _gi_o=$(git -C "$_gi_dir" "$@" 2>/dev/null) || _gi_r=$?
        [ "$_gi_r" -eq 0 ] || _gi_err="(git stderr not captured: mktemp failed)"
    fi
    printf -v "$_gi_v" '%s' "$_gi_o"
    return "$_gi_r"
}
# Resolve PROJECT_DIR once to its physical path: the walk and every git -C use it, so a
# symlinked PROJECT_DIR cannot hide the real .git. A resolve failure goes to the ledger.
if ! _gi_dir=$(cd -P "$PROJECT_DIR" 2>/dev/null && pwd -P) || [ -z "$_gi_dir" ]; then
    _gi_dir="$PROJECT_DIR"
    _gi_unresolved=true
    _gi_unres_msg="cannot resolve the physical path of $PROJECT_DIR — $GITIGNORE_FILE left unchanged"
elif [ -n "${GIT_DIR:-}" ] || [ -n "${GIT_WORK_TREE:-}" ]; then
    _gi_walk=true
else
    _gi_d=$_gi_dir
    while :; do
        if [ -e "$_gi_d/.git" ] || [ -L "$_gi_d/.git" ]; then
            _gi_walk=true
            break
        fi
        _gi_parent=$(dirname "$_gi_d")
        [ "$_gi_parent" = "$_gi_d" ] && break
        _gi_d=$_gi_parent
    done
fi
_gi_rc=0
if $_gi_unresolved; then
    :
else
    _gi_git _gi_inside rev-parse --is-inside-work-tree || _gi_rc=$?
fi
if $_gi_unresolved; then
    :
elif [ "$_gi_rc" -eq 0 ] && [ "$_gi_inside" = true ]; then
    # Is the .gitignore tracked? Asked whether or not the file is on disk (a tracked file
    # deleted from the work tree is still tracked). A git failure is not "untracked".
    if _gi_git _gi_ls ls-files -- .gitignore; then
        if [ -n "$_gi_ls" ]; then
            _gi_tracked=true
        fi
    else
        _gi_unresolved=true
        _gi_unres_msg="cannot resolve the repo-local exclude — git cannot tell whether $GITIGNORE_FILE is tracked${_gi_err:+ (git: $_gi_err)}, so it was left unchanged"
    fi
elif $_gi_walk; then
    _gi_unresolved=true
    if [ "$_gi_rc" -eq 0 ]; then
        _gi_unres_msg="cannot resolve the repo for $PROJECT_DIR: git rev-parse reported not inside a work tree"
    else
        _gi_unres_msg="cannot resolve the repo for $PROJECT_DIR: git rev-parse exit $_gi_rc${_gi_err:+: $_gi_err}"
    fi
fi

if $_gi_unresolved; then
    _gitignore_fail "${_gi_unres_msg:-cannot resolve the repo-local exclude — git cannot tell whether $GITIGNORE_FILE is tracked, so it was left unchanged}"
elif $_gi_tracked; then
    # Resolve the exclude from the common git dir (shared by linked worktrees). --git-path
    # would resolve a symlinked exclude to its target and hide it from the leaf checks.
    # No --path-format (git < 2.31 echoes an unknown flag back with exit 0, a two-line answer): the
    # answer must be exactly one line; a relative one is resolved against the physical project dir.
    _gi_why=""
    _gi_rc=0
    _gi_git EXCLUDE_FILE rev-parse --git-common-dir || _gi_rc=$?
    if [ "$_gi_rc" -ne 0 ]; then
        _gi_why="git rev-parse --git-common-dir exit $_gi_rc${_gi_err:+: $_gi_err}"
        EXCLUDE_FILE=""
    elif [ -z "$EXCLUDE_FILE" ] || [[ $EXCLUDE_FILE == *$'\n'* ]]; then
        _gi_why="git rev-parse --git-common-dir did not print exactly one line"
        EXCLUDE_FILE=""
    elif [[ $EXCLUDE_FILE != /* ]]; then
        _gi_rel=$EXCLUDE_FILE
        EXCLUDE_FILE=$(cd -P -- "$_gi_dir" && CDPATH='' cd -P -- "./$_gi_rel" && pwd -P) ||
            _gi_why="cannot resolve $_gi_rel against $_gi_dir"
    fi
    EXCLUDE_FILE=${EXCLUDE_FILE:+${EXCLUDE_FILE%/}/info/exclude}
    # The rules are written from the repo root only: a slash pattern in the exclude is anchored
    # at the work-tree root, and no directory name may ever reach the exclude.
    _gi_rc=0
    _gi_pfx_why=""
    _gi_git _gi_pfx rev-parse --show-prefix || _gi_rc=$?
    [ "$_gi_rc" -eq 0 ] || _gi_pfx_why="git rev-parse --show-prefix exit $_gi_rc${_gi_err:+: $_gi_err}"
    if [ -z "$EXCLUDE_FILE" ]; then
        _gi_reasons="${_gi_why}${_gi_pfx_why:+${_gi_why:+; }$_gi_pfx_why}"
        _gitignore_fail "cannot resolve the repo-local exclude${_gi_reasons:+ ($_gi_reasons)} — tracked $GITIGNORE_FILE left unchanged"
    elif [ "$_gi_rc" -ne 0 ]; then
        _gitignore_fail "cannot resolve the repo-local exclude — $_gi_pfx_why, tracked $GITIGNORE_FILE left unchanged"
    elif [ -n "$_gi_pfx" ]; then
        _gi_rc=0
        _gi_git _gi_top rev-parse --show-toplevel || _gi_rc=$?
        [ "$_gi_rc" -eq 0 ] || _gi_top="the repo root (git rev-parse --show-toplevel exit $_gi_rc${_gi_err:+: $_gi_err})"
        _gitignore_fail "PRP rules for a tracked .gitignore are only written from the repo root — run install from $_gi_top; $GITIGNORE_FILE and the exclude left unchanged"
    else
        _GI_TARGET="$EXCLUDE_FILE"
    fi
fi

if [ -n "$_GITIGNORE_WARN" ]; then
    :
elif [ -L "$GITIGNORE_FILE" ]; then
    _gitignore_fail "$GITIGNORE_FILE is a symlink — no PRP rules checked or added"
elif $_gi_tracked && [ ! -e "$GITIGNORE_FILE" ]; then
    _gitignore_fail "tracked $GITIGNORE_FILE is missing from the work tree — restore it first; no PRP rules checked or added"
elif [ -e "$GITIGNORE_FILE" ]; then
    if [ ! -f "$GITIGNORE_FILE" ]; then
        _gitignore_fail "$GITIGNORE_FILE is not a regular file — no PRP rules checked or added"
    elif ! $_gi_tracked && { [ ! -r "$GITIGNORE_FILE" ] || [ ! -w "$GITIGNORE_FILE" ]; }; then
        _gitignore_fail "$GITIGNORE_FILE is not readable and writable — no PRP rules checked or added"
    elif $_gi_tracked && [ ! -r "$GITIGNORE_FILE" ]; then
        _gitignore_fail "$GITIGNORE_FILE is not readable — no PRP rules checked or added"
    elif ! _gi_flags=$(_gi_scan "$GITIGNORE_FILE"); then
        _gitignore_fail "cannot read $GITIGNORE_FILE — no PRP rules added"
    fi
elif [ ! -w "$PROJECT_DIR" ]; then
    _gitignore_fail "cannot create $GITIGNORE_FILE ($PROJECT_DIR is not writable)"
fi

# Tracked: the exclude is the write target. Same leaf checks; its flags join the tracked file's.
if [ -z "$_GITIGNORE_WARN" ] && $_gi_tracked; then
    _gi_xdir=$(dirname "$EXCLUDE_FILE")
    if [ -L "$_gi_xdir" ]; then
        _gitignore_fail "exclude directory $_gi_xdir is a symlink — no PRP rules checked or added"
    elif [ -e "$_gi_xdir" ] && [ ! -d "$_gi_xdir" ]; then
        _gitignore_fail "exclude directory $_gi_xdir is not a directory — no PRP rules checked or added"
    elif [ ! -d "$_gi_xdir" ] && ! mkdir -p "$_gi_xdir" 2>/dev/null; then # fs-ok: creates info/ in the git dir for the exclude
        _gitignore_fail "cannot create exclude directory $_gi_xdir — no PRP rules added"
    elif [ -L "$EXCLUDE_FILE" ]; then
        _gitignore_fail "exclude file $EXCLUDE_FILE is a symlink — no PRP rules checked or added"
    elif [ -e "$EXCLUDE_FILE" ] && [ ! -f "$EXCLUDE_FILE" ]; then
        _gitignore_fail "exclude file $EXCLUDE_FILE is not a regular file — no PRP rules checked or added"
    elif [ -e "$EXCLUDE_FILE" ] && { [ ! -r "$EXCLUDE_FILE" ] || [ ! -w "$EXCLUDE_FILE" ]; }; then
        _gitignore_fail "exclude file $EXCLUDE_FILE is not readable and writable — no PRP rules checked or added"
    elif [ ! -e "$EXCLUDE_FILE" ] && [ ! -w "$_gi_xdir" ]; then
        _gitignore_fail "cannot create exclude file $EXCLUDE_FILE — no PRP rules added"
    elif [ -e "$EXCLUDE_FILE" ]; then
        if ! _gi_xflags=$(_gi_scan "$EXCLUDE_FILE"); then
            _gitignore_fail "cannot read exclude file $EXCLUDE_FILE — no PRP rules added"
        else
            # Union of both files: v2 beats v1, ! beats 3
            case $_gi_flags$_gi_xflags in *2*) _gi_u=2 ;; *1*) _gi_u=1 ;; *) _gi_u='' ;; esac
            case $_gi_flags$_gi_xflags in *'!'*) _gi_u+='!' ;; *3*) _gi_u+='3' ;; esac
            case $_gi_flags$_gi_xflags in *p*) _gi_u+=p ;; esac
            _gi_flags=$_gi_u
        fi
    fi
fi

if [[ $_gi_flags == *'!'* ]]; then
    _gitignore_fail "incomplete PRP review scratch block — fix by hand"
fi
if [ -z "$_GITIGNORE_WARN" ]; then
    case $_gi_flags in
        2*) echo -e "${GREEN}  ✅ .gitignore already configured (v2 artifact rules)${NC}" ;;
        1*)
            if $_gi_tracked; then
                # Negations in the exclude lose to the tracked file's rules: migrate by hand.
                _gi_v1_tracked=true
            else
                # Re-include the parent before overriding blanket v1 rules beneath it.
                _gi_migrating=true
                _gi_block=$'\n!.prp-output/\n!.prp-output/**\n'
            fi
            ;;
        *) _gi_block=$'\n# PRP Framework - generated adapters (recreate with: cd .prp && ./scripts/install.sh)\n.claude/\n.claude-plugin/\n.codex/\n.opencode/\n.gemini/\n.agents/\nAGENTS.md\n' ;;
    esac
    if [[ $_gi_flags != 2* ]] && ! $_gi_v1_tracked; then
        _gi_block+='
# PRP artifacts — runtime state ignored, everything else trackable for GitHub links
.prp-output/state/
.prp-output/debug/
.prp-output/ralph-archives/
.prp-output/reviews/review-metrics.jsonl
'
    fi
    # Leave gate evidence trackable. Reassert scratch rules when migrating v1:
    # the new blanket negation would otherwise override any earlier scratch rules.
    if [[ $_gi_flags != *3* ]] || $_gi_migrating; then
        _gi_block+='
# PRP review scratch (v3)
# per-round prp-review-agents output; the PR comments are the record
.prp-output/reviews/pr-*-agents-review*.md
.prp-output/reviews/pr-context-*.md
.prp-output/reviews/pr-context-*/
.prp-output/reviews/pr-*-l2-*.md
.prp-output/reviews/pr-*-l2-run.env
.prp-output/reviews/pr-*-l2-run.env.used
.prp-output/reviews/pr-*-reviewed-head
.prp-output/reviews/pr-*-round
.prp-output/reviews/pr-*-round-invariants
.prp-output/reviews/pr-*-mode
.prp-output/reviews/pr-*-tier
.prp-output/reviews/pr-*-tier.err
.prp-output/reviews/pr-*-rounds.err
'
    fi
    if [[ $_gi_flags != *p* ]] &&
        ! { [ -f "$PROJECT_DIR/.gitmodules" ] && grep -q '\.prp' "$PROJECT_DIR/.gitmodules"; }; then
        _gi_block+='
# PRP Framework - local clone (not a submodule)
.prp/
'
    fi
    if [ -n "$_gi_block" ] && _gi_append "$_gi_block"; then
        if $_gi_tracked; then
            printf '%b%s%b\n' "$GREEN" "  ✅ Added PRP rules to $EXCLUDE_FILE (tracked .gitignore unchanged)" "$NC"
        elif $_gi_migrating; then
            echo -e "${GREEN}  ✅ Migrated .gitignore to v2 artifact rules — old v1 lines can be removed by hand${NC}"
        else
            echo -e "${GREEN}  ✅ Added PRP rules to .gitignore${NC}"
        fi
    fi
    # A tracked .gitignore outranks the exclude: prove the rules take effect on every run, not
    # only when this run wrote them. Exit 1 = not ignored (overridden); any other non-zero exit
    # (e.g. 128, a path beyond a symlink) is a "cannot verify" ledger entry. A symlinked .prp is
    # skipped on purpose: it cannot be checked by pathspec and the .prp/ rule does not match a
    # symlink (pre-existing, out of scope).
    if $_gi_tracked && ! $_gi_v1_tracked && [ -z "$_GITIGNORE_WARN" ]; then
        _gi_sentinels=".prp-output/state/x .prp-output/reviews/pr-1-round"
        if [ ! -L "$PROJECT_DIR/.prp" ] &&
            ! { [ -f "$PROJECT_DIR/.gitmodules" ] && grep -q '\.prp' "$PROJECT_DIR/.gitmodules"; }; then
            _gi_sentinels+=" .prp/x"
        fi
        for _gi_s in $_gi_sentinels; do
            _gi_rc=0
            _gi_git _gi_chk check-ignore -q -- "$_gi_s" || _gi_rc=$?
            if [ "$_gi_rc" -eq 1 ]; then
                _gitignore_fail "tracked $GITIGNORE_FILE overrides $_gi_s — rule in $EXCLUDE_FILE has no effect"
            elif [ "$_gi_rc" -ne 0 ]; then
                _gitignore_fail "cannot verify $_gi_s is ignored: git check-ignore exit $_gi_rc${_gi_err:+: $_gi_err}"
            fi
        done
    fi
    if $_gi_v1_tracked; then
        _gitignore_fail "tracked $GITIGNORE_FILE has v1 PRP rules — migrate and commit by hand (rules in the exclude cannot override it)"
    fi
fi

# Inject PRP section into CLAUDE.md
# Exception: soul-orchestra agent homes already surface PRP commands via
# tools_knowledge: in agent YAML — injecting here causes a flap cycle where
# deploy.py regen overwrites the inject, then prp-install-all re-adds it.
# Same marker detection as the AGENTS.md skip above (agent-devops#84).
if ! $SKIP_INJECT; then
    if $_skip_agents_md; then
        echo "→ CLAUDE.md PRP inject — skipped: soul-orchestra agent home (PRP info via tools_knowledge)"
    else
        echo "→ Injecting PRP section into CLAUDE.md"
        _inj=0
        "$FRAMEWORK_DIR/scripts/inject-claude-md.sh" "$PROJECT_DIR" || _inj=$?
        if [ "$_inj" -ne 0 ]; then
            _ledger_add "$PROJECT_DIR/CLAUDE.md" "$(_path_state "$PROJECT_DIR/CLAUDE.md")" "PRP section not injected (exit $_inj)"
        fi
    fi
else
    echo -e "${YELLOW}→ Skipping CLAUDE.md injection (--no-inject)${NC}"
fi

# Save version and preset for upgrade detection, before the summary (a failed stamp is a ledger entry)
# Here-string, not a pipe: _write_file must run in this shell so its ledger entry survives.
_write_stamp() {
    _write_file "$2" "stamp" <<<"$1" || true
}
if _ensure_dir "$PROJECT_DIR/.claude" "version stamp (.claude/prp-version, .claude/prp-preset) not written" allow-link-dir; then
    if [ -n "$CURRENT_VERSION" ]; then
        _write_stamp "$CURRENT_VERSION" "$PROJECT_DIR/.claude/prp-version"
    fi
    _write_stamp "$PRESET" "$PROJECT_DIR/.claude/prp-preset"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

if [ "$LEDGER_N" -gt 0 ]; then
    echo -e "${RED}❌ $LEDGER_N path(s) not installed: ${LEDGER_PATHS//$'\n'/, }${NC}"
    echo -e "${YELLOW}   Note: .claude/prp-version and prp-preset record that this install ran to the end, not that it was complete. Fix the paths above and re-run.${NC}"
elif $USED_SYMLINKS && ! $USED_COPY; then
    echo -e "${GREEN}✅ Installation complete using symlinks!${NC}"
    echo ""
    echo "Updates are automatic - just run 'git pull' in the submodule:"
    echo "  cd .prp && git pull origin main"
elif $USED_COPY; then
    echo -e "${YELLOW}⚠️  Installation complete using hard copy (symlinks not fully supported)${NC}"
    echo ""
    echo "To update framework, run:"
    echo "  cd .prp && git pull && ./scripts/sync.sh"
fi

if [ -n "$_GITIGNORE_WARN" ]; then
    echo ""
    printf '%b%s%b\n' "$YELLOW" "⚠️  .gitignore was NOT fully configured: $_GITIGNORE_WARN" "$NC"
    echo -e "${YELLOW}   Fix the file's permissions and re-run install.sh, or add the PRP blocks by hand (see scripts/install.sh).${NC}"
fi
echo ""
echo "Installed preset: $PRESET ($CORE_COUNT core commands)"
echo "  Change: install.sh <project> --minimal|--standard|--full"
echo ""
echo "Available workflows:"
echo ""
echo "  Claude Code (/prp-core:*):"
printf "    %-14s %s\n" "Development:" "prd, design, plan, implement, commit, pr"
printf "    %-14s %s\n" "Review:" "review, review-fix, review-agents, feature-review"
printf "    %-14s %s\n" "Debug/Issue:" "debug, issue-investigate, issue-fix"
printf "    %-14s %s\n" "Automation:" "rollback, cleanup, run-all"
echo ""
echo "  Other tools:"
printf "    %-14s %s\n" "Codex:" "\$prp-plan, \$prp-implement, \$prp-debug, etc."
printf "    %-14s %s\n" "OpenCode:" "/prp:plan, /prp:implement, /prp:debug, etc."
printf "    %-14s %s\n" "Gemini:" "/prp:plan, /prp:implement, /prp:debug, etc."
printf "    %-14s %s\n" "Antigravity:" "prp-plan, prp-implement, prp-debug skills, etc."
printf "    %-14s %s\n" "Kimi/Generic:" "Use natural language (see AGENTS.md)"
echo ""
echo "Documentation: $FRAMEWORK_DIR/docs/"
echo ""

[ "$LEDGER_N" -eq 0 ] || exit 1
