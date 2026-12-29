# Quick Start: PRP Framework with Google Antigravity

Google Antigravity ใช้ skills system -- PRP ติดตั้ง skills ไว้ที่ `.agents/skills/prp-<name>/SKILL.md` ซึ่งเป็นชุดเดียวกับที่ Codex ใช้

## Setup

```bash
# 1. เพิ่ม PRP เป็น submodule หรือ local clone
git submodule add https://github.com/gobikom/prp-framework .prp
# หรือ
git clone https://github.com/gobikom/prp-framework .prp

# 2. Run install script
cd .prp && ./scripts/install.sh && cd ..
```

> `install.sh` ติดตั้ง skills ใน `.agents/skills/prp-*/` อัตโนมัติ
>
> ถ้าเครื่องมี Codex `prp-core` plugin ติดตั้งอยู่แล้ว `install.sh` จะข้าม skills ชุดนี้ ให้รัน `PRP_AGENTS_SKILLS=1 ./scripts/install.sh` เพื่อติดตั้งให้ Antigravity (Codex จะเห็นแต่ละ skill ซ้ำสองรายการ)

## Invoking Skills

```bash
prp-{command}          # เรียก skill ด้วยชื่อ
prp-{command} args     # พร้อม arguments
```

หรืออธิบายงานตามปกติ แล้วให้ agent เลือก skill เอง

ที่ด้านบนของแต่ละ skill มี note อธิบาย `$ARGUMENTS`: หมายถึงข้อความที่ให้ตอนเรียก skill ถ้าไม่ได้ให้ agent จะใช้ request ใน conversation หรือถามกลับ

## Available Skills (20)

### Development

| Skill | Description |
|-------|-------------|
| `prp-prd` | Interactive PRD generation |
| `prp-design` | Technical design document |
| `prp-plan` | Implementation plan (`--fast` for simple changes) |
| `prp-implement` | Execute plan (one-shot) |
| `prp-commit` | Smart staging + conventional commit |
| `prp-pr` | Create pull request |
| `prp-project-context` | Generate `PROJECT.md` |

### Review

| Skill | Description |
|-------|-------------|
| `prp-review` | Deprecated alias for `review-agents --single` |
| `prp-review-agents` | Multi-agent PR review |
| `prp-review-fix` | Auto-fix all review issues |
| `prp-feature-review` | Feature & code review (`--focus`, `--quick`, `--single`) |

### Verify & Close

| Skill | Description |
|-------|-------------|
| `prp-verify` | Check a PR against acceptance criteria |
| `prp-qa` | QA verification |
| `prp-done` | Issue closure gate |

### Debug & Issue

| Skill | Description |
|-------|-------------|
| `prp-debug` | Root cause analysis |
| `prp-issue-investigate` | GitHub issue investigation |
| `prp-issue-fix` | Fix from investigation report |

### Automation

| Skill | Description |
|-------|-------------|
| `prp-run-all` | Full workflow end-to-end |
| `prp-rollback` | Undo changes (`--soft` / `--hard` / `--restore`) |
| `prp-cleanup` | Post-merge branch cleanup |

## Common Flows

### Basic: Plan -> Implement -> PR

```bash
prp-plan Add JWT authentication
prp-implement .prp-output/plans/jwt-auth-20260316-1400.plan.md
prp-commit
prp-pr
```

### Full Auto: run-all

```bash
prp-run-all Add JWT auth
```

### Debug: Investigate -> Fix

```bash
prp-debug "Login fails with 500 error"
prp-issue-investigate 42
prp-issue-fix .prp-output/issues/issue-42-20260316-1400.md
```

### Review -> Fix

```bash
prp-review-agents 25 --single
prp-review-fix 25
```

## Running Headless (`agy -p`)

ทดสอบกับ agy 1.6.4 และ PRP 4.2.1 บน macOS: plan, implement และ review (multi-agent และ `--single`) ทำงานจบครบ

โหมด headless ไม่มีใครกดอนุญาต agy จึงปฏิเสธทุก action ที่ไม่มี allow rule ให้สร้างไฟล์ settings สำหรับ session นั้น (ใช้ absolute path):

```json
{
  "permissions": {
    "allow": [
      "command(*)",
      "read_file(/abs/path/to/prp-framework)",
      "read_file(/abs/path/to/prp-framework/**)",
      "read_file(/abs/path/to/review-cache)",
      "read_file(/abs/path/to/review-cache/**)"
    ]
  }
}
```

