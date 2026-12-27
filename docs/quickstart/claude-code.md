# Quick Start: PRP Framework with Claude Code

Claude Code เป็น primary tool ของ PRP (Prompt-Run-Perfect) Framework -- รองรับครบทุก feature: 20 commands, 16 agents, hooks, skills, และ multi-agent parallel execution

## Setup

```bash
# 1. เพิ่ม PRP เป็น submodule หรือ local clone
git submodule add https://github.com/gobikom/prp-framework .prp
# หรือ
git clone https://github.com/gobikom/prp-framework .prp

# 2. Run install script (สร้าง symlinks + register hooks)
cd .prp && ./scripts/install.sh && cd ..

# 3. Configure permissions (ลด permission prompts)
# ดู docs/USER-GUIDE.md#permissions--unattended-mode-claude-code
```

> `install.sh` จะสร้าง symlinks ไปยัง `.claude/commands/`, `.claude/agents/` อัตโนมัติ

## Command Format

```bash
/prp-core:prp-<command>    # Core development commands
```

## Available Commands

### Development

| Command | Description |
|---------|-------------|
| `/prp-core:prp-prd` | Interactive PRD generation |
| `/prp-core:prp-design` | Technical design document (optional) |
| `/prp-core:prp-plan` | Implementation plan (`--fast` for simple changes) |
| `/prp-core:prp-implement` | Execute plan (one-shot) |
| `/prp-core:prp-commit` | Smart staging + conventional commit |
| `/prp-core:prp-pr` | Create pull request |
| `/prp-core:prp-project-context` | Generate `PROJECT.md` |

### Review

| Command | Description |
|---------|-------------|
| `/prp-core:prp-review` | Deprecated alias for `review-agents --single` |
| `/prp-core:prp-review-agents` | Multi-agent parallel PR review |
| `/prp-core:prp-review-fix` | Auto-fix all review issues |
| `/prp-core:prp-feature-review` | Feature & code review (parallel agents; `--single` for one session) |
| `/prp-core:prp-verify` | Check a PR against acceptance criteria |
| `/prp-core:prp-qa` | QA verification |
| `/prp-core:prp-done` | Issue closure gate |

### Debug & Issue

| Command | Description |
|---------|-------------|
| `/prp-core:prp-debug` | Root cause analysis |
| `/prp-core:prp-issue-investigate` | GitHub issue investigation |
| `/prp-core:prp-issue-fix` | Fix from investigation report |

### Automation

| Command | Description |
|---------|-------------|
| `/prp-core:prp-run-all` | Full workflow end-to-end (supports `--fast`, `--resume`, `--no-interact`, `--dry-run`) |
| `/prp-core:prp-rollback` | Undo changes (`--soft` / `--hard` / `--restore`) |
| `/prp-core:prp-cleanup` | Post-merge branch cleanup (`--all` / `--dry-run`) |

## Common Workflows

### Basic: Plan -> Implement -> PR

```bash
/prp-core:prp-plan Add JWT authentication
/prp-core:prp-implement .prp-output/plans/jwt-auth-20260316-1400.plan.md
/prp-core:prp-commit
/prp-core:prp-pr
```

### Full Auto: run-all

```bash
# Fully automated -- plan, implement, commit, PR, review, fix
/prp-core:prp-run-all Add JWT auth --no-interact
```

### Debug: Investigate -> Fix

```bash
/prp-core:prp-debug "Login fails with 500 error"
/prp-core:prp-issue-investigate 42
/prp-core:prp-issue-fix .prp-output/issues/issue-42-20260316-1400.md
```

### Review: Multi-agent -> Fix

```bash
/prp-core:prp-review-agents 25       # Parallel review by multiple agents
/prp-core:prp-review-fix 25          # Auto-fix all found issues
```

## Claude Code Exclusive Features

- **16 Specialized Agents** -- `.claude/agents/` directory, ใช้สำหรับงาน development
- **Skills Support** -- `.claude/skills/` for reusable prompt patterns
- **Multi-Agent Parallel Execution** -- `review-agents` และ `feature-review` รัน agents พร้อมกัน
- **Command Namespace** -- `/prp-core:`

## Permissions Config

ลด permission prompts โดยเพิ่ม allowlist ใน `.claude/settings.json`:

```json
{
  "permissions": {
    "allow": [
      "Bash(git *)", "Bash(gh *)", "Bash(ls *)", "Bash(mkdir *)",
      "Bash(mv *)", "Bash(cp *)", "Bash(cat *)",
      "Bash(npm *)", "Bash(npx *)", "Bash(bun *)",
      "Bash(rm -rf .prp-output/*)"
    ]
  }
}
```

> ดู config ฉบับเต็ม + tiered options ที่ [USER-GUIDE.md -- Permissions](../USER-GUIDE.md#permissions--unattended-mode-claude-code)

## Cross-Adapter Comparison

| Adapter | Format | Syntax | Commands | Storage |
|---------|--------|--------|----------|---------|
| **Claude Code** | **`.md`** | **`/prp-core:prp-<command>`** | **20** | **`.claude/commands/`** |
| Codex | `SKILL.md` | `$prp-<command>` | 20 | `.agents/skills/` |
| OpenCode | `.md` | `/prp:<command>` | 20 | `.opencode/commands/prp/` |
| Gemini | `.toml` | `/prp:<command>` | 20 | `.gemini/commands/prp/` |
| Antigravity | `SKILL.md` | `prp-<command>` | 20 | `.agents/skills/` |

## Tips

- ใช้ `--fast` flag สำหรับ changes ง่ายๆ -- skip design doc, short plan
- ใช้ `--no-interact` สำหรับ unattended mode (ไม่ถามคำถาม)
- ใช้ `--resume` เมื่อ run-all fail กลางทาง -- กลับมาต่อจาก step ที่ค้าง
- ใช้ `--dry-run` เพื่อ preview steps + token estimate ก่อนรัน
- Artifacts ทั้งหมดอยู่ใน `.prp-output/` -- ใช้ `ls -t` หา latest
