# Plan: batch P1 — gen-ai-context fail-closed greps + harness hygiene

Issues: #248, #247, #227, #219 (items 3, 4, 6, 7, 8). Base: origin/main eed9b53.
Tier: normal — scripts/tests/docs only; no gate or review rule changes.

## Invariant

- S (#248): a stack-detection grep that errors (rc >= 2) is never read as "not found":
  it warns on stderr and `--check` reports STALE.
- E (#247): exports scans have no `grep|head` / `jq|head` pipes (no SIGPIPE path), a scan
  error warns; an npm script key/value can never add a line to PROJECT.md; the Context Map
  presence check matches the directory name literally.

## Tasks

| # | Issue | Change | Files | Tests | Est. LOC |
|---|-------|--------|-------|-------|----------|
| 1 | #248 | `stack_scan LABEL PATTERN` helper replaces the 5 recursive greps (:135-137, :145-146); rc 0 append, 1 none, >=2 log_warn + scan_failed; `detect_stack` returns 1 when a scan failed; `--check` sets stale=1, `--update` keeps the warning | scripts/gen-ai-context.sh | grep shim: rc 2 on each of the 5 patterns -> warn + check STALE (one arm per site, loop); control: no shim -> up-to-date | 30 + 35 |
| 2 | #247 a | npm scripts: jq replaces control chars in key/value with a space | scripts/gen-ai-context.sh | package.json script with `\n<!-- AUTO-GEN:END -->\n## Injected` -> no injected lines, `--update` still works | 3 + 15 |
| 3 | #247 b | :589 `grep -q` BRE -> `grep -qF -- "${dir}/"` (second alternative already subsumed the first) | scripts/gen-ai-context.sh | `sr.` dir vs `src/` mention -> warns; `a[b` dir -> no false warn | 1 + 25 |
| 4 | #247 c | `grep|head` (:323, :338) and `jq|head` (:363) -> capture full output, rc >= 2 (jq != 0) warns, truncate via `sed -n` on a here-string | scripts/gen-ai-context.sh | grep shim rc 2 on route scan -> warn; big route file (>64KB output) -> 20 lines, no warn, exit 0; invalid package.json -> warn | 20 + 30 |
| 5 | #227 | CHANGELOG PR-B bullet: add the rule's qualifiers to the quote (text from prompts/plan.md item 23) | CHANGELOG.md | n/a (docs) | 1 |
| 6 | #219 #3 #4 | fence(): decode prompt text into a variable first (no early-closed pipe -> no BrokenPipeError), distinct error on read failure, pipefail on awk|sed | tests/helpers/fence.bash | existing fence users (l2-adapters-matrix, review-clone-wiring, interrogate-retired) | 8 |
| 7 | #219 #6 | `|| return 1` after fence() at l2-adapters-matrix.bats:107 | tests/commands/l2-adapters-matrix.bats | existing | 1 |
| 8 | #219 #7 | run_matrix prints the full nested output on a TAP-plan mismatch | tests/commands/l2-adapters-matrix.bats | n/a | 1 |
| 9 | #219 #8 | CHANGELOG "tracked in #154" -> Parts 2.1/2.2 shipped in #211, wired into all 7 adapters in #217 | CHANGELOG.md | n/a | 1 |
| 10 | all | CHANGELOG [Unreleased] ### Fixed entry | CHANGELOG.md | release-versions.bats | 3 |

Estimate: ~175 counted lines.

## Out of scope (this batch)

- #219 item 1 (dup of #213), item 2 (.prp symlink check — would tighten a gate), item 9 (resolved).
- #219 item 5 (bin/gh stub in l2-comments.bats) and item 6's l2-comments.bats sites: that file is
  in open PR #351 — left for after it merges.
- Other `2>/dev/null | head` sites not named by the issues (:117, :123, :245-273 `ls -d`).

## Threat model / Out of scope

Inputs: repo contents (dir names, package.json, source files) — untrusted. Hosts without GNU grep/jq out of scope.

## Validation

bats tests/scripts/gen-ai-context-sandbox.bats tests/commands/l2-adapters-matrix.bats
tests/commands/review-clone-wiring.bats tests/commands/review-agents-interrogate-retired.bats
tests/scripts/release-versions.bats; then `timeout 900 bats tests/`.
