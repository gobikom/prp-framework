---
status: pending
runner: bats
mode: full
issues: [gobikom/prp-framework#412, gobikom/prp-framework#419]
---

# Plan: gen-ai-context — refuse a PROJECT.md symlink (#412) + per-operand X-L6 lint and I-KEEP for Entry points/Exports (#419)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

Worktree: `/home/goko/wt/pf-412-419` · Branch: `fix/pf-412-419-gen-ai-context` (from origin/main `6c075b9`)
One PR, **one commit per issue** (merger P5): commit A = #412, commit B = #419. PR body: `Closes #412` and `Closes #419` on their own lines.

## 1. Summary

Three small fixes in `scripts/gen-ai-context.sh` and its bats file `tests/scripts/gen-ai-context-sandbox.bats`:

1. **#412** — `--init` and `--update` refuse to run (rc 1, nothing touched) when `PROJECT.md` is a symlink, dangling or live.
2. **#419 item 1** — the `x_l6_lint` test helper checks **each operand**, not each line, and also catches option-with-argument forms (`head -n 5 "$e"`).
3. **#419 item 2** — when a `package.json` read fails, `--update` keeps the stored **Entry points** line and the stored **Exports** section, the same way I-KEEP already keeps the Stack line.

## 2. User Story

As a maintainer running `gen-ai-context.sh` in any repo,
I want it to refuse a symlinked PROJECT.md and never rewrite sections from a failed manifest read,
so that a run can never silently break my link or replace correct content with partial data.

## 3. Problem / Solution

**Problem (measured at 6c075b9, psak 2026-12-17):**
- **#412.** In a scratch repo, `ln -s <abs>/outside-target.md PROJECT.md` (dangling) followed by `--init` gives rc 0. Afterwards PROJECT.md is a **regular file**: the link was silently replaced, and no target was created. Since #418's temp+`mv`, the write-through described in #412 no longer happens. A live link `PROJECT.md -> real.md` followed by `--update` also gives rc 0, and PROJECT.md becomes a **regular file** (link destroyed, `real.md` left stale). Either way the user's symlink is broken without a word.
- **#419-1.** `x_l6_lint` (`tests/scripts/gen-ai-context-sandbox.bats:1717-1725`) greps lines, then drops a whole line when any allow pattern matches. So `cat "$f" "$PROJECT_MD"` passes because of the allowed second operand. `find "$dir" -x "$PROJECT_DIR"` passes the same way. `head -n 5 "$e"` never matches at all, because the regex allows only `-opt` tokens before the quote.
- **#419-2.** `detect_entry_points` (`:311-322`) and `detect_exports` (`:563-570`) warn on a jq failure but set no flag. `--update` then writes the partial result (no `main`/`start`, no npm scripts) over the stored Entry points line and Exports section. I-KEEP (`:801-814`) covers only the Stack line.

**Solution:**
- **#412.** Add a `[ -L "$PROJECT_MD" ]` guard at the top of `do_init` and `do_update` → `log_fatal` + `exit 1`, run before any temp file is created.
- **#419-1.** Rewrite `x_l6_lint` as a per-operand token walk.
- **#419-2.** Add a flag `PKG_READ_FAILED_ENTRY` set by `detect_entry_points` on jq failure, and `PKG_READ_FAILED_EXPORTS` set by `detect_exports` on jq failure. `_build_project_md` then keeps the stored Entry points line and the stored Exports section body, like the Stack branch does, and logs a `log_warn_always` line naming the kept section.

## 4. Invariant

**Invariant:**
- (I-LINK) `--init`/`--update` never replace, follow or write through a PROJECT.md symlink. When `-L PROJECT.md` holds, the run exits 1, the link (its `readlink` text) and its target bytes are unchanged, and no `PROJECT.md.tmp.*`, `PROJECT.md.init.*` or `.PROJECT.md.gen.*` is left behind.
- (I-OPERAND-LINT) `x_l6_lint` reports every `"$VAR…"` operand of find/basename/dirname/cat/head/tail/ls that is not after a `--` and not a script-owned path (`PROJECT_DIR`, `PROJECT_MD`, `_GEN_DIR` prefixes), regardless of other operands or options on the same line.
- (I-KEEP-ALL) A failed package.json read never changes the stored line or section derived from that read. That covers Stack (existing), Entry points (new) and Exports (new). The run exit code stays 0, as today for Stack, and a readable package.json still regenerates all three. **Accepted residual (red-team M5):** the Exports keep freezes the WHOLE stored Exports section on a failed package.json read, including its FastAPI/Express/`bin/` parts, which do not come from package.json. The next run with a readable package.json regenerates every part. This is the same per-section granularity as the Stack line. It is stated, not prevented. When nothing can be kept (no stored section, CRLF, empty body, placeholder), the run writes the partial data and warns with `log_warn_always`; it never writes silently.

**Verified by:** the bats tests in §14 (rows T1–T12). Each row names the mutation that turns it red.

### Invariant coverage table

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| dangling link + `--init` | rc 1, link intact (`-L`, same readlink), target absent, no temps | T1 | delete the `-L` guard in `do_init` |
| live link + `--init` | rc 1, link + target bytes unchanged | T2 | move the guard below the `-f` "already exists" check (rc 0) |
| live link + `--update` | rc 1, link + target bytes unchanged, no temps | T3 | delete the `-L` guard in `do_update` |
| regular PROJECT.md + `--update` | rc 0, unchanged behaviour | existing suite (116 ok) | guard written as `-e` instead of `-L` |
| `cat "$f" "$PROJECT_MD"` | lint rc 1 | T5 | revert to line-level allow `grep -v` |
| `find "$dir" -x "$PROJECT_DIR"` | lint rc 1 | T6 | same |
| `head -n 5 "$e"` | lint rc 1 | T7 | option-arg tokens end the walk |
| `cat -- "$f" "$g"` | lint rc 0 | T8 | `--` not honoured |
| real script | lint rc 0 | existing X-L6 line 1 | add `cat "$x"` to the script |
| malformed package.json + `--update` | Entry points line + Exports body kept, warning, rc 0 | T9 | drop the Entry-points keep branch / the Exports keep branch (two assertions) |
| valid package.json after a kept run | Entry/Exports regenerate (converge) | T10 | the keep branch fires whenever an old line exists, ignoring its flag. (The flag reset in `_run_gens` is defensive only. Each GEN run is a new process and `_run_gens` runs once, so no test can see the reset; red-team I1.) |
| `tail -n +"$((b + 1))" "$e"` / `x=$(head -n "$((n))" "$e")` | lint rc 1 | T7b | `)` treated as a terminator before the operand check |
| `cat $f` / `cat ${f}` (unquoted) | lint rc 1 | T7c | only `"$`-prefixed tokens counted as operands |
| `--init` with malformed package.json | template placeholder is not "kept"; the new partial value is written; rc 0 | T11 | keep branch that copies `(auto-detected)` |
| readable package.json, only Stack grep fails (X-B63 shim) | Entry/Exports regenerate normally (flags are per-read) | T12 | the keep branch reads `STACK_READ_FAILED` instead of its own flag |

## 5. Design Alternatives

Boundary cases (task table; every design is judged against all of them):

| # | Boundary case |
|---|---|
| B1 | PROJECT.md is a dangling symlink, `--init` |
| B2 | PROJECT.md is a live symlink, `--init` |
| B3 | PROJECT.md is a live symlink, `--update` |
| B4 | lint: two operands on one line, first bare, second allowed |
| B5 | lint: option taking an argument before the bare operand (`head -n 5 "$e"`) |
| B6 | lint: operands after `--` are safe |
| B7 | Entry points jq read fails on `--update` with a stored line |
| B8 | Exports npm-scripts jq read fails on `--update` with a stored section |
| B9 | read fails on `--init` (only the template placeholder is stored) |
| B10 | the next run with a good package.json converges |

### D1: per-guard + per-operand walk + per-section keep (selected)
Invariant: I-LINK, I-OPERAND-LINT, I-KEEP-ALL as in §4.

| Boundary case | Handled how | Test |
|---|---|---|
| B1-B3 | `-L` guard first line of `do_init`/`do_update` | T1-T3 |
| B4-B6 | token walk per operand, `--` sets safe | T5-T8 |
| B7-B8 | own flags; keep stored Entry line / Exports body | T9 |
| B9 | placeholder `(auto-detected)` / template Exports text never "kept" | T11 |
| B10 | flags reset in `_run_gens` | T10 |

Est. changed lines: ~150 (script ~45, bats ~105) · Files: `scripts/gen-ai-context.sh`, `tests/scripts/gen-ai-context-sandbox.bats`
Covers all boundary cases: yes
Channels trusted: file on disk (package.json, PROJECT.md — already trusted today)

### D2: fail closed — any package.json read failure exits 1, PROJECT.md unchanged (like go.mod X-B64)
Invariant: same.
Boundary handling: B7/B8 are kept trivially (nothing is written). But X-B61/X-B62/X-B63 assert rc 0 + Stack kept for `--update`, so D2 turns an existing rc 0 into rc 1. That is a behaviour change, and it makes the run **stricter** (ruled out: "ห้ามทำให้ gate เข้มขึ้น"). B10 is fine.
Est. changed lines: ~60 · Files: same 2
Covers all boundary cases: no (it contradicts the shipped I-KEEP contract tested by X-B61..63, so it cannot satisfy I-KEEP-ALL's "exit code stays 0")
Channels trusted: file on disk

### D3: narrow the "Verified by X-L6" claim instead of fixing the lint; keep the whole old AUTO-GEN block on any package.json failure
Invariant: same.
Boundary handling: B4-B6 are not covered (the lint stays blind; only the comment changes). Keeping the whole block also freezes the Context Map, which does not read package.json, so I-KEEP-ALL's "a readable read still regenerates" fails for the map.
Est. changed lines: ~40 · Files: same 2
Covers all boundary cases: no (missing: B4, B5, B6)
Channels trusted: file on disk

SELECTED: D1 — rule step 1 decided (the only design covering every boundary case)
REJECTED: D2 — step 1: breaks the rc-0 I-KEEP contract (X-B61..63) and makes the run stricter
REJECTED: D3 — step 1: B4-B6 uncovered; it freezes the unrelated Context Map

## 6. Metadata

- Type: BUG_FIX ×2 + test hardening · Complexity: MEDIUM (two files, three arms)
- Runner: bats (Bats 1.13.0 in CI, `.github/workflows/ci.yml` job "bats tests")
- Type Check: N/A (bash) — `bash -n scripts/gen-ai-context.sh`
- Lint: `shellcheck scripts/gen-ai-context.sh` if installed (advisory, not a CI gate)
- Test: `bats tests/scripts/gen-ai-context-sandbox.bats`
- Full suite: `bats tests/scripts/` (CI runs `tests/run-all` — read it before claiming parity)
- Build: N/A
- Tier: normal — a test helper and generator script; no `.github/**`, gate, policy or review-tooling paths (the machine tier decides)
- Task count: 7

## 7. UX Design

```
BEFORE                                          AFTER
PROJECT.md -> real.md ; --update                PROJECT.md -> real.md ; --update
  rc 0, PROJECT.md now a regular file,            rc 1  "✗ PROJECT.md is a symlink — refusing to update
  real.md stale, no message                              (replace it with a regular file first)"
                                                  link + real.md untouched
malformed package.json ; --update               malformed package.json ; --update
  ⚠ could not read package.json entry points      ⚠ could not read package.json entry points (jq exit 5)
  Entry points: src/a.py (main/start lost)        ⚠ … kept the existing Entry points line unchanged
  Exports: npm scripts section gone               ⚠ … kept the existing Exports section unchanged
```

| Location | Before | After | User action | Impact |
|---|---|---|---|---|
| `--init`/`--update` on a symlink | rc 0, link replaced silently | rc 1, refusal message | replace the link or run in the target's repo | no silent divergence |
| `--update`, bad package.json | Entry/Exports overwritten with partial data | kept + warning | fix package.json, re-run | no data loss |

## 8. Mandatory Reading

- P0 `scripts/gen-ai-context.sh:715-760` (do_init, do_update), `:765-876` (_build_project_md, esp. the I-KEEP Stack branch `:801-814` and the emit group `:836-856`), `:636-648` (_run_gens), `:311-330` (detect_entry_points), `:493-590` (detect_exports).
- P0 `tests/scripts/gen-ai-context-sandbox.bats:1717-1755` (x_l6_lint + X-L6), `:1625-1690` (stack_pkg, X-B61..X-B63), `:1240-1263` + `:1442-1446` (fc_shim, fc_new, fc_clean), `:973-988` (GEN, n_begin, absent, skip_root).
- P1 `templates/PROJECT.md.tmpl` AUTO-GEN block (the placeholders `- **Entry points:** (auto-detected)` and `(auto-generated from code — endpoints, public functions, CLI commands)`).

## 9. Patterns to Mirror

| Category | Source | Snippet |
|---|---|---|
| Fatal refusal | `scripts/gen-ai-context.sh:755-757` | `log_fatal "PROJECT.md not found. Use --init to create it first."; exit 1` |
| Read-failure flag | `:250`, `:261` | `STACK_READ_FAILED=0` … `_read_fail package.json "$jrc"; STACK_READ_FAILED=1` |
| Keep stored line | `:801-814` | `old_line=$(grep -m1 -- '^- \*\*Stack:\*\* ' <<< "$old_block") \|\| old_line=""` + `case "$old_line" in "$stack_prefix"*) … != "(auto-detected)"` |
| Flag reset | `:640-641` | `STACK_SCAN_FAILED=0; STACK_READ_FAILED=0` in `_run_gens` |
| Test fixture | bats `:1625-1631` `stack_pkg` | `d=$(fc_new); cd "$d"; echo '{…}' > package.json; GEN --update` |
| Explicit self-test failure | bats `:1747-1750` | `if x_l6_lint "$BATS_TEST_TMPDIR/bad1" > /dev/null; then false; fi` |
| Leftover check | bats `:1442-1446` | `fc_clean` |

## 10. Files to Change

| File | Action | Insert at |
|---|---|---|
| `scripts/gen-ai-context.sh` | UPDATE | `do_init` first line (before `:718`), `do_update` first line (before `:755`); flags next to `:250`; set flags in `:320` and `:570`; reset in `_run_gens` `:641`; keep branches right after the Stack keep branch `:814`; `--` at `:192` and `:401` |
| `CHANGELOG.md` | UPDATE | `## [Unreleased]` → `### Fixed`, above `## [3.0.3]` (§15) |
| `tests/scripts/gen-ai-context-sandbox.bats` | UPDATE | T1-T3 after X-B50 (`~:1494`); replace `x_l6_lint` body `:1719-1725`, extend X-L6 self-tests `:1745-1753`; T9-T12 after X-B66 (`~:1740`) |

## 11. Integration Points

- `main` dispatch calls `do_init`/`do_update`. The guard sits inside each function, so dispatch is unchanged and `--check` is unaffected (it only reads, and refusing there would be a new stricter behaviour, which this plan does not add).
- `_run_gens` → generators → flags → `_build_project_md` keep branches → existing `_validate_generated` (the kept content passes the same validator; the Exports body is printed by the same `printf '%s\n' "$exports"`).

## 12. NOT Building

- No `--check` change. It does not compare Entry points or Exports today, and adding a comparison would make it stricter.
- No symlink handling for `PROJECT_DIR` itself, or for template paths.
- No change to go.mod / pyproject fail-closed behaviour (X-B64/X-B65).
- No follow-through on a link (e.g. "update the target"). Refusal is the whole fix.

## 13. Step-by-Step Tasks

**Commit A — #412**

1. **UPDATE `do_init` + `do_update`.** IMPLEMENT: first statement of each function:
   ```bash
   if [ -L "$PROJECT_MD" ]; then
       log_fatal "PROJECT.md is a symlink — refusing to <create|update> it (replace it with a regular file first)"
       exit 1
   fi
   ```
   Use "create" in `do_init` and "update" in `do_update`.
   GOTCHA: in `do_init` the guard must come **before** `[ -f "$PROJECT_MD" ]`, because a live link is `-f`-true and would exit 0 "already exists". `log_fatal` prints even with `--quiet` (`:152`).
   VALIDATE: `bash -n scripts/gen-ai-context.sh`
2. **ADD tests T1-T3** (see §14). Use `fc_new`-style scratch dirs. Assert `[ -L PROJECT.md ]`, `[ "$(readlink PROJECT.md)" = "<same text>" ]`, `cmp` the target against a copy, `[ ! -e <dangling target> ]`, `fc_clean`, `[ "$status" -eq 1 ]`, and `[[ "$output" == *"is a symlink"* ]]`.
   VALIDATE: `bats tests/scripts/gen-ai-context-sandbox.bats -f 'X-B67|X-B68|X-B69'`
3. Commit A: `fix(gen-ai-context): refuse a PROJECT.md symlink in --init/--update (#412)`

**Commit B — #419**

4. **REWRITE `x_l6_lint`** as a per-operand walk (pure bash/awk; no bash-4 syntax, so X-L4 still passes). Algorithm, for each line of FILE that contains one of the command words:
   - Split the line at the command word (`\b(find|basename|dirname|cat|head|tail|ls)\b`, each occurrence).
   - Walk the following space-separated tokens. For each token, **first** check it as an operand (rule below), **then** apply terminators: a token that is or starts with `|`, `;`, `&&`, `||`, `>` or `<` ends the walk, and so does end of line. A token ending in `)` ends the walk **only** when its `)` characters outnumber its `(` characters **after `$((`…`))` arithmetic is removed from it**. So `+"$((b + 1))"` and `1))"` do not end the walk, while `"$e")` is checked as an operand first and then ends it. Strip trailing unbalanced `)` from the token before the operand check (red-team I2).
   - A token `--` sets `safe=1`. A token that starts with `"$` or `"${`, or with **unquoted** `$` or `${` (`cat $f`, `cat ${f}`), is an operand. It is allowed if `safe=1`, or if the variable name (after an optional `{`) is `PROJECT_DIR`, `PROJECT_MD` or `_GEN_DIR` **exactly**, followed by `"`, `/`, `}` or `.`. Otherwise the line is reported as `<lineno>:<line>`. Every other token (options, numbers, `./x`, `'lit'`) is skipped. Skipping option arguments is what makes `head -n 5 "$e"` reachable.
   - Keep the existing single exemption `dir=$(dirname "$dir")` as an exact-line allow.
   - rc 0 = none found, rc 1 = hits printed. Keep the helper comment, updated to "per operand".
   GOTCHA: the walk must not report the shipped script. Run `x_l6_lint scripts/gen-ai-context.sh` first. If a real line is reported, fix **that line** by adding `--` or `./` (that is I-OPERAND) and say so in the commit body. Never widen the allow-list to make it pass.
   GOTCHA: `PROJECT_DIRX` or `PROJECT_MD_OLD` must NOT be allowed (exact-name match). Add self-test T8b for this.
   KNOWN HITS (red-team prototype on 6c075b9): the corrected walk reports two shipped lines. Fix both in the script by adding `--`, as the first GOTCHA requires:
   - `:192` `tail_out=$(tail -n +"$((b + 1))" "$file")` → `tail -n +"$((b + 1))" -- "$file"`
   - `:401` `out=$(ls -d "$@" 2>/dev/null)` → `out=$(ls -d -- "$@" 2>/dev/null)`. `_first_dir` output is unchanged for every name; the existing suite proves it.
   An awk walk is easier to get right than a pure-bash one; either is fine if X-L4 (no bash-4 syntax) still passes.
5. **EXTEND X-L6 self-tests:** T5 `cat "$f" "$PROJECT_MD"`, T6 `find "$dir" -x "$PROJECT_DIR"`, T7 `x=$(head -n 5 "$e")` (each must be flagged); T7b `tail -n +"$((b+1))" "$e"` and `x=$(head -n "$((n))" "$e")` (each flagged); T7c `cat $f` and `cat ${f}` (each flagged); T8 `cat -- "$f" "$g"` (must pass, rc 0); T8b `cat "$PROJECT_MDX"` (must be flagged); T8c `x=$(dirname -- "$e")` followed by `| sort` on the same line (must pass, so a terminator after a safe operand is fine). Keep the existing bad1/bad2/mutant-copy checks. Use the `if …; then false; fi` style for each expected-flag case.
6. **ADD flags + keep branches** in `scripts/gen-ai-context.sh`:
   - Next to `:250`: `ENTRY_READ_FAILED=0   # a package.json read failed: --update keeps the stored Entry points line (#419)` and `EXPORTS_READ_FAILED=0  # … keeps the stored Exports section (#419)`.
   - `detect_entry_points` jq failure branch (`:319-321`): add `ENTRY_READ_FAILED=1`.
   - `detect_exports` (`:570`): `[ "$rc" -ne 0 ] && { log_warn_always "…"; EXPORTS_READ_FAILED=1; }`. Keep it a plain statement that cannot trip errexit; mirror the existing `[ … ] && …` form exactly or use an `if`.
   - `_run_gens`: reset both to 0 next to `STACK_READ_FAILED=0`.
   - `_build_project_md`, after the Stack keep block:
     - Entry: same shape as Stack, with prefix `'- **Entry points:** '` and placeholder `(auto-detected)`, warning `"package.json read failed — kept the existing Entry points line unchanged"`.
     - Exports: `old_exports=$(sed -n '/^## Exports$/,$p' <<< "$old_block" | sed '1,2d;$d')`, i.e. the body between the `## Exports` heading plus its blank line and the END marker, which is how the emit group writes it (`:850-855`). Count the headings with `n=$(grep -c '^## Exports$' <<< "$old_block") || true`: grep exits 1 on a zero count, which would trip the ERR trap and turn today's rc 0 into rc 1, a stricter run (red-team M4). Then compare with `[ "$n" = 1 ]`. Keep it only when `old_block` contains exactly one `^## Exports$` line and `old_exports` is non-empty and is not exactly the template placeholder `(auto-generated from code — endpoints, public functions, CLI commands)`. Then `exports=$old_exports` plus a warning `"… kept the existing Exports section unchanged"`. Compute `old_block` once for all three keeps (hoist it out of the Stack branch). If a flag is set but nothing can be kept (Entry or Exports), print `log_warn_always "package.json read failed — could not keep the existing <Entry points line|Exports section>; wrote partial data"`.
   GOTCHA: with `set -e` live, every `grep`/`sed` in the keep code must be in an `|| var=""` or `if` form, as `:806` does.
   GOTCHA: a user-edited Exports body that contains an AUTO-GEN marker line was already rejected by `_validate_generated` on the previous run. Rely on the validator; do not add a second check.
7. **ADD tests T9-T12** after X-B66 (helper: extend `stack_pkg` or a new `entry_pkg` fixture with `"main":"srv.js","scripts":{"start":"node srv.js","build":"tsc"}`), then make `package.json` malformed (`echo '{"main":' > package.json`).
   - T9: rc 0, both "kept the existing …" warnings, the Entry line still contains `srv.js`, PROJECT.md still contains `npm run build`.
   - T10: restore the valid JSON with `start` removed → rc 0, the Entry line no longer contains `npm start`.
   - T11: fresh `--init` with malformed package.json → rc 0, Entry line ≠ `(auto-detected)`. With no `src/a.py`, accept whatever the partial generator gives; assert only that the placeholder text is not kept for Entry or Exports.
   - T12: the X-B63 grep shim (package.json grep exit 2, jq fine) → Entry/Exports regenerate (no "kept the existing Entry" warning).
   VALIDATE: `bats tests/scripts/gen-ai-context-sandbox.bats`
8. Commit B: `fix(gen-ai-context): per-operand X-L6 lint; keep Entry points/Exports on a failed package.json read (#419)`

## 14. Testing Strategy

| ID | Name (bats) | Asserts |
|---|---|---|
| T1 | `X-B67: --init on a dangling PROJECT.md symlink refuses (rc 1), link and missing target untouched (#412)` | rc 1, `-L`, readlink same, target absent, fc_clean |
| T2 | `X-B68: --init on a live PROJECT.md symlink refuses (rc 1), target bytes unchanged` | rc 1, cmp target |
| T3 | `X-B69: --update on a live PROJECT.md symlink refuses (rc 1), link and target unchanged, no temps` | rc 1, `-L`, cmp, fc_clean |
| T5-T8b | inside `X-L6` self-tests | flagged/unflagged as §13 step 5 |
| T9 | `X-B70: malformed package.json: --update keeps the stored Entry points line and Exports section, rc 0 (#419)` | warnings, lines kept |
| T10 | `X-B71: after a kept run a valid package.json regenerates Entry points/Exports` | converges |
| T11 | `X-B72: --init with malformed package.json never keeps the template placeholders` | placeholder absent |
| T12 | `X-B73: a Stack-only grep failure does not freeze Entry points/Exports` | no Entry/Exports keep warning |

Edge cases: running as root (`skip_root` is not needed; no chmod 000 here); `--quiet` (the refusal and the warnings use `log_fatal` and `log_warn_always`, so they print anyway; assert in T3 with `--quiet` as a second run).

## 15. Docs Impact

CHANGELOG (red-team L6): `CHANGELOG.md` [3.0.3] says "Entry points and Exports are not kept on a failed `package.json` read … tracked separately", which this PR makes false. Do not edit the released 3.0.3 entry. Add under `## [Unreleased]` (create it above `## [3.0.3]` if absent) a `### Fixed` entry with two bullets:
- #412: a PROJECT.md symlink is refused by `--init`/`--update` (rc 1, link and target unchanged). This is a stricter outcome by design: today the run replaces the link silently.
- #419: per-operand X-L6 lint; Entry points/Exports kept on a failed package.json read, with the accepted residual from I-KEEP-ALL; `--` added at `:192` and `:401`.

Script header comment (top of `scripts/gen-ai-context.sh`), if it lists the modes' failure behaviour: add one line, "PROJECT.md must be a regular file; a symlink is refused". There is no `packages/docs/` in this repo, so no docs pages. README: N/A — checked with `grep -n 'gen-ai-context' README.md`; the implementer reruns that, and if README describes `--update` failure behaviour, adds the same one line.

## 16. Gate Compliance

Gate Compliance: N/A. Enumerated: no web pages, no `/api` routes, no schema/entities, no feature flags or billing, no `.github/**` or gate/policy files. The change touches one bash script used by `/prp-core:prp-cleanup`/`prp-project-context`, and its bats tests, which CI already runs (`ci.yml` "bats tests").

## 17. Validation Commands

1. Static: `bash -n scripts/gen-ai-context.sh` and `command -v shellcheck >/dev/null && shellcheck -S warning scripts/gen-ai-context.sh || true`
2. Unit: `bats tests/scripts/gen-ai-context-sandbox.bats` (baseline 116 ok / 0 not ok; expect 116 + 7 new = 123 ok)
3. Full suite: `bats tests/scripts/` and `bash tests/run-all` if present as the CI entry (read `.github/workflows/ci.yml` "bats tests" job and run the same command)
4. Database: N/A
5. Browser: N/A
6. Manual: rerun the two §3 repros in a scratch dir → rc 1 and the link still a link (`stat -c %F PROJECT.md` = `symbolic link`)

## 18. Confidence Score

9/10 (Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1, since the T11 partial-generator output depends on fixture contents)

## 19. Acceptance Criteria

- [ ] T1-T3 pass; removing either `-L` guard turns its test red
- [ ] X-L6 passes on the shipped script; T5-T8b behave as specified
- [ ] T9-T12 pass; X-B61..X-B66 unchanged and green
- [ ] Full bats file green (≥123 ok, 0 not ok); CI "bats tests" green at the PR head
- [ ] Two commits, one per issue; ≤400 counted lines

## 20. Completion Checklist

- [ ] L1 static · [ ] L2 unit · [ ] L3 full suite · [ ] L4/L5 N/A · [ ] L6 manual repro

## 21. Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| New lint flags a real script line | M | L | fix the line with `--`/`./` (§13 step 4 gotcha); never widen allow-list |
| Exports extraction drifts from the emit group format | L | M | extraction mirrors `:850-855`; T9 + T10 round-trip |
| errexit trips in keep code | M | H | `\|\| var=""` forms; T9 runs the path |
| Someone relies on `--update` through a symlink | L | L | the clear refusal message says what to do |

## 22. Threat model / Out of scope

Inputs: PROJECT.md (path and type: controlled by the repo owner or any committer), package.json (committers), the script itself (maintainers). The plan defends against a committed symlink at PROJECT.md and a malformed or unreadable package.json. Out of scope: a race where PROJECT.md becomes a symlink between the `-L` check and the final `mv`. That needs a concurrent local attacker in the working tree, and the `mv` replaces the link itself (rename semantics, measured), so it cannot write outside the repo. Also out of scope: a symlinked project directory, and hosts without `jq`. CI and self-hosted runners are in scope.

## 23. Baseline

- `bats tests/scripts/gen-ai-context-sandbox.bats` at 6c075b9: **116 ok, 0 not ok, rc 0** (psak, 2026-12-17, log `~/.task-state/psak/tmp/pf412-baseline.tap`).
- Repro #412 at 6c075b9: dangling link + `--init` → rc 0, PROJECT.md became a regular file, target not created. Live link + `--update` → rc 0, PROJECT.md became a regular file, `real.md` unchanged (stale).
- Callers: `do_init`/`do_update` are called only from the mode dispatch in the script. `x_l6_lint` is called only by the `X-L6` test. `detect_entry_points`/`detect_exports` are called only from `_run_gens` (`grep -n 'detect_entry_points\|detect_exports\|x_l6_lint' -r scripts tests`, ck MCP was down this session).
