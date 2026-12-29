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

## Running Headless (`codex exec`)

ทดสอบกับ codex-cli 0.180.0 และ PRP 4.2.1 บน macOS: plan, implement และ review (multi-agent และ `--single`) ใช้งานได้

```bash
export XDG_CACHE_HOME=/abs/path/to/review-cache
OUT=.prp-output/reviews/pr-25-agents-review.md
[ ! -e "$OUT" ] || mv "$OUT" "$OUT.old"
rm -f /abs/path/to/last-message.md

codex exec --sandbox workspace-write \
  --add-dir /abs/path/to/review-cache \
  -o /abs/path/to/last-message.md \
  '$prp-review-agents 25 --no-commit' </dev/null &&
  test -s "$OUT" && echo "review written" || echo "review NOT complete"
```

> **ใช้กับ repo และ PR ที่เชื่อถือได้เท่านั้น** -- Codex อนุมัติคำขอรันนอก sandbox เองได้โดยไม่มีคนกด ข้อความใน PR ที่หลอก agent สำเร็จจึงอาจรันคำสั่งด้วยสิทธิ์และ `gh` login ของคุณ ถ้าต้องรีวิว PR ที่ไม่รู้ที่มา ให้รันในเครื่องหรือ container แยกที่ไม่มี credential ส่วนตัว

- **Single quotes** -- ใส่ prompt ใน `'...'` ไม่อย่างนั้น shell จะแทนค่า `$prp` ก่อนส่งให้ Codex
- **`</dev/null`** -- ถ้า stdin ไม่ใช่ terminal Codex จะอ่าน stdin ต่อท้าย prompt และรอจนกว่า stdin จะปิด
- **review-cache** -- `prp-review-agents` clone PR ไว้ใต้ `$XDG_CACHE_HOME` (ค่าเริ่มต้น `~/.cache/prp-review-<uid>`) ซึ่งอยู่นอก workspace จึงต้องเพิ่มด้วย `--add-dir`
- **`.git` และ network** -- sandbox `workspace-write` บล็อกทั้งสองอย่าง ขั้นที่ใช้ `git commit`, `git push` หรือ `gh` จึงต้องขอรันนอก sandbox ถ้าคำขอหมดเวลา ขั้นนั้นจะค้างไว้
- **เช็กว่างานเสร็จจริง** -- อย่าดูแค่ข้อความสุดท้าย ให้เช็ก exit code และไฟล์ผลลัพธ์ ย้ายไฟล์ของรอบก่อนออกก่อนรัน (ชื่อไฟล์ review ซ้ำกันทุกรอบ) แล้วอ่านหัวข้อที่ยังไม่เสร็จใน `last-message.md` แบบ `--single` เขียนไฟล์ `pr-25-review-codex.md`
- **ไม่ให้ออกนอก sandbox** -- เพิ่ม `-c 'approval_policy="never"'` สำหรับงานที่ไม่ต้องเรียก `gh` เช่น `$prp-plan` หรือ `$prp-implement` ขั้น commit จะไม่ผ่าน ต้อง commit เองข้างนอก ใช้กับ `$prp-review-agents`, `$prp-pr` หรือ command อื่นที่ต้องเรียก `gh` ไม่ได้ เพราะ sandbox บล็อก network

## Codex-Specific Notes

- **Skills Storage** -- commands อยู่ใน `.agents/skills/prp-*/SKILL.md`
- **Multi-Agent Review** -- `$prp-review-agents` เรียก sub-agents ของ Codex เอง ใช้ `--single` ถ้าต้องการรีวิวใน session เดียว (เร็วกว่า)
- **Feature Review** -- `$prp-feature-review` รันทีละ pass ใน session เดียวเมื่อไม่มี Agent tool (หรือใช้ `--single`)
- **Full Prompt Parity** -- ทุก command (plan, implement, review, review-fix, commit, pr, cleanup, run-all) มี feature parity เทียบเท่า Claude Code ตั้งแต่ v2.1.0
- **Artifact Naming** -- ใช้ `-codex` suffix (e.g., `jwt-prd-codex.md`)

## Differences from Claude Code

| Feature | Claude Code | Codex |
|---------|------------|-------|
| Commands | 20 | 20 |
| Review architecture | Multi-agent, หรือ `--single` | Multi-agent (Codex sub-agents), หรือ `--single` |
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
