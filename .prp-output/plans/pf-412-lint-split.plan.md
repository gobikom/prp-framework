---
status: pending
plan: pf-412-lint-split (PR-1 of the #421 re-scope)
issues: "Closes #412; Refs #419 (lint half only)"
source_pr: gobikom/prp-framework#421 (closed: R2 repeated-family Important on I-KEEP-ALL, review cap 2)
parent_plan: .prp-output/plans/pf-412-419-gen-ai-context.plan.md on branch fix/pf-412-419-gen-ai-context (a9c989f)
runner: bats
Tier: gate — parser/lint helper + a refusal path in a generator script
estimate: ~250 counted lines
---

# PR-1: PROJECT.md symlink refusal (#412) + per-operand X-L6 lint (#419 part 1)

## 1. Why this split

PR #421 shipped three things. Two of them came through review clean at R2 (run 20261217T182024Z-66ab97d1:
code-reviewer and security-reviewer 0 C / 0 I; silent-failure-hunter's two Importants are both I-KEEP-ALL).
The third, the Entry points/Exports keep (I-KEEP-ALL), hit the same finding family in R1 and R2, so it is
re-planned on its own (PR-2, plan `pf-419-keep-manifest-state`, after this PR merges).

This PR carries only the two clean parts. It is extraction, not new design. The code is taken from #421's
final head 16e9e38a9a8bba14507749e1262653922c820bd1, so the R1 lint fixes are included.

## 2. Invariant

**Invariant:**
- (I-LINK) `--init`/`--update` never replace, follow or write through a PROJECT.md symlink. When `-L PROJECT.md`
  holds, the run exits 1, the link (its `readlink` text) and its target bytes are unchanged, and no
  `PROJECT.md.tmp.*`, `PROJECT.md.init.*` or `.PROJECT.md.gen.*` is left behind.
- (I-OPERAND-LINT) `x_l6_lint` reports every `$VAR` operand (quoted or not) of find/basename/dirname/cat/head/tail/ls
  that is not after a `--` and not a script-owned path (`PROJECT_DIR`, `PROJECT_MD`, `_GEN_DIR` exactly),
  regardless of other operands, options or `$((…))` arithmetic (quoted or spanning several tokens) on the same line.

**Verified by:** X-B67/X-B68/X-B69 (I-LINK) and the X-L6 self-tests bad5…bad8c plus the R1 additions for the unquoted
multi-token arithmetic form (I-OPERAND-LINT); the full bats suite is the regression check. Mutations as in the parent
plan §4 table rows T1–T8b, T7b, T7c.

## 3. What to take from 16e9e38 (and what NOT to)

TAKE:
1. Commit A unchanged: `git cherry-pick b528e05` (do_init/do_update `-L` guard + X-B67..X-B69). Commit message stays
   `fix(gen-ai-context): refuse a PROJECT.md symlink in --init/--update (#412)`.
2. Commit B' (lint only), built by hand from `git diff origin/main 16e9e38 -- tests/scripts/gen-ai-context-sandbox.bats scripts/gen-ai-context.sh`:
   - the whole `x_l6_lint` rewrite, its `strip_arith`/whole-line arithmetic strip, and every X-L6 self-test
     (bad5…bad8c and the R1 multi-token-arithmetic cases);
   - the two `--` script fixes: `tail -n +"$((b + 1))" -- "$file"` (~:192) and `ls -d -- "$@"` (~:401).
   Message: `fix(gen-ai-context): per-operand X-L6 lint (#419 part 1)`, body says "Refs #419; the Entry points/Exports
   keep is PR-2".

DO NOT TAKE (PR-2 territory):
- `ENTRY_READ_FAILED` / `EXPORTS_READ_FAILED` flags, their set sites, their reset in `_run_gens`, the keep blocks in
  `_build_project_md`, the `old_block` hoist, X-B70..X-B73 (T9–T12) and the R1 Exports-extraction fix.
- The CHANGELOG keep bullet.

Check after building B': `git diff origin/main -- scripts/gen-ai-context.sh` shows ONLY the two guards and the two
`--` lines; `command grep -c READ_FAILED` on the script equals origin/main's count.

## 4. CHANGELOG

Under `## [Unreleased]` → `### Fixed` (create above `## [3.0.3]`):
- #412: a PROJECT.md symlink is refused by `--init`/`--update` (rc 1, link and target unchanged). Stricter by design:
  today the run replaces the link silently.
- #419 (part 1): the X-L6 lint checks each operand, so a `$VAR` operand next to another operand, an option argument or
  `$((…))` arithmetic is no longer missed; `--` added at two script lines it found.
Do not edit the released 3.0.3 text (its "tracked separately" sentence stays true until PR-2).

## 5. Validation

- `bash -n scripts/gen-ai-context.sh`
- `bats tests/scripts/gen-ai-context-sandbox.bats` → every test ok; count = origin/main's 116 + X-B67..69 (3) + 0 new
  @test for lint (self-tests live inside X-L6) = 119 ok expected; state the measured number in the PR body.
- `x_l6_lint scripts/gen-ai-context.sh` → rc 0.

## 6. PR

Title: `fix(gen-ai-context): refuse a PROJECT.md symlink (#412); per-operand X-L6 lint (#419 part 1)`.
Body: `Closes #412`, `Refs #419`, this plan path, the Invariant + Verified by lines, "Supersedes #421 (closed, re-scoped)".
Fresh R1 full-diff review (cap 2).

Gate Compliance: N/A (bash script + bats only; no .github/**, no policy files).
