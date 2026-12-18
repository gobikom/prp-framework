---
status: pending
plan: pf-419-keep-v2-one-read (#419 part 2, v2 — replaces closed PR #428)
issue: gobikom/prp-framework#419 item 2 (item 1 moved to #426)
runner: bats (tests/scripts/gen-ai-context-sandbox.bats), bash -n
mode: fast-track
Tier: gate — the fail-closed read path of a generator that rewrites PROJECT.md (parser-like slicing of a stored block)
base: origin/main b4ad96c + cherry-picked #428 commits fa242ea (ad6f61c) and 6737ca1 (2a200f8)
supersedes: ~/wt/pf-419-keep/.prp-output/plans/pf-419-keep-entry-exports.plan.md (its Invariant I-KEEP v2 and K1–K8 still hold)
---

# #419 part 2 v2: the stored Entry line and the Exports section are read by ONE awk pass into files — no text re-slicing in bash

## 1. Why v2

PR #428 hit the review cap (2/2). Every Important and Critical it received came from one family: **re-slicing
`$old_block` in bash with several small reads, each with hand-written rc handling, where any slip fails open.**

| Round | Finding |
|---|---|
| R1 | `grep … \|\| old_line=""` turned rc ≥ 2 into "no match" |
| R1 | `$((xh + 2))` assumed a blank line after the heading |
| R1 | `$(...)` stripped trailing blank lines |
| R2 Critical | the sentinel `stored=$(sed …; printf 'x') \|\| rc=$?` takes printf's status. The sed failure is lost and Exports is wiped while the warning says "kept". Reproduced by psak at 2a200f8, line 823 |
| R2 Medium | `exports_tight` was set spuriously when `## Exports` is the last line before END |

Every new rc guard in that function was another chance to slip. Comments: R1 7825368473/7825369131/7825369770;
R2 7825872348/7825872898/7825873453; the R2 Medium and Lows are in #426 comment 7825901257.

**Design change:** replace `_keep_sections`'s text slicing with **one** `awk` invocation.

- It runs as a plain statement over the stored block's lines in `$src` (`begin`..`end`).
- Its outputs are files in the private `$_GEN_DIR`.
- The writer `cat`s the kept file straight into the output group.

That leaves one read with one status. The ERR trap is live, so a failure aborts with rc 1 and PROJECT.md stays
unchanged. Nothing is trimmed, there is no sentinel, and there is no "tight" flag: the kept file holds every byte
between the heading and END, including the blank line after the heading if there is one.

## 2. Invariants

**Invariant (I-KEEP v2, unchanged from part-2 v1):** on `--update`, when a package.json read fails in a generator,
the Stack line, Entry points line or Exports section that generator owns is written byte-identical to the stored one.
A section that is still the template placeholder, or has no stored value, is regenerated fresh with a warning. The
exit code stays 0. `--check` is unchanged.

**Invariant (I-ONE-READ, v3 scope):** inside `_keep_sections` (the Entry points / Exports keep), the stored
block is read by exactly one command, the awk pass. Its exit status is never part of an `||`, `&&`, `;`-list,
pipeline or `$(...)`. Every value the keep uses comes from the files that awk writes. A failure of that read, an
unreadable or missing output file, or a truncated meta line aborts the run through the ERR trap, with rc 1 and
PROJECT.md byte-unchanged. Such a failure is never read as "nothing stored". The Stack keep (plan §3.6, out of
scope) keeps its own rc-guarded sed+grep read, and runs only when a Stack scan or read failed.

**Verified by:** the bats K-cases below, each with `cmp` before and after, plus fault-injection tests that shim
`awk` only for the keep pass (matched by a unique `-v keepmode=1` argument):

- awk exits 2 → rc 1, unchanged.
- awk exits 0 but writes nothing → `read` fails → rc 1, unchanged.
- awk writes a meta line with a bad token → rc 1, unchanged.

A mutant self-check rewrites the call to `… || true`; the shim tests must turn red. Also run the full bats suite and
`bash -n`.

## 3. Mechanism (exact)

1. `_keep_sections` is called only when `ENTRY_READ_FAILED` or `EXPORTS_READ_FAILED` is 1. It runs, as plain
   statements:
   ```bash
   KD=$_GEN_DIR LC_ALL=C awk -v keepmode=1 -v b="$begin" -v e="$end" '<program; d = ENVIRON["KD"]>' "$src"
   read -r k_entry k_exports < "$_GEN_DIR/keep.meta"
   ```
   Pass `begin`/`end` (absolute line numbers in `$src`) instead of `old_block`.
2. The awk program works only on lines NR in [b, e]:
   - The first line that starts exactly with `- **Entry points:** `: write its remainder, with no added newline
     handling beyond awk's `print`, to `d/keep.entry`. If that remainder is `(auto-detected)`, entry = `P`
     (placeholder); otherwise entry = `K` (kept).
   - The first line equal to `## Exports` (heading): every line after it up to, but excluding, line e (END) goes to
     `d/keep.exports`, byte for byte, with `print` per line. If the collected lines are exactly one blank line plus
     the template text `(auto-generated from code — endpoints, public functions, CLI commands)` (optionally without
     the blank), exports = `P`; if nothing was collected, exports = `N`; otherwise `K`.
   - Neither found: `N`.
   - At END, `printf "%s %s\n", entry, exports > (d "/keep.meta")`. awk's own write errors make awk exit non-zero.
3. In bash, after the `read`, validate the tokens with
   `case "$k_entry$k_exports" in [KPN][KPN]) ;; *) log_fatal "keep: bad meta"; exit 1 ;; esac`.
   - Entry, when `ENTRY_READ_FAILED=1`:
     - `K`: `entry_points=$(cat -- "$_GEN_DIR/keep.entry")`. This is an assignment from a single command, so
       errexit applies. It is one line, so the trailing-newline strip is correct. Then warn "kept".
     - `P` or `N`: warn "no stored Entry points line to keep".
   - Exports, when `EXPORTS_READ_FAILED=1`:
     - `K`: set `exports_kept=1` and warn "kept".
     - otherwise: warn "no stored …".
   - Remove `exports_tight` entirely.
4. **Writer** (the output group, at about :933 in the carried commit). Replace the `exports_tight` line and the
   `printf '%s\n' "$exports"` line with:
   ```bash
   if [ "${exports_kept:-0}" -eq 1 ]; then cat -- "$_GEN_DIR/keep.exports"; else emit_s ''; printf '%s\n' "$exports"; fi
   ```
   The `cat` is a plain command inside the group, so its failure aborts. This takes the byte-identical bytes, including
   the blank line after the heading and any trailing blank lines. `_validate_generated` still runs on the whole file,
   which covers the R2 Low about kept content bypassing `_mb_strip`: the validator blocks C0/DEL, non-UTF-8 and inner
   markers.
5. Add `keep.entry`, `keep.exports` and `keep.meta` to `_on_exit`'s `_rm_tmp` list.
6. **Stack line:** leave its existing keep as it is at the carried head. It already has an rc check (2a200f8).
   Out of scope here.
7. `GEN_AI_CONTEXT_TEST_NOKEEP`: keep this test-only skip, at the top of `_keep_sections`.

## 4. Boundary cases (K1–K8 from v1 stay; new ones)

| # | Case | Expected |
|---|------|----------|
| K9 | stored `## Exports` directly followed by content (no blank line) | kept byte-identical (no blank line inserted) |
| K10 | stored Exports ending with one or more blank lines before END | kept byte-identical |
| K11 | `## Exports` is the last line before END | `N` → fresh output with its normal blank line, warning "no stored" (the R2 Medium) |
| K12 | awk shim, keep pass only, exit 2 | rc 1, PROJECT.md `cmp`-identical, no "kept" warning |
| K13 | awk shim, keep pass only, exit 0 writing nothing | rc 1, unchanged |
| K14 | awk shim writes `keep.meta` = `X K` | rc 1, unchanged (bad meta) |
| K15 | `--init` with a failed package.json read | the template placeholders become `P` → fresh output (R1/R2 Low: the wording stays "no stored …", acceptable) |
| K16 | a duplicate `## Exports` heading in a hand-edited block | the first heading anchors; the second is content up to END, kept byte-identical (documented, not a loss) |
| K17 | mutant: the awk call as `… \|\| true` | K12 turns red (proves the tests catch fail-open) |

Delete the #428 tests that target removed internals: the `exports_tight` and sed/grep-shim keep tests, such as
X-B80/K11 of the carried commit. Replace them with K12–K14. Keep K1–K8, rewritten if they depended on
`exports_tight`.

## 5. Validation

```bash
cd ~/wt/pf-419-keep2
bash -n scripts/gen-ai-context.sh
grep -n 'exports_tight\|printf .x.)' scripts/gen-ai-context.sh   # expect no output
bats tests/scripts/gen-ai-context-sandbox.bats                    # report ok / not ok
bats tests/scripts/                                                # whole suite, 0 not ok
git diff --stat origin/main                                        # est. ~380 counted lines (plans excluded)
```

## 6. Threat model / Out of scope

- **Input:** the project's own PROJECT.md stored block. It is data and never executed. awk receives it only as a file
  operand; `b`, `e` and `d` are passed with `-v` from script-controlled values.
- **Out of scope:**
  - `--check` (no new comparisons);
  - the Stack keep;
  - the `_first_dir` `ls` and #426 items;
  - the remaining R2 Low items in #426 that this design does not touch: placeholder whitespace and the
    Entry/Stack shim symmetry.

## 7. Red-team (psak, one pass)

- *`-v d="$_GEN_DIR"` with backslashes.* awk `-v` processes escapes. `_GEN_DIR` comes from `mktemp -d` under TMPDIR
  or the project dir, so a project path with `\` would be mangled. Mitigation: pass `d` through ENVIRON
  (`KD="$_GEN_DIR" awk …`, then `ENVIRON["KD"]`), as `_test_corrupt` already does with `P`. **Required.**
- *awk `print > file` failing silently.* awk exits non-zero on an output error at close. To force that, call
  `close()` on each file and check its return value. If any `close` returns non-zero, `exit 3`.
- *mawk vs gawk differences.* Use only POSIX awk: no `-b`, no gensub. Set `LC_ALL=C` so bytes pass through as they
  are.
- *`read` of the meta file.* If the file is missing, the redirect fails and the ERR trap aborts. A file with no
  trailing newline makes `read` return 1, which also aborts. awk's `printf` with `\n` avoids that in the normal path.
- *The shim catching other awk uses.* The shim matches only `keepmode=1`. Every other awk call passes through.
- *Gate strictness:* `--check` and the exit codes for normal runs are unchanged.

## 8. PR body

- `Closes #419` (item 1 moved to #426, part 1 = #427)
- "Replaces #428 (closed at review cap 2/2; same fail-open-on-keep-read family; carries its commits)."
- the plan path
- the I-KEEP v2 and I-ONE-READ lines, each with "Verified by:"
- the measured bats counts
- column-0 `Follow-up: https://github.com/gobikom/prp-framework/issues/426`
