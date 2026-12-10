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


## Re-plan 2026-12-10 — #248 scan-error verdict (early re-route after #356 R1 + #359 R1)

Same defect family in two rounds (#356 R1 Medium, #359 R1 Important: `do_check` Stack comparison
still sets `stale=1` when a failed scan covers a stored label). Patching stops; this section
replaces "Invariant S" and task 1's `--check` wording above.

**Invariant S (final):** a stack-detection grep that errors (exit >= 2) is never read as
"not found", never silent, and never changes the `--check` verdict by itself.
Verified by: the boundary matrix below, one bats arm per row.

**Rule (one place, `do_check` Stack comparison):** `detect_stack` exposes the labels whose scan
failed (e.g. a global `STACK_FAILED_LABELS` array set by `stack_scan`). When any scan failed,
compare `stored labels minus failed labels` with `current labels` (both as sets, split on
", "; order-insensitive). Equal → print "Stack could not be fully checked (scan failed for: X)",
do NOT set `stale`. Different → the existing "Stack may be outdated" + `stale=1` (a real
difference among labels that WERE scanned). No failed scan → behaviour identical to origin/main.

**Boundary matrix (each row = one bats arm in `gen-ai-context-sandbox.bats`):**

| Arm | Stored Stack | Scan failure (grep shim exit 2) | Real repo content | Expected `--check` |
|---|---|---|---|---|
| B1 | includes Flask | Flask site fails | Flask still present | rc 0, no STALE, "could not be fully checked", warning names Flask (also under `--quiet`) |
| B2 | no Flask | Flask site fails | no Flask | rc 0, no STALE, warning (existing G-STACK-SCAN-FAIL, keep) |
| B3 | includes Flask + Node.js | Flask site fails | Node.js removed (real diff in a scanned label) | STALE, rc 1 |
| B4 | matches | none | unchanged | "up-to-date", rc 0 (baseline) |
| B5 | Node.js only | none | Django added | STALE, rc 1 (baseline) |

**Folded review items (same PR, no new scope):**
- Warning text is inert: strip control chars from grep's first error line (`tr -d '\000-\037\177'`)
  and print via `printf '%s\n'`, not `echo -e` (security Medium, #359 R1). Test: a dir whose name
  contains a literal `\033[2J` → warning contains no ESC byte.
- jq sanitiser also maps `\p{Cf}` (U+202E, U+FEFF) to a space (security Low).
- `fence-helper.bats`: add the "extraction failed" (pipefail) arm (code-reviewer Medium).
- This plan's earlier "`--check` reports STALE / sets stale=1" wording is superseded by this section.

Out of scope (unchanged): jq stderr capture at :137/:184/:186; unreadable PROJECT.md message.


## Re-plan 2 2026-12-10 — simplify the #248 verdict rule (after #365 R1)

The set comparison of the first re-plan produced two new boundary defects in #365 R1 (stored
`Unknown` vs empty current set → STALE; the `do_check` temp file fails under a read-only
TMPDIR). Both come from the comparison machinery itself, so it is removed rather than patched.
This section supersedes the "Rule" and matrix of the first re-plan.

**Rule (final):** `do_check` keeps origin/main's shape: `current_stack=$(detect_stack) ||
stack_failed=1` (the exit code survives `$(...)`; no temp file, no `STACK_FAILED_LABELS`
comparison). If `stack_failed=1`, the Stack comparison is skipped entirely: print
"Stack not compared: a stack scan failed (see warnings above)" via `log_warn_always`, and do
not set `stale`. Otherwise the comparison is exactly origin/main's. Accepted trade-off: while a
scan is failing, a real Stack difference is not reported (this is less strict than origin/main,
which the operator rule allows; the failure is always visible on stderr).

**Invariant S (final):** a stack-detection grep that errors (exit >= 2) is never read as "not
found", always prints a warning (also under `--quiet`), and never makes `--check` STALE;
with no scan error, `--check` behaves exactly as on origin/main.

**Boundary matrix (one bats arm each; replace B1–B5):**

| Arm | Stored Stack | Scan failure | Expected `--check` |
|---|---|---|---|
| C1 | includes Flask | Flask site fails | rc 0, no STALE, "Stack not compared", warning names Flask (also `--quiet`) |
| C2 | `Unknown` (repo with no stack) | any site fails | rc 0, no STALE |
| C3 | `Flask` (Flask-only repo, no package.json) | Flask site fails | rc 0, no STALE |
| C4 | includes Flask + Node.js, Node.js removed | Flask site fails | rc 0, no STALE (accepted trade-off) |
| C5 | matches | none | "up-to-date", rc 0 |
| C6 | Node.js only, Django added | none | STALE, rc 1 |
| C7 | matches | none, `TMPDIR` read-only | same verdict as C5 |

**Also in this commit:** the FastAPI/Express route-scan warnings use `log_warn_inert` (control
bytes stripped, `printf %s`); `E-NPM-INJECT` gets a key and a value carrying U+200B, U+202E and
U+FEFF, asserting each becomes a space and none remain. Remove now-unused helpers/vars.

## Re-plan 3 2026-12-10 — scope (after #366 round 1)

Round 1 on #366 found the same defect family again (new filesystem/IO failure paths and unsanitised single-site reads). Per the early re-route rule the invariant is narrowed instead of patched further.

**Invariant S (narrowed):** each of the five recursive stack greps that go through `stack_scan` (the #248 scope) is never read as "not found" on a grep error (exit >= 2): it prints a warning (also under `--quiet`), never makes `--check` STALE, and a persistent scan failure keeps the stored `- **Stack:**` line on `--update`. With no scan error, `--check` behaves exactly as on origin/main.
Verified by: C1-C7 (C7 now also with `--update` and `--init` under a read-only `TMPDIR`), `G-STACK-SCAN-FAIL` (one arm per site, `--quiet` run also asserts "Stack not compared"), `G-STACK-SCAN-FAIL-UPDATE`, `G-STACK-SCAN-FAIL-INIT`, `B-INERT` and `B-INERT-ROUTES`.

**Fixed in this PR:** `detect_exports` no longer uses `mktemp` (grep's first error line is read with `2>&1 >/dev/null`, as in `stack_scan`; no new failure path); C7 covers `--update`/`--init`; `B-INERT-ROUTES` covers the FastAPI and Express sites; the `--quiet` runs assert "Stack not compared" and the npm-scripts warning.

**Moved to #367 (out of scope here):** single-file reads (package.json greps, `engines.node` jq, go.mod) and the two pre-existing security Mediums.
