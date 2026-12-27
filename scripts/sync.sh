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

# Function: Sync the root AGENTS.md only if it is the framework's.
# A project may keep its own file under that name; the framework's versions are
# recognised by their first line.
sync_agents_md() {
    local source=$1
    local target=$2
    local name=$3

    if [ -f "$target" ] && [ ! -L "$target" ] && [ "$(head -n 1 "$target")" != "$(head -n 1 "$source")" ]; then
        echo -e "${YELLOW}  ⚠️  Kept (the project's own file): $name${NC}"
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