```bash
export XDG_CACHE_HOME=/abs/path/to/review-cache
OUT=.prp-output/reviews/pr-25-agents-review.md
[ ! -e "$OUT" ] || mv "$OUT" "$OUT.old"

agy --mode accept-edits --output-format stream-json --print-timeout 60m \
  --settings /abs/path/to/agy-prp.json \
  --add-dir /abs/path/to/prp-framework \
  --add-dir /abs/path/to/review-cache \
  -p "/prp-review-agents 25 --no-commit" > /abs/path/to/agy-run.jsonl

jq -e -n '[inputs | select(.event == "result") | .result]
  | length == 1 and .[0].status == "SUCCESS" and ((.[0].denied_actions // []) | length == 0)' \
  /abs/path/to/agy-run.jsonl && test -s "$OUT" && echo "review written" || echo "review NOT complete"
```

- **`/prp-...`** -- `agy -p` เรียก skill ด้วยรูปแบบ `/` ตามที่ทดสอบ
- **`--print-timeout`** -- เป็นเวลารวมของทั้งรอบ reviewer หนึ่งตัวใช้ได้ถึง 25 นาที จึงต้องตั้งให้ยาวกว่านั้น
- **review-cache** -- `prp-review-agents` clone PR ไว้ใต้ `$XDG_CACHE_HOME` (ค่าเริ่มต้น `~/.cache/prp-review-<uid>`) ถ้า agy อ่าน directory นี้ไม่ได้ multi-agent review จะหยุดกลางทาง
- **`SUCCESS` ไม่ได้แปลว่างานเสร็จ** -- เมื่อ action ถูกปฏิเสธ agy ยังจบด้วย `SUCCESS` และ exit code 0 คำสั่ง `jq` ข้างบนเช็กว่า `denied_actions` ใน result event ว่าง และ `test -s` เช็กว่ามีไฟล์ผลลัพธ์ ต้องย้ายไฟล์ของรอบก่อนออกก่อนรัน เพราะชื่อไฟล์ซ้ำกันทุกรอบ
- **`command(*)` เปิดกว้างมาก** -- agy รันคำสั่งอะไรก็ได้ และ `--sandbox` กันไม่อยู่: คำสั่งที่ sandbox บล็อกจะถูกรันซ้ำนอก sandbox ใช้เฉพาะกับ repo และ PR ที่เชื่อถือได้

## Antigravity-Specific Notes

- **Skill Storage** -- `.agents/skills/` directory (ใช้ร่วมกับ Codex)
- **File Format** -- `SKILL.md` ในโฟลเดอร์ของแต่ละ skill (เช่น `.agents/skills/prp-plan/SKILL.md`)
- **Skill Size** -- `prp-review-agents` (ใหญ่ที่สุด ประมาณ 135 KB) ใช้งานได้ทั้งแบบ multi-agent และ `--single` agent อ่านไฟล์ทีละส่วนจนครบ
- **Full Prompt Parity** -- canonical prompts เหมือนกันทุก tool
- **Artifact Naming** -- ใช้ timestamp-based naming

## Differences from Claude Code

| Feature | Claude Code | Antigravity |
|---------|------------|-------------|
| Commands | 20 | 20 |
| Invocation | `/prp-core:prp-<command>` | `prp-<command>` |
| Storage | `.claude/commands/` | `.agents/skills/` |
| File format | `.md` | `SKILL.md` |

## Differences from Other Adapters

| Adapter | Format | Syntax | Storage |
|---------|--------|--------|---------|
| Claude Code | `.md` | `/prp-core:prp-<command>` | `.claude/commands/` |
| Codex | `SKILL.md` | `$prp-<command>` | `.agents/skills/` |
| OpenCode | `.md` | `/prp:<command>` | `.opencode/commands/prp/` |
| Gemini | `.toml` | `/prp:<command>` | `.gemini/commands/prp/` |
| **Antigravity** | **`SKILL.md`** | **`prp-<command>`** | **`.agents/skills/`** |

## Tips

- ใช้ `--fast` flag สำหรับ changes ง่ายๆ
- Artifacts ทั้งหมดอยู่ใน `.prp-output/` -- format เดียวกับทุก tool
- ใช้ `ls -t .prp-output/plans/*.plan.md | head -1` หา plan ล่าสุด
- อัปเกรดจาก v3: `install.sh` ลบ workflow files เดิมของ PRP และติดตั้ง skills แทน ดู [migration guide](../migration/v3.0-to-v4.0.md)
