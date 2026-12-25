---
status: in-progress
runner: bats (goko) — none on the Mac
mode: fast-track
---

# Cut the 15 business agents (31 → 16)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Owner decision 2026-12-25: remove every agent that no prompt references. Fifteen business agents under `adapters/claude-code-agents/` are named by no prompt, script, test or manifest (the marketing and bot commands that used them left in 4.0.0). Delete them, make `install.sh` clean their installed copies on upgrade, and correct the docs. `codebase-analyst` is also unreferenced by prompts but is a development agent: it stays, and the PR body flags it for the owner.

The 15 (each `<name>.md`): `automation-agent`, `business-context-agent`, `case-study-agent`, `content-marketing-agent`, `customer-discovery-agent`, `customer-success-agent`, `financial-agent`, `outreach-agent`, `partnership-agent`, `personal-brand-agent`, `positioning-strategy-agent`, `pricing-strategy-agent`, `proposal-agent`, `sales-enablement-agent`, `seo-sem-agent`.

## Invariant

Invariant: on upgrade, `install.sh` removes from `<project>/.claude/agents/` only entries whose name is one of the 15 exact file names AND that are provably the framework's own delivery — a symlink whose target is inside the framework's `adapters/claude-code-agents/`, or a regular file whose `cksum` equals the checksum of the last shipped version of that agent. Every other entry (a user's own agent, a user-edited copy of one of the 15, any other name) is left byte-for-byte, and nothing is removed when `.claude/agents` itself is a symlink or resolves inside the framework.

Verified by: the five tests in Task 3 (one per boundary case below), run on goko.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| symlink into framework, one of the 15 | removed | T1 | drop the symlink branch |
| unmodified copy, one of the 15 | removed | T2 | wrong checksum table |
| edited copy, one of the 15 | kept + warning | T3 | remove by name only |
| other agent file (kept agent, user agent) | kept | T4 | glob instead of exact names |
| `.claude/agents` is a symlink | nothing removed, warning | T5 | drop the parent-link guard |

## Design Alternatives

| # | Boundary case |
|---|---|
| B1 | symlink install: 15 dangling links after the framework deletes the sources |
| B2 | copy install: 15 unmodified regular files |
| B3 | copy install: user edited one of the 15 in place |
| B4 | user's own agents and the 16 kept agents in the same directory |
| B5 | `.claude/agents` is a symlink (install.sh allows it: `allow-link-dir`, `scripts/install.sh:437`) |

### D1: remove by exact name (same as `_remove_v4_merged_commands`)
Invariant: as above.
| B1 removed | B2 removed | B3 **removed — violates the invariant** | B4 kept | B5 kept by `_remove_old_target`'s parent-link guard |
Est. changed lines: ~60 · Files: `scripts/install.sh`, `tests/e2e/install-sandbox.bats`
Covers all boundary cases: no (missing: B3)
Channels trusted: file name on disk

### D2: remove only dangling framework symlinks
| B1 removed | B2 **left as stale files** | B3 kept | B4 kept | B5 kept |
Est. changed lines: ~50 · Files: same
Covers all boundary cases: no (missing: B2)
Channels trusted: symlink target on disk

### D3: exact name + proof of origin (framework symlink, or checksum of the shipped file)
| B1 removed | B2 removed | B3 kept, one warning line | B4 kept | B5 kept |
Est. changed lines: ~110 · Files: same
Covers all boundary cases: yes
Channels trusted: file name on disk, symlink target on disk, file content (checksum)

SELECTED: D3 — rule step 1 decided (the only design covering every boundary case)
REJECTED: D1 — step 1, deletes a user-edited agent (B3)
REJECTED: D2 — step 1, leaves stale copies (B2)

## Metadata

- Type: REFACTOR (removal) · Complexity: MEDIUM · Tasks: 5
- Worktree: `/Users/620655/Documents/GitHub/prp-framework-l3a`, branch `chore/cut-business-agents` (from `origin/main` `96b2f81`)
- Test: `bats tests/e2e/install-sandbox.bats tests/commands/structure.bats tests/install` (goko, by the orchestrator)
- Type Check / Lint / Build: none
- Tier: gate — changes `scripts/install.sh` deletion behaviour

## Files to Change

| File | Action | Detail |
|---|---|---|
| `adapters/claude-code-agents/<15 names>.md` | DELETE | `git rm` |
| `scripts/install.sh` | UPDATE | new `_remove_cut_agents` after `_remove_v4_merged_commands` (`:795-804`); helper beside `_remove_old_target` (`:657-671`) |
| `tests/e2e/install-sandbox.bats` | UPDATE | five tests after the `feature-review-agents` upgrade tests (`:211-…`) |
| `README.md` | UPDATE | `:28 :29 :241 :344` agent counts and lists |
| `AGENTS.md`, `adapters/generic/AGENTS.md` | UPDATE | `:424` "31 Specialized Agents" → 16 |
| `CLAUDE.md` | UPDATE | `:107-113 :238 :263` |
| `docs/AGENTS-GUIDE.md` | UPDATE | `:3 :20`, business sections `:171…`, `:838-924` |
| `docs/AGENTS-HOW-IT-WORKS.md` | UPDATE | `:107-135 :233-265 :318 :582` |
| `docs/USER-GUIDE.md` | UPDATE | `:912-950` |
| `docs/quickstart/claude-code.md` | UPDATE | `:3 :105` |
| `changelog.d/cut-business-agents.md` | CREATE | `### Removed` |

Line numbers are from `96b2f81`; re-locate by content.

## Integration Points

- `scripts/install.sh:435-439` installs agents per file with `install_files_into_dir`, which never prunes — hence the explicit removal step.
- `_remove_old_target` (`:657-671`) already refuses when the parent directory is a link or resolves inside the framework; reuse it for the actual removal so B5 holds.
- `_remove_path` is the repo's guarded delete; use it, never a bare `rm`.

## NOT Building

- No prompt, generator or generated-adapter change. No change to the 16 kept agents.
- `codebase-analyst` stays.
- No round-cap text, no `AGENTS.md` feature-table rewrite, no #456 work (separate PRs).
- No version bump (release PR does that).

## Step-by-Step Tasks

### Task 1 — record the checksums, then delete the sources
- ACTION: before deleting, run `cksum adapters/claude-code-agents/<name>.md` for the 15 files and keep the `<crc> <size>` pairs for Task 2. Then `git rm` the 15.
- GOTCHA: `cksum` output is `<crc> <size> <path>`; store only the first two fields. POSIX `cksum` gives the same result on macOS and Linux.
- VALIDATE: `ls adapters/claude-code-agents | wc -l` prints 16; `git status --porcelain | grep -c '^D '` prints 15.

### Task 2 — `install.sh`: `_remove_cut_agents`
- ACTION: add a function, called once right after `_remove_v4_merged_commands`. For each of the 15 names and its recorded `<crc> <size>`:
  - target `rel=".claude/agents/<name>.md"`; nothing there → continue;
  - symlink: resolve its target; remove (via `_remove_old_target "$rel" "agent removed in this release"`) only when the target path is inside `$FRAMEWORK_DIR/adapters/claude-code-agents/` (compare against both the literal and the `pwd -P` form, as `_remove_old_target` does for `adapters_real`); otherwise keep and warn;
  - regular file: compute `cksum < file`; equal to the recorded pair → remove via `_remove_old_target`; different → keep and print one warning line naming the file ("edited copy kept — delete it by hand if unwanted") to stderr;
  - anything else (directory, special file) → keep and warn.
- MIRROR: `_remove_v4_merged_commands` (`scripts/install.sh:795-804`) for shape and messages; `_remove_old_target` for the guard.
- GOTCHA: bash 3.2 compatible — no associative arrays; use a here-doc table `name crc size` read with `while read`. Quote every path. A failed `cksum` or `readlink` means keep and warn, never remove. The install must still exit 0 on a kept file.
- VALIDATE: `bash -n scripts/install.sh` exits 0; `grep -c '_remove_cut_agents' scripts/install.sh` prints 2.

### Task 3 — tests
- ACTION: in `tests/e2e/install-sandbox.bats`, mirroring the three `feature-review-agents` upgrade tests, add T1–T5 from the Invariant table. Each test seeds `.claude/agents/` in the sandbox project, runs the installer, and asserts presence/absence plus (T3, T5) the warning text. T2's fixture file must be byte-identical to the last shipped agent: take it from git (`git show 96b2f81:adapters/claude-code-agents/financial-agent.md`) into a fixture under `tests/fixtures/` — one agent file is enough; T3 appends a line to the same fixture.
- GOTCHA: end any mid-test `! cmd` with `|| false` (bats ignores a bare `!` before the last command). New test names must be unique across the suite (`bats-name-reconciliation` workflow).
- VALIDATE (goko, orchestrator): `bats tests/e2e/install-sandbox.bats` all ok.

### Task 4 — docs and changelog
- ACTION: update the files listed above: every agent count to 16, remove the business-agent sections and table rows, keep the 16 kept agents' text. Add `changelog.d/cut-business-agents.md` with a `### Removed` entry naming the 15 and the install behaviour (edited copies are kept with a warning).
- GOTCHA: some docs are in Thai; keep each line's language. Do not touch `CHANGELOG.md` or `docs/migration/`.
- VALIDATE: `grep -rn -E '31 (specialized )?agents|31 Specialized' README.md AGENTS.md CLAUDE.md adapters/generic/AGENTS.md docs --include=*.md | grep -v migration` prints nothing; `grep -rln -E 'outreach-agent|seo-sem-agent|pricing-strategy-agent' README.md AGENTS.md CLAUDE.md docs adapters | grep -v -E 'migration|CHANGELOG'` prints nothing.

### Task 5 — commit and push
- ACTION: commits on `chore/cut-business-agents`; push. Do not open the PR.
- VALIDATE: `git status --porcelain` empty.

## Validation Commands

- Level 1: `bash -n scripts/install.sh`
- Level 2 (goko): `bats tests/e2e/install-sandbox.bats`
- Level 3 (goko + CI): `bats tests/commands/structure.bats tests/install`; full `bats -r tests` in GitHub CI
- Level 4: none · Level 5: none
- Level 6: on goko, run the installer against a scratch project that has the 15 links and confirm the output lines

## Acceptance Criteria

- AC1: `adapters/claude-code-agents/` holds 16 files; none of the 15 names remains anywhere outside `CHANGELOG.md`, `changelog.d/` and `docs/migration/`.
- AC2: T1–T5 pass on goko; the rest of `install-sandbox.bats` still passes.
- AC3: docs state 16 agents everywhere.
- AC4: GitHub CI green at the PR head.

## Docs Impact

`README.md`, `AGENTS.md`, `adapters/generic/AGENTS.md`, `CLAUDE.md`, `docs/AGENTS-GUIDE.md`, `docs/AGENTS-HOW-IT-WORKS.md`, `docs/USER-GUIDE.md`, `docs/quickstart/claude-code.md`, changelog fragment. No `packages/docs/` in this repo.

## Gate Compliance

Gate Compliance: N/A — no new command, flag, endpoint, schema or workflow. Checked: prompts unchanged, generator unchanged, CI workflows unchanged. The one behaviour change (installer deletes files) is covered by the Invariant and T1–T5.

## Threat model / Out of scope

The installer runs with the user's rights in the user's project. Inputs it must not trust: file names and contents under `.claude/agents/` (may be the user's own work) and where `.claude/agents` points. Not defended: a host without POSIX `cksum`.

## Baseline

Main CI at `96b2f81`: `CI` run 51812855107 success. Callers: no prompt, script, test or manifest names any of the 15 (recon 2026-12-26, `~/.task-state/psak/recon/prp-lane3-20261226.md` §A); `structure.bats:1071` checks only the three core reviewers; `sandbox.bats:264` loops over whatever exists.

## Confidence Score

8/10 (P:2 G:2 I:2 V:1 T:1) — tests cannot run on the Mac.
