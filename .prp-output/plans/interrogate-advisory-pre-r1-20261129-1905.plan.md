---
status: pending
runner: bash + bats (no package manager)
mode: full
issue: gobikom/agent-devops#1456
tier: gate
---

# Plan: Advisory, risk-gated "interrogate" pass before R1 of prp-review-agents

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

This plan adds an **advisory** interrogate pass to `prp-review-agents`. It runs only in round 1, only when a risk selector fires on the PR diff (or when it is forced by a flag), and only before the R1 agents start.
- **Adversaries.** Three run on the same scope, one per model family: `opus high` and `sonnet high` as Claude Agent subprocesses, and `gpt-sol` (`chatgpt-codex/gpt-6.2-sol`) as a chela one-shot run.
- **Proof rule.** An adversary may report only findings it proved by running something. The orchestrator re-runs every finding and drops the ones that do not reproduce.
- **Output.** A local artifact under `.prp-output/reviews/pr-<N>-interrogate/`, plus a `timing.json` that finally makes the #1456 review-time criterion measurable.
- **What it never touches.** It never posts to GitHub, never counts as a review pass, never alters any round file (reviewed head, round, run id, footers), and never blocks R1. Any failure logs a reason and R1 runs unchanged.

The design is ported from the pstack interrogate pilot in agent-devops#1456:
- reference runner: psak-tools `5564fe9`, `~/.task-state/psak/tools/pstack-interrogate/`;
- decision record: นุด 2026-11-29 chose ก (port it as an advisory pre-R1 pass), then model set ก (opus + sonnet + gpt-sol, with fable dropped);
- swap-test evidence: #1456 comment 7255316535.

## User Story

As a **PR author or dev agent running prp-review-agents on a risky PR** (a state machine, a parser, concurrency, a subprocess, or gate/security paths),
I want **multi-family adversaries to try to break the change, with proof, before R1**,
so that **R1's single fix commit also fixes the defects the three core passes miss, and the PR does not need an R2 for the same defect family.**

## Problem / Solution

- **Problem (measured):**
  - Across 4 pilot PRs, the interrogate pass found 5 true Critical/Important findings (C/I) that R1 and R2 missed. Its precision was 14 of 14 in the multi-family runs, and 7 of 7 for gpt-sol in the swap test.
  - It caught only 4 of 36 of the R1 finding families, so it complements R1. It does not replace it.
  - Today it exists only as an out-of-tree psak tool. No PR author gets it, and its time cost against R1 has never been measured, because nobody stamped R1's start.
- **Solution (testable):**
  - New scripts under `scripts/review/interrogate/`: a selector, a timing stamper, a guard hook, a validator, a runner, and a chela adversary.
  - A new Phase **2.0c** in `prompts/review-agents.md` runs the pass only when `ROUND == 1` and the selector fires (or `--interrogate` is passed). It writes only into its own artifact directory, and then hands control to 2.1 at the same reviewed head.

## Invariant

**Invariant:** The interrogate pass can never change the outcome or the evidence of a review round.
1. It posts nothing to GitHub. There is no `gh` call in its scripts, its adversaries are denied `gh`/`curl`/`wget`, and nothing it writes carries a `Generated-by:` line.
2. It writes only under `.prp-output/reviews/pr-<N>-interrogate/`, which the `.prp-output/**` rule gitignores and no step ever `git add`s, and under its own private review-clone roots.
3. It never creates, edits or deletes `pr-<N>-reviewed-head`, `pr-<N>-round`, the run-id files, or the R1 review clone.
4. Every failure (selector error, missing `claude`/`chela`, timeout, invalid run) ends the pass with a logged `INTERROGATE: skipped|void — <reason>` line, and R1 proceeds at the same `REVIEWED_HEAD_SHA`.
5. It runs only when `ROUND == 1`.

**Verified by:**
- (a) `tests/scripts/interrogate-select.bats`: every selector boundary case below.
- (b) `tests/scripts/interrogate-guard.bats`: the deny matrix, including `gh`, `curl`, `wget`, `pkill`, `killall`, and a model that is not on the reviewers line.
- (c) `tests/scripts/interrogate-run.bats`, using stub `claude` and `chela` on PATH:
  - a run writes only inside its out dir (it compares a `find` listing of the repo before and after);
  - every failure path exits 0 with the `INTERROGATE:` reason line;
  - no file outside the out dir is touched.
- (d) `tests/commands/review-agents-interrogate.bats`, a prompt-structure test:
  - Phase 2.0c sits after the 2.0 block that writes the head and round files, and before 2.1;
  - it is gated on `ROUND = 1`;
  - its bash block never names `pr-{NUMBER}-reviewed-head` or `pr-{NUMBER}-round` as a write target;
  - the interrogate artifact path never appears in a `git add` line.
- (e) `grep -rnE '(^|[^a-z_])gh ' scripts/review/interrogate/` returns nothing. This is asserted in (c).

## Design Alternatives

Phase 4.1 applies, because this is Design-first work: a scanner (the risk selector) and gate-adjacent review tooling.

### Boundary-case table (derived from the Invariant and the real-data sample)

