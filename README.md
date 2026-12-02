# PRP Framework

**Prompt-Run-Perfect** — Cross-tool AI workflow framework for development, marketing, and business operations.

> **Prompt** your intent. **Run** it with any AI tool. **Perfect** the results through automated review loops.

**Latest release:** v2.15.2 — see [CHANGELOG](CHANGELOG.md)

## Overview

PRP (Prompt-Run-Perfect) is a portable, tool-agnostic workflow framework that turns AI coding tools into structured, quality-driven pipelines. It works with Claude Code, Codex, OpenCode, Gemini CLI, Google Antigravity, Kimi, and any other AI tool — providing consistent workflows across platforms for software development, marketing, sales, and business strategy.

The core philosophy: every task follows the same loop — **prompt** the AI with structured commands, **run** the workflow through automated stages, and **perfect** the output via iterative review-fix cycles until quality gates pass.

### Key Features

✅ **Cross-Tool Compatibility** - Works with Claude Code, Codex, OpenCode, Gemini CLI, Kimi, and more
✅ **Portable Design** - Use as Git submodule or template
✅ **Tool-Specific Naming** - Parallel artifact creation for comparison
✅ **Complete Workflows** - PRD → Design → Plan → Implement → Review → Commit → PR
✅ **Iterative Perfection** - Ralph autonomous loop, review-fix cycles, and multi-agent validation until all quality gates pass
✅ **Advisory Interrogate Pass** - In review round 1, `review-agents` can run a selector-gated, bwrap-sandboxed adversary pass (Phase 2.0c); its report is advisory only and never posted to the PR
✅ **Quality Built-in** - TDD approach, conditional design docs, pre-commit checks, security/performance validation
✅ **100% Workflow Parity** - 32 commands across all 6 adapters (22 core + 4 marketing + 5 bot + 1 meta), auto-generated from canonical prompts to guarantee zero drift
✅ **Auto-Generation** - Single source of truth in `prompts/` — edit once, generate all 6 adapters with `scripts/generate-adapters.py`
✅ **Token Optimization** - Helper scripts (prp-validate, prp-diff, prp-state) reduce ~99K tokens per run-all cycle via compact output, parallel execution, and structural diffs
✅ **Monorepo Support** - Auto-detects pnpm workspaces, Turborepo, Nx, Lerna. `--package` flag scopes plan/implement/run-all to a specific package
✅ **31 Specialized Agents** - Development, security, marketing, sales, strategy, and business operations agents
✅ **Beyond Code** - Marketing automation, AI Bot design, sales enablement, and business strategy command packs

## Quick Start

### Installation via Git Submodule

Best for team projects where everyone needs PRP workflows.

```bash
# Add PRP Framework as submodule
git submodule add https://github.com/gobikom/prp-framework .prp

# Run installation script
cd .prp && ./scripts/install.sh && cd ..

# Start using workflows
/prp-core:plan "Add user authentication"
```

### Configure Permissions (Claude Code)

ลด permission prompts ระหว่าง workflow โดยเพิ่ม allowlist ใน `.claude/settings.json`:

```json
{
  "permissions": {
    "allow": [
      "Bash(git *)", "Bash(gh *)", "Bash(ls *)", "Bash(mkdir *)",
      "Bash(mv *)", "Bash(cp *)", "Bash(cat *)",
      "Bash(test *)", "Bash(find *)", "Bash(date *)", "Bash(head *)",
      "Bash(echo *)", "Bash(grep *)", "Bash(jq *)",
      "Bash(npm *)", "Bash(npx *)", "Bash(bun *)",
      "Bash(rm -rf .prp-output/*)",
      "Bash(sed -i* .prp-output/*)"
    ]
  }
}
```

