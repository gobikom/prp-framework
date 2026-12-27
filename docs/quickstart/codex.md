# Quick Start: PRP Framework with Codex

Codex adapter ใช้ skills system -- commands ทั้งหมดอยู่ใน `.agents/skills/prp-*/SKILL.md` และเรียกผ่าน `$prp-{command}` syntax

## Setup

```bash
# 1. เพิ่ม PRP เป็น submodule หรือ local clone
git submodule add https://github.com/gobikom/prp-framework .prp
# หรือ
git clone https://github.com/gobikom/prp-framework .prp

# 2. Run install script
cd .prp && ./scripts/install.sh && cd ..
```

> `install.sh` สร้าง skills ใน `.agents/skills/prp-*/SKILL.md` อัตโนมัติ

## Command Format

```bash
$prp-{command}         # เรียก skill ผ่าน Codex skill system
$prp-{command} args    # พร้อม arguments
```

## Available Commands (20)

### Development

| Command | Description |
|---------|-------------|
| `$prp-prd` | Interactive PRD generation |
| `$prp-design` | Technical design document |
| `$prp-plan` | Implementation plan (`--fast` for simple changes) |
| `$prp-implement` | Execute plan (one-shot) |
| `$prp-commit` | Smart staging + conventional commit |
| `$prp-pr` | Create pull request |
| `$prp-project-context` | Generate `PROJECT.md` |

### Review

| Command | Description |
|---------|-------------|
| `$prp-review` | Deprecated alias for `review-agents --single` |
| `$prp-review-agents` | Multi-agent PR review |
| `$prp-review-fix` | Auto-fix all review issues |
| `$prp-feature-review` | Feature & code review (`--focus`, `--quick`, `--single`) |
| `$prp-verify` | Check a PR against acceptance criteria |
| `$prp-qa` | QA verification |
| `$prp-done` | Issue closure gate |

### Debug & Issue

| Command | Description |
|---------|-------------|
| `$prp-debug` | Root cause analysis |
| `$prp-issue-investigate` | GitHub issue investigation |
| `$prp-issue-fix` | Fix from investigation report |

### Automation

| Command | Description |
|---------|-------------|
| `$prp-run-all` | Full workflow end-to-end |
| `$prp-rollback` | Undo changes (`--soft` / `--hard` / `--restore`) |
| `$prp-cleanup` | Post-merge branch cleanup |

## Common Workflows

### Basic: Plan -> Implement -> PR

```bash
$prp-plan Add JWT authentication
$prp-implement .prp-output/plans/jwt-auth-20260316-1400.plan.md
$prp-commit
$prp-pr
```

### Full Auto: run-all

```bash
$prp-run-all Add JWT auth
```

### Debug: Investigate -> Fix

```bash
$prp-debug "Login fails with 500 error"
$prp-issue-investigate 42
$prp-issue-fix .prp-output/issues/issue-42-20260316-1400.md
```

### Review -> Fix

```bash
$prp-review-agents 25 --single
$prp-review-fix 25
```

## Codex-Specific Notes

- **Skills Storage** -- commands อยู่ใน `.agents/skills/prp-*/SKILL.md`
- **Sequential Execution** -- ไม่มี parallel agents (ต่างจาก Claude Code)
- **Multi-Pass Review** -- ใช้ `$prp-review-agents --single` (11 passes ใน session เดียว) แทน multi-agent dispatch
- **Feature Review** -- `$prp-feature-review` รันทีละ pass ใน session เดียวเมื่อไม่มี Agent tool (หรือใช้ `--single`)
- **Full Prompt Parity** -- ทุก command (plan, implement, review, review-fix, commit, pr, cleanup, run-all) มี feature parity เทียบเท่า Claude Code ตั้งแต่ v2.1.0
- **Artifact Naming** -- ใช้ `-codex` suffix (e.g., `jwt-prd-codex.md`)

## Differences from Claude Code

| Feature | Claude Code | Codex |
|---------|------------|-------|
| Commands | 20 | 20 |
| Review architecture | Multi-agent (dispatch via Task tool) | Multi-pass (sequential, same quality) |
| Command format | `/prp-core:prp-<command>` | `$prp-<command>` |
| Storage | `.claude/commands/` | `.agents/skills/` |
| Namespaces | 1 (core) | 1 (prp) |

## Cross-Adapter Comparison

| Adapter | Format | Syntax | Commands | Storage |
|---------|--------|--------|----------|---------|
| Claude Code | `.md` | `/prp-core:prp-<command>` | 20 | `.claude/commands/` |
| **Codex** | **`SKILL.md`** | **`$prp-<command>`** | **20** | **`.agents/skills/`** |
| OpenCode | `.md` | `/prp:<command>` | 20 | `.opencode/commands/prp/` |
| Gemini | `.toml` | `/prp:<command>` | 20 | `.gemini/commands/prp/` |
| Antigravity | `SKILL.md` | `prp-<command>` | 20 | `.agents/skills/` |

## Tips

- ใช้ `--fast` flag สำหรับ changes ง่ายๆ
- Artifacts ทั้งหมดอยู่ใน `.prp-output/` -- format เดียวกับทุก tool
- ใช้ `ls -t .prp-output/plans/*.plan.md | head -1` หา plan ล่าสุด
- Codex skills auto-discover -- พิมพ์ `$prp-` แล้วจะเห็นรายการ