The real-data sample is `~/.task-state/psak/tmp/interrogate-selector-sample.md`, taken from 4 pilot PRs on 2026-11-29. Its key facts:
- `pr-risk-tier` returns `standard` for all 4 PRs, so it cannot serve as the selector.
- A path-only rule misses `crates/chela/src/lifetime.rs` (chela#1162) and `crates/chela/src/outcome.rs` (chela#1164).

| # | Boundary case | Required behaviour |
|---|---|---|
| B1 | Diff touches only generated files (`*.gen.ts`, `schema.gen.*`, `openapi/*.json`) | selector: no fire |
| B2 | Diff touches only lockfiles (`*.lock`, `package-lock.json`, `pnpm-lock.yaml`, `bun.lockb`, `Cargo.lock`) | no fire |
| B3 | Diff touches only docs (`*.md`, `docs/**`) | no fire |
| B4 | Rust `enum FooState`/`Phase` or `fn step(` **added** in a non-keyword path (`outcome.rs`) | fire, reason `content:state-machine` |
| B5 | `spawn(` / `execFile` / `Command::new` added inside a test file (`gen-api.test.ts`) | fire, reason `content:subprocess` |
| B6 | Concurrency added (`Atomic*`, `Mutex`, `thread::spawn`, `tokio::spawn`, `Promise.all`) | fire, `content:concurrency` |
| B7 | Parser added (`fn parse`, `function parse`, `JSON.parse`, `serde`) | fire, `content:parser` |
| B8 | Path glob hit (`.github/workflows/**`, `*gate*`, `*pars*`, `*valid*`, `*scan*`, `auth`, `policy`, `security`) with no content hit | fire, `path:<glob>` |
| B9 | A risk keyword appears only on a **removed** (`-`) line | no fire (only added lines count) |
| B10 | A risk keyword appears only inside a generated file's added lines | no fire (generated files are excluded before the content scan) |
| B11 | `git diff` fails (unknown base/head object, not a repo) | selector exit 2, prints the reason, caller logs `INTERROGATE: skipped — selector error: <reason>`, R1 proceeds |
| B12 | Diff larger than the scan cap (default 20000 added lines) | exit 3 `truncated`, caller logs the skip, R1 proceeds |
| B13 | `--interrogate` given on a diff with no hit | fire, reason `forced` |
| B14 | `--no-interrogate` given on a diff with a hit | no fire, reason `forced-off`; with both flags, exit 2 (mutually exclusive) |
| B15 | `ROUND >= 2` | the pass is not run at all, even with `--interrogate` (pre-R1 only) |
| B16 | `claude` CLI missing, or `chela`/codex-auth missing | `claude` missing: skip; `chela`/codex-auth missing: run without gpt-sol and mark `validity.json` `partial` |
| B17 | An adversary is spawned without an explicit model, or with a model not on the reviewers line | guard denies it, and the `guard.log` line is recorded |
| B18 | An adversary Bash call contains `gh`/`curl`/`wget`/`pkill`/`killall` as a command word | denied |
| B19 | The pass runs past its budget (adversaries 45 min, report 75 min, hard `timeout` 90 min) | killed by `timeout`; validity `void`; R1 proceeds |
| B20 | The chela adversary never writes `done` | the runner waits on its PID, bounded by chela's own 45 min `timeout`, and `validate` marks it `chela: missing` |
| B21 | Any interrogate step fails partway | `pr-<N>-reviewed-head` and `pr-<N>-round` are byte-identical before and after |
| B22 | A path containing a space or a `%` (gpt-sol finding on so-console#2) | the selector and runner quote every path; a test fixture uses a `%` and a space in the out dir |

### D1: Local-diff selector + standalone runner, called from a new Phase 2.0c (R1 only)

Invariant: as above, verbatim.

| Boundary case | Handled how | Test |
|---|---|---|
| B1–B3, B9, B10 | `select.sh` reads `git diff --numstat` and `git diff -U0` locally for `BASE..HEAD`, drops excluded paths first, then scans `^+` lines only | `interrogate-select.bats` one test per case |
| B4–B8 | ERE sets per family, plus path globs, ORed; the first hit is reported as the reason | one test per case |
| B11, B12 | exit 2 on any `git` failure, and exit 3 past the cap; 2.0c treats a non-zero exit as a skip | 2 tests |
| B13, B14 | flags parsed in `select.sh`; both flags together give exit 2 | 3 tests |
| B15 | the 2.0c block reads `pr-{NUMBER}-round` and runs nothing unless it is `1` | `review-agents-interrogate.bats` |
| B16 | `run.sh` preflight: `command -v claude` → skip; `chela` or `~/.chela/codex-auth` missing → no chela adversary, `partial` | `interrogate-run.bats` with PATH stubs |
| B17, B18 | `guard-hook.py`, a PreToolUse hook for Agent/Task/Bash, with `PRP_INTERROGATE_ALLOWED_MODELS` taken from the reviewers line | `interrogate-guard.bats` |
| B19, B20 | `timeout` around `claude -p`; chela has its own `timeout 45m`; the runner `wait`s on the PID it captured | `interrogate-run.bats` with a stub that sleeps under `PRP_INTERROGATE_TIMEOUT=2s` |
| B21 | the runner writes only under `--out`; 2.0c computes sha256 of both files before and after, and FATAL-stops R1 if they differ | `review-agents-interrogate.bats` + `interrogate-run.bats` |
| B22 | every expansion quoted; a fixture out dir containing `a b%c` | `interrogate-run.bats` |

- Est. changed lines: about 1150 in total, including about 280 adapter lines, split into 4 PRs (see the PR stack).
- Files: `scripts/review/interrogate/{select.sh,timing.sh,guard-hook.py,validate.py,run.sh,chela-adversary.sh,brief.md}`, 5 bats files, `prompts/review-agents.md`, 6 regenerated adapters, `CHANGELOG.md`.
- Covers all boundary cases: yes.
- Channels trusted: local git objects of the author checkout, CLI flags, and the reviews-dir round file written by Phase 2.0.

### D2: Selector over `gh pr diff` / `pr-risk-tier` (network diff)

Invariant: as above, verbatim.
- Covers all boundary cases: **no**.
  - B12: `gh pr diff` truncates large diffs server-side, and the truncation is not reliably detectable. The sample notes this.
  - B4/B5: `pr-risk-tier` is path-tier only, and gave `standard` on all 4 pilot PRs.
- Channels trusted: GitHub API response, `pr-risk-tier` output, CLI flags, and the round file. That is 4 channels.
- Est. changed lines: about 1100.

### D3: Run interrogate outside review-agents, as a separate command invoked by prp-implement before the PR opens

Invariant: as above, verbatim.
- Covers all boundary cases: **no**.
  - B15: there is no round context; nothing proves the run is pre-R1.
  - B21: it cannot compare against the round files.
  - The R1 start stamp cannot be taken in the same place, so the #1456 time criterion stays unmeasurable.
- Channels trusted: CLI flags and local git. That is 2 channels.
- Est. changed lines: about 1000, plus a new command in every adapter.

**SELECTED: D1** — rule step 1 decided. D1 is the only design that covers every boundary case.
**REJECTED: D2** — fails step 1 (B12 truncation, B4/B5 content misses) and trusts more channels (4 against 3).
**REJECTED: D3** — fails step 1 (B15, B21, and there is no R1 stamp).

## Metadata

| Field | Value |
|---|---|
| Type | NEW_CAPABILITY |
| Complexity | HIGH: 4 stacked PRs, a headless sub-session, a cross-harness adversary (chela), and gate-adjacent invariants |
| Systems | `scripts/review/`, `prompts/review-agents.md`, `adapters/*` (generated), `tests/scripts/`, `tests/commands/` |
| Dependencies | bash ≥ 5, GNU coreutils `timeout`, git, python3 (stdlib only, run as `python3 -I`), bats-core v1.13.0 (CI pin), and, at run time only, the `claude` CLI and `chela` ≥ 1.49 (both optional; a missing tool means skip) |
| Task count | 16 |
| Runner | bash scripts; tests use `bats` |
| Type Check | `bash -n scripts/review/interrogate/*.sh && python3 -I -m py_compile scripts/review/interrogate/*.py` |
| Lint | `shellcheck -x scripts/review/interrogate/*.sh` (if `shellcheck` is installed; CI does not require it) |
| Test | `nice -n 19 bats -r tests/scripts tests/commands` |
| Build | `python3 scripts/generate-adapters.py` (regenerates adapters; PR-D only) |
| Tier | gate. `scripts/**` and review-gate tooling; the machine tier (`pr-risk-tier --rounds` at the head) decides, and it can only raise this |

## UX Design

```
BEFORE (R1 today)
  prp-review-agents <N> --l2-comments
    2.0 head+round ─► 2.0a mode ─► 2.0b tier ─► 2.1.1 clone ─► 2.2 core passes ─► Step C posts 3 comments
  (no proof-by-run adversaries; no R1 start stamp; 5/5 pilot unique C/I found only later or never)

AFTER (R1 on a risky PR)
  prp-review-agents <N> --l2-comments [--interrogate|--no-interrogate]
    2.0 head+round ──► timing r1_start
       │
       ├─ ROUND==1 ─► 2.0c select.sh BASE..HEAD ── no fire / error ─► "INTERROGATE: skipped — <reason>" ─┐
       │                     │ fire                                                                     │
       │                     ▼                                                                          │
       │            run.sh (claude -p: opus+sonnet adversaries │ chela: gpt-sol) ── verify by re-run ─►   │
       │            .prp-output/reviews/pr-N-interrogate/{interrogate-report.md,validity.json,timing.json}
       │            "INTERROGATE: done — <k> verified finding(s), advisory only, see <path>" ──────────────┤
       │                                                                                                 ▼
       └─ ROUND>=2 ──────────────────────────────────────────────────────────────────────────────► 2.0a … Step C (unchanged)
                                                                                   timing r1_end after Step C
```

| Location | Before | After | User action | Impact |
|---|---|---|---|---|
| `prp-review-agents` R1 | 3 core passes only | Risky PR: an advisory report first, then the unchanged R1 | none (auto), or the `--interrogate` / `--no-interrogate` flags | Proven defects reach the R1 fix commit |
| L2 report (Phase 6) | — | One line: `Interrogate (advisory, not a review pass): <done k findings | skipped reason> — <path>` | read it | The author knows where to look. The line is in the local report only, never in the per-pass comments. |
| `.prp-output/reviews/pr-N-interrogate/timing.json` | does not exist | `{interrogate_start, interrogate_end, r1_start, r1_agents_start, r1_end, cost_usd_claude, gpt_sol_billing}` | none | The #1456 time criterion becomes measurable |

## Mandatory Reading

| Priority | File | Why |
|---|---|---|
| P0 | `prompts/review-agents.md:466-593` (Phase 2.0) | Where 2.0c attaches, what it may read (`pr-{NUMBER}-round`, `pr-{NUMBER}-reviewed-head`), and the FATAL style |
| P0 | `prompts/review-agents.md:670-718` (2.1.1) | The `review-clone.sh create/remove` contract that the interrogate clone reuses |
| P0 | `scripts/review/review-clone.sh:1-60,128-161` | Private base, `run.*` roots, and `sweep` (removes only `dead.*`, and `run.*` older than 240 min, so an interrogate root removed within 2.0c never collides with R1's) |
| P0 | `~/.task-state/psak/tools/pstack-interrogate/{run.sh,chela-adversary.sh,guard-hook.py,validate.py,README.md}` | Reference implementation (psak-tools 5564fe9); port its behaviour, not its paths |
| P0 | `~/.task-state/psak/tmp/interrogate-selector-sample.md` | Real-data sample the selector regexes come from |
| P1 | `scripts/review/round-guard.sh:1-60` | Header style (Invariant, Boundaries, usage, exit codes) to mirror |
| P1 | `scripts/review/pass-budget.sh:1-20` | Deadline and `timeout` style; exit 124 means cut |
| P1 | `tests/scripts/pass-budget.bats:1-30`, `tests/scripts/round-guard.bats` | bats layout: `REPO_ROOT`, `setup` mktemp, `teardown` rm |
| P1 | `adapters.yml:155-165`, `scripts/generate-adapters.py` | `review-agents` adapter sources. The 6 generated files that contain Phase 2.0 are `adapters/{claude-code/prp-review-agents.md,codex/prp-review-agents/SKILL.md,thclaws/prp-review-agents/SKILL.md,opencode/review-agents.md,antigravity/prp-review-agents.md,gemini/review-agents.toml}` |
| P2 | agent-devops#1456 comments 7253971332 (pilot verdict) and 7255316535 (gpt-sol swap) | Why each lesson exists |
| P2 | `.github/workflows/ci.yml:27-95` | CI runs `bats -r tests`; new bats files are picked up automatically |

External: chela 1.49.1 one-shot flags (`--prompt-file`, `--model`, `--cwd`, `--policy allow-all`, `--tools`, `--result`), as verified by the reference `chela-adversary.sh` run on 2026-11-29. Claude Code `-p` flags: `--model`, `--settings`, `--permission-mode bypassPermissions`, `--disallowed-tools`, `--append-system-prompt`, `--output-format stream-json --verbose`; env `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0`.

## Patterns to Mirror

| Category | SOURCE | Snippet |
|---|---|---|
| Script header with Invariant | codebase `scripts/review/round-guard.sh:2-26` | `# Invariant: R is the number of distinct run ids … # Boundaries, stated: … # usage: … exit 0 = … exit 3 = … exit 2 = … (fail closed)` |
| Strict mode + arg loop | codebase `scripts/review/round-guard.sh:27-35` | `set -euo pipefail` … `while [[ $# -gt 0 ]]; do case "$1" in --cap) [[ $# -ge 2 ]] \|\| { echo "error: --cap needs a value" >&2; exit 2; }; CAP="$2"; shift 2 ;; *) echo "error: unknown argument '$1'" >&2; exit 2 ;; esac; done` |
| Grep exit handling | codebase `scripts/review/round-guard.sh:46-49` | `IDS=$(… \| LC_ALL=C grep -aoE "$ID_RE") \|\| rc=$?` then `(( rc <= 1 )) \|\| { echo "error: grep failed (exit $rc) …" >&2; exit 2; }` |
| Private scratch | codebase `scripts/review/review-clone.sh:3-5` | `set -euo pipefail` / `umask 077` |
| Prompt FATAL style | codebase `prompts/review-agents.md:476-479` | `D=.prp-output/reviews; mkdir -p "$D" \|\| { echo "FATAL: cannot create $D" >&2; exit 1; }` |
| PRP_DIR resolution | codebase `prompts/review-agents.md:694-696` | `PRP_DIR=$(readlink -f .prp) \|\| { echo "FATAL: cannot resolve .prp …" >&2; exit 1; }` |
| bats setup | codebase `tests/scripts/pass-budget.bats:6-10` | `REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"` / `setup() { TEST_TMPDIR="$(mktemp -d)"; cd "$TEST_TMPDIR"; }` / `teardown() { cd /; rm -rf -- "$TEST_TMPDIR" 2>/dev/null \|\| true; }` |
| PreToolUse deny JSON | reference `pstack-interrogate/guard-hook.py:71-76` | `json.dump({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason}}, sys.stdout)` |
| Bash deny regex | reference `guard-hook.py:18` | `BASH_DENY = re.compile(r"(^\|[\s;&\|()\`$])(pkill\|killall\|gh\|curl\|wget)(?=\s\|$\|[;&\|)])")` |
| chela isolation | reference `chela-adversary.sh:37-63` | own `CHELA_HOME` + `codex-auth` symlink; `config.json` with a single PreToolUse bash hook, `fail_mode: closed`, `mcp_servers: {}`; `--tools bash,read_file,read_files,edit_file,write_file,glob_search,grep_search`; `done` is always written by `finish()` |

## Files to Change

| PR | Action | File | Insert at / note |
|---|---|---|---|
| A | CREATE | `scripts/review/interrogate/select.sh` | new |
| A | CREATE | `scripts/review/interrogate/timing.sh` | new |
| A | CREATE | `tests/scripts/interrogate-select.bats` | new, with fixtures built in a temp git repo in `setup` |
| A | CREATE | `tests/scripts/interrogate-timing.bats` | new |
| B | CREATE | `scripts/review/interrogate/guard-hook.py` | port of reference; env `PRP_INTERROGATE_ALLOWED_MODELS`, `PRP_INTERROGATE_GUARD_LOG` |
| B | CREATE | `scripts/review/interrogate/validate.py` | port of reference + `--expect-chela`; writes `validity.json` with `valid|partial|void` |
| B | CREATE | `tests/scripts/interrogate-guard.bats`, `tests/scripts/interrogate-validate.bats` | new |
| C | CREATE | `scripts/review/interrogate/brief.md` | adversary brief + orchestrator instructions (our own wording; no pstack plugin dependency) |
| C | CREATE | `scripts/review/interrogate/run.sh` | orchestrates clone, claude -p, chela, wait, validate |
| C | CREATE | `scripts/review/interrogate/chela-adversary.sh` | port; uses a plain `git clone --no-hardlinks` of the interrogate review clone, not `git worktree` (no `DESTRUCTIVE_GIT_OK`) |
| C | CREATE | `tests/scripts/interrogate-run.bats` + `tests/scripts/fixtures/interrogate/{claude,chela}` stubs | new |
| D | UPDATE | `prompts/review-agents.md` | insert `### 2.0c Advisory Interrogate (R1 only, agent-devops#1456)` **after line 593** (the end of the 2.0 bash block) and **before** `### 2.0a` (line 595); one stamp line after Step C's post loop (`r1_end`); one line in the Phase 6 local L2 report template; `--interrogate` / `--no-interrogate` in the argument parsing table near the top |
| D | UPDATE | `adapters.yml:159` | add `[--interrogate\|--no-interrogate]` to `argument-hint` |
| D | REGENERATE | the 6 adapters listed in Mandatory Reading | `python3 scripts/generate-adapters.py`; never hand-edit |
| D | CREATE | `tests/commands/review-agents-interrogate.bats` | prompt-structure assertions (Verified-by d) |
| D | UPDATE | `CHANGELOG.md` | `### Added`: advisory interrogate pass (minor bump) |

## Integration Points

1. **`prompts/review-agents.md` 2.0 → 2.0c.**
   - 2.0c reads `ROUND` from `$D/pr-{NUMBER}-round` and `REVIEWED_HEAD_SHA` from `$D/pr-{NUMBER}-reviewed-head`. Both are written at lines 590-591.
   - It computes BASE as `git merge-base "origin/$(gh pr view {NUMBER} --json baseRefName -q .baseRefName)" "$REVIEWED_HEAD_SHA"`. The prompt step runs this `gh` read; the interrogate scripts themselves never call `gh`.
   - It calls `select.sh`, and then `run.sh` when the selector fires.
2. **`timing.sh stamp`** is called at these points:
   - `r1_start`: at the end of 2.0, the first line of 2.0c, written even when the pass is skipped, so every R1 gets a start stamp;
   - `interrogate_start` / `interrogate_end`: inside `run.sh`;
   - `r1_agents_start`: just before 2.2's Agent calls;
   - `r1_end`: after Step C's last successful post.
   - All stamps go to `.prp-output/reviews/pr-{NUMBER}-interrogate/timing.json`.
3. **`review-clone.sh create {NUMBER} "$REVIEWED_HEAD_SHA"`** is called inside `run.sh` for the interrogate clone, and `remove` is called on its `trap EXIT`. This happens before 2.1.1 creates the R1 clone, so the two roots never coexist. `sweep` only touches roots older than 240 min.
4. **Phase 6 L2 report (local file `pr-{NUMBER}-agents-review.md`).** It gets one line that points at the interrogate artifact.
   - It never goes into a per-pass comment body.
   - Step C bodies are built from the pass reports only (lines 1639-1781), so nothing changes there. Verified-by (d) asserts that the word `interrogate` does not appear inside the Step C body-building block.

## NOT Building

- **The fable adversary.** นุด dropped it on 2026-11-29 (model set ก). The reviewers line is configurable through `PRP_INTERROGATE_REVIEWERS`, but the default is `opus high, sonnet high` plus gpt-sol.
- **Interrogate in R2+ or in delta rounds.** Its value is in feeding the one R1 fix commit, and the round cap is 2.
- **Posting anything to GitHub**, including a "plain issue note". The note is optional in the brief; it is left to the human, who copies the path. ops#144: any C/I text in a comment at the head blocks safe-merge.
- **Counting interrogate as a review pass, or letting its findings gate the merge.**
- **Making `run-all` call it.** run-all drives prp-review-agents, so it inherits the pass automatically. No run-all change.
- **Running it concurrently with R1 agents.** On a shared 4-CPU host with one heavy job at a time, it runs sequentially. Revisit after the measurement.
- **Auto-tuning selector regexes.** That waits for the 5-PR measurement.

## Step-by-Step Tasks

### PR-A: selector and timing (about 360 lines)

**T1. CREATE `scripts/review/interrogate/select.sh`**
- **IMPLEMENT:**
  - Usage: `select.sh --repo <dir> --base <sha> --head <sha> [--interrogate|--no-interrogate] [--max-added N]`.
  - Validate the SHAs with `^[0-9a-f]{7,40}$`. Both flags together give exit 2.
  - Run `git -C "$REPO" diff --numstat -z "$BASE" "$HEAD"`. If it fails, exit 2 with `error: git diff failed: <stderr first line>`.
  - Exclude these paths before anything else: `(^|/)(package-lock\.json|pnpm-lock\.yaml|yarn\.lock|bun\.lockb|Cargo\.lock|[^/]*\.lock)$`, `\.gen\.[a-z]+$`, `(^|/)schema\.gen\.`, `(^|/)openapi/[^/]*\.json$`, `\.md$`, `(^|/)docs/`.
  - Path globs (ERE on the path): `^\.github/workflows/`, `gate`, `pars`, `valid`, `scan`, `(^|/)auth`, `policy`, `security`, all matched case-insensitively.
  - Content scan: run `git diff -U0 "$BASE" "$HEAD" -- <kept paths>`. Count only lines matching `^\+` and not `^\+\+\+`. If the count exceeds `--max-added` (default 20000), exit 3 `truncated`. The content ERE families:
    - `state-machine`: `enum [A-Za-z_]*(State|Phase)\b|match [a-z_.]*phase|fn step\(`
    - `concurrency`: `\bAtomic[A-Z][a-z]+|\bMutex\b|thread::spawn|tokio::spawn|Promise\.all`
    - `parser`: `\bfn parse|\bfunction parse|JSON\.parse|\bserde\b`
    - `subprocess`: `\bspawn\(|\bexecFile|Command::new|subprocess\.(run|Popen)`
  - Output, exactly one line on stdout: `FIRE <reason>` (exit 0) or `SKIP <reason>` (exit 1). Errors go to stderr (exit 2 or 3).
- **MIRROR:** `scripts/review/round-guard.sh:2-35,46-49`
- **GOTCHA:**
  - Read the `-z` numstat output in NUL-delimited form (`while IFS= read -r -d ''`), because paths may contain spaces or `%` (B22).
  - Pass the kept paths to `git diff` with `--` as an array, never as a joined string.
  - Use `LC_ALL=C grep -E`.
  - Set `rc` handling as in round-guard: grep exit 1 is "no match", and exit 2 or higher is an error.
- **VALIDATE:** `bash -n scripts/review/interrogate/select.sh && nice -n 19 bats tests/scripts/interrogate-select.bats`

**T2. CREATE `tests/scripts/interrogate-select.bats`**
- **IMPLEMENT:**
  - `setup` makes a temp git repo with a base commit. Each test commits a fixture change and runs `select.sh`.
  - One test per case: B1, B2, B3, B4 (`crates/x/src/outcome.rs` adding `enum RunPhase {`), B5 (`scripts/gen-api.test.ts` adding `spawn("git"`), B6, B7, B8, B9 (a removed line only), B10, B11 (bogus SHA gives exit 2), B12 (`--max-added 3` with 5 added lines gives exit 3), B13, B14 (two tests), and B22 (a file named `a b%c.rs` with `Mutex`).
- **MIRROR:** `tests/scripts/pass-budget.bats:6-10`
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-select.bats`

**T3. CREATE `scripts/review/interrogate/timing.sh`**
- **IMPLEMENT:**
  - `timing.sh stamp <file> <key>` with key in `{r1_start, r1_agents_start, r1_end, interrogate_start, interrogate_end}`; any other key gives exit 2.
  - `timing.sh set <file> <key> <value>` for `cost_usd_claude` (decimal) and `gpt_sol_billing` (`subscription|unknown`).
  - It writes `{"<key>": {"iso": "...", "epoch": N}}` merged into the file through `python3 -I` (stdlib json): a temp file in the same dir, then `mv`.
  - It refuses (exit 2) a file path whose parent dir does not exist.
  - A first stamp of a key wins: re-stamping an existing key prints `kept` and exits 0, so a re-run cannot move R1's start.
- **GOTCHA:** Pass the key and value as argv to python, never interpolated into code.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-timing.bats`

**T4. CREATE `tests/scripts/interrogate-timing.bats`**
- **IMPLEMENT:** Tests for: the first stamp writes the key; a second stamp keeps the first value; an unknown key gives exit 2; a missing parent dir gives exit 2; `set` of a non-decimal cost gives exit 2; and the result is valid JSON (`python3 -c json.load`).
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-timing.bats`

### PR-B: guard and validator (about 330 lines)

**T5. CREATE `scripts/review/interrogate/guard-hook.py`**
- **IMPLEMENT:** A port of the reference with these changes:
  - Env names: `PRP_INTERROGATE_ALLOWED_MODELS` (default `opus,sonnet`) and `PRP_INTERROGATE_GUARD_LOG`.
  - The `deny` reason says `prp-interrogate-guard`.
  - A malformed payload **denies** Agent/Task/Bash when `tool_name` can be recovered from the raw text, and otherwise exits 0 with a stderr log. The reference is fail-open here; tighten it.
  - Also deny `Bash` calls that contain `git push`, or `git commit` outside `$PRP_INTERROGATE_SCRATCH`.
- **MIRROR:** reference `guard-hook.py:1-83`
- **GOTCHA:** Keep `(?=\s|$|[;&|)])` in the regex, so that `ghost` or `curlew` does not match. Record `matched` and `match_context` on a deny, so false positives can be audited (lesson from the so-console#1 run).
- **VALIDATE:** `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py && nice -n 19 bats tests/scripts/interrogate-guard.bats`

**T6. CREATE `tests/scripts/interrogate-guard.bats`**
- **IMPLEMENT:** A deny/allow matrix fed through stdin JSON:
  - Agent: `model: opus` allowed; no model denied; `model: fable` denied with the default allowed set.
  - Bash denied: `gh pr view`, `x; curl a`, `wget`, `pkill -f x`, `killall y`, `git push`.
  - Bash allowed: `echo ghost`, `grep curlew f`.
  - The log line is written on a deny.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-guard.bats`

**T7. CREATE `scripts/review/interrogate/validate.py`**
- **IMPLEMENT:** Usage: `validate.py <out> --expect-models opus,sonnet [--expect-chela <out>/chela]`.
- **Checks:**
  - the stream JSONL holds an Agent `tool_use` for every expected model, with the model set explicitly;
  - `interrogate-report.md` exists and is non-empty;
  - `exit.txt` is `exit=0`;
  - the guard log has no deny of an Agent call that was later never retried with a valid model.
- **Chela checks:** `done`, `exit.txt == exit=0`, `result.json` parses, `findings.md` exists, and the report mentions `gpt-sol`.
- **Verdict:** `valid`, `partial` (the chela part missing or failed while the Claude part is valid), or `void`.
- **Output:** `validity.json` with `{verdict, models_spawned, chela:{exit,status,duration,cost}, guard_denies, cost_usd_claude}`. Read the cost from the stream's final `result` event `total_cost_usd`.
- **Exit codes:** always 0. The verdict lives in the file, and the caller reads it.
- **MIRROR:** reference `validate.py`
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-validate.bats`

**T8. CREATE `tests/scripts/interrogate-validate.bats`**
- **IMPLEMENT:** Fixture streams for the three verdicts:
  - `valid`: both models present, chela ok;
  - `partial`: chela `exit=1`;
  - `void`: sonnet missing, or the report missing, or `exit=124`.
  - Also: `cost_usd_claude` is extracted.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-validate.bats`

### PR-C: runner, brief and chela adversary (about 380 lines)

**T9. CREATE `scripts/review/interrogate/brief.md`**
- **IMPLEMENT:** Two sections. Write them in our own words, and do not copy pstack text.
  - **(1) Orchestrator.**
    - Fan out one adversary per reviewers entry, with the Agent tool and an explicit model and effort.
    - Wait for completion notifications. Never ScheduleWakeup, Cron or Monitor.
    - After the Agent adversaries return, run `bash <run.sh dir>/chela-adversary.sh wait <out>/chela 540` repeatedly until it prints `DONE`, stopping at 50 min.
    - Re-run every finding's command in the clone, and drop the ones that do not reproduce.
    - Write `interrogate-report.md` with these sections: Intent, Verified findings (title, command, observed output, required output, which adversaries), Dropped (count and why), and gpt-sol status.
    - Put this header on top: `ADVISORY — not a review pass; do not paste into PR comments (ops#144)`.
  - **(2) Adversary.**
    - Break the change and prove each finding with a run.
    - Leave out anything that was not run.
    - "No findings" is valid.
    - Host rules: `nice -n 19`, `timeout 600` per probe, one heavy build at a time, no pkill/killall, no gh/curl/wget, scratch only under `$TMPDIR`, and stop at 45 min.
- **VALIDATE:** `grep -q 'ADVISORY' scripts/review/interrogate/brief.md && grep -q 'ops#144' scripts/review/interrogate/brief.md`

**T10. CREATE `scripts/review/interrogate/chela-adversary.sh`**
- **IMPLEMENT:** A port of the reference.
  - Subcommands: `start --src <clone> --head <sha> --dir <d> --brief-file <f> [--model] [--timeout 45m]`, and `wait <d> [secs]` (the reference `wait-done.sh` folded in).
  - The worktree is `git clone -q --no-hardlinks "$SRC" "$DIR/wt" && git -C "$DIR/wt" checkout -q --detach "$HEAD"`.
  - Cleanup:
    1. Tar the leftovers, `git -C wt ls-files -o -z | tar --null -T - -czf wt-leftover.tgz`.
    2. Verify the tar with `tar -tzf`.
    3. Run `rm -rf -- "$DIR/wt"` only after that check passes. If the tar is unreadable, keep `wt` and log to `cleanup.log`.
  - Keep: own `CHELA_HOME`, the `codex-auth` symlink (never read), `config.json` with only the PreToolUse bash hook through `${CHELA_HOOK_ADAPTER:-$HOME/ops/scripts/chela-hook-adapter.sh}` running `guard-hook.py`, `fail_mode: closed`, `mcp_servers: {}`, narrowed `--tools`, `umask 077`, scratch and findings in `wt/.interrogate`, and `done` always written.
  - If the hook adapter is missing, exit 2 *before* starting chela (B16: the gpt-sol part is skipped).
- **GOTCHA:**
  - chela refuses a `--result` path whose parent is group- or world-writable; `umask 077` fixes that.
  - chela's `write_file` is bound to the worktree, so findings must be written inside `wt` and copied out.
  - `-p` is not a flag; use `--prompt-file`.
- **VALIDATE:** `bash -n scripts/review/interrogate/chela-adversary.sh && nice -n 19 bats tests/scripts/interrogate-run.bats`

**T11. CREATE `scripts/review/interrogate/run.sh`**
- **IMPLEMENT:** Usage: `run.sh --pr <N> --repo <dir> --base <sha> --head <sha> --out <dir> [--reviewers "opus high, sonnet high"] [--chela-model chatgpt-codex/gpt-6.2-sol|none] [--session-model sonnet] [--timeout 90m]`.
- **Steps:**
  1. Preflight: `command -v claude` must succeed, or print `INTERROGATE: skipped — claude CLI not found` and exit 0. `--out` must not already hold a run.
  2. `timing.sh stamp "$OUT/timing.json" interrogate_start`.
  3. `review-clone.sh create "$PR" "$HEAD"` → clone; `trap` removes it on EXIT.
  4. Build the intent from `git log --format=%B BASE..HEAD`.
  5. Write `settings.json` with the PreToolUse hook (`python3 -I guard-hook.py`, matcher `Agent|Task|Bash`).
  6. Start `chela-adversary.sh start … &` and capture the PID, unless `--chela-model none` is given or chela/codex-auth is missing (then log `gpt-sol: skipped — <reason>`).
  7. Run `cd clone && nice -n 19 timeout "$TMO" claude -p "$PROMPT" --model "$SESSION_MODEL" --settings … --permission-mode bypassPermissions --disallowed-tools "Bash(gh *)" "Bash(curl *)" "Bash(wget *)" WebFetch WebSearch ScheduleWakeup CronCreate RemoteTrigger --append-system-prompt "$RULES" --output-format stream-json --verbose > stream.jsonl 2> stderr.log`.
     - Set the env first: `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0`, `TMPDIR=$OUT/scratch` (mode 700), `CARGO_TARGET_DIR=$OUT/cargo-target`, `CARGO_BUILD_JOBS=2`, `PRP_INTERROGATE_ALLOWED_MODELS` taken from the reviewers line, and `PRP_INTERROGATE_GUARD_LOG`.
  8. `wait "$CPID"`.
  9. `validate.py`.
  10. `timing.sh set cost_usd_claude …`, `set gpt_sol_billing subscription|unknown`, and `stamp interrogate_end`.
  11. Remove `cargo-target` and the CACHEDIR.TAG dirs under scratch.
  12. Print exactly one final line: `INTERROGATE: done — verdict=<v> findings=<k> report=<path>`, or `INTERROGATE: void — <reason>`.
  13. **Always exit 0**, unless the arguments are bad (exit 2).
- **GOTCHA:**
  - Never `cd` into the author worktree for the claude run; use the clone.
  - Never pkill. The only kill is `timeout`, and chela's own `timeout` covers the PID.
  - The orchestrator Agent calls run in the same `claude -p` session, and `-p` kills background subagents unless `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0` (the so-console#2 replay 2 was void without it).
  - `ulimit -u` headroom: raise it to the current thread count plus 600, as the reference does.
- **VALIDATE:** `bash -n scripts/review/interrogate/run.sh && nice -n 19 bats tests/scripts/interrogate-run.bats`

**T12. CREATE `tests/scripts/interrogate-run.bats` and stubs**
- **IMPLEMENT:** Stubs in `tests/scripts/fixtures/interrogate/`:
  - `claude`: writes a fake stream with Agent calls for opus and sonnet, writes the report, and exits with `$STUB_RC`;
  - `chela`: writes `result.json` and `findings.md`.
- Put the stubs on PATH, and set `HOME` to a temp dir that holds a fake `.chela/codex-auth` dir and a hook-adapter stub.
- **Tests:**
  - happy path → `INTERROGATE: done — verdict=valid`;
  - no `claude` on PATH → skipped, exit 0;
  - no codex-auth → `partial` and `gpt-sol: skipped`;
  - `--timeout 2s` with a sleeping stub → `void`, exit 0;
  - a `find` listing of a sentinel repo is identical before and after, and nothing is written outside `--out` (B21);
  - an out dir path with `a b%c` works (B22);
  - `grep -rnE '(^|[^a-z_])gh ' scripts/review/interrogate/` is empty.
- **GOTCHA:** `review-clone.sh` uses `XDG_CACHE_HOME`, so point it at the temp dir.
- **VALIDATE:** `nice -n 19 bats tests/scripts/interrogate-run.bats`

### PR-D: the review-agents hook (about 80 prompt lines, about 280 regenerated adapter lines, tests)

**T13. UPDATE `prompts/review-agents.md`: add Phase 2.0c**
- **IMPLEMENT:** Insert between line 593 (the end of the 2.0 block) and `### 2.0a`. Structure:
  - An Invariant paragraph, copied from this plan.
  - A bash block that does the following, in order:
    1. Read `ROUND` and `REVIEWED_HEAD_SHA` from the 2.0 files.
    2. Run `mkdir -p "$D/pr-{NUMBER}-interrogate"`.
    3. Run `timing.sh stamp … r1_start`.
    4. If `ROUND` is not `1`, echo `INTERROGATE: not run — round $ROUND (pre-R1 only)` and stop the block successfully.
    5. Compute BASE through the merge-base described in Integration Points. A failure prints `INTERROGATE: skipped — cannot compute base` and the block exits 0.
    6. Record `sha256sum` of the head and round files.
    7. Run `select.sh` with the user's `--interrogate` / `--no-interrogate`. On `FIRE`, run `run.sh --pr {NUMBER} --repo "$(pwd)" --base "$BASE" --head "$REVIEWED_HEAD_SHA" --out "$D/pr-{NUMBER}-interrogate/run-$(date -u +%Y%m%dT%H%M%SZ)"`. On SKIP or an error, echo the `INTERROGATE: skipped — <reason>` line.
    8. Re-hash both files. If either hash differs, print `FATAL: interrogate changed round files — no agents started` and exit 1. This is the only FATAL in 2.0c.
  - Prose after the block:
    - "The report is advisory. Read it before writing the R1 fix commit."
    - "Never paste it into a PR comment, review body or L2 marker (ops#144)."
    - "It is not a review pass and never appears in Step C."
- Also add these one-liners:
  - `timing.sh stamp … r1_agents_start` as the first line of the 2.2.0 block;
  - `timing.sh stamp … r1_end` after Step C's final successful post;
  - one line in the Phase 6 local report template: `Interrogate (advisory, not a review pass): <INTERROGATE line> — <path>`;
  - the flags in the argument table.
- **GOTCHA:**
  - Every Bash block is a fresh shell, so re-read `PRP_DIR=$(readlink -f .prp)` and `D` in each block.
  - Do not touch the `ROUND` and `round-guard` logic.
  - The 2.0c block must never exit non-zero except for the round-file FATAL.
- **VALIDATE:** `nice -n 19 bats tests/commands/review-agents-interrogate.bats`

**T14. UPDATE `adapters.yml` argument-hint, then REGENERATE the adapters**
- **IMPLEMENT:** Add the flags to the `review-agents.argument-hint` at line 159, then run `python3 scripts/generate-adapters.py`.
- **GOTCHA:** Never hand-edit `adapters/*`. Commit the generated output in the same PR, and run `git diff --stat adapters/` to show only the 6 review-agents files plus any argument-hint carriers.
- **VALIDATE:** `python3 scripts/generate-adapters.py && git diff --exit-code -- adapters/ || true; nice -n 19 bats tests/scripts/generate-adapters.bats`

**T15. CREATE `tests/commands/review-agents-interrogate.bats`**
- **IMPLEMENT:** Run on `prompts/review-agents.md` and on each of the 6 generated adapters. Assertions:
  - the 2.0c heading comes after the line that writes `pr-{NUMBER}-round` and before `### 2.0a`;
  - the block contains `"$ROUND" != 1` or an equivalent gate;
  - inside the 2.0c block, no `>`, `rm` or `mv` targets `reviewed-head` or `-round`;
  - no `git add` line anywhere in the file mentions `interrogate`;
  - the Step C section (from `**Step C` to the next `###`) does not contain `interrogate`.
- **VALIDATE:** `nice -n 19 bats tests/commands/review-agents-interrogate.bats`

**T16. UPDATE `CHANGELOG.md`**
- **IMPLEMENT:** Add `### Added — advisory interrogate pass (agent-devops#1456)` under Unreleased. It is a minor bump; the version is set by the release PR, as the repo's policy requires.
- **VALIDATE:** `grep -n 'interrogate' CHANGELOG.md`

## Testing Strategy

| Suite | Covers | Cases |
|---|---|---|
| `interrogate-select.bats` | B1–B14, B22 | 16 |
| `interrogate-timing.bats` | stamp semantics | 6 |
| `interrogate-guard.bats` | B17, B18 | 10 |
| `interrogate-validate.bats` | verdicts | 5 |
| `interrogate-run.bats` | B16, B19–B22, the no-`gh` grep | 7 |
| `review-agents-interrogate.bats` | B15, B21, ops#144 placement | 5 × 7 files |

- **Integration (manual, after PR-C merges, by PSak).** Run `run.sh` on the two swap-test scopes: so-console#2 `f87ff7bb..063279a0` and chela#1164 `25fd034b..9efbbe8c`.
  - Expect `verdict=valid`, at least 1 verified finding each, and cost ≤ $2.5 each.
  - Expect the chela#1164 run to find F2 (`Lost(DONE)` after Force).
  - This is a behaviour parity check against psak-tools 5564fe9. **Do not tune the brief toward known findings**, because that would overfit.
- **Performance and measurement (post-merge, first 5 live risk PRs; owner PSak, tracked on #1456).**
  - From `timing.json`: `(interrogate_end − interrogate_start) / (r1_end − r1_start)`. Gate: extra time ≤ 30%.
  - Precision: verified findings that are true. Gate: ≥ 60%.
  - At least 1 of 5 PRs where an interrogate finding is in the R1 fix commit and no R2 with the same family follows.
  - Selector tally: false fires (fired, 0 findings, and none plausible) and misses (an R1/R2 C/I in a PR it skipped).
- **Edge-case checklist.** Paths with spaces or `%`; a PR head that is ahead of the base by a merge commit (merge-base); an empty diff (SKIP `empty`); a base equal to the head (SKIP `empty`).

## Docs Impact

- `README.md` / `docs/USER-GUIDE.md`: add one short subsection under prp-review-agents covering what the advisory interrogate pass is, the two flags, where the report lands, and that it is never posted. This goes in PR-D.
- Translations: N/A. Checked: this repo has no `packages/docs/` and no locale tree (`ls` at the root shows `docs/` with English-only markdown).

## Gate Compliance

Gate Compliance: N/A, for these enumerated reasons:
- There are no `packages/web` pages, no `/api` routes, no DB schema or entities, no enums, no feature flags, and no billing. This repo is a prompt and script framework.
- There is no deploy target. Distribution is by `prp-install-all`, and that runs after the release PR, outside this plan.
- What does apply is the repo's own review gate: each stacked PR gets `/prp-core:prp-review-agents <N> --l2-comments` at gate tier (FULL-DIFF clean round), CI `bats tests` green at the head, and safe-merge.
- Automation-is-live does not apply: no workflow, cron, systemd unit or score is added. The pass runs only inside an interactive review.

## Validation Commands

1. **Static:** `bash -n scripts/review/interrogate/*.sh && python3 -I -m py_compile scripts/review/interrogate/*.py && (command -v shellcheck >/dev/null && shellcheck -x scripts/review/interrogate/*.sh || echo "shellcheck not installed — skipped")`
2. **Unit:** `nice -n 19 bats tests/scripts/interrogate-select.bats tests/scripts/interrogate-timing.bats tests/scripts/interrogate-guard.bats tests/scripts/interrogate-validate.bats tests/scripts/interrogate-run.bats`
3. **Full suite:** `nice -n 19 timeout 1800 bats -r tests` (baseline below; must stay 0 `not ok`)
4. **Database:** N/A (no DB)
5. **Browser:** N/A (no UI)
6. **Manual:** the two replay commands in Testing Strategy › Integration, and `grep -rnE '(^|[^a-z_])gh ' scripts/review/interrogate/` must print nothing.

## Confidence Score

**8/10.** Patterns 2, Gotchas 2, Integration 1, Validation 2, Testing 1.
- Integration and Testing each lose one point.
- Integration: the `claude -p` sub-session inside a review session cannot be exercised in CI, because the stubs only prove the wiring. Real behaviour is proven by the manual parity replays.

## Acceptance Criteria

- [ ] AC1: `select.sh` meets every boundary case B1–B14 and B22, one bats test each.
- [ ] AC2: `guard-hook.py` denies B17 and B18 and allows the near-miss words.
- [ ] AC3: `run.sh` exits 0 with an `INTERROGATE:` line on every failure path (B16, B19, B20) and writes nothing outside `--out` (B21).
- [ ] AC4: In `review-agents.md`, 2.0c runs only at `ROUND == 1` (B15), FATAL-stops if a round file changed, and never feeds Step C or a `git add`.
- [ ] AC5: `timing.json` holds `r1_start`, `r1_agents_start` and `r1_end` on every R1, and `interrogate_start`/`interrogate_end` plus cost when the pass ran.
- [ ] AC6: The 6 adapters are regenerated, never hand-edited, and `generate-adapters.bats` is green.
- [ ] AC7: The manual parity replay on chela#1164 gives `verdict=valid` and finds F2. The so-console#2 replay gives `verdict=valid`.
- [ ] AC8: The full `bats -r tests` suite has 0 `not ok` at each PR head; unit tests cover ≥ 90% of the new scripts' branches, with every exit path tested.
- [ ] AC9: No interrogate output appears in any PR comment on the 4 PRs, as checked by `gh api …/comments | grep -c 'interrogate-report'` returning 0.

## Completion Checklist

- [ ] Level 1 static is clean.
- [ ] Level 2 unit is green.
- [ ] Level 3 full suite is green (baseline 0 `not ok`).
- [ ] Levels 4 and 5 are N/A, with the reasons stated.
- [ ] Level 6 manual parity replays are done and logged on #1456.
- [ ] Each PR has its gate-tier clean FULL-DIFF round at its head, plus the L2 marker and safe-merge.

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| The pass adds too much wall time to R1 (pilot runs took 4–14 min, against R1's ~20 min) | Med | Med | Selector-gated; measured over 5 PRs; `--no-interrogate` opt-out; adversary budget 45 min with a hard 90 min cap |
| Lower recall without fable (missed so-console#2 F1 and chela#1164 F7) | Known | Low–Med | นุด accepted this with model set ก; the reviewers line is configurable; re-evaluate after the measurement |
| An author pastes the report into a PR comment, so safe-merge blocks | Low | Med | ADVISORY header naming ops#144; the L2 report line says "not a review pass" |
| Host load: 3 adversaries plus cargo builds on 4 CPUs | Med | Med | `nice -n 19`, `timeout 600` per probe, one heavy build at a time, `CARGO_BUILD_JOBS=2`, sequential with R1 |
| `claude -p` kills background subagents | Known | High | `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0` + no ScheduleWakeup (lesson from replay 2) |
| Selector false fires on everyday code (`serde` everywhere in Rust) | Med | Low | Only added lines count; tallied over the 5 PRs; regex tuning is a follow-up, not in this plan |
| A gpt-sol run is billed per call if the subscription changes | Low | Low | `gpt_sol_billing` is recorded from chela `result.json` (`usd: null` means subscription) |

## Technical Design

Sequence (2.0c fires):

```mermaid
sequenceDiagram
  participant RA as review-agents 2.0c
  participant S as select.sh
  participant R as run.sh
  participant C as claude -p (orchestrator)
  participant A as Agent adversaries (opus, sonnet)
  participant G as chela gpt-sol
  RA->>RA: hash reviewed-head + round, stamp r1_start
  RA->>S: --base BASE --head HEAD
  S-->>RA: FIRE content:state-machine
  RA->>R: --pr N --out pr-N-interrogate/run-…
  R->>R: review-clone create, stamp interrogate_start
  R->>G: start (bg, PID captured, timeout 45m)
  R->>C: timeout 90m, guard hook
  C->>A: Agent(model=opus/sonnet, effort=high)
  A-->>C: proven findings
  C->>G: chela-adversary.sh wait (≤50 min)
  C->>C: re-run every finding, write report
  R->>R: wait PID, validate.py, stamp interrogate_end, clone remove
  R-->>RA: INTERROGATE: done — verdict=valid findings=k
  RA->>RA: re-hash round files (FATAL if changed) → 2.0a
```

**NFRs:**
- The pass is bounded by `timeout 90m` (the hard cap). The target median is ≤ 15 min, from the pilot's 4–14 min.
- The cost target is ≤ $2.5 per run for the Claude part, from the pilot's $1.54–2.13.

**Rollback:** `--no-interrogate` per run. To revert, revert PR-D only: the scripts stay inert when nothing calls them.

## Threat model / Out of scope

**Who controls which inputs:**
- The PR author controls the diff content and the commit messages. The commit messages become the "intent" passed to the adversaries, so they are untrusted text. The brief tells the adversaries the intent is data, and the guard limits what any prompt injection can do: no network, no gh, no kill, no push.
- The PR head code is executed by the adversaries' probes inside the private clone and scratch, under `nice` and `timeout`. That matches R1's existing model, where the core passes also run PR code in the review clone.
- The round files are written by Phase 2.0, and 2.0c only reads them and hashes them.

**Out of scope (environments not defended):**
- A host without the `claude` CLI: the pass is skipped by design.
- A host where `timeout`, `git` or `python3` is missing from PATH: R1 itself already requires all three.
- Adversaries escaping the PreToolUse guard through a non-Bash tool. The guard covers Agent, Task and Bash, and WebFetch and WebSearch are disallowed by flag. A Write outside the clone is limited by `bypassPermissions` scope only; this stays accepted as in the pilot, and is tracked as a follow-up if any run's `find` diff shows it.
- **This is not an out-of-scope downgrade for CI or self-hosted runners.** The bats suites run there and are in scope.

## Baseline

- **Full scripts suite at `f2929a2`:** `nice -n 19 timeout 600 bats -r tests/scripts` gave 405 `ok` and 0 `not ok`, measured 2026-11-29 ~19:00 ICT in the worktree `~/repos/agents/prp-framework-wt-interrogate`.
- **Changed existing symbols:** only `prompts/review-agents.md` (an insertion after line 593, plus 3 one-line stamps) and `adapters.yml:159` change. `grep -rl "### 2.0 Capture the Reviewed Head" adapters` lists the 6 generated callers, which are the regenerated files. No existing script is modified, so no caller or stub of an existing script changes.
- **Existing tests that read `review-agents.md` structure** must stay green: `tests/scripts/generate-adapters.bats`, `tests/scripts/check-l2-body.bats`, `tests/scripts/round-guard.bats`, and `tests/commands/*l2*`.

## PR stack

| PR | Scope | Est. lines | Depends on |
|---|---|---|---|
| A | `select.sh`, `timing.sh` + 2 bats | ~360 | origin/main f2929a2 |
| B | `guard-hook.py`, `validate.py` + 2 bats | ~330 | A (shares the `scripts/review/interrogate/` dir; no code dependency) |
| C | `brief.md`, `run.sh`, `chela-adversary.sh` + run bats + stubs | ~380 | A, B |
| D | `review-agents.md` 2.0c + stamps, `adapters.yml`, 6 regenerated adapters, bats, CHANGELOG, docs | ~360 + ~280 generated | C |

Each PR is gate tier, and each must be ≤ 800 counted lines. For PR-D, adapters count in `pr-risk-tier`, so the estimate is ~640. If it measures over 800, put the `## Size exception` label in the PR body before the merger ping.

## Assumptions (`--no-interact`)

- นุด's "ก" answered the model-set question. The measurement plan (5 PRs; ≤30% time, ≥60% precision, ≥1 of 5 saves a round) is written in here as proposed. นุด can still change it at plan review.
- The "optional plain issue note" from the brief is left manual, and the scripts never post it. This is the stricter reading of ops#144.
