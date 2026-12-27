#!/bin/bash
# PRP Framework Sync Script
# For projects using hard copy installation (not symlinks)

set -e

echo "🔄 Syncing PRP Framework updates..."
echo ""

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

FRAMEWORK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_DIR="$(cd "$FRAMEWORK_DIR/.." && pwd)"

echo "Framework directory: $FRAMEWORK_DIR"
echo "Project directory: $PROJECT_DIR"
echo ""

# Function: Sync directory if it's not a symlink
sync_directory() {
    local source=$1
    local target=$2
    local name=$3

    if [ -L "$target" ]; then
        echo -e "${GREEN}  ⏭️  Skipped (symlink): $name${NC}"
        return 0
    fi

    if [ -d "$target" ]; then
        rm -rf "$target"
        cp -r "$source" "$target"
        echo -e "${GREEN}  ✅ Synced: $name${NC}"
    else
        echo -e "${YELLOW}  ⚠️  Not found: $target${NC}"
    fi
}

# Function: Sync file if it's not a symlink
sync_file() {
    local source=$1
    local target=$2
    local name=$3

    if [ -L "$target" ]; then
        echo -e "${GREEN}  ⏭️  Skipped (symlink): $name${NC}"
        return 0
    fi

    if [ -f "$target" ]; then
        rm -f "$target"
        cp "$source" "$target"
        echo -e "${GREEN}  ✅ Synced: $name${NC}"
    else
        echo -e "${YELLOW}  ⚠️  Not found: $target${NC}"
    fi
}

# Function: Refresh only the shipped files inside a directory the project shares.
# install.sh keeps the project's own agents next to the framework's, so the folder
# must never be removed or replaced as a whole.
sync_files_into_dir() {
    local source=$1
    local target=$2
    local name=$3
    local source_file target_file

    if [ -L "$target" ]; then
        echo -e "${GREEN}  ⏭️  Skipped (symlink): $name${NC}"
        return 0
    fi

    if [ ! -d "$target" ]; then
        echo -e "${YELLOW}  ⚠️  Not found: $target${NC}"
        return 0
    fi

    for source_file in "$source"/*; do
        if [ ! -f "$source_file" ]; then
            continue
        fi
        target_file="$target/$(basename "$source_file")"
        if [ -L "$target_file" ]; then
            continue
        fi
        if [ -d "$target_file" ]; then
            echo -e "${YELLOW}  ⚠️  Kept (a directory, not replaced): $target_file${NC}"
            continue
        fi
        rm -f "$target_file"
        cp "$source_file" "$target_file"
    done
    echo -e "${GREEN}  ✅ Synced: $name${NC}"
}

# Function: True only if target is, byte for byte, a version of source the framework shipped:
# the current one, or an older one in the framework's git history. A heading is no proof,
# because a project can add its own rules below it. Without that history the answer is no.
# GIT_DIR and GIT_WORK_TREE are cleared so the project's own history is never read instead.
is_shipped_version() {
    local source=$1
    local target=$2
    local dir blob shipped

    if cmp -s "$source" "$target"; then
        return 0
    fi
    dir=$(dirname "$source")
    blob=$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$dir" hash-object --no-filters "$target" 2>/dev/null) || return 1
    shipped=$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$dir" log --format= --raw --no-abbrev -- "$(basename "$source")" 2>/dev/null) || return 1
    [[ -n "$blob" && "$shipped" == *" $blob "* ]]
}

# Function: Sync the root AGENTS.md only if it is an unedited framework copy.
# A project may keep its own file under that name, or its own rules inside a copy.
sync_agents_md() {
    local source=$1
    local target=$2
    local name=$3

    if [ -f "$target" ] && [ ! -L "$target" ] && ! is_shipped_version "$source" "$target"; then
        echo -e "${YELLOW}  ⚠️  Kept (not an unedited framework copy): $name${NC}"
        echo "     To replace it with the framework's: cp \"$source\" \"$target\""
        return 0
    fi

    sync_file "$source" "$target" "$name"
}

echo "📦 Syncing adapters..."
echo ""

# Sync Claude Code Commands
sync_directory "$FRAMEWORK_DIR/adapters/claude-code" "$PROJECT_DIR/.claude/commands/prp-core" "Claude Code Commands"

# Sync Claude Code Agents
sync_files_into_dir "$FRAMEWORK_DIR/adapters/claude-code-agents" "$PROJECT_DIR/.claude/agents" "Claude Code Agents"

# Sync Claude Code Skills
for skill_dir in "$FRAMEWORK_DIR/adapters/claude-code-skills"/*; do
    if [ -d "$skill_dir" ]; then
        skill_name=$(basename "$skill_dir")
        sync_directory "$skill_dir" "$PROJECT_DIR/.claude/skills/$skill_name" "Claude Code Skill: $skill_name"
    fi
done

# Sync Claude Code Plugin
sync_file "$FRAMEWORK_DIR/adapters/claude-code-plugin/marketplace.json" "$PROJECT_DIR/.claude-plugin/marketplace.json" "Plugin metadata"

# Sync shared skills (Codex + Antigravity)
for skill_dir in "$FRAMEWORK_DIR/adapters/codex"/prp-*; do
    if [ -d "$skill_dir" ]; then
        skill_name=$(basename "$skill_dir")
        sync_directory "$skill_dir" "$PROJECT_DIR/.agents/skills/$skill_name" "Skill: $skill_name"
    fi
done

# Sync OpenCode
sync_directory "$FRAMEWORK_DIR/adapters/opencode" "$PROJECT_DIR/.opencode/commands/prp" "OpenCode"

# Sync Gemini
sync_directory "$FRAMEWORK_DIR/adapters/gemini" "$PROJECT_DIR/.gemini/commands/prp" "Gemini"

# Sync Generic
sync_agents_md "$FRAMEWORK_DIR/adapters/generic/AGENTS.md" "$PROJECT_DIR/AGENTS.md" "AGENTS.md"

echo ""
echo -e "${GREEN}✅ Sync complete!${NC}"
echo ""
