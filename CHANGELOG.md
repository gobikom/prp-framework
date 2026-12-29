# Changelog

All notable changes to PRP Framework will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

New entries go in `changelog.d/` (one file per PR, see `changelog.d/README.md`); the release PR folds them in with `scripts/changelog-assemble.py`.

## Breaking Change Policy

### What constitutes a breaking change (requires major version bump)

- **Artifact format changes**: changes to frontmatter fields, section names, or required structure in `.prp-output/` files that would make existing artifacts unreadable by newer commands
- **State file format changes**: changes to `.prp-output/state/run-all.state.md` schema that break `--resume` for in-progress runs
- **Flag removal or rename**: removing or renaming flags that users depend on (e.g. `--ralph`, `--resume`, `--no-interact`)
- **Install path changes**: moving adapter directories to different locations (breaks existing symlinks)
- **Hook interface changes**: changing the stop hook output format that `prp-ralph-stop.sh` reads

### What is NOT a breaking change

- Adding new optional flags
- Adding new phases or sections to prompts (additive)
- Adding new commands or agents
- Changing prompt wording or logic that does not affect artifact format
- Bug fixes that change behavior from wrong to correct

### Migration guide requirement

Every major version release MUST include a `docs/migration/vX.0-to-vY.0.md` file documenting:
1. What changed and why
2. Step-by-step migration for existing artifacts
3. How to update `--resume` state files if format changed
4. Any adapter-specific differences

## [Unreleased]

## [4.2.2] — 2026-12-29

### Changed
- `docs/quickstart/codex.md`, `docs/quickstart/antigravity.md`: how to run the skills headless (`codex exec`, `agy -p`), the permissions they need, and what each sandbox does not stop. Tested on macOS with PRP 4.2.1, codex-cli 0.180.0 and agy 1.6.4.

