---
status: pending
plan: pf-419-keep-entry-exports (#419 part 2)
issue: gobikom/prp-framework#419 item 2
runner: bats (tests/scripts/gen-ai-context-sandbox.bats), bash -n
mode: fast-track
Tier: normal — generator robustness (scripts/gen-ai-context.sh --update); no gate, parser or policy path changes; --check verdicts unchanged
base: origin/main b4ad96c
---

# #419 part 2: a failed package.json read never rewrites Entry points or Exports

## Summary

PR #418 fixed the Stack line: when a package.json read fails (jq/grep error, unreadable file), `--update` keeps the
stored line. The Entry points line and the Exports section are not covered. On a failed read they are written from
partial data: `main`/`npm start` disappear from Entry points, and `### npm Scripts` disappears from Exports. Only a
warning is printed. This was R1 silent-failure-hunter on #418:
https://github.com/gobikom/prp-framework/pull/418#issuecomment-7802757342

## Invariant

**Invariant (I-KEEP v2):** when `--update` runs and a package.json read fails in a generator, that generator's
section is written byte-identical to the stored one. The generators are `detect_stack` (already covered),
`detect_entry_points` and `detect_exports`.

The only exception is a section with no stored value, i.e. one still holding the template placeholder. That section
is written from the fresh output and gets a warning. The exit code stays 0, as it does for Stack today.

`--check` is unchanged. Entry points and Exports are not compared today, so no check becomes stricter.

**Verified by:** the bats cases below. Each one creates a fixture, runs `--update`, breaks package.json, runs
`--update` again, then compares the Entry points line and the Exports section byte for byte with the stored copy
(`cmp` on the extracted section). Each also has a mutant check: with the keep step reverted, the same test fails.

## Boundary cases

| # | Case | Expected |
|---|------|----------|
| K1 | package.json unreadable (chmod 000) with a stored Entry line and Exports section | both kept byte-identical; warning; rc 0 |
| K2 | malformed package.json (jq exit 5) | both kept; `could not read package.json entry points (jq exit 5)` and `… scripts (jq exit 5)` warnings |
| K3 | jq shim fails only for the `.scripts` read (Exports) | Exports kept; Entry points regenerated normally |
| K4 | jq shim fails only for `.main` (Entry points) | Entry kept; Exports regenerated normally |
| K5 | failed read, stored Entry still `(auto-detected)` or Exports still the template text | fresh output written; warning says nothing was stored to keep |
| K6 | failed read, Exports section stored with `### API Endpoints` code fence + CLI + npm blocks (golden shape) | kept byte-identical, fence included |
| K7 | no read failure | output identical to origin/main (golden tests unchanged) |
| K8 | the stored block has no `## Exports` heading (hand-edited) | fresh output + warning; never an abort |
| K9 | running as root (chmod 000 still readable) | K1 skipped with `skip_root`'s visible reason; K2–K4 still run (no permissions needed) |

## Tasks

1. **Flags** (`scripts/gen-ai-context.sh`, next to `STACK_READ_FAILED` :250): add `ENTRY_READ_FAILED=0` and
   `EXPORTS_READ_FAILED=0`. Reset both in `_run_gens` (:637) and in the `--check` block, alongside
   `STACK_READ_FAILED`.
   - `detect_entry_points` (:319): set `ENTRY_READ_FAILED=1` where it warns.
   - `detect_exports` (:570): set `EXPORTS_READ_FAILED=1` where it warns.

   Problem: the generators run as `detect_x > "$_GEN_DIR/x"`, a redirect in the current shell, not a subshell, so
   a global flag set inside them is still seen afterward. This works the same way as STACK_READ_FAILED, so it is
   fine. Confirm it with the K4 test anyway.
2. **Keep step** (in `_build_project_md` after the Stack keep block, :829-842; write it in the same style):
   - Entry: take the old `- **Entry points:** ` line from `old_block`. If it exists and is not `(auto-detected)`,
     `entry_points=${old_line#prefix}`, then warn `package.json read failed — kept the existing Entry points line
     unchanged`. Otherwise warn `… no stored Entry points line to keep`.
   - Exports: in `old_block`, find the first line equal to `## Exports` and the END marker line. The stored content
     runs from the line two below the heading (skip the blank line) up to the line before END. If the heading is
     found and the content is not exactly the template text `(auto-generated from code — endpoints, public
     functions, CLI commands)`, set `exports=` to that content (with `sed -n`, line numbers from `grep -n -x -F`)
     and warn. Otherwise fresh output + warning.
   - Compute `old_block` once for all three keeps. Today it is local to the Stack branch; hoist it.
   - Any command failure here aborts through the ERR trap, as it does today. Never read a failure as "nothing
     stored".
3. **Tests** (`tests/scripts/gen-ai-context-sandbox.bats`, after X-B63):
   - Add K1–K8 as `X-B6x` tests. Reuse `stack_pkg`, or a new `entry_pkg` fixture with `main`, `scripts.start`,
     `scripts.build` and a `bin/` tool.
   - Use a helper `sect FILE` that prints the Entry line and the Exports section, and `cmp` its output before and
     after.
   - K3/K4 use a jq PATH shim that exits 5 when its filter argument contains `.scripts //` (K3) or `.main` (K4),
     and passes everything else to the real jq. Use the same pattern as the X-B63 grep shim.
   - Mutant self-check: put the Task 2 keep in a function `_keep_sections`. The K1/K2 tests run once with
     `GEN_AI_CONTEXT_TEST=1 GEN_AI_CONTEXT_TEST_NOKEEP=1`; that skips only the keep, and the test asserts the
     section changes. This proves the comparison catches a missing keep. Never document the variable as a feature.
     It follows the existing `_test_corrupt` pattern.
4. **CHANGELOG** under Unreleased: one line.

## Validation

```bash
cd ~/wt/pf-419-keep
bash -n scripts/gen-ai-context.sh
bats tests/scripts/gen-ai-context-sandbox.bats          # report ok / not ok counts
bats tests/scripts/                                     # whole suite; 0 not ok
git diff --stat origin/main                             # script + bats + CHANGELOG + this plan; est. ~200 counted lines
```

## Threat model / Out of scope

The input is the project's own package.json, which may be malformed or unreadable. The work keeps author-written
stored content; it never parses that content as code. Out of scope:
- `--check` comparisons for Entry and Exports (adding them would make a check stricter);
- non-package.json read failures inside Exports (route grep, `bin/` listing): #426 / #415;
- R2 Mediums from #427 (tracked in #426).

## Red-team (psak, one pass)

- *A stored Exports section that contains the END marker text.* The validator `_validate_generated` already rejects
  marker text inside the block before the move, so a stored copy cannot carry one through. K6 asserts that the
  END/BEGIN count is still 1.
- *A failure flag that leaks from an earlier run in the same process.* Both flags are reset in `_run_gens`. K3/K4
  prove the flags are separate.
- *Reading `old_block` fails.* Under errexit with the ERR trap, `sed` on an unreadable `$src` aborts with rc 1 and
  PROJECT.md is unchanged, never "nothing stored".
- *A shim that matches the wrong jq call.* The test asserts which warning text appears, so a shim that matched the
  wrong call shows up as the wrong warning.

## PR body

`Closes #419` (part 1 = #427, already on main at b4ad96c; this is the last part), plan path, Invariant + Verified by
lines, measured counts.
