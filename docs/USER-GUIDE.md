# PRP Framework (Prompt-Run-Perfect) - คู่มือการใช้งาน

## สารบัญ

1. [เริ่มต้นใช้งาน](#เริ่มต้นใช้งาน)
2. [Commands Overview](#commands-overview)
3. [Development Workflow](#development-workflow)
4. [Feature Review](#feature-review)
5. [Debugging & Issues](#debugging--issues)
6. [Automation](#automation)
7. [Best Practices](#best-practices)
8. [Troubleshooting](#troubleshooting)
9. [Updating & Re-install](#updating--re-install)

---

## เริ่มต้นใช้งาน

### การติดตั้ง

**วิธีที่ 1: Git Submodule** (สำหรับทีม)

```bash
git submodule add https://github.com/gobikom/prp-framework .prp
cd .prp && ./scripts/install.sh && cd ..
```

**วิธีที่ 2: Local Clone** (แนะนำ สำหรับ deploy Railway/Vercel)

```bash
git clone https://github.com/gobikom/prp-framework .prp
cd .prp && ./scripts/install.sh && cd ..
```

> Local clone ไม่ commit อะไรเข้า git — CI/CD สะอาด ไม่มี dangling symlinks

### การใช้งานเบื้องต้น

ใน Claude Code ให้พิมพ์ `/prp-` แล้วจะเห็นรายการ commands ทั้งหมด:

```bash
# Core Development Commands
/prp-core:prp-plan        → วางแผน implementation
/prp-core:prp-implement   → Execute plan
/prp-core:prp-commit      → Commit changes
/prp-core:prp-pr          → สร้าง Pull Request
```

---

## Commands Overview

### หมวดหมู่ Commands

| Namespace | หมวด | Commands | จำนวน |
|-----------|------|----------|-------|
| `/prp-core:` | Development | prd, design, plan, implement, commit, pr, review, review-fix, run-all, project-context | 10 |
| `/prp-core:` | Debug/Issue | debug, issue-investigate, issue-fix | 3 |
| `/prp-core:` | Review | feature-review, review-agents, verify, qa, done | 5 |
| `/prp-core:` | Automation | rollback, cleanup | 2 |

### Artifact Naming Convention

ทุก artifacts ใช้ **Timestamp Format** เพื่อป้องกันการเขียนทับไฟล์เดิม:

```
{name}-{TIMESTAMP}.{type}.md

Format: YYYYMMDD-HHMM
Example: user-auth-20260210-1430.plan.md
```

**หา artifact ล่าสุด**:
```bash
ls -t .prp-output/plans/*.plan.md | head -1
```

---

## Development Workflow

### Flow พื้นฐาน

```
PRD → Design → Plan → Implement → Commit → PR → Review
```

### 1. `/prp-core:prp-prd` - สร้าง Product Requirements Document

**เมื่อไหร่ใช้**: เมื่อต้องการกำหนด requirements ก่อนเริ่มพัฒนา

```bash
# Interactive mode
/prp-core:prp-prd

# With description
/prp-core:prp-prd "Add user authentication with JWT"
```

**Output**: `.prp-output/prds/drafts/{name}-prd-claude-code-{TIMESTAMP}.md`

---

### 2. `/prp-core:prp-design` - สร้าง Design Document

**เมื่อไหร่ใช้**: สำหรับ features ที่ซับซ้อน ต้องการ architecture blueprint

```bash
# From PRD
/prp-core:prp-design .prp-output/prds/auth-prd.md

# With description
/prp-core:prp-design "Authentication system using JWT and refresh tokens"
```

**Output**: `.prp-output/designs/{name}-design-claude-code-{TIMESTAMP}.md`

---

### 3. `/prp-core:prp-plan` - สร้าง Implementation Plan

**เมื่อไหร่ใช้**: ก่อนเริ่มเขียน code ทุกครั้ง

```bash
# Simple feature
/prp-core:prp-plan "Add logout button to navbar"

# Complex feature
/prp-core:prp-plan "Implement multi-tenant support"

# Fast-track mode (skip Research, Technical Design, Design UX)
/prp-core:prp-plan "simple bug fix" --fast

# From design doc
/prp-core:prp-plan --design .prp-output/designs/auth-design.md
```

**Output**: `.prp-output/plans/{name}-{TIMESTAMP}.plan.md`

**Plan ประกอบด้วย**:
- Plan lifecycle frontmatter (`status`, `runner`, `mode`)
- Tasks breakdown with MIRROR patterns
- Files to Change with Insert At hints (insertion location for UPDATE operations)
- Integration Points (new code → existing code hook locations with file:line)
- Testing Strategy (unit + integration + test data + performance benchmarks + edge cases)
- Technical Design (conditional — API contracts, DB schema, sequence diagrams, NFRs, migration) — เปิดใช้เมื่อ complexity=HIGH หรือมี API/DB changes
- Validation commands (6 levels, pre-filled with actual commands — no `{runner}` placeholders)
- Confidence Score (5 dimensions × 2 points = max 10)
- Acceptance criteria + Risk assessment

**Flags**:

| Flag | Description |
|------|-------------|
| `--fast` | Fast-track: skip Research, Technical Design, Design UX — compact plan for simple changes |
| `--no-interact` | ไม่ถามเรื่อง ambiguous requirements — ใช้ best judgment แทน |

---

### 4. `/prp-core:prp-implement` - Execute Plan

**เมื่อไหร่ใช้**: เมื่อมี plan พร้อมแล้ว

```bash
# Execute plan (find latest: ls -t .prp-output/plans/*.plan.md | head -1)
/prp-core:prp-implement .prp-output/plans/logout-button-20260210-1430.plan.md
```

**กระบวนการ (TDD Approach)**:
1. อ่าน plan + Testing Strategy
2. **เขียน test ก่อน (RED)** — สำหรับ functions/modules ใหม่ (skip สำหรับ config/wiring/schema tasks)
3. **Implement (GREEN)** — ตาม MIRROR pattern, รัน test จน pass
4. Validate ทันที (type-check หลังทุก file change)
5. Coverage check — enforce 90% on new/changed code
6. Full validation: lint, build, integration tests, security checks (SAST), performance regression, API contract
7. Auto-fix ถ้า fail
8. สร้าง implementation report + review context file (สร้างแม้ implementation fail ระหว่างทาง — เพื่อให้ review workflow ให้ feedback บน partial implementation ได้)

**Output**: `.prp-output/reports/{plan-name}-report-{TIMESTAMP}.md`

---

### 5. `/prp-core:prp-commit` - Commit Changes

**เมื่อไหร่ใช้**: หลัง implement เสร็จ พร้อม commit

```bash
# Auto-detect changes
/prp-core:prp-commit

# With specific files
/prp-core:prp-commit "auth files"

# With message hint
/prp-core:prp-commit --message "Add JWT authentication"
```

**Features**:
- **Pre-commit quality check (advisory)** — scan debug artifacts (TODO/FIXME, console.log), `any` types, quick validation
- **Plan-aware commit messages** — auto-detects completed plan matching current branch and enriches commit body with plan context (summary, task count)
- Smart file staging
- Conventional commit message
- Co-Authored-By header

---

### 6. `/prp-core:prp-pr` - สร้าง Pull Request

**เมื่อไหร่ใช้**: พร้อม push และสร้าง PR

```bash
# Create PR
/prp-core:prp-pr

# With title
/prp-core:prp-pr --title "Add JWT authentication"
```

**PR ประกอบด้วย**:
- Summary จาก commits
- **Implementation report enrichment** — auto-detects `.prp-output/reports/*-report*.md` and includes summary, deviations, validation results in PR body
- Test plan
- Change description

---

### 7. `/prp-core:prp-review-agents --single` - Review Pull Request (single session)

**เมื่อไหร่ใช้**: ต้องการ review PR ใน session เดียว ไม่ spawn sub-agents (multi-agent ดูข้อ review-agents)

> `/prp-core:prp-review` เป็น alias ที่ deprecated ของ `review-agents --single` — ยังใช้ได้อีกหนึ่ง release ดู [migration guide](migration/v4.0-to-v4.1.md)

```bash
# Review specific PR
/prp-core:prp-review-agents 123 --single

# Review current branch's PR
/prp-core:prp-review-agents --single

# Specific aspects only
/prp-core:prp-review-agents 123 security deps --single

# Performance + accessibility focus
/prp-core:prp-review-agents 123 perf a11y --single

# Incremental re-review (only changes since last review)
/prp-core:prp-review-agents 123 --since-last-review --single

# View review metrics summary
/prp-core:prp-review-agents --metrics
```

**Output**: `.prp-output/reviews/pr-{NUMBER}-review-{tool}.md`

**11 Review Passes** (v2.1.0):
1. Code Quality & Guidelines (always)
2. Documentation Impact (almost always)
3. Security — OWASP Top 10 (always)
4. Dependency Analysis (always)
5. Test Coverage (when tests changed)
6. Comment Analysis (when comments added)
7. Error Handling (when error handling changed)
8. Type Design (when types changed)
9. **Performance** (conditional — auto-dispatched when DB/API/async patterns detected)
10. **Accessibility** (conditional — auto-dispatched when UI/frontend files changed)
11. Simplification (last, after other passes)

**Features**:
- **Conditional pass dispatch** — auto-detects file types and adds perf/a11y passes
- **Large PR strategy** — 4-tier risk categorization for PRs >500 lines
- **Result deduplication** — merges duplicate findings across passes
- **Review metrics** — appends JSONL to `review-metrics.jsonl`, `--metrics` shows aggregate
- **Incremental review** — `--since-last-review` reviews only changes since last review
- Appends "Review Outcome" to implementation report (if found)
- Updates Source PRD phase status

---

### 8. `/prp-core:prp-review-fix` - Fix Review Issues

**เมื่อไหร่ใช้**: หลัง review แล้ว ต้องการให้ AI แก้ไข issues ทั้งหมดที่พบ

```bash
# Fix all issues (critical → high → medium → suggestion)
/prp-core:prp-review-fix 123

# Fix only critical and high
/prp-core:prp-review-fix 123 --severity critical,high

# Fix from current branch's PR
/prp-core:prp-review-fix

# Fix from specific review artifact
/prp-core:prp-review-fix .prp-output/reviews/pr-123-review-codex.md

# Fix once, no re-review loop
/prp-core:prp-review-fix 123 --single-pass

# Limit the review-fix rounds
/prp-core:prp-review-fix 123 --max-rounds 1
```

**กระบวนการ**:
1. **Detect toolchain** — อ่าน lock file เพื่อหา package manager, ดึง validation commands จาก completed plan ที่ตรงกับ PR branch (รองรับ JS/TS, Python, Rust, Go)
2. Load review artifact จาก `.prp-output/reviews/pr-{NUMBER}-*review*.md` (รองรับทั้ง `prp-review-agents` แบบ multi-agent และ `--single`)
3. ถ้ามีหลาย artifact (หลาย tool review) — แสดง list ให้เลือก, PR number extract อัตโนมัติจากชื่อไฟล์
4. Checkout PR branch
5. **TRIAGE** — แสดง fix plan ก่อนแก้: จำนวน issue ต่อ severity, list ทุก issue พร้อม file/description, group by file, แสดง issues ที่จะ skip (severity filter)
6. Fix issues เรียง Critical → High → Medium → Suggestion
7. Validate หลังแต่ละ severity batch (type-check + lint); **GATE** — full suite ต้องผ่านก่อน commit
8. Commit ด้วย safe staging (`git diff --name-only` + `git ls-files --others`) และ push ไปที่ PR branch
9. Comment สรุป fixed/skipped บน PR

**`--severity` options**:

| Flag | Issues ที่จะแก้ |
|------|----------------|
| `--severity critical` | Critical เท่านั้น |
| `--severity critical,high` | Critical + High |
| `--severity critical,high,medium` | ทุกอย่างยกเว้น Suggestion |
| ไม่ระบุ | ทุก severity (default) |

**Output**: `.prp-output/reviews/pr-{NUMBER}-fix-summary-{TIMESTAMP}.md`

---

### 9. `/prp-core:prp-run-all` - Full Workflow

**เมื่อไหร่ใช้**: ต้องการ automate ทั้ง workflow — ตั้งแต่ issue ถึง merge

```bash
# Issue-driven: fetch issue → smart plan → implement → PR → review loop → merge → cleanup
/prp-core:prp-run-all --issue 87 --merge

# Fully autonomous issue lifecycle (no questions asked)
/prp-core:prp-run-all --issue 42 --merge --no-interact

# Issue-driven without auto-merge
/prp-core:prp-run-all --issue 100

# Custom review-fix rounds (default: 2, max 2, target: 0 issues)
/prp-core:prp-run-all --issue 55 --max-review-rounds 2 --merge

# Full workflow from feature description
/prp-core:prp-run-all "Add dark mode toggle"

# From existing plan
/prp-core:prp-run-all --prp-path .prp-output/plans/dark-mode-plan.md

# Skip review
/prp-core:prp-run-all "Add dark mode" --skip-review

# No PR (just implement + commit)
/prp-core:prp-run-all "Add dark mode" --no-pr

# Resume from last failed step (requires state file)
/prp-core:prp-run-all --resume

# Override review-fix severity (default: critical,high,medium,suggestion)
/prp-core:prp-run-all "Add dark mode" --fix-severity critical,high

# Fully unattended (no user questions, uses best judgment)
/prp-core:prp-run-all "Add dark mode" --no-interact

# Preview steps + estimated token cost (no execution)
/prp-core:prp-run-all "Add dark mode" --dry-run
```

**Smart Plan Detection** (เมื่อใช้ `--issue`):
| Issue Scope | Action |
|-------------|--------|
| Small (score 0-1) | Skip plan — สร้าง stub plan อัตโนมัติ |
| Medium (score 2-3) | Fast-track plan |
| Large (score 4-5) | Full plan |

**Flow**:
```
[Issue] → Branch → [Smart Plan] → Implement → Commit → PR → Review/Fix Loop (→0 issues) → [Merge] → [Cleanup]
```

**Supported Flags**:

| Flag | Description |
|------|-------------|
| `--prp-path <path>` | Use existing plan, skip plan step |
| `--skip-plan` | Alias for `--prp-path` — prompts to select from available plans in `.prp-output/plans/` |
| `--fast` | Use fast-track plan mode (lighter codebase analysis, good for simple features) |
| `--resume` | Resume from last failed step using saved state |
| `--skip-review` | Skip review step |
| `--review-single-agent` | ใช้ `review-agents --single` แทน multi-agent (ประหยัด tokens) |
| `--verify` | รัน `prp-verify` ก่อน merge (บังคับอยู่แล้วเมื่อ PR head มี feature map) |
| `--qa-delegate=<agent>` | หลัง merge ส่ง QA ให้ agent |
| `--done` | หลัง QA รัน `prp-done` เพื่อปิด issue (ต้องใช้คู่กับ `--issue`) |
| `--no-pr` | Skip PR and review steps |
| `--fix-severity <levels>` | Override review-fix severity (default: `critical,high,medium,suggestion`) |
| `--no-interact` | ไม่ถามคำถาม — ใช้ best judgment สำหรับ requirements ที่คลุมเครือ, เลือก defaults อัตโนมัติ |
| `--dry-run` | Preview ทุก step ที่จะ run + estimated token cost โดยไม่ execute จริง |

**State Management**:

run-all สร้าง state file `.prp-output/state/run-all.state.md` เพื่อ track progress ระหว่าง run — ถ้า session crash สามารถใช้ `--resume` เพื่อ resume จาก step ที่ fail ได้ State file จะถูกลบอัตโนมัติเมื่อ workflow สำเร็จ

**Review-Fix Loop**:

หลัง review จะเข้า fix loop สูงสุด 2 รอบ — fix ทุก issues ที่ตรงกับ `FIX_SEVERITY` (default: critical, high, medium, suggestion ทุก level) ถ้ายังมี issues ที่แก้ไม่ได้หลังจาก 2 รอบจะหยุดและ report ว่าต้อง manual fix

**Token Optimization** (v2.1.0):

- Re-verify (Step 6.4) ใช้ `--since-last-review` สำหรับ incremental review — ประหยัด tokens โดย review เฉพาะ changes หลัง fix
- `--dry-run` แสดง preview ทุก step พร้อม estimated token cost ก่อน execute

---

## Feature Review

### 1. `/prp-core:prp-feature-review` - Feature & Code Review

**เมื่อไหร่ใช้**: Review package/folder — default รัน agents แบบ parallel; ใช้ `--single` เมื่อต้องการให้รันทีละ pass ใน session เดียว (ประหยัด tokens)

```bash
# Full review
/prp-core:prp-feature-review packages/web

# Quick review (code + security)
/prp-core:prp-feature-review src/features/auth --quick

# Focus เฉพาะด้าน
/prp-core:prp-feature-review packages/api --focus security

# ไม่ใช้ sub-agents
/prp-core:prp-feature-review packages/small --single

# Focus options: code, product, performance (perf), security, a11y, deps, obs, all
```

**Agents ที่ใช้**:
- code-reviewer
- security-reviewer
- product-ideas-agent
- performance-analyzer
- ตามเนื้อหาของ package: accessibility-reviewer, dependency-analyzer, silent-failure-hunter, observability-reviewer

**Output**: `.prp-output/reviews/feature-review-{name}-{date}.md`

---

### 2. `/prp-core:prp-review-agents` - PR Review

**เมื่อไหร่ใช้**: Review Pull Request ด้วยหลาย agents

```bash
# Review specific PR
/prp-core:prp-review-agents 123

# Review specific aspects
/prp-core:prp-review-agents 123 tests errors

# All in parallel
/prp-core:prp-review-agents 123 all parallel

# Single session: passes run one after another, no sub-agents
/prp-core:prp-review-agents 123 --single
```

`--single` ให้ review แบบ session เดียว (ประหยัด tokens) และเขียน artifact เป็น `pr-{NUMBER}-review-{tool}.md` — **ไม่นับ**เป็นหลักฐาน multi-agent (ไม่มี L2 comments และ marker) และใช้ร่วมกับ `--l2-comments` ไม่ได้

**Output**: `.prp-output/reviews/pr-{number}-agents-review.md`

**รอบการ review ตื่นครั้งเดียวเสมอ** (prp-framework#151): หนึ่งรอบ = caller ถูกปลุกหนึ่งครั้ง (dispatch ครั้งเดียว รอแบบ blocking ไม่มี status ping ระหว่างรอ) · (pass timebox กับตัวจำกัดจำนวนรอบแยกไปที่ #154)

**Advisory interrogate ก่อน R1 — เลิกใช้แล้ว** (agent-devops#1467): review เป็น static-only ไม่รันโค้ดของ PR อีกต่อไป Phase 2.0c เหลือเพียงบรรทัดคงที่ `INTERROGATE: disabled — review is static-only (agent-devops#1467)` ทุกกรณี (รวมถึงตอนไม่ใส่ flag) ไม่ได้เลือก ไม่ได้ launch ไม่ได้จับเวลา และไม่มีรายงาน แล้ว round ดำเนินต่อตามปกติ `--interrogate` / `--no-interrogate` ยังรับได้แต่ถูกละเลย ไม่ตั้งตัวแปรและไม่เข้า shell

---

### 3. `/prp-core:prp-verify` - Requirements Verification

**เมื่อไหร่ใช้**: ก่อน merge เพื่อยืนยันว่า PR ทำตาม acceptance criteria ครบ (จาก issue, plan หรือ `--criteria`)

```bash
/prp-core:prp-verify 25 --issue 87
/prp-core:prp-verify 25 --plan .prp-output/plans/feature.plan.md

# สร้าง feature map / re-prove entry ที่ stale
/prp-core:prp-verify 25 --init
/prp-core:prp-verify 25 --sync
/prp-core:prp-verify 25 --sync <id>
```

#### Feature map

project สามารถ commit ไฟล์ `.prp-verify/feature-map.yaml` ได้: หนึ่ง entry ต่อหนึ่ง feature ประกอบด้วย `match` (keywords), `paths` (ไฟล์ product), `exercise` (คำสั่งจริง) และ `expect` — schema อยู่ที่ `schemas/verify-map.schema.json` และ mechanics อยู่ที่ `scripts/prp-verify-map.sh` เมื่อมี map อยู่บน PR head:

- `prp-verify` ตัดสิน criteria ที่ match ด้วยการ **รัน** exercise ไม่ใช่ grep diff; entry ที่ environment ไม่พร้อมจะรายงาน **UNVERIFIED** และไม่มีวันเป็น PASS; entry ที่ stale ต้อง re-prove ด้วย `--sync`
- `run-all --merge` **บังคับ verify** ทุกครั้งที่ map อยู่บน PR head (ตรวจจาก commit ไม่ใช่ cwd) และไม่ merge ถ้า `criteria_unverified > 0` หรือ verify artifact ไม่ใช่ PASS/PARTIAL ของ head เดียวกัน
- `prp-qa` ใช้ exercise ใน map เป็น hint และใช้ `env` ของแต่ละ entry เป็นข้อกำหนดด้าน environment

---

### 4. `/prp-core:prp-done` - Issue Closure Gate

**เมื่อไหร่ใช้**: ปิด issue หลังผ่านครบทุก gate (PR merged, review artifact, verify artifact, Vera QA)

```bash
/prp-core:prp-done 87

# ข้าม Vera QA ต้องระบุเหตุผล (บันทึกลง audit log)
/prp-core:prp-done 87 --skip-vera --reason="no UI changes"
```

---

### 5. `/prp-core:prp-project-context` - Generate PROJECT.md

**เมื่อไหร่ใช้**: project ใหม่ หรือยังไม่มีเอกสารสรุป

```bash
/prp-core:prp-project-context
/prp-core:prp-project-context --from-prd path/to/prd.md
```

---

## Debugging & Issues

### 1. `/prp-core:prp-debug` - Root Cause Analysis

**เมื่อไหร่ใช้**: หา root cause ของ bug

```bash
# Debug specific issue
/prp-core:prp-debug "Login fails after session timeout"

# With error message
/prp-core:prp-debug "TypeError: Cannot read property 'id' of undefined"
```

**Output**: `.prp-output/debug/rca-{issue-slug}-{TIMESTAMP}.md`

---

### 2. `/prp-core:prp-issue-investigate` - Investigate Issue

**เมื่อไหร่ใช้**: วิเคราะห์ GitHub issue

```bash
# Investigate issue
/prp-core:prp-issue-investigate 45

# Or with URL
/prp-core:prp-issue-investigate https://github.com/org/repo/issues/45
```

**Output**: `.prp-output/issues/issue-{number}-{TIMESTAMP}.md`

---

### 3. `/prp-core:prp-issue-fix` - Fix from Investigation

**เมื่อไหร่ใช้**: Implement fix จาก investigation

```bash
# Fix from investigation artifact (find latest: ls -t .prp-output/issues/issue-45*.md | head -1)
/prp-core:prp-issue-fix 45
```

---

## Automation

### 1. `/prp-core:prp-cleanup` - Post-Merge Cleanup

**เมื่อไหร่ใช้**: หลัง PR ถูก merge แล้ว ต้องการลบ branch ทั้ง local และ remote

```bash
# Clean up current branch
/prp-core:prp-cleanup

# Clean up specific branch
/prp-core:prp-cleanup feat/user-auth

# Clean all merged branches
/prp-core:prp-cleanup --all

# Preview batch cleanup (no deletion)
/prp-core:prp-cleanup --all --dry-run
```

**กระบวนการ**:
1. Verify PR is merged via `gh` (ไม่ลบถ้า PR ยังไม่ merge)
2. **Archive artifacts** — manifest-first discovery (check `.prp-output/manifests/{BRANCH}.json` first, fallback to glob)
3. Delete local branch (`git branch -d`)
4. Delete remote branch (`git push origin --delete`)
5. Prune stale remote tracking refs (`git remote prune origin`)
6. **Remove orphaned state files** (`.prp-output/state/run-all.state.md` if references cleaned branch)

**Flags**:

| Flag | Description |
|------|-------------|
| `--all` | Clean up all local branches that are merged into main |
| `--dry-run` | Preview what would be deleted without executing |

**Safety**:
- Never deletes main/master branches
- Always verifies PR is merged before deleting
- `--dry-run` shows preview without executing
- Auto-switches off target branch if needed

---

## Best Practices

### 1. เริ่มจาก Plan เสมอ

```bash
# ✅ Good
/prp-core:prp-plan "Add feature X"
/prp-core:prp-implement plan.md

# ❌ Bad
# เขียน code โดยไม่มี plan
```

### 2. ใช้ Feature Review ก่อน Major Changes

```bash
# Review existing code ก่อน refactor
/prp-core:prp-feature-review packages/legacy --focus code
```

### 3. Commit บ่อย, Commit เล็ก

```bash
# ✅ Good - commit หลังแต่ละ task
/prp-core:prp-commit "Add auth middleware"
/prp-core:prp-commit "Add login endpoint"

# ❌ Bad - commit ทุกอย่างพร้อมกัน
/prp-core:prp-commit "Add entire auth system"
```

### 4. ใช้ --quick สำหรับ Quick Feedback

```bash
# Quick review ระหว่างทำงาน
/prp-core:prp-feature-review src/feature --quick

# Full review ก่อน PR
/prp-core:prp-feature-review src/feature
```

### 5. Token Optimization

```bash
# Single session (ประหยัด tokens)
/prp-core:prp-feature-review packages/small --single

# Parallel agents (default; ใช้ tokens มากกว่า)
/prp-core:prp-feature-review packages/critical
```

---

## Permissions & Unattended Mode (Claude Code)

### ปัญหา: Permission Prompts ระหว่าง Workflow

เมื่อรัน PRP workflows (โดยเฉพาะ `run-all`) Claude Code จะถามขอ permission ทุกครั้งที่ใช้ tools เช่น edit file, run bash command ทำให้ workflow ถูกขัดจังหวะบ่อย

มี 3 ระดับในการจัดการ:

| ระดับ | วิธี | ความเสี่ยง | เหมาะกับ |
|-------|------|-----------|----------|
| **1. Allowlist (แนะนำ)** | `.claude/settings.json` | ต่ำ — allow เฉพาะ commands ที่ต้องใช้ | Dev ทั่วไป |
| **2. `--no-interact`** | PRP flag | ไม่มี — แค่ไม่ถาม questions ใน prompt | ทุกกรณี |
| **3. `--dangerously-skip-permissions`** | Claude CLI flag | สูง — ข้ามทุก permission | CI/CD only |

### วิธีที่ 1: Allowlist Permissions (แนะนำ)

มี 2 ระดับให้เลือกตาม trust level:

#### 1a. Scoped Config (แนะนำสำหรับ team)

จำกัด `rm` และ `sed` ให้ทำงานได้เฉพาะใน PRP directories:

```json
{
  "permissions": {
    "allow": [
      "Bash(git *)",
      "Bash(gh *)",
      "Bash(ls *)",
      "Bash(mkdir *)",
      "Bash(mv *)",
      "Bash(cp *)",
      "Bash(cat *)",
      "Bash(test *)",
      "Bash(find *)",
      "Bash(stat *)",
      "Bash(date *)",
      "Bash(head *)",
      "Bash(wc *)",
      "Bash(tree *)",
      "Bash(echo *)",
      "Bash(grep *)",
      "Bash(jq *)",
      "Bash(chmod *)",
      "Bash(ln *)",
      "Bash(mktemp*)",
      "Bash(rm -rf .prp-output/*)",
      "Bash(sed -i* .prp-output/*)",
      "Bash(npm *)",
      "Bash(npx *)",
      "Bash(bun *)",
      "Bash(pnpm *)",
      "Bash(yarn *)"
    ],
    "deny": []
  }
}
```

> **หมายเหตุ**: Config นี้ scope `rm` ให้ลบได้เฉพาะ PRP artifacts และ state files (`.prp-output/*`) และ scope `sed` ให้แก้ไขได้เฉพาะ artifacts เท่านั้น

#### 1b. Full Trust Config (solo dev / CI ที่ควบคุม environment เอง)

```json
{
  "permissions": {
    "allow": [
      "Bash(git *)",
      "Bash(gh *)",
      "Bash(ls *)",
      "Bash(mkdir *)",
      "Bash(mv *)",
      "Bash(cp *)",
      "Bash(rm *)",
      "Bash(cat *)",
      "Bash(test *)",
      "Bash(find *)",
      "Bash(stat *)",
      "Bash(date *)",
      "Bash(head *)",
      "Bash(wc *)",
      "Bash(tree *)",
      "Bash(echo *)",
      "Bash(grep *)",
      "Bash(sed *)",
      "Bash(jq *)",
      "Bash(chmod *)",
      "Bash(ln *)",
      "Bash(mktemp*)",
      "Bash(npm *)",
      "Bash(npx *)",
      "Bash(bun *)",
      "Bash(pnpm *)",
      "Bash(yarn *)"
    ],
    "deny": []
  }
}
```

> **คำเตือน**: `Bash(rm *)` และ `Bash(sed *)` แบบ wildcard เต็มให้ AI ลบหรือแก้ไขไฟล์ใดก็ได้ในระบบ — ใช้เฉพาะ solo dev ที่เข้าใจความเสี่ยง หรือใน CI environment ที่ควบคุม

**เพิ่มเติมตาม tech stack:**

```json
// Python projects — เพิ่ม:
"Bash(python *)", "Bash(pytest *)", "Bash(mypy *)",
"Bash(ruff *)", "Bash(uv *)", "Bash(pip *)"

// Rust projects — เพิ่ม:
"Bash(cargo *)"

// Go projects — เพิ่ม:
"Bash(go *)"

// Integration tests — เพิ่ม:
"Bash(curl *)", "Bash(sleep *)", "Bash(kill *)"
```

### วิธีที่ 2: `--no-interact` Flag

`--no-interact` เป็น PRP flag ที่ป้องกัน orchestrator ถามคำถามผ่าน AskUserQuestion:

```bash
/prp-core:prp-run-all "Add feature X" --no-interact
```

**ทำอะไร**: ไม่ถามเรื่อง ambiguous requirements, template selection, stale state — ใช้ best judgment แทน

**ไม่ทำอะไร**: ไม่ข้าม Claude Code permission prompts (ต้องใช้ร่วมกับวิธีที่ 1)

**แนะนำ**: ใช้ `--no-interact` + allowlist config ร่วมกันสำหรับ smooth workflow

### วิธีที่ 3: `--dangerously-skip-permissions` (CI/CD เท่านั้น)

```bash
claude --dangerously-skip-permissions "/prp-core:prp-run-all Add feature X --no-interact"
```

> **คำเตือน**: Flag นี้ข้ามทุก permission prompt — ทุก tool call จะ execute โดยไม่ถาม รวมถึง destructive commands. ใช้เฉพาะใน isolated environment (CI/CD, containers, VMs) เท่านั้น

| สถานการณ์ | วิธีที่แนะนำ |
|-----------|-------------|
| Dev ใช้เอง, interactive | Allowlist + ไม่ต้อง `--no-interact` |
| Dev ใช้เอง, ปล่อยรัน | Allowlist + `--no-interact` |
| CI/CD pipeline | `--dangerously-skip-permissions` + `--no-interact` |
| Demo/showcase | Allowlist + `--no-interact` |

---

## Troubleshooting

### Command ไม่ทำงาน

1. ตรวจสอบว่ารัน `./scripts/install.sh` แล้ว
2. ตรวจสอบว่า symlinks ถูกต้อง:
   ```bash
   ls -la .claude/commands/prp-core/
   ```

### Plan ไม่ถูกต้อง

1. ให้ข้อมูลเพิ่มเติม:
   ```bash
   /prp-core:prp-plan "Add X feature with Y approach using Z library"
   ```
2. ใช้ PRD ก่อน:
   ```bash
   /prp-core:prp-prd "Add X feature"
   # Then use the PRD
   /prp-core:prp-plan --prd .prp-output/prds/x-prd.md
   ```

### Implementation Fails

1. ตรวจสอบ validation errors ใน report
2. Fix manually และ re-run:
   ```bash
   /prp-core:prp-implement plan.md --continue
   ```

### Agents ไม่ทำงาน

1. ตรวจสอบ `.claude/agents/` มี agent files:
   ```bash
   ls -la .claude/agents/
   ```
2. รัน install อีกครั้ง:
   ```bash
   cd .prp && ./scripts/install.sh
   ```

### Agent files แสดงเป็น `T` (typechange) ใน `.prp/adapters/claude-code-agents/`

เกิดจาก install.sh เวอร์ชันเก่ามี bug ด้าน bash `||`/`&&` operator precedence ทำให้ `rm` ถูกเรียกบน regular files แล้วสร้าง self-referencing symlinks แทนที่ใน `.prp/adapters/claude-code-agents/`

**แก้ไข** (3 ขั้นตอน):
```bash
# 1. Restore damaged files จาก git
git -C .prp checkout -- adapters/claude-code-agents/

# 2. Pull install.sh ที่ fix แล้ว
git -C .prp pull origin main

# 3. Re-install (auto-recover + migrate directory symlink)
cd .prp && ./scripts/install.sh && cd ..
```

`install.sh` เวอร์ชันใหม่จะ auto-detect และ restore typechanged files ทุกครั้งที่รัน รวมถึง migrate `.claude/agents` จาก directory symlink → real directory + per-file symlinks

---

## Updating & Re-install

### อัพเดท Framework (Submodule + Symlinks)

```bash
cd .prp && git pull origin main && cd ..
# Command content อัพเดทอัตโนมัติผ่าน symlinks!
```

### อัพเดท Major Version (มีการเปลี่ยน directory structure)

```bash
cd .prp && git pull origin main && ./scripts/install.sh && cd ..
```

> **เมื่อไหร่ต้องรัน install.sh ใหม่**: เมื่อมีการเปลี่ยน directory structure, เพิ่ม commands/agents ใหม่, หรือแก้ไข .gitignore rules

### อัพเดท Framework (Hard Copy)

```bash
cd .prp && git pull origin main && ./scripts/sync.sh && cd ..
```

### ติดตั้งใหม่ทั้งหมด (Re-install)

ถ้า symlinks หรือ config มีปัญหา:

```bash
cd .prp && ./scripts/install.sh && cd ..
```

### Migrate Artifacts จาก Version เก่า

ถ้าเคยใช้ `.claude/PRPs/` หรือ `.ai-workflows/` (ก่อน v2.0):

```bash
cd .prp && ./scripts/migrate-artifacts.sh && cd ..
```

Script จะ copy artifacts เก่าไปยัง `.prp-output/` โดยไม่ลบต้นฉบับ

> **ดูรายละเอียดทุก script:** [docs/SCRIPTS-REFERENCE.md](SCRIPTS-REFERENCE.md)

---

## Artifacts Location

```
.prp-output/
├── prds/              # Product Requirements Documents
│   └── drafts/        # Draft PRDs
├── designs/           # Design Documents
├── plans/             # Implementation Plans
│   └── completed/     # Archived plans
├── reports/           # Implementation Reports
├── reviews/           # Review Reports
│   ├── feature-context-*.md  # Cached context (feature review)
│   └── pr-context-*.md       # Pre-generated PR context (implement)
└── issues/            # Issue investigations
```

---

## Quick Reference

### Development (`/prp-core:`)

| Task | Command |
|------|---------|
| สร้าง PRD | `/prp-core:prp-prd "description"` |
| สร้าง Design | `/prp-core:prp-design prd-path` |
| สร้าง Plan | `/prp-core:prp-plan "description"` |
| Implement | `/prp-core:prp-implement plan-path` |
| Commit | `/prp-core:prp-commit` |
| Create PR | `/prp-core:prp-pr` |
| Review PR | `/prp-core:prp-review-agents 123` (`--single` = session เดียว) |
| แก้ไข Review Issues | `/prp-core:prp-review-fix 123` |
| Full workflow | `/prp-core:prp-run-all "description"` |
| Full workflow (resume) | `/prp-core:prp-run-all --resume` |
| Full workflow (unattended) | `/prp-core:prp-run-all "description" --no-interact` |
| Post-merge cleanup | `/prp-core:prp-cleanup` |
| Batch cleanup (all merged) | `/prp-core:prp-cleanup --all` |

### Review (`/prp-core:`)

| Task | Command |
|------|---------|
| Quick Review | `/prp-core:prp-feature-review path --quick` |
| Full Review | `/prp-core:prp-feature-review path` |
| PR Review | `/prp-core:prp-review-agents 123` |

---

*Document version: 2.0*
*Last updated: 2026-03-16*