> `Bash(rm *)` และ `Bash(sed *)` แบบ wildcard เต็มให้ AI ลบ/แก้ไขไฟล์ใดก็ได้ — ใช้ scoped version ข้างต้นสำหรับ team และดู full config + tiered options ที่ [USER-GUIDE.md — Permissions](docs/USER-GUIDE.md#permissions--unattended-mode-claude-code)

### Installation via Local Clone (Recommended for Deploy)

Best for projects deployed to Railway, Vercel, etc. — nothing PRP-related goes to CI/CD.

```bash
# Clone framework locally (not tracked by git)
git clone https://github.com/gobikom/prp-framework .prp

# Run installation script
cd .prp && ./scripts/install.sh && cd ..

# Start using workflows
/prp-core:plan "Add user authentication"
```

### Installation via Template

```bash
# Use this repository as template on GitHub
gh repo create my-project --template gobikom/prp-framework

# Or manually copy
cp -r prp-framework/* my-project/
```

## Available Workflows

| Workflow | Description | When to Use |
|----------|-------------|-------------|
| **PRD** | Interactive PRD generator | Need product spec before planning |
| **Design** | Technical design doc (optional) | Complex features needing architecture blueprint |
| **Plan** | Implementation plan with validation | Starting a new feature |
| **Implement** | Execute plan with validation loops | Have a plan, ready to code |
| **Ralph** | Autonomous loop until all validations pass | Complex features where first-pass impl may fail |
| **Review** | Multi-pass PR code review (11 passes: code, security, deps, docs, tests, comments, errors, types, perf, a11y, simplify); R1 adds a selector-gated advisory interrogate pass (`--interrogate` / `--no-interrogate`) | PR created, need review |
| **Review Fix** | Auto-fix all review issues to PR branch | After review, fix critical/high/medium/suggestions |
| **Commit** | Smart staging + conventional commit | Code ready to commit |
| **PR** | Create pull request | Ready to push |
| **Rollback** | Safely undo implementation changes (--soft / --hard with stash backup / --restore) | Implementation went wrong |
| **Project Context** | Generate PROJECT.md — compact project docs for AI + human | New project or missing docs |
| **Cleanup** | Post-merge cleanup (delete branches, verify merge, auto-update PROJECT.md, `--all` / `--dry-run`) | After PR merged |
| **Verify** | Requirements traceability — checks PR diff against acceptance criteria from issue or plan; runs mapped behavioural checks when a `.prp-verify/feature-map.yaml` exists (`--init` builds one, `--sync` re-proves stale entries; env-limited criteria report UNVERIFIED, never PASS) | Before merge to confirm all criteria are implemented |
| **Done** | Issue closure gate — verifies PR merged, review artifact, verify artifact, and Vera QA before closing | After QA to formally close the issue |
| **Run All** | Full workflow end-to-end (supports `--fast`, `--skip-plan`, `--ralph`, `--review-single-agent`, `--resume`, `--fix-severity`, `--no-interact`, `--dry-run`, `--verify`, `--qa-delegate=<agent>`, `--done`) | Complete automation |

### Feature map

A project can commit `.prp-verify/feature-map.yaml`: one entry per feature with `match` keywords, product `paths`, an `exercise` (a real command) and an `expect`. When the map exists on the PR head:

- `{TOOL}:verify` judges matched criteria by **running** the exercise (`scripts/prp-verify-map.sh`), not by grepping the diff; env-limited entries report **UNVERIFIED** and never PASS; stale entries are re-proved via `--sync`.
- `run-all --merge` **forces verify** whenever the map is present on the PR head (detected on the commit, not the cwd) and refuses to merge with `criteria_unverified > 0` or a verify artifact that is not same-head PASS/PARTIAL.
- `{TOOL}:qa` uses mapped exercises as hints and each entry's `env` as the environment requirement.

Build the map with `/prp-core:verify <pr> --init`, re-prove it with `--sync`; the mechanics live in `scripts/prp-verify-map.sh` (schema: `schemas/verify-map.schema.json`).

## Tool Support

### Claude Code
```bash
# Core Workflows (/prp-core:*)
/prp-core:prd                                              # Interactive PRD generation
/prp-core:plan Add JWT authentication                      # Create plan (full)
/prp-core:plan "simple bug fix" --fast                     # Create plan (fast-track)
/prp-core:implement plan.md                                # Execute plan (one-shot)
/prp-core:ralph plan.md                                    # Execute plan (autonomous loop until pass)
/prp-core:ralph plan.md --max-iterations 10                # Ralph with custom iterations
/prp-core:ralph-cancel                                     # Cancel active ralph loop
/prp-core:rollback                                         # Undo changes (interactive)
/prp-core:rollback --hard                                  # Revert to origin/main (stash backup first)
/prp-core:rollback --restore                               # Restore from rollback stash
/prp-core:project-context                                   # Generate PROJECT.md from code + PRDs
/prp-core:project-context --from-prd path/to/prd.md        # Generate from specific PRD
/prp-core:cleanup                                          # Clean up branch + auto-update PROJECT.md
/prp-core:cleanup --all --dry-run                          # Preview batch cleanup of all merged branches
/prp-core:run-all Add JWT auth                             # Full workflow (plan→implement→commit→PR→review)
/prp-core:run-all --issue 87 --merge                       # Issue-driven: fetch→implement→review→merge→cleanup
/prp-core:run-all --issue 42 --merge --no-interact         # Fully autonomous issue lifecycle
/prp-core:run-all Add JWT auth --fast                      # Full workflow with fast-track plan
/prp-core:run-all --skip-plan                              # Select existing plan, then implement
/prp-core:run-all Add JWT auth --ralph                     # Full workflow using ralph loop
/prp-core:run-all Add JWT auth --resume                    # Resume from last failed step
/prp-core:run-all Add JWT auth --review-single-agent        # Single-agent review (saves tokens)
/prp-core:run-all Add JWT auth --fix-severity critical     # Override review-fix severity
/prp-core:run-all --issue 55 --max-review-rounds 3 --merge # Custom review rounds + merge
/prp-core:run-all Add JWT auth --no-interact               # Fully unattended (no questions asked)
/prp-core:run-all Add JWT auth --dry-run                   # Preview steps + token estimate (no execution)
/prp-core:run-all --issue 87 --merge --verify              # Full workflow + requirements verification before merge
/prp-core:run-all --issue 87 --merge --verify --qa-delegate=vera --done  # Full autonomous lifecycle with QA + issue closure
/prp-core:verify 25 --issue 87                             # Check PR diff implements all acceptance criteria
/prp-core:verify 25 --plan .prp-output/plans/feature.plan.md  # Verify against plan criteria
/prp-core:verify 25 --init                                 # Build .prp-verify/feature-map.yaml from existing suites/CLIs
/prp-core:verify 25 --sync                                 # Re-prove stale feature-map entries (or --sync <id> for one)
/prp-core:done 87                                          # Close issue after all gates pass (merged, reviewed, verified, QA)
/prp-core:done 87 --skip-vera --reason="no UI changes"     # Close issue bypassing Vera QA gate (audit-logged)
/prp-core:review-agents 25                                 # Multi-agent PR review
/prp-core:review-agents 25 --interrogate                   # Force the advisory pre-R1 interrogate
/prp-core:review-agents 25 --no-interrogate                # Skip the advisory pre-R1 interrogate
/prp-core:review-fix 25                                    # Count the initial review in the two-round limit
/prp-core:review-fix 25 --single-pass                      # Fix once, exit (pre-2026-04-17 behavior)
/prp-core:review-fix 25 --severity critical,high           # Narrow severity (implicitly single-pass)
/prp-core:commit                                           # Smart commit
/prp-core:pr                                               # Create PR

# Marketing Commands (/prp-mkt:*)
/prp-mkt:landing                       # Landing page analysis
/prp-mkt:demo                          # Demo environment setup
/prp-mkt:pitch                         # Pitch deck generation
/prp-mkt:competitor                    # Competitive analysis

# AI Bot Commands (/prp-bot:*)
/prp-bot:intent                        # Chatbot intent design
/prp-bot:flow                          # Conversation flow design
/prp-bot:prompt-eng                    # Prompt engineering
/prp-bot:voice-ux                      # Voice UX design
/prp-bot:integration                   # Integration planning
```

### Codex
```bash
$prp-prd Add usage metrics
$prp-design .prp-output/prds/metrics-prd.md
$prp-plan Add JWT authentication
$prp-implement plan.md
$prp-review 25
$prp-review-fix 25
$prp-commit
$prp-pr
```

### OpenCode / Gemini
```bash
/prp:prd Add usage metrics
/prp:design .prp-output/prds/metrics-prd.md
/prp:plan Add JWT authentication
/prp:implement plan.md
/prp:review 25
/prp:review-fix 25
/prp:commit
/prp:pr
```

### Google Antigravity
```bash
/prp-prd Add usage metrics
/prp-design .prp-output/prds/metrics-prd.md
/prp-plan Add JWT authentication
/prp-implement plan.md
/prp-review 25
/prp-review-fix 25
/prp-commit
/prp-pr
```

### Kimi / Other Tools
Use natural language:
```
"Create a PRD for usage metrics dashboard"
"Create a design doc for the PRD at ..."
"Create a plan for adding JWT authentication"
"Implement the plan at ..."
"Fix review issues for PR #25"
```

## Architecture

```
prp-framework/
├── prompts/                    # Source prompts (tool-agnostic)
│   ├── prd.md
│   ├── design.md
│   ├── plan.md
│   ├── implement.md
│   ├── review.md
│   ├── review-fix.md
│   ├── commit.md
│   ├── pr.md
│   ├── cleanup.md
│   ├── run-all.md
│   ├── ralph.md
│   ├── debug.md
│   ├── rollback.md
│   ├── issue-investigate.md
│   ├── issue-fix.md
│   ├── feature-review.md
│   ├── verify.md
│   ├── done.md
│   └── qa.md
├── adapters/                   # Tool-specific adapters
│   ├── claude-code/            # Claude Code core commands (22 commands, auto-generated)
│   ├── claude-code-marketing/  # Marketing commands (4 commands)
│   ├── claude-code-bot/        # AI Bot commands (5 commands)
│   ├── claude-code-agents/     # Claude Code agents (30 agents)
│   ├── claude-code-skills/     # Claude Code skills (1 skill)
│   ├── claude-code-hooks/      # Claude Code hooks (Ralph stop)
│   ├── claude-code-plugin/     # Claude Code plugin metadata
│   ├── codex/                  # Codex skills (16 skills)
│   ├── opencode/               # OpenCode commands (16 commands)
│   ├── gemini/                 # Gemini commands (16 commands)
│   ├── antigravity/            # Antigravity workflows (16 workflows)
│   ├── thclaws/                # thClaws skills (32 skills)
│   └── generic/                # AGENTS.md for Kimi and other AI tools (natural language)
├── docs/                       # Documentation
│   └── SCRIPTS-REFERENCE.md   # Detailed script docs
├── scripts/                    # Installation & utility scripts
│   ├── install.sh             # Install PRP to target project
│   ├── generate-adapters.py   # Generate all 6 adapters from prompts/
│   ├── prp-validate.sh        # Parallel validation with compact JSON output
│   ├── prp-diff.sh            # Structural diff for review (compact markdown)
│   └── prp-state.sh           # Compact state management for run-all
└── LICENSE
```

## Artifacts

All tools produce artifacts in `.prp-output/`:

```
.prp-output/
├── prds/
│   ├── drafts/          # Draft PRDs with tool suffixes
│   └── {name}-prd.md    # Final merged PRD
├── designs/             # Design docs (optional reference)
├── plans/               # Implementation plans
│   └── completed/
├── reports/             # Implementation reports
└── reviews/             # PR review reports
```

**Tool-Specific Naming:**
- Claude Code: `-agents` suffix (e.g., `jwt-prd-agents.md`)
- Codex: `-codex` suffix
- OpenCode: `-opencode` suffix
- Gemini: `-gemini` suffix
- Kimi/Generic: timestamp-based (e.g., `jwt-report-20260210-1430.md`)

## Updating Framework

> For detailed documentation on all scripts, see [docs/SCRIPTS-REFERENCE.md](docs/SCRIPTS-REFERENCE.md).

### With Submodule (Symlinks)

```bash
cd .prp && git pull --rebase origin main && cd ..
# Command content updates automatically via symlinks!
```

**After major version updates** (re-run install to update directory structure, .gitignore, and migrate agent/hook symlinks):

```bash
cd .prp && git pull --rebase origin main && ./scripts/install.sh && cd ..
```

> If agent files appear as changes in `.prp/adapters/claude-code-agents/` after updating, re-run `install.sh` — it will automatically migrate the old whole-directory symlink for `.claude/agents/` to per-file symlinks.

### With Local Clone

```bash
cd .prp && git pull --rebase origin main && cd ..
```

### With Submodule (Hard Copy)

```bash
cd .prp && git pull --rebase origin main && ./scripts/sync.sh && cd ..
```

### With Template

Manual update — copy new files from framework repo.

### Re-install from Scratch

If something is broken, force a clean re-install:

```bash
cd .prp && ./scripts/install.sh && cd ..
```

### Troubleshooting: "divergent branches" error

If you see `fatal: Need to specify how to reconcile divergent branches`, your `.prp` directory has local commits. Since `.prp` is a read-only framework, reset to remote:

```bash
cd .prp && git fetch origin && git reset --hard origin/main && cd ..
```

To prevent this in future pulls:

```bash
cd .prp && git config pull.rebase true && cd ..
```

## Documentation

- [Getting Started Guide](docs/GETTING_STARTED.md) - Step-by-step setup
- [User Guide](docs/USER-GUIDE.md) - Complete command reference (31 commands)
- [Agents Guide](docs/AGENTS-GUIDE.md) - How to use 30 specialized agents with strategy workflows
- [Workflows Documentation](docs/WORKFLOWS.md) - Detailed workflow descriptions
- [Contributing Guide](docs/CONTRIBUTING.md) - How to contribute
- [Changelog](CHANGELOG.md) - Version history

## Attribution

This framework is derived from [PRPs-agentic-eng](https://github.com/Wirasm/PRPs-agentic-eng) by Wirasm.

Significant modifications and enhancements by gobikom team:
- Added Design Doc workflow
- Cross-tool adapters (Codex, OpenCode, Gemini, thClaws, Kimi)
- Tool-specific naming conventions for parallel generation
- Portable submodule architecture
- Comprehensive documentation

## License

MIT License - see [LICENSE](LICENSE) file for details.

Original work Copyright (c) 2024 Wirasm
Modified work Copyright (c) 2025 gobikom

## Support

- Issues: [GitHub Issues](https://github.com/gobikom/prp-framework/issues)
- Discussions: [GitHub Discussions](https://github.com/gobikom/prp-framework/discussions)
- Documentation: [docs/](docs/)
