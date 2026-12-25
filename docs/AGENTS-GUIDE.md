# Agents Guide - คู่มือการใช้งาน Agents

คู่มือนี้อธิบายวิธีใช้งาน 16 agents ใน PRP (Prompt-Run-Perfect) Framework พร้อม workflow ตัวอย่าง

---

## สารบัญ

1. [ภาพรวม Agents](#ภาพรวม-agents)
2. [Development Agents](#development-agents-16-agents)
3. [Strategy Workflows](#strategy-workflows)
4. [Use Cases](#use-cases)
5. [Best Practices](#best-practices)

---

## ภาพรวม Agents

### จำนวน Agents ทั้งหมด: 16

| Category | Count | Model | Purpose |
|----------|-------|-------|---------|
| Development | 16 | Sonnet/Opus | Code review, analysis, testing |

### Model Selection

| Model | ใช้กับ | ทำไม |
|-------|--------|------|
| **Opus** | Strategic agents | ต้องการ reasoning ลึก, creative thinking |
| **Sonnet** | Technical agents | เร็วกว่า, ถูกกว่า, เพียงพอสำหรับ pattern matching |

---

## Development Agents (16 agents)

### Code Quality

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **code-reviewer** | Review code quality, patterns | ก่อน commit, PR review |
| **code-simplifier** | Simplify complex code | หลัง implement, refactoring |
| **comment-analyzer** | ตรวจสอบ comments accuracy | Documentation review |

**Workflow: Code Review**
```
code-reviewer → code-simplifier → comment-analyzer
```

### Code Analysis

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **codebase-analyst** | Deep analysis, architecture | เข้าใจ codebase ใหม่ |
| **codebase-explorer** | Find files, patterns | ค้นหา code |
| **dependency-analyzer** | Analyze dependencies | Security audit, updates |

**Workflow: Codebase Understanding**
```
codebase-explorer → codebase-analyst → dependency-analyzer
```

### Security & Performance

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **security-reviewer** (Opus) | OWASP vulnerabilities | Security audit, PR review |
| **performance-analyzer** | Performance bottlenecks | Optimization |
| **silent-failure-hunter** | Find hidden errors | Error handling review |

**Workflow: Security Audit**
```
security-reviewer → silent-failure-hunter → dependency-analyzer
```

### Testing & Types

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **pr-test-analyzer** | Analyze test coverage | PR review |
| **type-design-analyzer** | Type system design | TypeScript/type review |

### Documentation & Accessibility

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **docs-impact-agent** | Update affected docs | หลัง code changes |
| **accessibility-reviewer** | A11y compliance | UI review |

### Observability & Research

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **observability-reviewer** | Logging, monitoring | Production readiness |
| **web-researcher** | Research topics online | Need external info |

### Product Ideas

| Agent | Purpose | เมื่อไหร่ใช้ |
|-------|---------|-------------|
| **product-ideas-agent** (Opus) | Feature ideas, UX improvements | Product planning |

---

## Strategy Workflows

### Workflow: Product Development

**เหมาะกับ**: ต้องการ build/improve product

```
Research:
├── product-ideas-agent → Feature ideas
└── web-researcher → Market research

Development:
├── codebase-analyst → Understand codebase
├── code-reviewer → Review code quality
└── security-reviewer → Security review

Launch:
└── docs-impact-agent → Update documentation
```

---

## Use Cases

### Use Case: "ต้องการ Review Code ก่อน Deploy"

**Step-by-step**:

1. **Security Review**
   ```
   Prompt: "ใช้ security-reviewer
   review code ใน src/api/ สำหรับ vulnerabilities"
   ```

2. **Code Quality**
   ```
   Prompt: "ใช้ code-reviewer
   review code quality และ patterns"
   ```

3. **Performance**
   ```
   Prompt: "ใช้ performance-analyzer
   identify performance bottlenecks"
   ```

4. **Test Coverage**
   ```
   Prompt: "ใช้ pr-test-analyzer
   analyze test coverage และ gaps"
   ```

---

## Best Practices

### 1. เลือก Agent ที่ถูกต้อง

| ถ้าต้องการ... | ใช้ Agent |
|--------------|-----------|
| Review code | code-reviewer + security-reviewer |

### 2. Combine Agents for Better Results

**Good Combinations**:
```
code-reviewer → security-reviewer → performance-analyzer
```

### 3. Iterate Based on Results

```
1. Use agent → Get output
2. Review output → Identify gaps
3. Refine prompt → Use again
4. Implement → Measure results
5. Adjust strategy
```

### 4. Save Successful Prompts

เก็บ prompts ที่ได้ผลดีไว้ใช้ซ้ำ:
```
/my/prompts/
└── review-checklists.md
```

### 5. Model Selection Guide

| Situation | Recommended Model |
|-----------|-------------------|
| Strategic decisions | Opus |
| Creative content | Opus |
| Code review | Sonnet (faster) |
| Quick tasks | Haiku (cheapest) |
| Complex analysis | Opus |

---

## Quick Reference

### Agent Categories

```
Development (16):
├── Quality: code-reviewer, code-simplifier, comment-analyzer
├── Analysis: codebase-analyst, codebase-explorer, dependency-analyzer
├── Security: security-reviewer, silent-failure-hunter
├── Performance: performance-analyzer
├── Testing: pr-test-analyzer, type-design-analyzer
├── Docs: docs-impact-agent, accessibility-reviewer
├── Observability: observability-reviewer
├── Research: web-researcher
└── Product: product-ideas-agent
```

---

*Document version: 1.1*
*Last updated: 2026-02-09*