### Fixed
- `docs/quickstart/codex.md`, `docs/WORKFLOWS.md`: Codex runs `prp-review-agents` with sub-agents; the docs said it had no parallel agents.
- `prp-review-agents`: the Pass budget paragraph now names the word that voids a report (`timebox`, in any form and any section), so a reviewer no longer has to guess what the posting check rejects (#443).

## [4.2.1] — 2026-12-27

### Fixed
- `implement`: a `STOP:` from the worktree-creation step now ends the command with a `STOPPED: worktree-setup` result line and no report or review context, so `run-all` no longer continues past it. Test: E19 in `tests/commands/early-prp-check.bats`.

## [4.2.0] — 2026-12-27

### Added
- `implement`, `run-all` and `issue-fix` (agent-devops#1413): a tracked `.prp` now stops the command before any work starts; before, the PR review was the first to report it, after implementation and CI. A missing, dangling or not-ignored `.prp` prints a warning and the work continues. Tests: `tests/commands/early-prp-check.bats`.

### Changed
- `prp-review-agents` (agent-devops#1325): the tests the three core passes would each run are now run once per round, in the review clone at the reviewed head, by `scripts/review/shared-tests.sh`; each pass gets the one-line result and runs a command itself only when a finding needs a different one. Every per-pass comment starts its `Could not verify` section with `Shared tests: ...`. A saving, not a gate: a failing, unfinished or impossible run is shown and does not stop the round. Covered by `tests/scripts/shared-tests.bats` and `tests/commands/structure.bats`.
- `prp-review-agents --l2-comments`: Step A and Step C now call `scripts/review/post.sh` (`l2-start <N>`, `l2-post <N>`) after their `.prp` checks, instead of carrying the posting bash in the prompt. Posted comments, messages and exit codes are unchanged, with one ordering difference: Step A checks `.prp` first, so a bad `.prp` is reported before any other fault and no earlier run file is removed. Covered by `tests/commands/l2-comments.bats` (K1-K5 are new).
- `prp-review-agents`: phases 2.0, 2.0a and 2.0b now call `scripts/review/prepare.sh` (`head <N>`, `mode <N>`, `tier <N>`) after their `.prp` checks, instead of carrying the bash in the prompt. Saved files, messages and exit codes are unchanged, with two ordering differences: 2.0 checks `.prp` first, so a bad `.prp` is reported before any other fault and earlier scratch files stay; 2.0a and 2.0b now run the same `.prp` checks, which 2.0 has already passed. Covered by `tests/commands/l2-comments.bats` (`A2 K1`-`A2 K3` are new).
- `prp-review-agents`: the Round Check now calls `scripts/review/round-check.sh <N> <important> <critical>` after the `.prp` checks, instead of carrying the bash in the prompt. Printed lines, the written file and the exit code are unchanged, with one difference: the block now needs an installed `.prp` (Phase 2.0 already refuses a run without one); if it prints FATAL, both lines are reported as "check by hand" and the verdict does not change. Covered by `tests/commands/l2-comments.bats` (`A3 R1`-`A3 R3` are new).

## [4.1.1] — 2026-12-27

### Removed
- `project-context`: the `--from-business-context` flag and the reading of `BUSINESS-CONTEXT.md` are gone. The only producer of that file was removed in 4.1.0; put the same input in the PRD or in `CLAUDE.md`.

## [4.1.0] — 2026-12-26

### Added
- `review-agents --single`: run the review passes one after another in the current session (no sub-agents, no L2 comments, no marker). The artifact is `pr-<N>-review-<tool>.md` and it is not multi-agent evidence; `--single` with `--l2-comments` is refused. `run-all --review-single-agent` and its re-verify rounds now use it.

### Changed
- `review` is now a deprecated alias for `review-agents --single` and will be removed in a later release; `prompts/review.md` is deleted. The no-Agent-tool fallback of `review-agents` and the hints in `review-fix` name `review-agents --single`. `adapters.yml` alias entries accept an optional `alias-args` key. See `docs/migration/v4.0-to-v4.1.md`.

### Removed
- The 15 business agents that no prompt referenced: `automation-agent`, `business-context-agent`, `case-study-agent`, `content-marketing-agent`, `customer-discovery-agent`, `customer-success-agent`, `financial-agent`, `outreach-agent`, `partnership-agent`, `personal-brand-agent`, `positioning-strategy-agent`, `pricing-strategy-agent`, `proposal-agent`, `sales-enablement-agent` and `seo-sem-agent`. 16 agents remain. On upgrade `scripts/install.sh` removes the installed copies the framework itself delivered (a link into its agents directory, or an unmodified copy of the last shipped version). Edited copies, copies of an older version, other links and everything behind a linked `.claude/agents` are kept, with a warning.

### Fixed
- `qa` and `done` (#456): `qa --issue` now posts a comment for every verdict, starting with `## QA Verdict: …`, and `done` Gate 4 passes only on that exact line from an owner, member or collaborator. A failed post or issue creation exits non-zero and keeps the body file.
- `verify` and `qa` (#456): the feature-map helper is run only from the untracked `.prp` symlink, not from a `scripts/` path that consumer projects do not have.
- `scripts/prp-verify-map.sh stale` (#456): an error no longer follows a partial list of stale ids, and `verify` treats any non-zero `stale` exit as UNVERIFIED.
- Review round cap texts (`prompts/run-all.md`, `docs/WORKFLOWS.md`, `docs/USER-GUIDE.md`, `README.md`, the `prp-core-runner` skill) now say 2, matching the round guard, which clamps a higher value; `scripts/prp-state.sh` stores and displays 2 by default.
- The feature table in `AGENTS.md` and `adapters/generic/AGENTS.md` now lists the advanced commands as available in Codex, OpenCode, Gemini and Antigravity, and `README.md` counts 5 generated adapters.
- Removed the stray `adapters/codex/prp-plan.md`; a test in `tests/adapters/parity.bats` keeps files the generator does not produce out of generated adapter directories.
- `scripts/generate-adapters.py` runs on Python 3.9.

## [4.0.0] — 2026-12-25

### Changed
- **Breaking (4.0.0)**: Codex and Antigravity share one skill set in `.agents/skills/prp-<name>/`. `scripts/install.sh` installs it there and removes the framework's names from `.codex/skills` and `.agents/workflows/prp`, keeping other files and anything behind a linked directory. With the Codex `prp-core` plugin installed, the skills are skipped unless `PRP_AGENTS_SKILLS=1`. `scripts/sync.sh` writes the new target and removes nothing. Antigravity users invoke `prp-<name>` instead of `/prp-<name>`. See `docs/migration/v3.0-to-v4.0.md`.
- `adapters.yml` accepts an `args_note` string on a markdown adapter; the generator writes it below the frontmatter. The Codex skills use it to explain `$ARGUMENTS`, and refer to other commands by plain `prp-<name>`.
- **Breaking (4.0.0)**: `feature-review` now runs specialized agents in parallel by default and takes over `feature-review-agents`. `--single`, or a tool without sub-agents, runs the passes one after another in the current session (the old `feature-review` behaviour). `--focus` and `--quick` work in both modes. See `docs/migration/v3.0-to-v4.0.md`.

### Removed
- **Breaking (4.0.0)** (#457): the nine marketing and bot commands `landing`, `demo`, `pitch`, `competitor`, `intent`, `flow`, `prompt-eng`, `voice-ux` and `integration` are removed from every adapter, together with the Claude Code `/prp-mkt:` and `/prp-bot:` namespaces. On upgrade, `scripts/install.sh` removes what v3 installed: `.claude/commands/prp-mkt`, `.claude/commands/prp-bot`, the Codex and thClaws `prp-<name>` skills (a skill of your own with one of those nine `prp-` names in these directories is removed too), and the OpenCode, Gemini and Antigravity files for those names. A file behind a linked directory is kept and reported so you can remove it by hand. No command replaces them; the business agents are unchanged.
- **Breaking (4.0.0)**: the separate Antigravity adapter, `adapters/antigravity/`.
- **Breaking (4.0.0)**: the `feature-review-agents` command and its five generated adapter files. `scripts/install.sh` removes the old installed targets.

### Fixed
- `issue-investigate`, `issue-fix`, `design` and `feature-review` (#454): code fences are paired again, so their templates render as one block each. A test in `tests/commands/structure.bats` checks the pairing in every prompt except `flow.md`, `integration.md` and `intent.md`.
- `design` and `prd` (#454): the existing-file check now matches the file names these prompts write (`-design-*.md`, `-prd-*.md`), not only an `-agents` suffix.

### Security
- `prp-review-agents` (#441): `dlink` no longer lets a committed `.prp-output` or `.prp-output/reviews` symlink through when its name is a non-ASCII case variant (`reviewſ`, U+017F) or carries a code point HFS+ ignores (U+200C). It now reads the whole index with `core.quotepath` forced on and treats a same-depth tracked symlink whose name git quotes (a non-ASCII byte, or `"`, `\` or a control character), and whose remaining ASCII characters (possibly none) fit the component in order, as tracked ("may be a case variant of ... — treated as tracked"). ASCII names that git does not quote are judged as before. If `git ls-files` fails, the WARNING now carries only git's stderr (at most 300 bytes), never index content. Tests E6m-E6s in `tests/commands/l2-comments.bats`; E6h's git stub now fails by call count, and the adapter matrix pins the new TAP plan count.

## [3.0.6] — 2026-12-24

### Added
- Changelog fragments (#362): a PR can record its entry in its own file, `changelog.d/<issue>[-slug].md`, instead of editing `## [Unreleased]`, so parallel PRs no longer conflict on `CHANGELOG.md`. The release PR runs `scripts/changelog-assemble.py X.Y.Z` (`--dry-run` to preview), which moves the `[Unreleased]` entries and every fragment into a new `## [X.Y.Z] — <date>` section and removes the folded fragments; a fragment with a heading other than `### Added|Changed|Deprecated|Removed|Fixed|Security`, or text outside one, is refused (exit 1, nothing written). Fragments are optional and no check requires one. Format: `changelog.d/README.md`. Tests: `tests/scripts/changelog-assemble.bats`.

### Fixed
- `prp-review-agents` (#433): the three core reviewer agents (`code-reviewer`, `security-reviewer`, `silent-failure-hunter`) now carry `tools: Read, Grep, Glob, Bash` in their frontmatter. chela grants a subagent only the tools its definition lists, so `set_task_goal`, `task_phase`, `update_task_ac` and `done` are no longer available to them, and a pass can no longer end through `done(summary)` without its report (seen on 5 clienta PRs, Claude and GLM panes). Claude Code applies the same allowlist; the reviewers lose WebFetch/WebSearch and Write/Edit, which their prompts never asked for. Each of the three core dispatch prompts now also says not to call those tools and to end with the complete structured report as the final message (the mitigation that gave 3/3 reports on clienta#2432), for harnesses that ignore `tools:`. A pass that still ends without its report stays the `failed` row of Pass outcome. Adapters regenerated. Tests: structure.bats "pf#433: core reviewer agents carry the exact tools allowlist and no task tool", "pf#433: every core dispatch prompt forbids the task tools and requires the report as final message".
- `prp-review-agents` (#443): the 10 reviewer `Pass budget:` paragraphs no longer read like a template for a zero-count line. The `Pass timeboxed: <n> …` line is written only when at least one probe was cut (n is 1 or more); when none was, the report says nothing about the pass budget or the deadline. Before, passes wrote `Pass timeboxed: 0 probe(s) not completed` (or a sentence that it does not apply) and `check-body` voided them. `scripts/review/pass-budget.sh` is unchanged byte for byte: a zero-count or negated mention is still void. Adapters regenerated. Tests: pass-budget.bats "check-body still voids a zero-count timebox line and a negated mention", structure.bats "pf#443: every Pass budget paragraph …", l2-comments.bats pin now counts the new guard sentence.

## [3.0.5] — 2026-12-22

### Fixed
- `scripts/review/sandbox.sh` (#377): every host path bound into the review sandbox now goes through `_bind` (new `scripts/review/bind-guard.sh`), which binds the physical `realpath -e` source and refuses `/`, `$HOME` and any ancestor of the physical or logical HOME; `_audit_binds` re-checks the whole bwrap argv before exec and fails closed on an unknown flag. The PATH entry and hop walk use the physical bin dir. An empty, relative or `/` HOME is refused; `--extra-ro-bind` dst must have no `.`, `..` or empty component and now works with a trailing-slash HOME. A relative or symlinked `--auth-file` binds its physical source at its logical path; a missing one prints a warning instead of being dropped silently. A symlinked bundle is bound at its physical path, and a symlinked PATH dir now works instead of failing closed. A bind source that cannot be resolved reports realpath's reason (for example permission denied), and an `--auth-file` that exists but is not a regular file says so. Tests `#377 B1`–`B14`, `tests/scripts/bind-guard.bats`.
- `scripts/gen-ai-context.sh` (#417): `--check` no longer prints a false `ERROR: a command failed` when the AUTO-GEN block has no backticked `dir/` entry (grep exit 1 in the reverse scan is "no match"; exit 2 or more prints the ERROR line once; `--check`'s exit code is unchanged). A markerless `--init` template now ends with the "✅ Created PROJECT.md" line instead of the `--update` "Skipping update" line. Tests T-417a/b/c.
- `scripts/gen-ai-context.sh` (#424): `--check` on a `PROJECT.md` symlink that does not resolve to a regular file (dangling, or a link to a directory) now says so, exit 1 as before, instead of "does not exist (run: --init)", which looped because `--init` refuses a symlink. A live symlink gets a stderr warning and is still checked through the link with the same exit code. No verdict becomes stricter. Tests T-424a/b.
- `scripts/gen-ai-context.sh` (#415): a tool that fails inside a command substitution (`$( )`, any depth) during `--update`/`--init` now refuses the write: the subshell's ERR trap leaves a sentinel in the run's private temp dir, and the run exits 1 with `PROJECT.md` unchanged (absent for `--init`) before validate/mv. If the sentinel cannot be written, the subshell signals the run (SIGUSR1), which exits 1 with `PROJECT.md` unchanged. `--init`/`--update` refuse up front, with `PROJECT.md` unchanged, when a startup self-signal (one SIGUSR1 to the run under a marker trap) reaches no handler, as when the parent started the script with SIGUSR1 ignored; the check is behavioural and does not depend on the bash version. Before, only the subshell exited and the parent wrote `PROJECT.md`. A failure after the write now says "after PROJECT.md was written" instead of "not changed". `--check` never reads the sentinel; its exit codes are unchanged. The header's "Out of scope … tracked in #415" note is replaced by the I-SUB statement. New lint X-L7: every command substitution is a statement-initial `NAME=$(…)` (optionally `|| handler`) or an exact allow-listed line with a reason, since bash runs no ERR trap in a conditional context. Tests T-SUB1..7, T-SUB3b, T-USR1a–d, X-L7.
- gen-ai-context: a failing `ls` in the Context Map no longer writes an empty path; the run aborts and PROJECT.md is unchanged (#426). Only existing directory candidates reach `ls -d`, so a candidate that is a plain file or a dangling symlink is now skipped (before, it could be listed as the row's directory). The test helper `x_l6_lint` returns 2 unless it gets exactly one path. Tests X-FD1..X-FD5 and two X-L6 probes.
- `prp-review-agents` (#373): no review write into `.prp-output/reviews/` follows a symlink the reviewed PR committed (D-NO-FOLLOW). Phase 1 and Phase 2.0 refuse (FATAL, no agents started) a symlinked `.prp-output` or `.prp-output/reviews`; Phase 2.0 removes a symlink (never its target) at every per-PR scratch path; 2.0a, 2.0b, the Round Check, Step A, Save Local Review, 1.4 (pr-context, including a slashed branch's directory) and the metrics append each re-check in their own shell. The `.err` blocks stay fail-open (WARNING, errors not saved); the metrics append is skipped with a WARNING. A regular file at any of these paths behaves as before, and so does an untracked `.prp-output` symlink (the worktree link `implement`/`run-all` make): only a symlinked directory the reviewed tree tracks is refused. "Tracks" means the index entry at that exact path is a symlink (mode 120000), compared without letter case so macOS case folding cannot bypass it. Tracked files under an untracked link do not count, and a git failure counts as tracked, with a WARNING naming the cause. `dlink` checks every symlinked component: an untracked `.prp-output` worktree link no longer hides a `.prp-output/reviews` symlink beneath it that the index records as a symlink (the early return that #437 R2 found is gone). An `awk` failure also counts as tracked: `dlink` moves on only when `awk` prints exactly `untracked`, and any other outcome (a crash, no output, an unexpected token) refuses with a WARNING; the first `git ls-files` call reads stdout only, and an unchecked `mkdir -p .prp-output/reviews` now fails loudly. Tests E1–E16, E6f–E6l. Scope: writes under `.prp-output/reviews` only; the append to `.prp-output/reports` is not covered.
- tests: gen-ai-context sandbox assertions fail on a grep error instead of passing (#400). The 27 `! grep` assertions and 2 `if grep …; then fail` blocks use the `absent` helper (passes only on grep exit 1). Test X-ABS1.
- Sandbox hop walk (#380): a covered hop whose raw target passes `..` through a host directory the sandbox does not mount (for example `/opt/real/../pkg/b`) is now refused before bwrap with one `error: <cmd> symlink hop … whose path passes through <dir>, which is not mounted in the sandbox` line; before, the walk accepted it and the harness exited 127 inside the sandbox with no `error:` line. A directory counts as present when it is equal to, under, or an ancestor of a mount (the covered set and the dests), or equal to or an ancestor of `/tmp`, `$HOME` or a recreated hop location. When a covered hop resolves differently on a host whose `/bin` or `/lib` is not merged into `/usr`, the error now names that cause and both paths (same exit code, same inputs refused). No input that runs today is refused. Tests HOPS-B21, B21a–d, B21h, B21m, B22, B22u; sandbox.bats B21e and B21h.

## [3.0.4] — 2026-12-18

### Fixed
- `scripts/gen-ai-context.sh` (#412): `--init` and `--update` refuse a `PROJECT.md` symlink (dangling or live) with exit 1, the link and its target unchanged and no temp files left behind. Stricter by design: before, the run replaced the link silently.
- `tests/scripts/gen-ai-context-sandbox.bats`: #419 (part 1): the X-L6 lint fails closed — any variable after find/basename/dirname/cat/head/tail/ls that is not after `--` is reported unless its exact line is allow-listed with a reason; `--` added at two script lines; a hit exits 42 and needs a hit line plus a completion marker, so an awk error is never read as a hit or as clean.
- `scripts/gen-ai-context.sh` (#419 part 2): when a package.json read fails during `--update` (unreadable file, malformed JSON, jq error), the Entry points line and the Exports section are now kept byte-identical to the stored copy instead of being rewritten from partial data; a section still holding the template placeholder is written from the fresh output with a warning. `--check` is unchanged.

## [3.0.3] — 2026-12-17

### Fixed
- `scripts/gen-ai-context.sh` (#367, part 1 of 3): every line the generators write to `PROJECT.md` now goes through `emit_s` (literal), `emit_line` (data) or `emit_code` (route lines), and every terminal message through `term_clean`. Control characters (LF, ESC, BEL, C1), Unicode line/paragraph separators, bidi, zero-width, BOM and tag characters in a directory, file or `bin/` name, a `package.json`, `pyproject.toml` or project-directory value become a space, so a hostile name can no longer forge an `<!-- AUTO-GEN:END -->` marker, a heading or a terminal escape. The log helpers use `printf '%s'`, not `echo -e`, so a backslash in a name is shown literally. `--check` compares the Stack line and each directory the way `--update` writes them. Valid-input output is byte-identical to the previous script (goldens under `tests/scripts/fixtures/gen-ai-context/`). Route-record splitting and read failures are part 3. Tests: `tests/scripts/gen-ai-context-sandbox.bats` X-B1, B2, B2b, B3, B4, B6, B7, B8, B16 to B23, X-L3b, X-L4 (the lint tests X-L3 are part 2). Lone 8-bit C1 bytes (invalid UTF-8) are dropped, a marker-shaped route file name cannot reach column 1, `iconv` is now a required tool, and a sanitizer self-test refuses to write when iconv, sed or tr is broken. A sanitiser failure at runtime (iconv, sed, tr) exits 1 and keeps PROJECT.md, which is created or replaced only after the whole generated block passes a final validator (no C0/DEL, strict UTF-8, one BEGIN, no inner marker, text outside the block unchanged); the temp file is removed on every exit, including SIGINT/SIGTERM. Accepted residual: if `iconv -c` returns 1 because of a real runtime error rather than dropped input, a line can be truncated; it passes the validator only if the remaining bytes are valid. Stated, not prevented. Out of scope: a tool that fails inside a generator (for example inside a `$( )`) can leave a section incomplete, as on origin/main. Whatever is written is still sanitised (I-SAN) and validated (I-VAL). Fail-closed on tool failure is tracked in #415 and is not a property of this change. The `engines.node` trim no longer uses `xargs`, so a quote in the value no longer aborts the run (test X-B50).
- `scripts/gen-ai-context.sh` (#367, part 2 of 2): a failed read of `package.json` (unreadable file, malformed JSON, grep error) now warns, also under `--quiet`, instead of reading as "no version" or "not React"; `--update` keeps the stored Stack line on such a failure, and `--check` keeps its exit code (valid JSON whose `engines` is not an object stays readable) and notes "Stack compared on partial data". An unreadable `go.mod` or `pyproject.toml` still stops the run with `PROJECT.md` unchanged, but now names the file. Directory and Context Map names are passed to `find`, `basename` and `dirname` as `./name` or after `--`. The Stack warning text on a failed scan now reads "Stack scan or manifest read failed — kept the existing Stack line unchanged". Entry points and Exports are not kept on a failed `package.json` read (warned only, as before); that is tracked separately. Intended verdict changes (bug fixes, except as noted): `--check` exits 0 instead of 1 for a Context Map entry or top-level directory named `-L`, `--`, `(` or `-a` (the name was read as an option); `--update` exits 0 instead of 1 for a directory named `-s` holding `__main__.py`; a directory named `-L`, `--`, `(` or `!` that holds no code no longer gets a Context Map row or a wrong scan result. One change is stricter by design (RT7): a malformed or unreadable `package.json` that `--update` used to paper over now keeps the stored Stack line, so `--check` stays rc 1 until the file is fixed.

## [3.0.2] — 2026-12-17

### Fixed
- `scripts/install.sh` ralph cleanup (#391, #385): after the settings step, install.sh reads `.claude/settings.local.json` and `.claude/settings.json` (read only) again, and every remaining value or object key that contains `prp-ralph-stop.sh` (any case, any depth, JSON `\u` escapes decoded) is printed on stderr with the file, JSON path and value, and the hook script is kept; a file jq cannot parse that holds a `\u` escape is reported as `cannot rule out an escaped mention` and keeps the script too. Before, a file holding both the exact Stop entry and another form lost the exact entry and the script, leaving the other entry pointing at a deleted script with exit 0 and no output; a mention only in `.claude/settings.json` was never seen. Warn only: no new ledger entry or exit-1 case. Tests: `tests/install/ralph-cleanup.bats` R17-R32.
- Docs: `docs/migration/v2.0-to-v3.0.md` step 2 and `docs/SCRIPTS-REFERENCE.md` step 4 describe this mechanism; they now name the unreadable and symlinked `settings.local.json` exit-1 cases (#385) and the hooks README link rule.
- `scripts/scan-dead-asserts.sh` (#402; supersedes #403, #406, #408): a window-free candidate net reports on stderr every dead-assert head (`!`, `run grep`, `if grep`, NUL bytes stripped) the lexer did not report, so a lexer mistake can misroute a candidate but never hide it. The lexer no longer lets a comment ending in `\` swallow the next line, stops the heredoc-opener walk at a word-start `#`, and caps its continuation join; stdout on the repo tree is unchanged, and a failed stage is named as `scan failed: <path> (lexer|net awk exit N)`.

### Changed
- `scripts/install.sh`: a `.claude/settings.local.json` that names `.claude/hooks/prp-ralph-stop.sh` with no Stop entry of exactly that command, while the script is present, is now a stderr warning with the script kept (exit 0) instead of a ledger entry (exit 1). Otherwise the run after a kept-script run would exit 1 where it exits 0 today.

## [3.0.1] — 2026-12-16

### Fixed
- `scripts/install.sh` gitignore stage (#363, PR #386): the git common dir is resolved without `--path-format` and must be exactly one line, so git < 2.31, which echoes the flag back, no longer creates a stray directory. A relative answer is resolved against the repo, and git's stderr is shown when a call fails.
- Docs (#382, PR #384): the v3.0.0 ralph-cleanup wording was made more precise.
- `scripts/install.sh` gitignore stage (#387): each git failure in the ledger shows stderr line 1 and the exit status of the call that failed (one run, never re-run); `--show-toplevel` failures keep git's words; when `--git-common-dir` and `--show-prefix` both fail, both are named; git's failure text is printed literally (no `echo -e` escape expansion). Write/refuse decisions are unchanged.

## [3.0.0] — 2026-12-11

**prp-ralph removed (breaking)** — the `prp-ralph` and `prp-ralph-cancel` commands, the Stop hook `prp-ralph-stop.sh` and the ralph flag handling in `run-all` are gone from the framework and all six adapters (#209, #374). This is a major release under the Breaking Change Policy (a removed flag and command, and the Stop hook interface); see [docs/migration/v2.0-to-v3.0.md](docs/migration/v2.0-to-v3.0.md). The next `install.sh` run removes the retired ralph artefacts from an existing install, and `run-all --ralph` only prints a warning and runs a normal implement. Also in this release: `install.sh` no longer edits a git-tracked `.gitignore` and writes the PRP ignore rules to the repo-local exclude instead (#361, agent-devops#1521), the sandbox hop walk resolves `..` and name-prefix siblings like the kernel (#379, #337), the review Pass outcome table (#357, #256), and prompt wording and advisory-check fixes (#369, #372, #375). A project whose `.prp` points at a shared framework checkout gets this release only after that checkout is updated.

### Changed
- `prompts/plan.md` wording and advisory lines (#223 non-tightening items 1-4, 8-10; #220 Part A): the Tier sentence now reads "The forecast never lowers the machine tier; when they differ, the higher tier applies."; one line says how to choose `Tier:` (gate for gate/security/policy/parser paths, else normal) and that `{reason}` is a placeholder; the `--fast` paragraph says items 23-25 and `Tier:` are included in the compact plan when they apply; the header line is conditional ("when written by psak") so it is true inside `prp-run-all`; new checkpoint lines for items 23-25, `Tier:`, `Channels trusted:` and the Invariant coverage table (`arm → expected exit/result → test row id → mutation that turns that row red`) are all marked "(advisory)" and never refuse a plan. Gate-tightening #223 items (5, 6, 7, 3 as a required field, 1 as refusing checkpoints) and #220 Parts B/C are NOT built (need นุด's decision).
- `prompts/run-all.md`, `prompts/verify.md`, `prompts/qa.md` (#216, wording and helper order only): Step 1 and `--resume` feature-map detection are now described as best-effort in the sense that Step 8 is the authoritative backstop (the STOP on a git error is unchanged) (this corrects the #214 CHANGELOG line that read as fail-closed at all three points; no decision changed); `verify` and `qa` pass the criterion text to `match` from a `mktemp` file the agent writes with its file-write tool (no shell, no heredoc) instead of inline; `verify` marks an AC UNVERIFIED with a visible line when that file is unwritten or empty or `match` exits other than 0 (valid input is unchanged); `qa` records `feature map present but unreadable — env requirements NOT applied` when the file is unwritten or empty or `match` exits non-zero (record only, QA proceeds as before); `verify` states that foreign-PR map entries are untrusted input (advisory text). The head-map export was dropped after review (the checkout is already pinned to `PR_HEAD_SHA`); #216 stays open for it. The B11 pin in `structure.bats` is loosened to `-f[[:space:]]*"?[./]*prp-verify/feature-map` (still matches the old fixed strings; the test also checks the old and new spellings). new `structure.bats` pins check each added sentence in the prompt and all 6 adapters. Adapters regenerated.
- `prompts/pr.md` wording (#264): the `--no-interact` reuse line says to apply 2.5a and push first (§1.2), then Phase 5; 2.5a counts with `git diff --numstat` against the merge base when `pr-risk-tier` is missing, errors or has no `--size`, and a missing or failing tool never refuses batch mode by itself; Phase 3 checks the remote head with `git ls-remote origin "refs/heads/$BRANCH"` instead of a possibly stale local `origin/<branch>`, names review-agents' artifacts-commit re-bind as the one exception to PUSH-ONCE, and states the manual recovery for a branch rebased after its first push (the operator runs `git push --force-with-lease`; the workflow never force-pushes). `review-fix` and `issue-fix` keep their existing `--force-with-lease` steps unchanged. Adapters regenerated.
- `prompts/review-agents.md` Round Check (advisory only, #225 M1–M3, L1–L4, L6): it reads only comments by this session's own gh login (an unreadable login means `check by hand`); the previous round is the greatest run id, not the last API row; `unstated` is matched in any letter case; an invariants file with more tags than this round's Important count means `check by hand`; a round with a Critical adds `Re-route note: this round has <n> Critical (Criticals are not compared)` (new `{ROUND_CRITICAL}` placeholder); it creates the reviews directory before its `.err` redirect and puts the first error line in the `pr-risk-tier --rounds failed` reason; the invariants file is written with the Write tool or a quoted heredoc (the names are untrusted PR text), and the block is run with bash. Phase 2.0 deletes an earlier round's `pr-{N}-round-invariants` (a warning, never FATAL, when it cannot). The 2.0 `CLEAN_ROWS`/UNCHANGED-HEAD refusal, Step C and the markers are unchanged. Adapters regenerated.
- `prompts/review-agents.md`: no caller timeout shorter than the pass budget on a reviewer dispatch (default 1500 s where the runtime has no stall detection); one exhaustive **Pass outcome** table in 2.2.0 (`capped`, `void`, `ok`, `failed`; only `ok` is posted) with one **Re-run allowance** and an **Allowance spent** end state (round incomplete in every mode, never READY TO MERGE), cited at every site instead of restated; the pass-handling text sits between `<!-- pass-outcome:begin/end -->` markers and a bats test (B11) compares that region byte for byte across the prompt and all 6 adapters (missing, empty or unreadable file, or a marker error, fails) and pins the table rows; every re-dispatch prints `PASS-REDISPATCH: <pass> reason=<row>`; `pass-budget.sh check-body` points at the Re-run allowance; adapters regenerated. Whole-file uncited-prose guard is out of scope (#352) (#256, #344; supersedes #345, #351).

### Removed
- **prp-ralph is removed entirely** (#209, direct removal, no deprecation period): the `ralph` and `ralph-cancel` commands (`prompts/`, `adapters.yml`, all six generated adapters and the plugin links), the Stop hook `adapters/claude-code-hooks/prp-ralph-stop.sh` and its README, `tests/ralph/`, the `.prp-output/ralph-archives` directory creation and every doc section for them. Nothing in the repo invokes, installs or documents ralph as available.
- `run-all --ralph` and `--ralph-max-iter N` are not rejected: the flag prints one warning line (`--ralph was removed (prp-framework#209); running implement`) and the run continues as a normal implement run. `prp-run-all-state.sh create` still accepts its old positional args 3-4 and ignores them; it no longer writes `use_ralph` / `ralph_max_iter` (old state files that still carry them keep reading).
- Install cleanup: the next `install.sh` run over an existing repo removes ONLY the exact ralph artefacts: `.claude/hooks/prp-ralph-stop.sh`, the installed `prp-ralph` / `prp-ralph-cancel` command and skill files (`.claude/commands/prp-core/*.md`, `.codex/skills/*`, `.thclaws/skills/*`), and, with `jq`, the `hooks.Stop` entries in `.claude/settings.local.json` whose command is exactly `.claude/hooks/prp-ralph-stop.sh` (an emptied inner `hooks` array, `Stop` array or `hooks` object that this removal leaves behind is dropped; everything else is left as it was). Each removal is logged. Only when the settings file contains the literal path `.claude/hooks/prp-ralph-stop.sh`: a failure, invalid JSON or a missing `jq` is a ledger entry (exit 1) and the settings file is not touched. A Stop entry in a different command form is left as it is; it only warns (exit 0) when the hook script is already gone, and with the script still present it is a ledger entry (exit 1) and the script is kept. A hooks directory outside the project only warns (exit 0). `install.sh` no longer creates `.claude/hooks/` or registers any hook. The `.prp-output/ralph-archives/` line stays in the managed `.gitignore` block so old archives stay ignored. Tests: `tests/install/ralph-cleanup.bats` (mixed settings compared with `jq -S`, no hook, invalid JSON, no `jq`, symlinked hook, exact-name skills, failed removal). (Changed after 3.0.1: see [Unreleased], #391.)

### Fixed
- `prompts/review-agents.md` 2.0a G2: a failed `git diff --numstat` now leaves the cumulative count empty, so the mode stays `full`; before, the empty pipe summed to 0 and could pick `delta` (#229 a; advisory label only). Phase 2.0 and 2.0a print `WARNING: cannot read our own gh login — <check> skipped (fail-open)` on stderr when the login lookup fails; the outcome is unchanged (#229 b). Phase 2.0 prints `note: round <run> not clean: <reason>` on stderr for each reason a round is not clean; stdout, the regex and the refusal are unchanged (#237).
- Tests: `structure.bats` B6 and the `{name}` variable check end each mid-test `! grep -q` with `|| false`, so a match now fails the test (bats ignores a bare `!` before the last command) (#264-6). `l2-comments.bats` gains B18/B19 (repeated Critical heading, missing Important heading → not clean), Phase 2.0/2.0a diagnostic rows, and a Round Check harness (RC1–RC8); `l2-adapters-matrix.bats` pins the new count of 143 (#237, #225, #229).
- Sandbox hop walk (#337, #343): `..` and name-prefix siblings no longer skip the symlinked-dir guard. Hops after the first are lexically normalised (`realpath -m -s`) and mapped with `_hop_view`; "covered" is decided only by the boundary-aware `_hop_under` (`/a/bc` is not under `/a/b`); an unresolvable or too-long chain fails early with an `error:` line. First-hop and CLI path inputs are out of scope (#377).
- `install.sh` no longer edits a git-tracked `.gitignore`: the PRP rules go to the repo-local exclude (`<git-common-dir>/info/exclude`) and are verified with `git check-ignore` on every run (a check that cannot run is reported as "cannot verify"; a symlinked `.prp` is skipped on purpose, as pathspec cannot reach through it). A tracked file that overrides them, or holds v1 rules, is reported in the ledger instead of being rewritten. Whether the target is inside a repo is decided by walking up the physical path for a `.git` entry, never by a failing `git rev-parse` alone: a repo git cannot read (corrupt HEAD, dubious ownership) is reported as "cannot resolve the repo" and nothing is written. With a tracked `.gitignore` the rules are written only when installing from the repo root; a subdirectory target is refused with "run install from <toplevel>" (agent-devops#1521).
- `scripts/gen-ai-context.sh`: a stack-detection grep that errors (exit >= 2) is no longer read as "not found" — it prints a warning on stderr with grep's own first error line, even under `--quiet`. The warning never makes `--check` STALE by itself (a gate must not get stricter for valid input; this differs from #248's "mark stale" wording), and `--update`/`--init` keep the existing `- **Stack:**` line unchanged and exit 0 (#248). The FastAPI/Express route scans and the npm-scripts read no longer pipe into `head` (no SIGPIPE path) and warn on a scan error; control characters and U+2028/U+2029 in an npm script key or value become a space, and a backtick in a key becomes `'`, so a script cannot add its own line to PROJECT.md; the `--check` Context Map presence check matches the directory name as a fixed string, not a regex (#247).
- Test harness: `fence()` decodes the prompt into a variable before extracting (no Python `BrokenPipeError` on the gemini TOML), reports a read failure separately from an empty extraction, and runs its pipe with `pipefail`; `l2-adapters-matrix.bats` returns on a failed `fence()` and prints the full nested output on a TAP-plan mismatch (#219 items 3, 4, 6, 7).
- CHANGELOG: the #222 bullet now quotes the out-of-scope-environment rule with its limits (#227); the #151 bullet no longer says the pass timebox and round cap are "tracked in #154" (#219 item 8).

## [2.16.0] — 2026-12-10

**Minimal-code ladder in prp-implement** — before writing code for each task, the implementer goes down a ladder (is it needed, is it already in the codebase, does stdlib or an existing dependency cover it, then the smallest change). The ladder shrinks only code the plan did not ask for: a planned task, AC or test is never silently dropped (one not implemented is reported as a deviation that reaches the reviewer), and security and robustness controls always count as needed, so they are never omitted to shrink a change. Review, gate, merger and safe-merge behaviour is unchanged. A project whose `.prp` points at a shared framework checkout gets this release only after that checkout is updated.

### Added
- `prp-implement`: Phase 3.0 minimal-code ladder (needed? already in the codebase? stdlib or existing dependency? then the smallest change), applied per task before writing code (#348). It applies only to code the plan did not ask for. A planned task, AC or RED test that is not implemented is a deviation, never a silent cut. Security and robustness controls always count as needed, with a vetted-library carve-out for security primitives. The implementation report gains a "Minimal-Code Notes" section (Reused / Cut, with a `SECURITY-RELEVANT` flag), and both Deviations and Minimal-Code Notes are carried into the 5.5 review context and the Phase 6 output.

### Fixed
- `tests/helpers/release-versions.bash` takes the first non-`[Unreleased]` `## [` CHANGELOG heading as the release and fails `MISSING CHANGELOG.md` when it is not `X.Y.Z`, instead of skipping to an older numeric heading (#308).

## [2.15.3] — 2026-12-04

**Static-only review** — prp-review-agents no longer runs the advisory interrogate pass that shipped in 2.15.0 (agent-devops#1467, #328–#331). Phase 2.0c prints one fixed `INTERROGATE: disabled — review is static-only (agent-devops#1467)` line, the interrogate entrypoints are inert stubs that print a fixed `void` line and exit 3, and the selector, timing helpers and adversary brief are deleted. `--interrogate` and `--no-interrogate` stay accepted and are ignored, so no flag change. Phase 2.0c now prints that one fixed disabled line for every argument case, including no flag. The three core static review passes, the round/head guard, the `--l2-comments` per-pass comment format and its provenance footer are unchanged, so the posted review comments and artifacts do not change. Also in this release: a CI release-version check (#306) and macOS fixes for the review scripts (#310, #313). A project whose `.prp` points at a shared framework checkout gets this release only after that checkout is updated.

### Removed

- Interrogate no longer executes anything (agent-devops#1467, operator Option B: review is static-only). `interrogate/run.sh`, `interrogate/chela-adversary.sh` and `interrogate/tool-ns.sh` now print one fixed `INTERROGATE: void — <name> retired …` line and exit 3 as their first command; no flag, `PRP_INTERROGATE*` variable or config is read before it, so nothing re-enables them on a normal invocation. Their old bodies were deleted later (see the third entry). `--interrogate` and `--no-interrogate` are still accepted for now but cannot start anything. Phase 2.0c no longer calls them (see the next entry); the three core static review passes, their round/head guard and L2 provenance are unchanged. `tests/scripts/interrogate-run.bats` and its claude/chela stubs are removed, replaced by `tests/scripts/interrogate-retired.bats` (static checks and empty-PATH invocations only).
- Phase 2.0c no longer schedules, launches, times or reports interrogate (agent-devops#1467 PR 2). In `prompts/review-agents.md` and the six generated adapters it is one constant fence that prints `INTERROGATE: disabled — review is static-only (agent-devops#1467)` for every argument case, including no flag. `--interrogate` and `--no-interrogate` stay accepted and are ignored: they set no variable and reach no shell command, and the `{INTERROGATE_FLAG}` placeholder, the R1 timing stamps and the Round Check interrogate line are gone. `tests/commands/review-agents-interrogate.bats` is replaced by `tests/commands/review-agents-interrogate-retired.bats` (structural checks, plus each 2.0c fence run under logging shims and scratch stubs only). The core static review passes, round/head guard and L2 provenance are unchanged.
- The retired interrogate entrypoints lose their dead bodies (agent-devops#1467 PR 3a). `interrogate/run.sh`, `interrogate/chela-adversary.sh` and `interrogate/tool-ns.sh` are now only a shebang, a two-line retired note and the same fixed `INTERROGATE: void — <name> retired …` line with exit 3; their file modes are unchanged. The unreferenced adversary brief `interrogate/brief.md` is deleted. `tests/scripts/interrogate-retired.bats` R8 checks that nothing but that fixed line remains and that `brief.md` stays gone. `interrogate/validate.py` and `interrogate/guard-hook.py` remain only with their own suites (`tests/scripts/interrogate-validate.bats`, `tests/scripts/interrogate-guard.bats`); no review path calls them.
- The retired interrogate selector and timing helpers are deleted (agent-devops#1467 PR 3b). `interrogate/select.sh` and `interrogate/timing.sh` had no caller after Phase 2.0c was retired; their dedicated suites `tests/scripts/interrogate-select.bats` and `tests/scripts/interrogate-timing.bats` go with them. `tests/scripts/macos-portability.bats` drops the select.sh-only test P6 and narrows P1 to `review-clone.sh`. `tests/scripts/interrogate-retired.bats` R9 checks that both helpers stay gone.

### Added

- CI checks that the CHANGELOG, README, and Codex plugin manifest release versions agree (#306).

### Fixed

- The review scripts work on macOS (BSD userland, bash 3.2) (#310). `review-clone.sh` no longer needs GNU `stat -c`, `realpath -e` or `mv -T`, and its BSD mode check keeps the setuid/setgid/sticky bits, so a 1700 base is refused on both userlands. `interrogate/select.sh` no longer uses the bash-4 `${path,,}` lowercase expansion, so path hits match again on bash 3.2 (`select.sh` was later deleted in this release, see Removed). The Step C final-byte check in prp-review-agents strips `od` padding, so it no longer refuses a valid listing on macOS. `tests/scripts/macos-portability.bats` proves the BSD branches on Linux CI by putting shims on PATH. `tests/commands/l2-comments.bats` now parses under bash 3.2. Out of scope: `sandbox.sh` needs `bwrap` and stays Linux-only (the interrogate runner it also listed is retired in this release).
- `tests/scripts/macos-portability.bats` P5/P5b now assert only `create`'s own `mode 0700` refusal, not either of two messages (#313).

### Security

Both entries below hardened the interrogate runner after 2.15.2, and the runner was retired in this same release (see Removed), so no tagged release ships that hardening. On an updated checkout the runner no longer executes.

- interrogate: claude now gets a per-run credential that holds only the access token. The refresh token and any `mcpOAuth` block never enter the sandbox. The run voids with a reason if the credential is unusable, its dir cannot be made or the copy cannot be fingerprinted, or it expires before the run can end. The copy is removed on every exit path except a SIGKILL of the runner, and a copy that cannot be removed voids the run (`void — credential copy not removed`); a locked guard dir is restored first, and chmod and rm errors are printed (`interrogate: drop_cred:`). A whole copy of the credential found anywhere under the out dir is deleted and voids the run, whatever its file name or mode; a candidate that stays unreadable, or a scan that cannot finish, also voids. chela's profile has no path to the copy. claude and its in-process tools (Read, Grep, Glob, Write, Edit) can still read the access token while claude runs (residual r6′); Bash tools and the guard hook cannot (agent-devops#1467). The copy is removed once claude and chela have both exited, before the scratch commit, and the scratch commit runs without it and without network (`p7.log` holds its stderr), so a git filter planted by a tool finds nothing to read. `--timeout` takes at most 6 digits, a failed copy-out voids with the file name, and a chela run with no exit status reads as `exit status missing` (agent-devops#1463).
- interrogate: every Bash tool command claude runs, and the PreToolUse guard hook, now runs through `tool-ns.sh` in its own PID namespace with `$HOME/.claude` and the per-run credential dir hidden, so it cannot open `/proc/<claude>/*` or read the credential. A namespace that cannot be set up exits 2 and runs nothing, and a command that ends with status 126-255 (not found, cannot run, killed) exits 2 too, so a dead guard hook blocks. Killing tool-ns.sh ends the command with it. A probe before claude starts voids the run (`void — tool namespace probe failed`) unless its PID namespace differs from the sandbox's and both hidden dirs are empty; each check has a row that breaks it. An install path outside `^/[A-Za-z0-9._/-]+$` voids the run (`void — unsafe install path`), because claude splits the prefix at `" -"`. A guard hook that cannot start or dies now blocks (`|| exit 2`), and its path is shell-quoted. In-process tools (Read, Grep, Glob, Write, Edit) are not namespaced; their path guard is a separate change (agent-devops#1467).

## [2.15.2] — 2026-12-02

**Review fixes** — the run-id.sh check on macOS bash 3.2, and the five R2 Mediums in the 2.0c advisory interrogate pass shipped in 2.15.0. No artifact or flag change.

### Fixed
- `scripts/review/run-id.sh` check works on macOS bash 3.2 (#303).
- prp-review-agents 2.0c, the five R2 Mediums from #299 (agent-devops#1471, #304): the `Interrogate:` line stays terminal-only in aggregated mode, so it never reaches a posted or committed summary; the timing note is kept on the LAUNCH path of 2.0c-pre; the `r1_agents_start` / `r1_end` stamps are written in round 1 only; `gh pr view` and `git fetch` in 2.0c-pre run under a timeout; `select.sh` stderr is surfaced instead of discarded.

## [2.15.1] — 2026-12-01

**Docs and manifest sync** — the README now documents the advisory interrogate pass that shipped in 2.15.0 (Key Features, the Review workflow row, and an `--interrogate` example) and names the latest release; the Codex plugin manifest (`.codex-plugin/plugin.json`) version moves from 2.14.1 (unchanged since #259) to 2.15.1. No behaviour change.

## [2.15.0] — 2026-12-01

**Advisory interrogate pass** — in round 1 only, `prp-review-agents` Phase 2.0c can run a selector-gated advisory interrogate (`--interrogate` forces it, `--no-interrogate` turns it off): a foreground pre step, the bwrap-sandboxed `scripts/review/interrogate/run.sh` in the background with the adversary brief from `brief.md`, and a foreground post step that re-hashes the round files. The report is advisory only — never posted, never part of Step C, never committed (ops#144). Also in this release: review agents read a private per-run clone (`review-clone.sh`, #252), install.sh exits 1 when a project path was not delivered and verifies every write, a timeboxed review pass is void, and install.sh adds the v3 review-scratch `.gitignore` block. Everything below was merged under [Unreleased] since 2.14.0 (2026-11-02).

### Added — advisory interrogate pass (agent-devops#1456)
- prp-review-agents Phase 2.0c: in round 1 only, a selector-gated advisory interrogate runs before the agents. `--interrogate` forces it and `--no-interrogate` skips it.
- 2.0c is three steps: a foreground pre step, the runner in the background (it can take up to 90 min), and a foreground post step. Post re-hashes the round files; a change is the one FATAL. Every other failure is one `INTERROGATE:` line, and the round goes on.
- `scripts/review/interrogate/brief.md` holds the adversary brief. `run.sh --brief-file` reads it capped at 64 KiB; a missing, empty, NUL-holding or oversized brief is skipped, never truncated. The r1_* timing stamps live in the git dir (`<git-dir>/prp-interrogate/pr-N/timing.json`), never in the work tree.
- The report is advisory: it is never posted, never part of Step C, and never committed (ops#144).

### Added
- Advisory interrogate pass, first parts (agent-devops#1456): the selector and timing helpers (#283), and `timing.sh` now fsyncs its atomic write, bounds its lock wait to 5 s, and states its exit-code contract (exit 2 means the timing file is unchanged; a durability failure after the write exits 0 with one warning) (#284).

### Changed
- install.sh exit code (#137): it now exits 1 whenever a path under the project was not delivered. A regular-file `.prp`, a `.prp` link to a file, a dangling or file `.prp/scripts`, a dangling or file `scripts`, a failed `.prp` repoint, or a failed copy each print one `❌ N path(s) not installed: <paths>` summary and exit 1. Every independent step still runs. A dangling `.prp` or `gen-ai-context.sh` link that was repointed, and a `.prp` link to a foreign directory, still exit 0. A symlink to a directory where install.sh creates its own directory (for example `.claude/skills`) is now reported instead of silently written through. Content writes are in the same rule: an unwritable or symlinked `.gitignore`, an invalid or symlinked `.claude/settings.local.json`, a symlinked version or preset stamp, and a failing CLAUDE.md inject each exit 1 where they used to warn and exit 0 (or abort with no summary). The stamps are still written on an exit 1 run. A recursive directory removal is refused when a parent of the path is a symlink that leaves the project; the leaf-only guarantee for other writes is unchanged.
- PRP skills now push once at the final head, allow review alongside CI without weakening the merge gate, and support batch PRs within strict theme, size, path and hunk-mapping limits (นุด's 2026-11-21 order; companion PR-A updates soul-orchestra's `protocol.md` and `merger-policy.yaml`).
- prp-review-agents: a timeboxed pass is void. `pass-budget.sh check-body` now refuses any body that mentions a timebox, even when it carries a `Follow-up:` issue link. Step C posts nothing, and the caller re-runs that pass with a fresh deadline.
  - No follow-up issue is filed for a timebox any more (soul-orchestra#1508, the 2026-10-31 follow-up rule). The old rule made 7 issues in 5 days.
  - A timeboxed pass can no longer be counted toward a clean round, so the gate is stricter, not weaker.
- install.sh appends a `# PRP review scratch (v3)` block to `.gitignore`, once, on fresh, v1 and v2 installs. Roll it out with `prp-install-all`.
  - It ignores only the per-round prp-review-agents files under `.prp-output/reviews/`: `pr-*-agents-review*.md`, `pr-context-*.md` and `pr-context-*/` (a branch with `/` writes `pr-context-fix/x.md`), `pr-*-l2-*` (bodies and run file), `pr-*-reviewed-head`, `pr-*-round*`, `pr-*-mode`, `pr-*-tier*`. A `--l2-comments` round now leaves `git status --porcelain` clean.
  - Gate evidence (`prod-gate-audit-v*`, `plan-walk-v*`), fix summaries and verify reports stay visible.
  - A `.gitignore` that is not readable and writable is never fatal: one precheck skips every `.gitignore` write (v1 migration, v2/fresh, v3, `.prp/`) and leaves the file unchanged. The warning is printed and repeated in the final summary. The fresh, v3 and `.prp/` appends are guarded too. Atomic writes, TMPDIR and symlink handling are #254.
  - The opt-in review-artifact commit and the cleanup archive step stage these files with `git add -f`. run-all commits no review artifact (its gate reads the file on disk).

### Fixed
- #252 (PR-B, #278): the review prompt is now wired to `review-clone.sh`. Review agents read a private per-run clone, so no git worktree is registered. 2.1.1 checks `create`'s output and prints the author worktree state (`AUTHOR_WORKTREE`, `AUTHOR_HEAD`, `AUTHOR_STATUS_SHA`) for the 3.0 check. Every terminal path after `create` (a closed manifest of 8) runs **Clone cleanup**, and `tests/commands/review-clone-wiring.bats` pins this. Disclosed limit: in prp-framework, `.prp` points at the checkout itself, so a PR's own `review-clone.sh` isolates its own review.
- #252 (PR-A): new `scripts/review/review-clone.sh` keeps each review clone in a private per-run root under `${XDG_CACHE_HOME:-$HOME/.cache}/prp-review-<uid>` (no hard links, nothing written to the author tree), verifies the snapshot before use, and removes a root by first renaming it to a `dead.<id>` tombstone in the same base, so a partial removal is reclaimed by the next `sweep`; `sweep` also reports an aged unmarked `run.*` root loudly and exits nonzero.
- install.sh: every project `mkdir`, `rm`, `ln` and fallback `cp` goes through `_ensure_dir` / `_remove_path` / `_place`, which check the end state after the write and never discard stderr. A failed write is one ledger entry (`<path>: <state> — <skipped step>`), no longer a bare `mkdir: File exists` that stops the install, and a failed `rm` can no longer let `ln` nest a link inside the surviving directory (#137); content writes use `_write_file` (temp file beside the target, `mv -T`, checksum read-back) and never follow a symlink leaf (#137).
- Step C no longer requires a standalone `jq` binary; it derives each prior review footer from that comment's decoded body (#260).
- `generate-adapters.py --diff` is read-only, and the generator rejects invalid output (#268).
- #254: install.sh changes .gitignore only by one append (no rewrite, no temp file), refuses a symlinked .gitignore, and rolls back a partial append.
- `gen-ai-context.sh` excludes `.sandbox-home` / `.sandbox-tmp` / `.sandbox-root` (and `.sandbox-*` glob)
  from every scan site — `detect_stack` EXCL and `detect_exports` EXCL via grep `--exclude-dir`
  (matches at any depth), the Context Map generate loop and the `--check` forward scan via a
  `find \( -type d -name '.sandbox-*' -prune \)` at depth (a nested `foo/.sandbox-*/x.py` no longer
  marks `foo/` as a code dir or reports it missing from the Context Map), and the
  `detect_entry_points` Java find via the same prune (`src/main/java/.sandbox-*/Application.java`
  never becomes an Entry point). The top-level `.sandbox-*` case arms stay as defense-in-depth
  against `dotglob`. `--check` reads only the FIRST AUTO-GEN block (anchored `<!-- AUTO-GEN:` markers):
  the Stack is up to date only on an exact whole-line `- **Stack:** <detect_stack>` match there, so a
  duplicate block or marker text quoted in the body no longer satisfies it (extra blocks warn in
  `--update` and make `--check` stale). A failed `find` in the map/check scans is visible
  (`could not scan '<dir>/'`, plus stale=1 in `--check`), never read as "nothing found". Agent
  harnesses (chela) that spawn sessions with a sandboxed HOME inside the working repo previously
  leaked plugin junk into PROJECT.md auto-gen sections: `sqlite3` matches in sandbox `.py` files
  produced a false `Stack: SQLite`, and the Express-route grep matched `app.getHostCapabilities()`
  (an `app.get` prefix collision) as fake API endpoints. Same failure class as #72/#73
  (backup-dir skip; PR #133/#245).
- `gen-ai-context.sh` `detect_entry_points` Java scan is fail-visible too (r3 of #245): the
  `find src/main/java` no longer silences its errors (`2>/dev/null | head -1 || true` is gone) —
  it mirrors the map-site pattern (`-print -quit`, `log_warn "could not scan 'src/main/java/'"`),
  so a failed scan warns on stderr and reads as no entry, never as "nothing found" (Invariant S
  visibility clause; pinned by S-J1/S-J3/S-J4).
- `gen-ai-context.sh` marker and warning hardening (re-route of #249 and #245): AUTO-GEN marker
  matching lives in exactly two helpers — `autogen_span FILE` (first block's BEGIN/END line
  numbers; rc 1 no BEGIN, rc 2 BEGIN without END, rc 3 cannot read — the I/O-error class,
  fatal in both modes, never the marker-less branch) and `autogen_begin_count FILE` (same
  rc-3 arm) — and no other `grep`/`sed`/`awk` matches AUTO-GEN (M0). rc 3 also covers ANY
  NUL byte in the file, decided by an explicit whole-file probe (`tr -d '\0' | cmp -s`)
  before any grep — independent of grep's read buffer, past which (~50–100KB observed on
  ugrep 7.8.4) the BEGIN match flushes as a normal text line before the NUL is detected and
  the rc-0-with-unusable-output arm never fired (#250 R3 High; supersedes the old
  marker-less-NUL rc-1 decision — any NUL-bearing PROJECT.md, marker-ful or not, refuses in
  both modes). `do_update`/`do_check`
  slice the file by those line numbers, so quoted markers, indented/prose BEGINs,
  mid-line/early/CRLF ENDs, empty files (the rc-1 issue path) and NUL-bearing files
  (rc-3 refusal) and duplicate blocks can no longer open or extend the block; a dangling
  BEGIN refuses
  the update and reads stale, and an unexpanded `*/` glob is skipped instead of marking the
  repo STALE (M1–M8, M-CRLF, M-EMPTY-NUL, M-NUL-MARKERFUL, M-NUL-44K-END, M-NUL-1M,
  M-NO-NUL-1M, M-BEGIN1). Every `log_warn` call lands on stderr
  (W1/W2); fatal refusals go through the new `log_fatal` — unconditional stderr, visible
  under `--quiet` (M-UNREADABLE); the reverse Context-Map scan and the write contract are
  pinned arm by arm (R-BACKUP-*, W-CONTRACT). The Java-scan fix (S-J4 find shim) and the
  sandbox-prune tests carry over from the r3 tree, S-J3 now also pinning its stream.


## [2.14.0] — 2026-11-02

**Review diet + per-pass L2 comments** — `prp-review-agents --l2-comments` posts one comment per core pass with a provenance footer, dispatches every pass of a round in one wake, runs conditional agents in round 1 only, decides full/incremental mode and risk tier, and refuses a new round at an unchanged head or a byte-identical tree. Plans carry a threat model and PR stack; `generate-adapters.py` fails loud; `install.sh` leaves generator-owned `AGENTS.md` alone. Everything below was merged under [Unreleased] since 2.13.0 (2026-07-09).

### Added
- `prompts/review-agents.md` **§2.0 same-tree refusal: no new round on a byte-identical tree (agent-devops#1335 improvement 4)**: right after the UNCHANGED-HEAD check, when the stop rule is met at a different head (the latest round is a valid clean FULL-DIFF round there) and `git rev-parse <sha>^{tree}` gives the same tree for that head and the reviewed head — an empty re-queue commit, a rebase or amend that changes no file — the run is refused with `UNCHANGED-TREE: refused` (exit 1, no head file, no agents): the agents would read byte-identical files, so the clean round already covers them. The clean head is fetched by SHA when the checkout lacks it; every lookup failure fails open (the review runs). SO#1519 ran a fourth round at e8b483d, an empty commit on the already-clean 7a10738, only to re-satisfy merger — this refusal makes that round impossible; a merger that wants the round at the exact head gets the same-tree clean round as evidence, or the operator's bypass. Pinned by B15 (same tree → refused), B16 (tree differs → runs) and B17 (same tree, latest round dirty → runs); the adapter-matrix count moved 96 → 99. Adapters regenerated.
- `scripts/review/run-id.sh` **builds and checks the prp-review-agents RUN_ID (agent-devops#1336, bundled SO#1501 message change)**: Step A mints the id through `run-id.sh new` (real `date -u` + 8 hex from /dev/urandom; the inline `od` recipe is gone), and Step C, before the first post, fetches the PR's commit SHAs and the trusted login's earlier comment bodies and calls `run-id.sh check`, which refuses — nothing posted, non-zero exit — an id whose time is more than 120 s ahead or 3600 s behind now, whose hex starts with the first 7 hex of any PR commit SHA (head included), or that already appears in an earlier trusted comment on the PR; every lookup failure fails closed. Hand-typed ids (a future or rounded time, or a SHA prefix as the hex — real samples in #1336) no longer post cleanly. Impossible dates (month 13, Feb 30, hour 24) are bad arguments, parsed in pure bash arithmetic. Pinned by B1–B24 helper tests plus W1–W7 wiring tests and a 7-mutation table (M1–M7); the old inline-recipe pin in `review-rounds.bats` now pins the `run-id.sh new` call instead, the l2 gh fixture serves the comments posted so far in-test (so the check-before-loop pin is real, not vacuous), and the adapter-matrix count moved 85 → 92. R1 review hardening: an unreadable prior file or a grep error in the reuse search is a lookup failure (exit 2) instead of a vacuous pass (the rc is captured: 0 refuses, 1 passes, anything else dies), a shas file whose last line lacks a newline fails closed instead of silently skipping that line, and `new` dies when `date -u` fails instead of printing a malformed id with exit 0 — pinned by B25–B27 and W8 (a failed PR-comments lookup posts nothing; the adapter-matrix count moved 92 → 93). R2 follow-up (plan v2): a `.prp` tracked by the reviewed tree is refused before any script under it runs — one identical guard line after each of the 4 `PRP_DIR` resolutions runs `git ls-files -- .prp` and FATALs (exit 1, nothing posted, `run-id.sh` never called) when `.prp` is tracked or when the check itself fails, in the prompt and all 6 regenerated adapters, pinned by B28–B31 (tracked / untracked-symlink proceeds / failed-check fail-closed / drift pin: exactly 4 guard lines in each of the 7 files); an unreadable shas file is now the documented exit-2 lookup failure instead of the shell's redirect error, pinned by B32 (B25/B32 skip under root); the adapter-matrix count moved 93 → 96. R4 fix (plan v2 step 3, R3 Important): at the 2.2.0 site the guard now runs BEFORE the `PASS_DEADLINE` mint — the fused `PRP_DIR=$(readlink -f .prp) && PASS_DEADLINE=$(bash ...)` line executed a tracked tree's `pass-budget.sh` once before the FATAL (probe-proven in two R3 passes); the resolution and the mint are now separate lines with the byte-identical guard between them, so the guard line still appears exactly 4× per file (B31 unchanged), pinned by B33 (in every `bash` fence of each of the 7 files the guard precedes the first `bash "$PRP_DIR/scripts/` call) with M10 pinning the R3 order itself (re-fusing the mint turns B33 red while B31 stays green). Alongside: `round-guard.sh`'s ROUND-CAP message and the round-1 conditional-agent note now say "name any open Medium in the L2 report; Low and Suggestions need no issue" (no follow-up issue), and the ten reviewer Pass-budget lines forbid writing timebox words anywhere except the `Pass timeboxed:` line. Adapters regenerated.

### Fixed
- `prompts/review-agents.md` **unchanged-head guard refuses only on one valid clean FULL-DIFF round at head (#234, #235)**: the guard required two consecutive clean rounds (retired stop rule, #233) and counted a round as clean from 0C/0I counts alone without checking line 2–3 validity or Review-mode. Result: (a) a pointless second round ran after one clean round, and (b) a B11-invalid round (e.g. `Review-mode: full (round 6 of 6, …)` trailing prose, or short pass names `code`/`security`/`sfh`) counted as clean and blocked real review (SO#1494 deadlock). Now the guard refuses only when the LATEST round is valid AND clean AND FULL-DIFF at this head. A pass is valid when: `line2ok` (line 2 is exactly `Passes run: <pass>` with a core pass name matching the footer), `mode` (line 3 is exactly `Review-mode: full` or `Review-mode: delta <sha>..<sha>` with the second SHA equal to the head), and `uniq` (exactly one of each header line). Mixed Review-mode lines across passes of one run mark it dirty. A clean `delta` round at head does not trigger the refusal (fail-open: at gate tier only FULL-DIFF satisfies the stop rule). ROUND-CAP counting is unchanged (counts every run id including invalid ones, fail-safe direction). Pinned by B1–B13 boundary tests with a mutation table; with the old guard, 8 of 13 fail. Adapters regenerated.
- `prompts/review-agents.md` **the unchanged-head refusal waits for the stop rule (agent-devops#1297 review diet, guard hotfix)**: since #228, §2.0 refused a run when the last clean round's head was the PR head. So after ONE clean round, the second clean round the stop rule needs (merger-policy `review_evidence`: two consecutive clean rounds, which may share one head) could not run without a new commit. That blocked gate-tier PRs. Now it refuses only when the two most recent rounds (by run id) are both complete and clean and the latest is at this head. A round with an incomplete pass set, mixed heads or no `Reviewed head:` line is a round that is not clean. Every other case runs. Fail-open is unchanged. A normal-tier PR may now get one extra round at an unchanged head; that is the safe direction. Pinned by 11 boundary tests in `tests/commands/l2-comments.bats`; with the old guard, 7 of them fail. Adapters regenerated.
- `prompts/review-agents.md` **line 2 of per-pass L2 bodies is `Passes run: <pass>` again (agent-devops#1297 review diet, P1 hotfix, #230)**: #228 put the new `Review-mode:` line on line 2 of each `--l2-comments` per-pass body, which broke three consumers that read line 2 as `Passes run:` (safe-merge's review gate, merger-policy.yaml `review_evidence`, and soul-orchestra `claude_md_unit_table.py`). Line 2 is restored and `Review-mode:` moves to line 3. Pinned by tests B13/B14. Adapters regenerated.

### Added
- `prompts/review-agents.md` **review diet PR-3: round-gated agents, review mode decision, unchanged-head refusal (agent-devops#1297, #228)**: from round 2, only the 3 core agents run (code-reviewer, security-reviewer, silent-failure-hunter). A new Review Mode Decision (§2.0a) picks `full` or `delta` per round from two gates (G1/G2, a 40% changed-lines threshold; gate tier always forces `full`) and prints a `Review-mode:` line. A run on a head that already has a clean run of all 3 core passes by the same account is refused with `UNCHANGED-HEAD: refused`; if that check fails, the review runs. MAX_ROUNDS/MAX_CYCLES go from 5 to 6. Adapters regenerated.
- `prompts/review-agents.md` **Invariant tags, one-sided Round Check, incremental hint, tiered next step (agent-devops#1297 PR-F, #224)**: the severity rubric gains one paragraph and each of the three core agent prompts one line: every Important names the plan Invariant it breaks as `Invariant: <short name>` (or `Invariant: unstated`). A new Phase 6 **Round Check** prints exactly one of `RE-ROUTE REQUIRED: <invariant>` (a tag of this round's Importants is also on an Important row of the previous run's per-pass comments, and that run is exactly the three core passes), `Re-route: n/a (this round has 0 Important)`, or `Re-route: check by hand (<why>)` in every other case (unreadable comments, a footer that is not a valid last line, no earlier run, a partial or one-pass trivial previous run, an invariants file not written for this head, no shared tag — `unstated` never matches); it never states that there is no re-route, and it writes only to the aggregate summary. The **next-step line** takes the clean rounds needed from `pr-risk-tier --rounds` (run like §2.0b; a missing tool, an error or any output other than `1` gives 2 and says why) and ends "this line does not count them" — nothing review-agents prints counts clean rounds. A new §2.0a **`--since-last-review` hint** prints one advice line when the flag was not given and the saved head equals the last `Reviewed head:` on the PR (any failure prints `hint skipped: <reason>`). The per-pass `--l2-comments` template, the "Per-pass L2 comments" section and the §2.0 capture/round-guard/cap block are unchanged byte for byte, and no severity rule changes, so nothing safe-merge or merger parses moves. The `[outside-diff]` / `[out-of-scope-env]` severity downgrade (K) was cut after a RE-ROUTE (re-plan F.R1): it changes what the gates count and needs its own design, tracked in #225 with the remaining Medium/Low findings. Adapters regenerated.
- `prompts/plan.md` **threat model, baseline, PR stack, tier forecast, channels-trusted rule (agent-devops#1297 PR-B, #222)**: a required plan header line (plans come from the orchestrator, are peer-reviewed, and run with `/prp-core:prp-implement <plan>`, not `prp-run-all`); a `Tier: gate|normal — {reason}` metadata field that is a forecast only (`pr-risk-tier --rounds` at the head decides and can only raise it); a `Channels trusted:` line on every Phase 4.1 design block plus a new selection rule 2, "Fewer input channels the design must trust wins", ahead of the line-count rule ("covers ALL boundary cases" stays rule 1; the later rules renumber to 3–5 and the in-block references follow); and three required Plan Structure items — 23 `## Threat model / Out of scope` ("a review finding that needs an out-of-scope environment is a Suggestion" — only when no listed input and no `Channels trusted:` channel reaches that environment and the change never runs there; CI and self-hosted runners are always in scope; never a Critical, and a reviewer who shows the environment is reachable keeps the original severity), 24 `## Baseline` (full-suite result plus the callers and test stubs of every changed symbol, citing grep/ck_impact), 25 `## PR stack` (required when the estimate is over 800 counted lines, adapters included; tests stay in the same PR as their code). Every existing section and checkpoint is kept word for word; the only removed lines are the 5 in the Phase 4.1 selection-rule block. Adapters regenerated (6 generated, 186 unchanged, 0 errors).
- `prompts/verify.md`, `prompts/run-all.md`, `prompts/qa.md` **feature-map wiring (prp-framework#202 PR-C)**: `{TOOL}:verify` loads a committed `.prp-verify/feature-map.yaml` (validate → per-AC `match` → `stale`/`sync --write` → `run`; exit 0/1/2/3/4 map to PASS/FAIL/UNVERIFIED-tombstone/FAIL-with-tool-error/🔍 UNVERIFIED; `removed:` tombstones are UNVERIFIED + escalate; unmapped ACs keep the diff-evidence path, tagged `diff-evidence`), adds `## Init Mode (--init)` and `## Sync Mode (--sync)`, and writes new frontmatter keys `criteria_unverified`, `map_entries_run`, `map_synced`, `verified_sha` (existing keys unchanged; artifact path and the `PASS | FAIL | PARTIAL` verdict enum unchanged). `run-all` detects the map on the commit (`git cat-file -e`, never the cwd/filesystem) at three points — end of Step 1, on `--resume` (which rewinds to 7.5), and at Step 8 against the fetched PR head, fail-closed on git errors — forcing `VERIFY = true`; its Step 7.5 table stops and escalates on `criteria_unverified > 0` (row placed above the PARTIAL row) and Step 8 requires a same-head artifact with `verdict` PASS/PARTIAL, `criteria_failed == 0`, `criteria_unverified == 0`, `map_entries_run > 0`, else back to 7.5, never merge. `qa` reads mapped exercises as hints and `env:` as the environment requirement (verdict logic unchanged). `adapters.yml` verify gains `[--init] [--sync [id]]` and the mapped-checks description line. Pinned by 13 new `tests/commands/structure.bats` pins (markers, unchanged artifact path, 0.4 no-diff-fallback, tombstone rule, STOP-row order, exactly-3 forced-verify points with `cat-file -e`, no `[ -f` detection, unchanged 7.5 skip condition); adapters regenerated (`bats tests/adapters/parity.bats tests/scripts/generate-adapters.bats` green).
- `scripts/prp-verify-map.sh` + `schemas/verify-map.schema.json` (prp-framework#208, #202 PR-B): the mechanics behind the feature map — subcommands `validate`, `stale [--head <ref>]`, `match`, `run`, `prove-negative`, `sync [--write]` with the exit contract 0 met / 1 not met / 2 usage / 3 tool error (never PASS, never a proven negative) / 4 env unavailable; schema-checked maps (required keys, id/sha/env/expect shapes, duplicate ids, tombstones need `removed_reason`), fnmatch-with-`**` path matching, NUL-safe exercise transport, timeout + worktree-mutation checks on `run`, and a negative proof (`prove-negative`: exercise rerun with product paths deleted in a scratch worktree must NOT meet `expect`, plus a static denylist for trivial exercises) before `sync` advances `synced_sha`. Inert until #202 PR-C wires it into the prompts. Pinned by `tests/scripts/verify-map.bats` (temp git repos; boundary cases B2–B6, B8, B9, B12, B13) + `tests/scripts/fixtures/verify-map/*.yaml`.
- `prompts/plan.md`, `prompts/implement.md`, `prompts/ralph.md`, `prompts/run-all.md` **design alternatives with mechanical selection (prp-framework#203, #202 PR-A)**: Design-first input (keyword or path triggers, or `--alternatives N`) yields 2–3 designs in a `## Design Alternatives` section, each with an `## Invariant`, a boundary-case table, one test per arm and estimated changed lines; selection is mechanical (all-boundary-cases → smaller diff → fewer files → lowest index; **never AskUserQuestion**, including interactive mode); no surviving design gives `status: blocked-design`, which run-all/ralph treat as STOP + issue comment + `status:escalated` (never a question); `--no-alternatives <reason>` records the skip with a non-blank reason. Pinned by `tests/commands/structure.bats` (trigger list, tie-break order, never-ask sentence, blocked-design escalation, Step 2.5 gate position/skip-guard, ralph §1.4).
- `generate-adapters.py` **blocking Agent dispatch, re-cut of #158** (prp-framework#151 AC1 / #156 round-2): generation-time placeholders are a CLOSED registry in the reserved `{agent_*}` namespace (`GEN_PLACEHOLDERS`, regex `{agent_[a-z0-9_]*}` with `re.I`). A namespace token that is not registered dies BEFORE substitution naming the token and the prompt file (`error: unknown generation placeholder '{AGENT_FOO}' in prompts/review-agents.md — registered placeholders: [...]`); no namespace token survives into any output — `validate_generated` check (c) runs first, in write, `--dry-run` and `--diff` modes alike (`error: reserved placeholder '{AGENT_BLOCKING_PARAM}' left in generated output …`). The prose token `{agent}` (no underscore) and runtime placeholders (`{NUMBER}`, `{ARGS}`, `{TOOL}`, …) are outside the namespace and generate unchanged. `{AGENT_BLOCKING_PARAM}` → `"  run_in_background=false,\n"` for claude-code ONLY (absence of the key IS the per-runtime mapping; the other five runtimes get `""`); `{AGENT_BLOCKING_PROSE}` → the claude-code stanza claim (`agent_blocking_prose_claude`) or the shared top-level neutral sentence (`agent_blocking_prose_other`), both from adapters.yml, a missing value is an error naming the key — the generator holds no prose text. Two new adapter-stanza keys join `KNOWN_ADAPTER_KEYS` and the load-time value-type table. No new `except Exception` — the two boundaries are unchanged. Pinned by 9 temp-copy generator tests + an `expect_fail("ns-token", …)` row + 4 structure tests in `tests/commands/review-rounds.bats` (10/10 dispatch/param pairing block-by-block, no kwarg in other runtimes, prose-truth + prompt placeholder counts, adapter-list set equality). Adapters regenerated with this generator: `6 generated, 186 unchanged, 0 skipped, 0 errors`.
- `generate-adapters.py` **fail-loud re-cut of #157**: an empty or whitespace-only prompt for a configured command is a named, counted error (`error: prompt for command 'qa' is empty or whitespace-only: prompts/qa.md`), not a WARNING + skip; an `alias-of` naming a command that is not configured is a named, counted error naming both commands (`error: command 'ghost-alias' is an alias of 'no-such-cmd', which is not a configured command`), exit 1, no stub output; and a new `validate_generated(rel_path, content)` output check — (a) empty command body after the frontmatter/TOML header, (b) empty description field — runs on every unit before the `--dry-run` fork, so write, `--dry-run` and `--diff` all validate the identical would-be-written content (`error: generated output adapters/claude-code/prp-qa.md has an empty description field`). It is the third `split_frontmatter(` call site (def + read_overlay + validate_generated, pinned by grep). No new `except Exception` — the two boundaries are unchanged. Pinned by 11 temp-copy tests (mutation-checked: every one fails with the script change removed). Real tree unchanged: `0 generated, 192 unchanged, 0 skipped, 0 errors`.
- `generate-adapters.py` **load-time config validation, utf-8 pin, display paths** (prp-framework#157 split 1/2, from the round-3 re-plan): every adapters.yml input is validated before any generation work — mapping structure (top level, sections, entries), names against `^[a-z0-9][a-z0-9-]*$` (rejects `/etc/passwd`, `../x`, uppercase, spaces at load time), unknown adapter keys with the valid-key list, and the documented type of every required and known key value (`args_placeholder: null` → `must be str, got NoneType`; `description: 123` → `must be dict, got int`); invalid UTF-8 in the config is `Error: Cannot read … codec can't decode`, exit 1, never a raw traceback; one `display_path(p)` helper (never raises) feeds every message path; `encoding="utf-8"` on every `open`/`read_text`/`write_text`. Pinned by 20 temp-copy tests: 11 config/encoding tests (incl. the `LC_ALL=C` run) plus the round-8/9 frontmatter boundary rows (direct arms) — `split_frontmatter` is the ONLY frontmatter splitter (exact `---` delimiters modulo trailing spaces/tabs, line endings normalized, no whole-text-as-body fallback, "unterminated" and "indented frontmatter delimiter" errors naming file + line); the overlay-side and validate arms run in #157, which calls this splitter. Real tree unchanged: `0 generated, 192 unchanged, 0 skipped, 0 errors`.
- A1 round-1 fixes (#161): every filesystem read goes through one helper, `read_utf8`, so a missing/unreadable/non-UTF-8 prompt, overlay or existing output is a named, counted error (never a traceback, never a silent exit 0, an unreadable output is never overwritten); a malformed overlay (invalid YAML, unterminated or indented frontmatter) is a counted error with no lenient fallback, so no raw frontmatter reaches an output; an unknown adapters.yml command key (`KNOWN_COMMAND_KEYS`) fails at load. Review round 1: no `Path.exists()` beside a read (`read_utf8(optional=True)`; a dangling-symlink overlay is an error, not a skip), `ValueError` from YAML scalars is a counted error, overlay frontmatter must be a mapping with a string `skip_before`, output is encoded before the file is opened (no truncation), and any exception while processing one (adapter, command) is ONE named, counted error: `except Exception` exists only at `generate_all` (per unit) and `main()` (config load + run), pinned by a parametrized fault-injection test and a grep invariant. Boundary-table temp-copy tests plus a grep invariant (no `read_text(`/`open(` outside the helper). Real tree unchanged: `0 generated, 192 unchanged, 0 skipped, 0 errors`.
- `scripts/review/prior-findings.py` + `scripts/review/check-l2-body.py` (#178, part 1 — base): the two read-only helpers behind the `--l2-comments` start comment / `review-findings` / Prior-findings layer, with their own bats suites (`tests/scripts/prior-findings.bats`, 9 cases; `tests/scripts/check-l2-body.bats`, 20 cases). `prior-findings.py` classifies a pass's previous PR comment (none / unstructured / structured) from the comments TSV and prints its rows or canonical `--json` objects; `check-l2-body.py` validates one pass body's new sections and, in `--prior` mode, the exact parity against the recomputed previous round. Not yet wired into `prompts/review-agents.md` — part 2 of #178 wires Step A/B/C and regenerates the adapters.
- `check-l2-body.py --prior` fail-closed parity gates (#183, part 1 of #178): the expected pass now comes from the caller (Step C's pass loop), never from the body; a prior-round body is accepted only when its line 2, its review-findings JSON and its `Generated-by` footer all name that pass, the footer's `run=` equals the run file's `RUN_ID`, and `prior-findings` did not refuse the evidence — every other shape exits non-zero with a named reason. `prior-findings.py` matches the footer after right-stripping the last line, so a trailing-whitespace footer can no longer be silently skipped. Policy: until the follow-up lands, `--prior` results do not count as Rule C / policy evidence of prior-round closure.
- `prp-review-agents` **One Wake Per Round** (prp-framework#151, Parts 1 / 2.4): all passes of a round are dispatched in one message, the caller takes no turn between dispatch and completion (background-shell runtimes wait for all shells as one blocking unit), and no idle status pings are emitted while waiting. Failed/timed-out agent handling is unchanged. Provenance format (three per-pass L2 comments, `Generated-by:` footer, one run id, artifacts) is unchanged; Step A mints a fresh run id per run as before. Pinned by structure tests in `tests/commands/review-rounds.bats`. Part 2.1 (pass timebox) and Part 2.2 (round cap) shipped later as `scripts/review/pass-budget.sh` and `scripts/review/round-guard.sh` (#211), wired into all 7 adapters (#217); the completion-proof mechanism is tracked in #154; Part 2.3 (allow rules for scratch probes) and AC5 are tracked in #153.
- `prp-review-agents --l2-comments` (#142): posts one PR comment per core pass (code-reviewer, security-reviewer, silent-failure-hunter). Each comment starts with `Reviewed head: <sha>` / `Passes run: <name>`, then the exact Critical/Important/Suggestions/Could not verify headings, and ends with a `Generated-by: prp-review-agents v<ver> run=<id> pass=<name>` provenance footer. The option implies `--no-commit` and posts neither the aggregate review nor a safe-merge marker; the L2 verifier writes the marker after checking the three comments. Behaviour is tested in `tests/commands/l2-comments.bats`.
- `prp-review-agents --l2-comments` risk tier (agent-devops#1259): a new step 2.0b runs `pr-risk-tier` (gobikom/ops) at the reviewed head before any agent starts. When it prints `trivial`, which means the PR changes only bare version lines and the one `PROJECT.md` Status line, the run spawns `code-reviewer` alone and posts one comment whose footer ends ` tier=trivial`. Step C re-runs the classifier before posting. Anything else, including a missing tool or an error, keeps the three core passes, and their output is unchanged. safe-merge and merger recompute the tier themselves.

## [2.13.0] — 2026-07-09

### Added
- prp-plan commits the plan artifact to the feature branch + git-mv archive keeps it tracked (agent-devops#801).
- **prp-plan §Gate Compliance scaffold** (agent-devops#799): `prompts/plan.md` Phase 6 now
  emits an always-present `## Gate Compliance` plan section so the pre-implement gate-audit
  (Layer 3) can mechanically verify operational `/gate` checklist coverage (new_feature +
  epic_kickoff + post_ship). Tiered content: full item→task mapping for user-facing/endpoint/
  schema/entity/flag/billing changes; enumerated-`N/A` (blanket N/A rejected, mirrors Docs
  Impact bar) for internal-only changes. Conditional `/gate audit pre-implement` verify hint
  for toolchains that ship the gate skill (claude-code/codex); degrades gracefully elsewhere.
  Regenerated all 6 plan adapters. Companion to soul-orchestra Warden + soul-skills /gate changes.

## [2.12.0] — 2026-05-27

**Install presets + safe-merge enforcement** — Repos can choose which PRP commands to install. Merge workflow enforces `safe-merge` across all prompts.

### Added

- **3-tier install presets** (`scripts/install.sh`) — `--minimal` (9 commands: plan→run-all+cleanup), `--standard` (23 commands, **default**), `--full` (32 commands: +marketing+bot). Saved to `.claude/prp-preset` for idempotent re-installs. Downgrade removes extra commands cleanly.

### Changed

- **safe-merge as default merge command** — `prompts/run-all.md` Step 8.1 uses `safe-merge` (was `gh pr merge` with optional tip). Fallback to `gh pr merge` if safe-merge not in PATH.
- **safe-merge in Next Steps** — `prompts/pr.md` and `prompts/implement.md` show `safe-merge` in merge instructions (was "Merge when approved" with no specific command).
- **Default preset**: `standard` (23 commands). Use `--minimal` for lightweight installs, `--full` for marketing/bot packs.

## [2.11.0] — 2026-05-27

**Token optimization tools** — 4 helper scripts that reduce ~99K tokens per run-all cycle by optimizing I/O boundaries. Inspired by code-knowledge-mcp (ck) and rtk (Rust Token Killer) patterns. All changes go through `prompts/*.md` → `generate-adapters.py` → all 6 adapters auto-updated.

### Added

- **prp-explore** (`prompts/plan.md` Phase 2.0) — call ck_onboard/ck_query/ck_impact before Explore agent; scope file reads to 3-5 ck-identified files instead of 15-20; graceful fallback if ck unavailable
- **prp-validate** (`scripts/prp-validate.sh`) — parallel execution of type-check/lint/test/build with compact JSON output (~270 tokens vs ~14K raw); auto-detect runner (bun/pnpm/npm/python/cargo/go); configurable timeout via `PRP_VALIDATE_TIMEOUT`
- **prp-diff** (`scripts/prp-diff.sh`) — structural diff summary for review agents (~580 tokens vs ~27K full diff); shows modified/created/deleted files with hunk context; full BRE escaping for filenames
- **prp-state** (`scripts/prp-state.sh`) — compact CLI for run-all state management (get/set/summary/check-gate); awk-based YAML mutation (safe for `|`, `&`, regex chars); ~24 tokens per state read vs ~91 for full file
- **install.sh** — auto-installs helper scripts to `.prp/scripts/` via symlink with copy fallback
- `prompts/implement.md` Phase 4.1, 4.3 — prp-validate integration with fallback
- `prompts/review-agents.md`, `prompts/review.md` Phase 1.3 — prp-diff integration
- `prompts/run-all.md` STATE UPDATE RULE — prp-state integration with fallback

## [2.10.0] — 2026-05-24

**thClaws adapter** — 6th adapter added for the thClaws multi-provider agent harness. Generates SKILL.md files (same format as Codex adapter) installed to `.thclaws/skills/prp-*/`. Enables PRP workflows via Claude subscription (Agent SDK) or Codex subscription (ChatGPT) through thClaws without API keys.

### Added

- **thClaws adapter** in `adapters.yml` — SKILL.md format with `name`, `description`, `metadata` frontmatter, `/prp-{cmd}` command template
- **32 skill files** generated at `adapters/thclaws/prp-*/SKILL.md` — full PRP command set (core + marketing + bot)
- **install.sh thClaws section** — symlinks skills to `.thclaws/skills/` in target projects (same pattern as Codex)
- **Generator support** — `generate-adapters.py` handles thClaws using codex-style frontmatter

### Notes

- thClaws reads `.thclaws/skills/<name>/SKILL.md` with YAML frontmatter — identical directory structure to `.codex/skills/`
- Tested with Claude Agent SDK (`agent/claude-sonnet-4-6`): full PRP plan → implement → report flow works with artifact output
- Codex (`chatgpt-codex/gpt-5.5`) works for simple 1-2 step operations; multi-step requires chunked invocation (see agent-devops#293)
- MCP integration (Oracle v3 + code-knowledge) verified working alongside skills

## [2.9.0] — 2026-05-21

**Auto-worktree isolation** — `prp-implement` and `prp-run-all` now create a `git worktree` when starting on main instead of `git checkout -b`. Each agent gets an isolated working copy under `/tmp/prp-worktree/`. Eliminates mixed commits, stash conflicts, and branch clobbering when multiple agents work on the same repo simultaneously.

### Added

- **Auto-worktree creation** in `implement.md` Phase 2 and `run-all.md` Step 1 — when on main, creates `/tmp/prp-worktree/{user}-{branch}` with isolated copy
- **`.prp-output/` symlink** — artifacts symlinked back to original repo root, survive worktree removal
- **`WORKTREE_PATH` state variable** in `run-all.md` — persisted in state file, restored on `--resume` with prefix validation (`/tmp/prp-worktree/*`)
- **Worktree cleanup** in `cleanup.md` Phase 4.2 — removes worktree before branch deletion, uses `git -C` for reliable cwd handling
- **Error guards** — `REPO_ROOT` empty check, `cd || STOP`, `ln || STOP`, `mkdir -p /tmp/prp-worktree`, fallback to `git checkout -b` if worktree creation fails
- **Dirty working tree warning** — WARN (not STOP) when uncommitted changes exist on main before worktree creation

### Changed

- `implement.md` Phase 2 Branch Decision table — reordered, worktree-first instead of checkout-first
- `run-all.md` Step 1 — renamed "CREATE BRANCH" → "CREATE BRANCH + WORKTREE"
- `cleanup.md` Phase 4 — renumbered sections (4.2 Worktree → 4.3 Local Branch → 4.4 Remote → 4.5 Prune → 4.6 State)
- All 15 adapters regenerated (5 tools × 3 commands)

### Notes

- Backward compatible: old state files without `worktree_path` field work normally (treated as empty → skip worktree cd)
- Falls back to `git checkout -b` when worktree creation fails — no hard dependency on worktree support
- Covers 5 of 8 agent code modification paths (task_executor, delegate-dev, dev-task v1/v3, orchestrate). Direct ping/ask paths remain convention-based (CLAUDE.md rule).

## [2.8.1] — 2026-05-18

**Documentation amendment** — Retroactively documents `prp-verify`, `prp-done`, `prp-qa --delegate`, `safe-merge` Gate 2, and new `prp-run-all` flags (`--verify`, `--qa-delegate`, `--done`) shipped in PR #82 (commit `fe6b441`, 2026-05-16) but omitted from the v2.8.0 CHANGELOG (which focused on the shell safety fix). No code changes — docs only.

### Added

- **`/prp-core:prp-verify` command** — requirements traceability verification comparing PR diff against acceptance criteria sourced from issue or plan. Output: PASS / FAIL / PARTIAL verdict with per-criterion mapping. Use `--pr <N> --issue <N>` or `--pr <N> --plan <path>`.
- **`/prp-core:prp-done` command** — 4-gate issue closure check (PR merged, review artifact present, verify artifact present, Vera QA passed). Gate 3 checks artifact existence, not verify verdict content (a PARTIAL verify still passes Gate 3). Prevents premature issue closure.
- **`prp-qa --delegate=<agent>`** — delegate QA verification to another agent (e.g., `vera`) after merge instead of running locally. Delegating agent posts result back to the issue.
- **`prp-run-all` flags**:
  - `--verify` — run `prp-verify` before merge to check requirements traceability (Step 7.5). VERIFY FAILED → STOP, do NOT merge.
  - `--qa-delegate=<agent>` — delegate QA to agent after merge via `prp-qa --delegate` (Step 8.5). Requires `--issue` to source acceptance criteria.
  - `--done` — run `prp-done` after QA delegation to close issue when all gates pass (Step 9). Requires `--issue`.
- **Combined autonomous lifecycle** — `prp-run-all --issue N --merge --verify --qa-delegate=vera --done` runs the full plan → implement → review → verify → merge → QA → close lifecycle.

### Changed

- **`safe-merge` Gate 2** — verify artifact enforcement for agent-labeled PRs. Blocks merge when `.prp-output/reviews/pr-<N>-verify.md` is missing. Bypass: `--skip-verify --verify-reason="<why>"` (syslog-audited via `journalctl -t safe-merge`). Gate 1 (review artifact) is unchanged and uses a separate bypass: `--skip-review-check --reason="<why>"`.

### Notes

- This entry documents features released between v2.7.0 and v2.8.0 that were missed in the v2.8.0 changelog. v2.8.0 remains the canonical "shell safety hardening" release; v2.8.1 is purely a documentation amendment.
- Reference: gobikom/agent-devops#173.

## [2.8.0] — 2026-05-18

**Shell Safety Hardening** — Fix HEREDOC hang vulnerability in `prp-qa` by replacing inline `--body` with `--body-file` pattern for all `gh issue comment` / `gh issue create` calls.

### Fixed

- **`prompts/qa.md` section 6.4** — replaced inline multiline `--body "..."` with `cat > /tmp/qa-{type}-${RUN_ID}.md << 'EOF' ... EOF` + `--body-file` pattern for both `gh issue comment` and `gh issue create` calls. Prevents shell hang when QA results contain backticks or triple-backtick code blocks (incident `at-3db127abdf91`).
- **Shell safety warning block** — added `🛑 SHELL SAFETY` callout above section 6.4 documenting the `--body-file` requirement and root cause.
- **All 5 adapters regenerated** — claude-code, codex, opencode, gemini, antigravity now propagate the `--body-file` pattern from source.

## [2.7.0] — 2026-05-04

**QA Verification Release** — New `prp-qa` command for acceptance criteria verification via Playwright screenshots, API contract testing, E2E flows, and accessibility checks. Designed for Vera (QA Engineer) agent but usable by any agent. Run-isolated output with auto-incrementing run numbers.

### Added

- **`/prp-core:prp-qa` command** — verify deployed features against acceptance criteria with pass/fail verdicts and visual evidence. Supports `--criteria`, `--issue <N>`, `--plan <path>` for criteria sourcing. Captures desktop + mobile screenshots via Playwright, tests API contracts via curl, runs E2E flows, and performs basic WCAG 2.1 accessibility checks.
- **Run isolation** — each QA run gets its own directory `.prp-output/qa/run-NNN-{label}/` with auto-incrementing run number. Screenshots and reports never overwrite across runs. Label derived from source (`issue422`, `localhost-8086-workflows`, etc.).
- **Multi-viewport testing** — desktop (1280x720), mobile (375x812), optional tablet (768x1024). Configurable via `--viewports`.
- **Graceful degradation** — falls back to curl + manual description when Playwright is unavailable. Skips accessibility with `--skip-a11y`, screenshots with `--skip-screenshots`, UI with `--api-only`.
- **All 5 adapters generated** — claude-code, codex, opencode, gemini, antigravity. Placeholder replacements verified: `{TOOL}` and `{ARGS}` correctly resolved per adapter.

### Changed

- **`adapters.yml`** — added `qa` command entry with descriptions for all adapters, argument-hint, codex-short-description, and opencode-agent mapping.

## [2.6.0] — 2026-04-07

**State file migration to `.prp-output/state/`** — All state and lock files moved from `.claude/` to `.prp-output/state/` for tool-agnostic compatibility.

### Changed

- **State file location**: `.claude/prp-run-all.state.md` → `.prp-output/state/run-all.state.md`
- **Lock file location**: `.claude/prp-run-all.lock` → `.prp-output/state/run-all.lock`
- **Ralph state file location**: `.claude/prp-ralph.state.md` → `.prp-output/state/ralph.state.md`
- **State file I/O**: prompts now instruct Bash heredoc for state writes (avoids permission prompts in Claude Code)
- **Permission config simplified**: removed `"Bash(rm -f .claude/prp-*)"` — `.prp-output/*` rule covers state files

### Why

- `.claude/` is Claude Code-specific — Codex, OpenCode, Gemini, Antigravity adapters were writing to a path that doesn't belong to them
- Write/Edit tool calls to `.claude/` trigger permission prompts, breaking autonomous `run-all` execution
- `.prp-output/` is already the shared artifact directory across all tools

### Migration

- In-flight `--resume` from v2.5.x will report "No saved state found" — safe, just re-run without `--resume`
- No data loss — state files are transient checkpoint data
- Permission configs: replace `"Bash(rm -f .claude/prp-*)"` with `"Bash(rm -rf .prp-output/*)"` (or remove if already present)

## [2.5.1] — 2026-04-06

**gen-ai-context.sh hardening** — 4 bug fixes discovered during full 24-repo rollout testing.

### Fixed

- **Exclude vendored dirs from export detection** — Express/FastAPI route grep now excludes `node_modules`, `.venv`, `dist`, `build` via centralized `$EXCL` variable
- **Exclude vendored dirs from stack detection** — `detect_stack()` was scanning `.venv` packages, causing false positives (e.g., Flask/Django detected from `.venv/lib/`)
- **`src/` fallback in context map** — repos with `src/` containing non-standard subdirs (e.g., `src/tools/`, `src/vault/`) were missing from context map, triggering false staleness warnings
- **Python detection from `requirements-*.txt`** — projects using `requirements-dashboard.txt` or similar variants were not detected as Python

## [2.5.0] — 2026-04-06

**AI-Friendly Project Docs Release** — New `project-context` command generates `PROJECT.md` for AI + human consumption. `gen-ai-context.sh` script auto-validates and updates docs. `cleanup` enhanced with Phase 5 auto-docs-update after merge.

### Added

- **`/prp-core:prp-project-context` command** — generates PROJECT.md from code analysis, PRDs, and business context. Human writes "why" once, AI maintains "what" continuously (#57)
- **`gen-ai-context.sh` script** — validates (`--check`), updates (`--update`), and initializes (`--init`) PROJECT.md with AUTO-GEN markers. Detects stack, entry points, context map, and exports automatically (#57)
- **`templates/PROJECT.md.tmpl`** — template with AUTO-GEN markers separating human vs auto-maintained sections (#57)
- **Cleanup Phase 5: Docs Update** — auto-updates PROJECT.md after merge and commits changes. Non-blocking — warns but does not stop cleanup on failure (#57)
- **`install.sh` gen-ai-context.sh deployment** — installs gen-ai-context.sh to all repos via symlink (#57)

### Changed

- **Cleanup prompt** — expanded from 5 phases to 6 (new Phase 5: Docs Update, old Phase 5 → Phase 6: Output) (#57)
- **`install.sh` jq error handling** — TEMP_FILE leak fixed with proper if/else and cleanup on failure (#57)
- **All 5 adapters regenerated** — claude-code, codex, opencode, gemini, antigravity (#57)

## [2.4.0] — 2026-04-06

**Issue-Driven Lifecycle Release** — `run-all` now supports full issue-to-merge lifecycle with `--issue N` flag. Smart plan detection analyzes issue scope and auto-decides whether to skip plan, fast-track, or full plan. Review-fix loop targets 0 issues (configurable up to 5 rounds). `--merge` flag auto squash-merges and cleans up after review passes.

### Added

- **`--issue <N>` flag** — fetch GitHub issue context, extract feature description from title/body. Smart plan detection scores issue scope (0-1: skip plan, 2-3: fast plan, 4-5: full plan) (#56)
- **`--merge` flag** — auto squash-merge PR after review passes (0 issues all severities). Runs `{TOOL}:cleanup` and closes issue if `--issue` was used (#56)
- **`--max-review-rounds <N>` flag** — configurable review-fix loop limit (default: 5, was hardcoded 2) (#56)
- **Step 0.8: Fetch Issue Context** — new workflow step with smart plan detection scoring table (#56)
- **Step 8: Merge & Cleanup** — new workflow step with pre-check (mergeable state, already-merged), squash merge, cleanup, and issue close verification (#56)
- **Stub plan generation** — when plan is skipped (small issue), generates minimal stub plan file instead of passing sentinel string (#56)
- **Flag conflict validation** — `--merge` + `--skip-review` or `--no-pr` now STOP with clear error (#56)
- **`mergeable=UNKNOWN` handler** — retry once after 5s, then STOP with actionable message (#56)
- **Empty issue body guard** — warns user and defaults to fast plan instead of silently scoring 0 (#56)

### Changed

- **Review-fix loop** — target changed from "MAX_CYCLES reached" to "0 issues all severities OR MAX_CYCLES reached". Default MAX_CYCLES increased from 2 to 5 (#56)
- **State file schema** — added `issue_number`, `auto_merge`, `max_cycles`, `review_verdict`, `review_cycle` fields for complete `--resume` support (#56)
- **State cleanup timing** — moved from Step 7 to Step 8.4 (after merge succeeds), enabling `--resume` if merge fails (#56)
- **`--since-last-review` fallback** — now displays visible warning when falling back to full review (#56)
- **All 5 adapters regenerated** — claude-code, codex, opencode, gemini, antigravity (#56)
- **prp-core-runner skill** — updated with new flags, step count, and issue-driven examples (#56)

## [2.3.0] — 2026-03-29

**Parallel Agent Release** — Three commands now spawn parallel Agent subprocesses: `prp-review-agents`, `prp-feature-review-agents`, and `prp-design`. Each agent gets a fresh context window for deep exploration. Also includes token optimization, error handling improvements, and review quality enhancements.

### Added

- **`prompts/review-agents.md`** (1141 lines) — new canonical prompt for multi-agent parallel PR review. Spawns `code-reviewer`, `security-reviewer`, `silent-failure-hunter` as core agents in parallel, with conditional dispatch for `dependency-analyzer`, `accessibility-reviewer`, `performance-analyzer`, `type-design-analyzer`, `docs-impact-agent`, `comment-analyzer`, `pr-test-analyzer` (#38)
- **Full `Agent()` dispatch blocks** — explicit `Agent(subagent_type=..., prompt="...")` call blocks for all 10 agents with 20-30 line prompts each (replacing v2.1.0's 1-3 sentence hints)
- **Sequential fallback** — graceful fallback to `{TOOL}:review` (single-session) when Agent tool is unavailable
- **Core agent failure handling** — if any core agent fails, verdict forced to minimum NEEDS FIXES
- **`--context` path validation** — rejects absolute paths and `..` traversal, validates non-empty diff section
- **Context file verification** — STOP if context file fails to create before spawning agents
- **No-PR detection** — explicit STOP with diagnostic when no PR exists for current branch
- **`gh pr review` error handling** — logs actual error, displays WARNING, then falls back to comment
- **Metrics `review_type` field** — JSONL records now distinguish `"agents"` vs `"single"` review type
- **Review artifact frontmatter** — YAML frontmatter with `agents:` field listing which agents ran
- **`prompts/feature-review-agents.md`** (618 lines) — new canonical prompt for multi-agent parallel feature review. Spawns `code-reviewer`, `security-reviewer`, `product-ideas-agent`, `performance-analyzer` as core agents, with conditional dispatch for `accessibility-reviewer`, `dependency-analyzer`, `silent-failure-hunter`, `observability-reviewer` (#48)
- **`design` parallel exploration** — Phase 2 (codebase explore) and Phase 3 (web research) now spawn as parallel agents: `codebase-explorer` + `web-researcher` × 2. Phase 4+ synthesis unchanged. (#49)
- **TDD for UPDATE** — `implement.md` TDD spec now covers UPDATE of existing business logic functions, not just CREATE (#44)
- **Per-task focused tests** — `implement.md` runs focused tests after each task that modifies existing code (#44)
- **Fix bisection** — `review-fix.md` quick-check includes tests for critical/high batches; bisection instruction for unclear batch regressions (#44)

### Fixed

- **`prp-review` error handling backport** — backported all 10 error handling improvements to single-session `prp-review` (#40)
- **Missing error paths** — PRD file-not-found, plan write verification, circular dependency detection in `plan.md`; PARTIAL status format in `implement.md`; fix-summary input validation and "already fixed" tracking in `review-fix.md` (#43)
- **Token optimization** — skip redundant Phase 0 in `implement.md`/`review-fix.md` when plan provides commands; remove 4 duplicate "common patterns" tables; skip output phases in sub-command mode; scope "read similar files" in `review-fix.md` (~12-21K tokens saved per workflow) (#42)
- **`run-all` REVIEW_ARTIFACT path** — correct path for review-agents output (`-agents-review.md` vs `-review-{TOOL}.md`)

### Changed

- **`silent-failure-hunter`** promoted from conditional to **core agent** (always-run, 3rd alongside code-reviewer and security-reviewer)
- **`dependency-analyzer`** demoted from always-run to conditional (triggers on package file changes)
- **`adapters.yml`** — `review-agents` and `feature-review-agents` changed from `alias: true` to standalone command config
- **All adapter variants** regenerated from new canonical prompts
- **Review summary format** — adds "Agents Dispatched" table and "(Multi-Agent)" heading

### Migration

- No breaking changes — `run-all` and all existing flags work identically
- `prp-review-agents` and `prp-feature-review-agents` now spawn parallel Agent subprocesses instead of aliasing to single-session commands
- `design` now parallelizes Phase 2+3 (explore+research) — synthesis unchanged
- Use `--review-single-agent` flag in `run-all` for single-session review behavior
- Use `feature-review` or `review` for single-session sequential alternatives

---

## [2.2.0] — 2026-03-28

**Auto-Generation & Cross-Adapter Expansion Release** — Adapter files are now auto-generated from `prompts/` as single source of truth. Marketing/bot commands expanded to all 5 adapters. Monorepo support added.

### Added

- **Adapter auto-generation** (`scripts/generate-adapters.py`) — generates all 140 adapter files (28 commands × 5 adapters) from canonical `prompts/` with a single command. Supports `--dry-run`, `--diff`, `--adapter` filter. Eliminates manual 5-adapter sync and prevents cross-adapter drift. (PR #34)
- **`adapters.yml`** — central config defining transformation rules for all adapters: file patterns, placeholder mappings (`{ARGS}` → `$ARGUMENTS`/`{{args}}`), frontmatter formats, tool command syntax
- **Overlay system** (`prompts/overlays/`) — tool-specific content (XML wrapping, agent strategies) that extends base prompts without modifying them. Currently used for Claude Code `plan` XML structure
- **9 marketing/bot commands cross-adapter** — `landing`, `demo`, `pitch`, `competitor`, `intent`, `flow`, `prompt-eng`, `voice-ux`, `integration` now available in all 5 adapters (were Claude Code-only). Total commands: 19 → 28. (PR #35)
- **`group_dirs`** config — routes marketing/bot commands to separate directories for Claude Code (`claude-code-marketing/`, `claude-code-bot/`) while other adapters keep all commands in one directory
- **Monorepo support** — auto-detects pnpm workspaces, Turborepo, Nx, Lerna, yarn/npm workspaces. New `--package <name>` flag for `plan`, `implement`, and `run-all` to scope to a specific package. Per-tool scoped validation commands (e.g., `pnpm --filter api test`, `turbo run lint --filter=api`, `nx run api:lint`). (PR #36)
- **Monorepo-aware commits** — `commit` adds package scope to conventional commit format: `feat(api): description`
- **`requirements.txt`** — Python dependencies for the generator (`pyyaml>=6.0,<7.0`)
- **17 new tests** — overlay XML output, monorepo detection, group_dirs routing, placeholder substitution, TOML validity, idempotency. Total: 244 → 271

### Changed

- **`docs/CONTRIBUTING.md`** — new editing workflow: edit `prompts/` → run `generate-adapters.py` → test. Manual adapter editing no longer needed
- **Adapter files** — all 95 existing + 45 new adapter files are now generated from canonical prompts, fixing accumulated drift from manual editing

### Migration

See `docs/migration/v2.1-to-v2.2.md` for details. Key changes:

- **Do NOT manually edit files in `adapters/`** — they are now generated. Edit `prompts/` instead, then run `python3 scripts/generate-adapters.py`
- **New dependency**: Python 3.10+ with `pyyaml` for running the generator
- **No breaking changes** — all existing commands, flags, and artifacts work identically

---

## [2.1.0] — 2026-03-28

**Cross-Adapter Parity Release** — All 8 core commands upgraded to feature parity across 5 adapters. +11,835 lines across 32 files. Every adapter now has phase checkpoints, full templates, failure diagnostics, and unique features ported across tools.

### Changed

- **`review`** — All adapters upgraded to 11-pass multi-pass review with incremental review, large PR strategy, conditional dispatch, dedup examples, metrics, per-file checklist, PRD update, critical reminders, success criteria
- **`implement`** — Full TDD approach (RED/GREEN), phase checkpoints, context file template, report template, PRD update with before/after examples, failure diagnostics per type, artifact fallback
- **`review-fix`** — 9-phase workflow with artifact discovery (multi-tool support), fix plan output, skip logic, per-batch validation, detailed commit template, edge cases (drift, already-fixed, all-skipped), adapter-specific artifact suffix examples
- **`pr`** — Phase checkpoints, implementation report enrichment (PR body includes validation results and deviations from plan), commit prefix table, full output template
- **`commit`** — Plan-aware commit messages (Phase 1.5: loads completed plan context to enrich commit body), pre-commit quality check with bash commands, phase checkpoints
- **`cleanup`** — Manifest-first artifact discovery (check `.prp-output/manifests/` before glob fallback), orphaned state file cleanup (`.claude/prp-run-all.state.md`), phase checkpoints, detailed error handling for branch deletion
- **`run-all`** — Dry-run mode (preview with token estimate), Ralph mode support, full state/lock management with resume, artifact fallback templates, `--since-last-review` for incremental re-verify (token optimization), token budget tables, 10 critical rules, 12 usage examples
- **`plan`** — Full PRD parsing (6 steps), toolchain detection with tables, complexity triggers, testing decision gates, fast-track mode, explore fallback with source tagging, technical design (5 sub-sections), UX diagrams, 18-section plan structure, 5-category verification checklist, confidence scoring

### Added (new features across all adapters)

- **Implementation Report Enrichment** (`pr`) — PR body automatically includes summary, deviations, and validation results from `.prp-output/reports/`
- **Plan-Aware Commit** (`commit`) — Commit message enriched with completed plan context (summary, task count)
- **Manifest-First Discovery** (`cleanup`) — Precise artifact lookup via `.prp-output/manifests/{BRANCH}.json` before glob fallback
- **Orphaned State Cleanup** (`cleanup`) — Removes `.claude/prp-run-all.state.md` when cleaning branches
- **Incremental Re-verify** (`run-all`) — Step 6.4 uses `--since-last-review` flag for token-efficient re-review after fixes
- **Dry-Run Mode** (`run-all`) — Preview all steps with estimated token cost without executing
- **Ralph Mode** (`run-all`) — Autonomous implementation loop support in all adapters

### Line count changes (before → after)

| Command | Codex | OpenCode | Antigravity | Gemini | Claude Code |
|---------|-------|----------|-------------|--------|-------------|
| review | 307→876 | 205→874 | 201→873 | 154→655 | 775→846 |
| implement | 200→755 | 88→754 | 86→753 | 53→752 | 755 (baseline) |
| review-fix | 307→674 | 259→673 | 246→672 | 90→671 | 696 (baseline) |
| pr | 149→406 | 61→405 | 62→404 | 42→403 | 346→388 |
| commit | 95→211 | 50→210 | 42→209 | 27→208 | 161→204 |
| cleanup | 185→297 | 78→296 | 74→295 | 35→294 | 292→325 |
| run-all | 170→464 | 139→463 | 133→462 | 87→461 | 777→780 |
| plan | 197→522 | 72→521 | 80→520 | 38→519 | 1039 (baseline) |

---

## [2.0.0] — 2026-03-16

**Full Cross-Tool Portability Release** — All 17 canonical prompts with 85 adapter files across 5 tools (Claude Code, Codex, OpenCode, Gemini CLI, Antigravity). Breaking change: unified artifact paths to `.prp-output/`.

### Fixed
- **`prp-run-all` Step 6.2 review-fix trigger condition** (Claude Code):
  - Bug: loop only triggered `prp-review-fix` when critical/high issues found — medium and suggestion were silently skipped
  - Fixed: trigger condition now checks "any issues matching `FIX_SEVERITY`" (default: critical, high, medium, suggestion — all levels)
  - Removed misleading Step 7 note suggesting manual `prp-review-fix` for medium/suggestion (now handled automatically)
- **`prp-run-all` Step 4→5 transition pause** (Claude Code):
  - Bug: AI occasionally paused after commit step waiting for user input before creating PR
  - Fixed: strengthened transition instruction — explicitly prohibits `AskUserQuestion` and instructs immediate Skill tool call
- **`prp-review-fix` Phase 1.1: PR number not extracted when artifact path provided** (Claude Code):
  - Bug: when called with artifact path (e.g. from run-all), `{NUMBER}` was undefined for checkout and PR comment phases
  - Fixed: added explicit bash snippet to extract PR number from filename pattern `pr-{NUMBER}-*.md`, with `gh pr view` fallback
- **`prp-review-fix` Phase 1.2: discovery glob missed `prp-review-agents` artifacts** (Claude Code):
  - Bug: glob `pr-{NUMBER}-review*.md` did not match `pr-{NUMBER}-agents-review.md` (agents artifacts)
  - Fixed: updated glob to `pr-{NUMBER}-*review*.md` — matches both `pr-123-review.md` and `pr-123-agents-review.md`

### Added
- **`prp-rollback` command** (Claude Code only):
  - `/prp-core:prp-rollback [--soft | --hard | --restore]`
  - `--soft`: unstage changes, keep working directory (safe, no data loss)
  - `--hard`: reset to `origin/main` with stash backup created first
  - `--restore`: pop most recent PRP rollback stash to recover changes
  - Never deletes branches — only suggests cleanup after `--hard`
- **`--dry-run` flag for run-all** (Claude Code only):
  - Preview all workflow steps without executing anything
  - Shows: steps, estimated token cost per phase, artifacts that would be created
  - All 6 adapters updated
- **`install.sh` idempotency**:
  - `install_directory`: skips if target is already the correct symlink (fast path)
  - `install_file`: skips if already correct symlink
  - Re-running install.sh is now a safe no-op when nothing changed
- **`install.sh` per-file install for agents and hooks**:
  - `.claude/agents/` and `.claude/hooks/` now use per-file symlinks instead of whole-directory symlink
  - Preserves custom agents/hooks added by user — only PRP-owned files are managed
- **`install.sh` auto-recovery**:
  - On startup, detects typechanged files (blob → symlink) in `adapters/claude-code-agents/` and `adapters/claude-code-hooks/`
  - Automatically restores via `git checkout --` before proceeding — no manual intervention needed

### Fixed
- **`install.sh` bash `||`/`&&` operator precedence bug** (critical):
  - `[ -e "$f" ] || [ -L "$f" ] && rm` was parsed as `([ -e ] || [ -L ]) && rm` (left-associative, equal precedence)
  - When file existed, `rm` was called — deleted regular files and replaced with self-referencing symlinks in `.prp/adapters/claude-code-agents/`
  - Fixed to explicit `if [ -e ] || [ -L ]; then rm; fi` in both `install_files_into_dir` and `install_file`
- **`install.sh` directory symlink migration**:
  - `install_files_into_dir` failed silently when target was an old whole-directory symlink (`.claude/agents → .prp/adapters/claude-code-agents/`)
  - `mkdir -p` was a no-op, causing `target_file` to resolve into `.prp/` and damage source files
  - Fixed: detect directory symlink and remove it before `mkdir -p`

### Tests
- **14 new bats tests** (install.bats + structure.bats + parity.bats):
  - `install_files_into_dir` function existence and per-file behavior
  - `readlink` idempotency check (already-correct symlink skipped)
  - Agents and hooks use per-file install (not whole-dir symlink)
  - `prp-rollback` command exists and has `--soft`/`--hard`/`--restore` modes
  - `--dry-run` flag exists in run-all Claude Code adapter
  - Rollback stash backup, Success Criteria, never-delete-branches rule

### Added
- **Conditional Design Doc in Plan** (all adapters):
  - Phase 5.2: TECHNICAL DESIGN with 5 sub-sections (API Contracts, DB Schema, Sequence Diagrams, NFRs, Migration & Rollback)
  - COMPLEXITY_TRIGGERS system: LOW skips design, MEDIUM includes if API/DB changes, HIGH includes all
  - References existing Design Doc at `.prp-output/designs/` if available
- **TDD Approach in Implement** (all adapters):
  - Phase 3 restructured: Write Test First (RED) → Implement (GREEN) → Validate
  - Applies to tasks creating new functions/modules; config/wiring/schema tasks skip test-first
  - TDD progress tracking: `Task 1: Test ✅ (3 cases) — Impl ✅`
- **PRD Enhanced Sections** (all adapters):
  - Deployment & Rollback Strategy (conditional — feature flags, rollback triggers, gradual rollout)
  - Backward Compatibility (conditional — breaking changes, migration path, deprecation timeline)
  - Privacy & Compliance (conditional — GDPR, data handling, consent, retention)
  - Risk Analysis (conditional — technical/business/operational/security risks)
- **Validation Levels Enhancement in Implement** (all adapters):
  - Integration Tests (conditional — if plan specifies or project has `test:integration`)
  - Security Checks (basic SAST — hardcoded secrets, SQL injection, unsafe eval/exec)
  - Performance Regression (conditional — benchmark comparison, flag >20% regression)
  - API Contract Validation (conditional — OpenAPI/GraphQL schema validation)
- **Pre-commit Quality Check in Commit** (all adapters):
  - Phase 0: Advisory scan for debug artifacts (TODO/FIXME, console.log/debugger)
  - Type safety check (`any` type usage in TypeScript)
  - Quick validation (skip in run-all context)
  - Warns but does NOT block commit
- **Expanded Testing Strategy in Plan** (all adapters):
  - Integration Tests (conditional — MEDIUM+ with multi-component interactions)
  - Test Data Requirements (category, data needed, source)
  - Performance Benchmarks (conditional — HIGH or performance-sensitive)
- **19 new structural tests** (structure.bats + parity.bats):
  - 14 structure tests for plan, implement, prd, commit quality enhancements
  - 5 cross-adapter parity tests for Technical Design, TDD, security checks, Backward Compatibility, pre-commit

### Added
- **10 new AI-user structural tests** (structure.bats + parity.bats):
  - Plan template ↔ implement cross-reference integrity (sections plan generates vs implement expects)
  - TRANSITION marker completeness for all run-all workflow steps
  - State file + lock file documentation tests
  - Review severity mapping test (Important → High)
  - Conditional guard format tests (plan template)
  - Report artifact wildcard glob in summary template
  - `--prp-path` flag name consistency parity across all 6 adapters

### Fixed
- **`--plan-path` → `--prp-path`** flag name standardized (all adapters):
  - Generic source and 4 condensed adapters used `--plan-path` while Claude Code adapter and all docs used `--prp-path`
  - Unified to `--prp-path` across all 6 adapters + generic AGENTS.md
- **Missing TRANSITION marker** after Step 3 (implement) in generic run-all:
  - Steps 4 and 5 had explicit "proceed to next step" but Step 3 did not
  - AI could stop after implement instead of continuing to commit
- **Report path in run-all summary** used exact `{name}-report.md` which misses tool-suffixed reports
  - Fixed to `{name}-report*.md` (wildcard glob)

### Enhanced
- **`--no-interact` enforced across full workflow** (all adapters):
  - Added "ZERO questions" critical rule in all run-all adapters — orchestrator must NEVER use AskUserQuestion when flag set
  - run-all now passes `--no-interact` to `/prp-pr` sub-command
  - All PR commands handle `--no-interact` for multiple template selection (auto-select default)
  - Covers all interactive points: plan (ambiguous reqs), PR (template choice), stale state (auto-clean)

### Added
- **Phase 0: Context Detection in Review** (all adapters):
  - Review checks for pre-generated `pr-context-{BRANCH}.md` before fetching PR diff
  - Supports `--context` flag from run-all for explicit context passing
  - Saves ~60K tokens when context file available
- **Success Criteria in all 9 core prompts** — ensures every workflow has clear pass/fail conditions
- **Edge Cases in all 9 core prompts** — documents error handling and boundary scenarios for AI consumers
- **38 new structural/parity/negative tests** (structure.bats + parity.bats):
  - `--no-interact` structure + parity tests
  - `--severity` parity test
  - Expanded design.md, review.md, pr.md, review-fix.md structure tests
  - Cross-reference integrity tests (report glob, implement→review artifact naming)
  - Deprecated pattern negative tests
  - Success Criteria + Edge Cases completeness tests
  - Artifact variable naming consistency tests

### Fixed
- **Report glob mismatch** (all review/review-agents files):
  - `*-report.md` didn't match tool-suffixed reports like `*-report-agents.md`
  - Fixed to `*-report*.md` across all review adapters
- **run-all `--context` passing** (all adapters):
  - Step 6 now checks for `pr-context-{BRANCH}.md` and passes `--context` flag to review
- **Artifact variable naming** standardized across all source prompts:
  - `{kebab-case-name}` (prd.md), `{feature}` (design.md), `{kebab-case-feature-name}` / `{feature-name}` (plan.md), `{plan-name}` (implement.md) → all unified to `{name}`

### Added
- **`--no-interact` flag** (all adapters):
  - Enables fully unattended workflow execution — no user prompts
  - Plan step uses best judgment instead of asking for clarification (documents assumptions)
  - Stale state file auto-cleaned instead of waiting for user decision
  - All 6 adapters updated (Claude Code, Codex, OpenCode, Gemini, Antigravity, generic)

### Fixed
- **PR→Review transition** in run-all workflow:
  - `prp-pr` output "Next Steps" (wait for CI, request review) caused orchestrator to stop after PR creation
  - Added explicit transition instruction after Step 5 and orchestrator note to `prp-pr` output (all adapters)
- **Commit→PR transition** in run-all workflow:
  - `prp-commit` output "Next: git push or /prp-pr" caused orchestrator to stop
  - Added explicit transition instruction and orchestrator note to all adapters

### Changed
- **FIX_SEVERITY default** changed from `critical,high` to `critical,high,medium,suggestion` in all run-all adapters
  - Review-fix now fixes all severity levels by default for comprehensive code quality
  - Use `--fix-severity critical,high` to fix only blocking issues
- **Renamed** `prp-core-run-all.md` → `prp-run-all.md` for consistent naming
  - Old: `/prp-core:prp-core-run-all` (redundant "prp-core" twice)
  - New: `/prp-core:prp-run-all` (consistent with all other commands)

### Previous
- **Ralph enhancements** (Claude Code only):
  - `install.sh` now auto-registers ralph stop hook in `.claude/settings.local.json` via `jq` merge — no manual setup required
  - `install.sh` now auto-`chmod +x` the ralph stop hook on installation
  - `prp-ralph.md`: ralph now generates `pr-context-{branch}.md` after COMPLETE, enabling token optimization (~60K saved) when used via `run-all --ralph`
  - `prp-run-all.md`: added `--ralph` and `--ralph-max-iter N` flags — replaces implement step with ralph loop
  - `prp-run-all.md`: added hook pre-check and token warning when `--ralph` is used
  - `tests/ralph/ralph-stop.bats`: 23 automated bats-core tests for the stop hook
- **Run-all workflow improvements** (all adapters):
  - State file management (`.claude/prp-run-all.state.md`) for crash recovery
  - `--resume` flag to continue from last failed step
  - `--fix-severity <levels>` flag to override review-fix severity (default: `critical,high,medium,suggestion`)
  - `--prp-path` validation — checks file exists before skipping plan step
  - Lock file (`.claude/prp-run-all.lock`) prevents concurrent execution (2-hour stale timeout)
  - Unified `RUN_TIMESTAMP` for artifact correlation across workflow steps
  - Auto-select review artifact in review-fix step (skip interactive selection)
  - `scripts/prp-run-all-state.sh`: state management helper (8 commands)
  - `tests/run-all/state-file.bats`: 20 automated tests for state management
- **Review context handoff** (all adapters):
  - `prp-review-agents.md`: Phase 0 context detection — reads `pr-context-{BRANCH}.md`
  - `prp-run-all.md`: passes context path explicitly via `--context` flag (~60K token savings)
- **Coverage enforcement** (all adapters):
  - `prp-implement`: Phase 4.2.1 — 90% coverage on new/changed code
  - Auto-detect coverage tool (jest, vitest, pytest, cargo tarpaulin, go test)
  - Graceful skip if no coverage tool available
  - `prp-ralph`: coverage check added to validation loop
  - `prp-plan`: target updated 80% → 90%
- **Generic base improvements**:
  - `prompts/implement.md`: Section 5.5 pr-context generation + Phase 4.2.1 coverage check
  - `prompts/plan.md`: coverage target 80% → 90%
- **SKILL.md update**: 5-step → 7-step workflow, added flags table and examples
- **Google Antigravity adapter**: 9 core commands in `.agents/workflows/prp/`

### Fixed
- **Ralph stop hook bugs** (`prp-ralph-stop.sh`):
  - False positive: promise detection now requires `<promise>COMPLETE</promise>` on its own line (`grep -qE '^...$'`) — prevents accidental trigger from code blocks or comments
  - Missing field crash: `grep` on missing YAML frontmatter fields now uses `|| true` to prevent `set -euo pipefail` from crashing the hook with exit code 1

### Changed
- Coverage target: 80% → 90% on new/changed code (plan + implement, all adapters)
- `prp-core-runner/SKILL.md`: updated 5-step → 7-step workflow description
- **BREAKING**: Unified all artifact output paths to `.prp-output/`
  - `.claude/PRPs/` (Claude Code) → `.prp-output/`
  - `.ai-workflows/plans/` (Codex/OpenCode/Gemini/Generic) → `.prp-output/plans/`
  - `.ai-workflows/reports/` → `.prp-output/reports/`
- Removed `.ai-workflows/prompts` symlink from install.sh (source prompts accessible via `.prp/prompts/`)
- Updated `.gitignore` to ignore `.prp-output/` instead of `.ai-workflows/plans/`
- Added `scripts/migrate-artifacts.sh` for migrating existing artifacts
- Gitignore generated adapter directories (`.claude/`, `.claude-plugin/`, `.codex/`, `.opencode/`, `.gemini/`, `AGENTS.md`)
- Streamlined `CLAUDE.md` to user-facing content only; moved dev guidelines to `docs/CONTRIBUTING.md`
- `install.sh` now auto-configures consumer project `.gitignore` (adapters + artifact visibility)
- `.prp-output/` directory visible to AI tools while content is not tracked in git

### Documentation
- **Recommended Claude Code permissions config** added to USER-GUIDE.md and GETTING_STARTED.md
  - Allowlist-based config for all PRP-required bash commands (git, gh, file ops, build tools)
  - Three-tier approach: allowlist (recommended), `--no-interact` flag, `--dangerously-skip-permissions` (CI only)
  - Scenario-based recommendation table
- Updated README.md, USER-GUIDE.md, WORKFLOWS.md, CLAUDE.md with new features and flags
- Added feature availability table to generic/AGENTS.md
- Added git edge case troubleshooting to GETTING_STARTED.md
- Added common issues & recovery table to WORKFLOWS.md

### Planned
- GitHub Actions workflow templates
- Example projects showcase
- Video tutorials
- CLI tool for framework management
- Additional language support (Python, Go, Rust)

## [1.5.0] - 2026-02-09

### Added
- **Artifact Output Instructions** for all 14 business agents
  - Each agent now saves structured output to `.prp-output/{category}/`
  - 14 new artifact directories for business workflows
  - Workflow connections between agents documented

### Changed
- All business agents now produce persistent artifacts
- Agents can chain outputs: discovery → positioning → sales → proposal

### Documentation
- Updated CLAUDE.md with artifact directory structure
- Added workflow connection diagram

## [1.4.0] - 2026-02-08

### Added
- **6 Additional Business Agents** for solopreneurs:
  - High Impact: outreach-agent, proposal-agent, case-study-agent
  - Nice to Have: financial-agent, automation-agent, personal-brand-agent
- All new agents use Opus model for strategic thinking

### Changed
- Total agent count now: 30 (16 development + 14 business)

### Documentation
- Updated README.md and CLAUDE.md with new agent count
- Added new agents to USER-GUIDE.md

## [1.3.0] - 2026-02-08

### Added
- **8 Business Strategy Agents** for solopreneurs and startups:
  - Tier 1 (Customer Acquisition): customer-discovery-agent, sales-enablement-agent, positioning-strategy-agent
  - Tier 2 (Growth): content-marketing-agent, seo-sem-agent, pricing-strategy-agent
  - Tier 3 (Long-term): customer-success-agent, partnership-agent
- All business agents use Opus model for strategic thinking

### Changed
- Updated security-reviewer and product-ideas-agent to use Opus model
- Total agent count now: 24 (16 development + 8 business)

### Documentation
- Updated README.md and CLAUDE.md with new agent count
- Added Business Strategy Agents section to USER-GUIDE.md

## [1.2.0] - 2026-02-08

### Added
- **Domain Extensions**:
  - Marketing commands (`/prp-mkt:*`): landing, demo, pitch, competitor
  - AI Bot commands (`/prp-bot:*`): intent, flow, prompt-eng, voice-ux, integration
- New command namespace structure for better organization
- 6 additional development agents: accessibility-reviewer, dependency-analyzer, observability-reviewer, performance-analyzer, product-ideas-agent, security-reviewer

### Changed
- Reorganized command namespaces:
  - Core commands now under `/prp-core:*`
  - Marketing commands under `/prp-mkt:*`
  - Bot commands under `/prp-bot:*`
- Updated installation script for new folder structure

### Documentation
- Created comprehensive USER-GUIDE.md with Thai documentation
- Updated all command references to new namespace format

## [1.1.0] - 2025-02-03

### Added
- **Claude Code Advanced Features**:
  - 10 specialized agents (code-reviewer, code-simplifier, codebase-analyst, codebase-explorer, comment-analyzer, docs-impact-agent, pr-test-analyzer, silent-failure-hunter, type-design-analyzer, web-researcher)
  - Skills directory with prp-core-runner skill
  - Hooks directory with Ralph stop mechanism
  - Plugin metadata for Claude Code marketplace
- Installation script now installs Claude Code agents, skills, hooks, and plugin metadata
- Sync script updated to sync all Claude Code advanced features

### Changed
- Enhanced `/prp-review-agents` command - now fully functional with all 7+ specialized agents
- Improved `/prp-plan` and `/prp-design` commands - now use Task tool with Explore agent
- Updated documentation to reflect Claude Code advanced capabilities

### Fixed
- Missing agents causing `/prp-review-agents` to fail in new installations
- Missing Task tool agents for codebase exploration commands

## [1.0.0] - 2025-02-03

### Added
- Initial release of PRP Framework
- 8 core workflows: PRD, Design, Plan, Implement, Review, Commit, PR, Run-all
- Cross-tool adapters for:
  - Claude Code (15 commands)
  - Codex (8 skills)
  - OpenCode (8 commands)
  - Gemini CLI (8 commands)
  - Generic/Kimi (AGENTS.md)
- Installation scripts with symlink support and hard copy fallback
- Tool-specific naming convention for parallel artifact generation
- Comprehensive documentation (README, GETTING_STARTED, WORKFLOWS, CONTRIBUTING)
- MIT License with attribution to original work by Wirasm

### Features
- **Design Doc Workflow**: Optional reference material for complex features
- **Tool-Specific Suffixes**: `-agents`, `-codex`, `-opencode`, `-gemini`, `-other`
- **Portable Architecture**: Works as Git submodule or standalone template
- **100% Feature Parity**: All tools implement same logic from source prompts
- **Auto-update**: Symlink-based installation updates automatically on git pull
- **Cross-platform**: macOS, Linux, Windows (with Git symlink support)

### Documentation
- README.md with quick start and overview
- docs/GETTING_STARTED.md for step-by-step setup
- docs/WORKFLOWS.md with detailed workflow descriptions
- docs/CONTRIBUTING.md with contribution guidelines
