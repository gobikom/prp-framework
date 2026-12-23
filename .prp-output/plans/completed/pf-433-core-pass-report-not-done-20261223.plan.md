---
status: complete
runner: bats
mode: fast-track
issue: gobikom/prp-framework#433
---

# Plan: core review passes cannot end via done(summary) (pf#433)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

`/prp-core:prp-review-agents --l2-comments` core passes (code-reviewer, security-reviewer, silent-failure-hunter) sometimes end via chela's task-state tools (`set_task_goal` → `task_phase` → `update_task_ac` → `done(summary)`) and never write the structured report as the final message. The pass is classified `failed`, the one re-dispatch fails the same way, and the round ends incomplete (5 clienta PRs, Claude and GLM panes alike).

Fix in two layers:
1. **Tool layer** — give the three core reviewer agent definitions an explicit `tools: Read, Grep, Glob, Bash` frontmatter allowlist. chela (`crates/chela-tools/src/agent_defs.rs::allowed_for`) grants a subagent `parent ∩ def.tools` (after mapping Read→read_file, Grep→grep_search, Glob→glob_search, Bash→bash), so `set_task_goal`, `task_phase`, `update_task_ac` and `done` are no longer granted. Claude Code honours the same `tools:` key.
2. **Prompt layer** — add the mitigation proven on clienta#2432 (R1 and R2 3/3 structured reports) to each of the three core dispatch prompts in `prompts/review-agents.md`, then regenerate the six adapters. This covers harnesses that do not read `tools:` (codex, opencode, gemini, antigravity, thclaws).

The existing fail-closed classification (Pass outcome `failed` row → Re-run allowance → Allowance spent) is unchanged and stays the backstop.

## User Story

As an orchestrator running `prp-review-agents --l2-comments`, I want every core pass to end with its structured report, so that rounds complete instead of stalling the 2-round cap.

## Invariant

Invariant: a core review pass is never granted a tool that ends its task without a final report message, and its dispatch prompt tells it to end with the complete structured report; a pass whose final message still lacks the report is never `ok` (unchanged Pass outcome).

Verified by:
- `tests/commands/structure.bats` "pf#433: core reviewer agents carry the exact tools allowlist" — each of `code-reviewer.md`, `security-reviewer.md`, `silent-failure-hunter.md` has exactly one frontmatter line `tools: Read, Grep, Glob, Bash` inside the `---` block, and none of the frontmatter names `set_task_goal|task_phase|update_task_ac|done`.
- `tests/commands/structure.bats` "pf#433: every core dispatch prompt forbids the task tools and requires the report as final message" — over `p3_all review-agents` (prompt + 6 adapters), the mitigation sentence count equals 3 per file, and it sits inside the three core `Agent(` blocks (code-reviewer, security-reviewer, silent-failure-hunter).
- Existing `structure.bats` pf#443 test, `review-rounds.bats`, `l2-adapters-matrix.bats`, `l2-comments.bats`, `tests/adapters/parity.bats`, `tests/scripts/sandbox.bats` C1 (strip_frontmatter) stay green — Pass outcome text untouched.

Invariant coverage table:

| Arm | Expected result | Test row | Mutation that turns it red |
|---|---|---|---|
| chela harness, core agent | `done`/task tools not granted | structure.bats pf#433 tools | delete or widen the `tools:` line |
| harness ignoring `tools:` | prompt forbids task tools, demands final report | structure.bats pf#433 prompt | drop the sentence from one adapter |
| pass still ends summary-only | `failed` row, re-dispatch, then Allowance spent | existing review-rounds / l2 tests (Pass outcome block) | edit the pass-outcome block |
| L3 sandbox path (`scripts/review/adapters/claude-code.sh`) | frontmatter stripped, prompt unchanged | sandbox.bats C1 | break strip_frontmatter |

## Design Alternatives

Boundary cases (from the Invariant):

| # | Boundary case |
|---|---|
| B1 | chela parent session (Claude or GLM model) dispatches a core reviewer: task tools present in parent |
| B2 | Claude Code parent: no `done` tool, `tools:` key honoured |
| B3 | harness that ignores the `tools:` key (codex/opencode/gemini/antigravity/thclaws) |
| B4 | reviewer must still run probes via `bash pass-budget.sh run ...` (needs Bash) |
| B5 | sandboxed L3 pass (`claude-code.sh`) reads the same agent file via strip_frontmatter |
| B6 | pass ends summary-only despite everything → must not be `ok` |
| B7 | chela name mapping: every listed name must map to a chela tool (unmapped names are silently dropped) |

### D1: tools allowlist on the 3 core agent defs + prompt sentence (selected)
Invariant: (as above, verbatim)
| Boundary case | Handled how | Test |
|---|---|---|
| B1 | `parent ∩ {read_file, grep_search, glob_search, bash}` — no task tools | pf#433 tools test |
| B2 | Claude Code restricts subagent to Read/Grep/Glob/Bash | pf#433 tools test |
| B3 | prompt sentence (proven on clienta#2432) | pf#433 prompt test |
| B4 | Bash is in the list | pf#433 tools test (exact line) |
| B5 | frontmatter stripped; body untouched | sandbox.bats C1 (existing) |
| B6 | Pass outcome `failed` row unchanged | existing review-rounds/l2 tests |
| B7 | only Read/Grep/Glob/Bash, all in `chela_tool_name` map | pf#433 tools test (exact line) |
Est. changed lines: ~90 (3 agent lines, 3 prompt lines × 7 files, ~45 test lines, CHANGELOG) · Files: 3 agent defs, prompt + 6 adapters, structure.bats, CHANGELOG.md
Covers all boundary cases: yes
Channels trusted: agent definition file on disk (already trusted for the body/system prompt)

### D2: report file the pass must write (`$RESULT_DIR/<pass>.md`), read in Phase 3
Invariant: (as above, verbatim)
Handles B1–B7 only if the report file path is wired into Pass outcome, Step C posting and Clone cleanup; reviewers must gain a writable path outside the read-only clone, and a `done(summary)` pass still produces no file (→ failed), so it does not stop the failure — it only changes where the body is read. B3/B1 still fail the round.
Est. changed lines: ~350 (Pass outcome, 3.1, Step C, per-pass comment body source, tests) · Files: prompt + 6 adapters, pass-budget/check-body wiring, l2 tests
Covers all boundary cases: no (missing: B1 — the pass still ends via `done` with no file, so the round is still incomplete)
Channels trusted: agent definition file, a writable result file in a per-run dir (new channel an agent writes and Phase 3 trusts)

SELECTED: D1 — rule step 1 decided
REJECTED: D2 — step 1: does not prevent B1 (a `done(summary)` pass still writes nothing); also step 2 (one more trusted channel) and step 3 (~350 vs ~90 lines)

## Metadata

- Type: BUG_FIX · Complexity: LOW · Systems: review-agents prompt + adapters, claude-code-agents definitions
- Runner: bats (CI: Bats v1.13.0 on ubuntu-24.04)
- Type Check: N/A (markdown/bash) · Lint: N/A
- Test: `bats tests/commands/structure.bats tests/commands/review-rounds.bats tests/commands/l2-adapters-matrix.bats tests/commands/l2-comments.bats tests/adapters/parity.bats`
- Build: `python3 scripts/generate-adapters.py` (regenerates adapters from `prompts/`)
- Tier: gate — review tooling (gate-adjacent: the review gate depends on complete rounds)
- Mode: fast-track

## Files to Change

| File | Action | Insert At |
|---|---|---|
| `adapters/claude-code-agents/code-reviewer.md` | UPDATE | frontmatter, after `description:` line |
| `adapters/claude-code-agents/security-reviewer.md` | UPDATE | frontmatter, after `description:` line |
| `adapters/claude-code-agents/silent-failure-hunter.md` | UPDATE | frontmatter, after `description:` line |
| `prompts/review-agents.md` | UPDATE | in each of the 3 core `Agent(` prompts (§2.2, lines ~843/890/929), right after the `This file contains the PR diff…` line |
| `adapters/*/…review-agents*` (6 files) | REGENERATE | `python3 scripts/generate-adapters.py` |
| `tests/commands/structure.bats` | UPDATE | append two `pf#433:` tests after the pf#443 test (line ~1061) |
| `CHANGELOG.md` | UPDATE | `## [Unreleased]` → `### Fixed`, new bullet |

Prompt sentence (no double quotes, no backslashes, so the gemini TOML raw text matches with grep -F):

`Do NOT call set_task_goal, task_phase, update_task_ac or done. End your turn by writing the COMPLETE structured report as your final assistant message; a one-line summary is not a report.`

## NOT Building

- Conditional agents (dependency-analyzer, docs-impact-agent, …): docs-impact-agent needs Edit/Write; the issue's invariant is about core passes; a conditional failure only marks the aspect `not reviewed`.
- Report-file harness (D2) — rejected above.
- Any change to chela itself or to `pass-budget.sh check-body`.

## Tasks

1. UPDATE the 3 core agent definitions: add `tools: Read, Grep, Glob, Bash`. MIRROR: chela csv form `tools: Read, Grep` (agent_defs.rs test at line ~399). GOTCHA: only names in `chela_tool_name` map; keep `model:`/`color:` lines. VALIDATE: `head -6 adapters/claude-code-agents/{code-reviewer,security-reviewer,silent-failure-hunter}.md`.
2. UPDATE `prompts/review-agents.md`: insert the sentence in the 3 core prompts. GOTCHA: none in conditional prompts; avoid `"` and `\`. VALIDATE: `grep -c 'Do NOT call set_task_goal' prompts/review-agents.md` → 3.
3. REGENERATE adapters. VALIDATE: `python3 scripts/generate-adapters.py && python3 scripts/generate-adapters.py --diff` (no further changes); `bats tests/adapters/parity.bats`.
4. UPDATE `tests/commands/structure.bats`: two pf#433 tests (Invariant "Verified by"). MIRROR: pf#443 test (structure.bats:1051, `p3_all review-agents`, `grep -c … || true`, echo+return 1). VALIDATE: `bats -f 'pf#433' tests/commands/structure.bats`; red check: temporarily removing the line from one agent file fails the tools test (done by reasoning, not committed).
5. CHANGELOG bullet + run touched suites: `bats tests/commands/structure.bats tests/commands/review-rounds.bats tests/commands/l2-adapters-matrix.bats tests/commands/l2-comments.bats tests/adapters/parity.bats` and `bats -f C1 tests/scripts/sandbox.bats`.

## Validation Commands

1. Static: `python3 scripts/generate-adapters.py --diff` → no changes after regeneration
2. Unit: `bats -f 'pf#433' tests/commands/structure.bats`
3. Touched suites: `bats tests/commands/structure.bats tests/commands/review-rounds.bats tests/commands/l2-adapters-matrix.bats tests/commands/l2-comments.bats tests/adapters/parity.bats`
4. Database: N/A · 5. Browser: N/A
6. Manual: next real `--l2-comments` round on a chela pane shows no `task_phase`/`done` calls in the reviewer event log.

## Gate Compliance

Gate Compliance: N/A — internal review tooling only: no `packages/web` pages, no `/api` routes, no schema/entities, no feature flags or billing; the change is agent-definition frontmatter, prompt text and tests.

## Docs Impact

N/A — the prompts are the documentation; CHANGELOG entry added. `docs/AGENTS-GUIDE.md` describes agents but not their tool sets.

## Threat model / Out of scope

Inputs: the agent definition files and the prompt are repo-controlled (prp-framework main); the PR under review is untrusted and only read. Out of scope: a harness that ignores both `tools:` and the prompt sentence — it still fails closed via the `failed` row.

## Baseline

`grep -rn 'set_task_goal\|task_phase\|update_task_ac' --exclude-dir=.git .` on afbc437 → no matches (the tools are chela's). Callers of the agent files: `scripts/install.sh:449`, `scripts/sync.sh:68` (copy/link to `.claude/agents`), `scripts/review/adapters/claude-code.sh:43` (strip_frontmatter, body only), `tests/scripts/sandbox.bats:264` (C1 frontmatter line count, computed per file). Full-suite run left to CI.

## Adversary pass (on this plan)

- A1: Claude Code may reject an unknown tool name → only standard names used. 
- A2: chela drops an unmapped name silently → only mapped names. 
- A3: `tools:` removes Bash in some harness that names it differently (e.g. thclaws) → harnesses that ignore the key keep their default set; the prompt sentence still applies. 
- A4: the sentence in gemini TOML gets escaped and the test counts 0 → sentence has no `"`/`\`; test uses grep -F on raw files like pf#443. 
- A5: adding text to prompts changes l2-adapters-matrix pinned counts → run that suite; update pin only if it counts lines this touches. 
- A6: a reviewer previously used WebFetch/WebSearch for CVE lookups (security-reviewer) → acceptable loss; findings must cite code, not web. Noted in CHANGELOG.

## Confidence Score

9/10 (P:2 G:2 I:2 V:2 T:1)

## Acceptance Criteria

- The 3 core agent files carry `tools: Read, Grep, Glob, Bash`; the 3 core prompts in the prompt and all 6 adapters carry the sentence; the new tests pass and fail when either is removed; touched suites green.
