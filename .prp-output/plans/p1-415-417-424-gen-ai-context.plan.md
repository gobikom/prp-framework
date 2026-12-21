---
status: pending
runner: bats
mode: full
---

# Plan: batch P1 — gen-ai-context fail-closed on subshell failures (#415), --check false ERROR + markerless --init line (#417), --check symlink message (#424)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

Worktree `/home/goko/wt/pf-p1`. Branch `batch/p1-415-417-424`, cut from origin/main b1a6c39 (pf 3.0.4). Upstream is unset. Push with `git push origin HEAD:refs/heads/batch/p1-415-417-424`.

One PR, **three commits, one per issue, in this order**: #417, then #424, then #415. Each commit carries its own `Closes #N`. The total stays at or under 400 counted lines.

Ordering rationale: #417 removes the false ERR firing. #415 then turns every ERR firing inside a subshell into a refusal, so #417 must land first.

## 1. Summary

- **#415.** `scripts/gen-ai-context.sh` runs under `set -Eeuo pipefail` + `inherit_errexit`, with an ERR trap (`_on_err`).
  - Inside a command substitution in argument position (`"x $(tool)"`, `local v=$(tool)`), a failing tool fires the ERR trap **in the subshell only**. The subshell prints "ERROR: … PROJECT.md not changed" and exits, but the parent carries on and writes PROJECT.md.
  - **Red-team finding (2026-12-21):** on b1a6c39 no such site remains in the `--update`/`--init` path. Every `$(` is a plain assignment, where the parent's ERR fires (:347's array `+=` included), or conditional, where no ERR fires. The #414 `basename` case became `${f##*/}`.
  - So #415 is a **guard for future sites plus a lint**, not a fix for a live site:
    - (a) the subshell's ERR trap leaves a sentinel file in the run's private temp dir, and `_build_project_md` refuses the write (rc 1, PROJECT.md untouched) when the sentinel exists;
    - (b) lint X-L7 freezes the shape of every `$(`, so a new argument-position or conditional site needs an explicit allowlist entry.
  - The PR-A1 attempts (#411/#413/#414) hit the review cap fixing one site at a time. This is one mechanism plus one lint.
- **#417.**
  1. `--check` prints a false "ERROR: a command failed" when the AUTO-GEN block has no backticked `dir/` entry: `grep -oE` exits 1 inside the reverse-scan process substitution. Fix: grep rc 1 is "no match", not a failure.
  2. A markerless `--init` exits before do_init prints its "✅ Created PROJECT.md" line. Fix: return to do_init instead of `exit 0`.
- **#424.** `--check` on a **dangling** PROJECT.md symlink says "does not exist (run: --init)", but `--init` refuses a symlink, so the hint loops.
  - Fix, message only: a dangling symlink gets its own fatal message, with **exit 1 as today**.
  - A live symlink gets a stderr warning, with the **exit code unchanged**.
  - No path becomes stricter.

## 2. User Story

As a repo owner running `gen-ai-context.sh --update` from a post-merge hook or by hand, I want a tool failure anywhere in generation to leave PROJECT.md untouched with rc 1, so that an incomplete AUTO-GEN block is never committed as if it were fresh.

## 3. Problem / Solution

- **Problem (measured, bash 5.2.21 on goko).** Probe `~/.task-state/psak/tmp/p1probe` (copied into §8):
  - `echo "A $(false; echo x)"` fires ERR with `BASH_SUBSHELL=1`, and the parent continues with rc 0.
  - The same holds for `local v=$(false)`, for `"$(printf a | grep zz | cat)"` and for a process substitution.
  - Inside a **conditional context** (`if [ -n "$(…)" ]`, `[ … ] && …` in a non-final position) the ERR trap does **not** fire in the subshell at all.
- **Solution.**
  - `_on_err` gains a sentinel write when `BASH_SUBSHELL > 0`.
  - `_build_project_md` checks the sentinel right before `_validate_generated`.
  - A lint test freezes the set of conditional-context `$(` sites (which the sentinel cannot see) to an allowlist with a reason for each entry.

## 4. Invariant

**Invariant (I-SUB):** in `--update` and `--init`, if any command fails with the ERR trap live **before the `mv` that replaces PROJECT.md** (in the parent shell or in any command substitution, at any depth), the run exits 1 and PROJECT.md is byte-identical to before. For `--init`, PROJECT.md stays absent.

By bash's design, two things run without errexit or the ERR trap:
- a `$( )` whose status is consumed by `||`, `&&`, `if` or `!`;
- every function body called from such a context (for example `_validate_generated` under `if !`).

X-L7 makes every `$(` either a statement-initial `NAME=$(…)` (optionally followed by `|| <handler>`) or an exact-text allowlist entry with a reason. A failure after the `mv` (the post-write log lines, e.g. `> /dev/full`) is outside I-SUB. There `_on_err` must say that PROJECT.md WAS written (`_WRITTEN=1`, set right after the `mv`), never "not changed".

**Verified by:**
- T-SUB1..T-SUB4 (§14). They run a **planted copy** of the script: the test copies `scripts/gen-ai-context.sh` into `$BATS_TEST_TMPDIR` and inserts `: "$(dirname -- "$f")"` on the line after the :347 `entries+=` line, then asserts the insertion happened (grep -c == 1).
  - A PATH `dirname` shim then fails for `*__main__.py`.
  - The test asserts rc 1, `cmp` against the saved PROJECT.md, and the sentinel-specific stderr line.
  - Red-team probe: unpatched main + plant gives rc 0 and PROJECT.md CHANGED; plan-patched + plant gives rc 1 and unchanged. So the mutation "delete the sentinel write" turns T-SUB1 red.
  - The unplanted :347 site already fails closed on main. Pin that as T-SUB2, and do not use it as sentinel evidence.
- X-L7: the lint over conditional-context `$(` sites, with negative self-tests.
- The full `gen-ai-context-sandbox.bats` suite stays green (no false refusals).
- Real-input sample (§24): `--update` on 60 real repos gives rc 0 and 0 ERROR lines on main, and must stay rc 0 with the sentinel.

**I-417 (no false ERROR):** `--check` on a block with no backticked `dir/` entry prints no `ERROR:` line, and its exit code is unchanged. grep rc ≥ 2 still fires ERR as today.

**I-424 (not stricter):** `--check`'s exit code on every PROJECT.md shape is unchanged versus main. Only stderr text changes: dangling → a new message, still exit 1; live symlink → a warning plus the same exit as following the link today.

### Invariant coverage table

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| argument-position `$(` fails in a generator (`dirname` at :347) | rc 1, PROJECT.md unchanged, sentinel line | T-SUB1 | delete the `: > "$_GEN_DIR/failed"` line in `_on_err` |
| `local v=$(…)`-shaped / plain assignment in the parent fails | rc 1 (parent ERR, as today) | T-SUB2 (existing behaviour pinned) | remove `set -E` |
| subshell failure under `--init` | rc 1, no PROJECT.md, no `.init.` temp left | T-SUB3 | move the sentinel check after the `mv` |
| no subshell failure (clean real repo) | rc 0, written | T-SUB4 + whole suite | make the sentinel check unconditional |
| sentinel cannot be created (gen dir removed mid-run) | subshell `_on_err` still prints its line; the parent proceeds (documented residual, §23) | — (Threat model) | — |
| `--check` with no backticked dir entry | no `ERROR:` on stderr, exit as main | T-417a | revert the grep `|| [ "$?" -eq 1 ]` guard |
| `--check` with grep rc 2 in the reverse scan | ERR fires as today | T-417b (grep shim exits 2) | change the guard to `|| true` |
| markerless `--init` | prints "Created PROJECT.md", rc 0 | T-417c | restore `exit 0` |
| `--check`, dangling symlink | new message, exit 1 | T-424a | delete the `-L` branch |
| `--check`, live symlink | warning on stderr, exit == main's exit for the same content as a regular file | T-424b | make the warning branch `exit 1` |
| conditional-context `$(` site added without an allowlist entry | X-L7 red | X-L7 self-test | empty the allowlist |

## 5. Design Alternatives

### Boundary cases (task table)

| # | Case |
|---|---|
| BC1 | `$(…)` in argument position in a generator: the tool fails |
| BC2 | `local v=$(…)` inside a generator function: the tool fails |
| BC3 | a pipeline inside `$(…)` with pipefail: a middle element fails |
| BC4 | a nested `$(… $(…) …)`: the inner one fails |
| BC5 | a `$(…)` in a conditional context (`if`, a non-final `&&`/`||`, `!`): the tool fails |
| BC6 | the subshell fails under `--init` (a template temp file exists) |
| BC7 | no failure anywhere (real repos): must still write |
| BC8 | `--check` path: no stricter verdicts, no false ERROR |

### D1: ERR-trap sentinel + conditional-site allowlist lint (SELECTED)

Invariant: I-SUB, as in §4.

| Boundary case | Handled how | Test |
|---|---|---|
| BC1 | the subshell ERR writes the sentinel; the parent refuses before validate | T-SUB1 |
| BC2 | same; `local` keeps the ERR trap with `set -E` (probe D) | T-SUB1 variant via the shim on a `local x=$(…)` site, or covered by T-SUB1 if there is no such generator site; X-L7 counts |
| BC3 | pipefail inside the subshell gives a nonzero pipeline, then ERR (probe F) | T-SUB2b (a `tr` shim exiting 1 inside a pipeline `$(…)`, if a generator site exists; else documented in the coverage note) |
| BC4 | `set -E` is inherited at every depth; the sentinel path is absolute | covered by the BASH_SUBSHELL>0 test (any depth) |
| BC5 | not covered by the trap (bash semantics): frozen by the X-L7 allowlist, and each listed site already handles its rc explicitly (`if ! x=$(find …)` warns at :365/:484) | X-L7 |
| BC6 | the sentinel check precedes chmod/mv; `_on_exit` removes the `.init.` temp | T-SUB3 |
| BC7 | the sentinel never exists when no ERR fired | T-SUB4 + real-repo sample |
| BC8 | the sentinel is checked only in `_build_project_md`; `--check` never reads it | T-417a/b, T-424a/b, whole suite |

Est. changed lines: about 150 (script about 25, bats about 110, CHANGELOG about 8). Files: `scripts/gen-ai-context.sh`, `tests/scripts/gen-ai-context-sandbox.bats`, `CHANGELOG.md`.
Covers all boundary cases: yes (BC5 through the allowlist).
Channels trusted: none new (the sentinel lives in the run's own `mktemp -d` dir, mode 0700).

### D2: site-by-site rewrite plus a whole-line-assignment lint (issue option B)

Invariant: I-SUB.
- BC1–BC4: rewrite every `$(` into `x=$(…)` whole-line form, with a lint forbidding any other shape.
- BC5: the lint must also forbid conditional use. That touches about 86 sites.
- Est. 500–900 lines across 2–3 stacked PRs.
- Covers all boundary cases: yes, in principle. This is the family that capped three times (#411/#413/#414).
- Channels trusted: none.

### D3: rewrite the generator in another language (option C)

Covers all: yes. Est. over 1500 lines. Channels trusted: none. It changes the install surface (a runtime dependency).

**SELECTED:** D1 — rule step 3 decided. All three cover the boundary-case table and none trusts a new channel; D1 is the smallest.
**REJECTED:** D2 — step 3 (about 5× larger; it repeats the capped family). D3 — step 3 (over 10× larger, plus a new runtime).

## 6. Metadata

- Type: BUG_FIX (×3). Complexity: MEDIUM. Systems: `scripts/gen-ai-context.sh` (installed into every repo as `.prp/scripts/gen-ai-context.sh`).
- Runner: bats 1.13.0 (CI pins it; goko has the same). Shell: bash ≥ 4.4 (inherit_errexit).
- Type Check: N/A (bash). Lint: `bash -n scripts/gen-ai-context.sh`, plus X-L4/X-L5/X-L6/X-L7 in the suite.
- Test: `bats tests/scripts/gen-ai-context-sandbox.bats`. Full: `bats -r tests/` (CI runs every suite).
- Build: N/A (no adapters are generated from this script; confirm with `git diff --stat` that only the three files change).
- Tier: gate — the fail-closed invariant on a generator script plus a new lint (parser-adjacent; Phase 4.1 trigger).

## 7. UX

```
BEFORE  --update, a tool fails inside an argument-position "$(…)" (none exists today; a future site, simulated by the plant):
  stderr: ERROR: a command failed (exit 1, line N) while generating Entry points; PROJECT.md not changed
  rc 0, PROJECT.md WRITTEN      ← the message lies
AFTER
  stderr: ERROR: a command failed (exit 1, line 347) while generating Entry points; PROJECT.md not changed
          ERROR: a command failed inside a subshell (see above); PROJECT.md not changed
  rc 1, PROJECT.md byte-identical
```

| Where | Before | After |
|---|---|---|
| `--check`, block without a backticked dir | false `ERROR:` line, exit per verdict | no `ERROR:` line, same exit |
| `--init`, markerless template | "No AUTO-GEN markers… Skipping update." only | "Template has no AUTO-GEN markers — created without generated sections" + "✅ Created PROJECT.md for X" |
| `--check`, dangling PROJECT.md link | "does not exist (run: --init)" → --init refuses (loop) | "PROJECT.md is a dangling symlink — replace it with a regular file (--init refuses a symlink)", exit 1 |
| `--check`, live PROJECT.md link | silent follow | ⚠ "PROJECT.md is a symlink — --update/--init refuse it; checked through the link", same exit |

## 8. Mandatory Reading

- P0 `scripts/gen-ai-context.sh`:
  - 14-19: header, `set -Eeuo pipefail`, inherit_errexit, and the "Out of scope … tracked in #415" comment, which this PR rewrites.
  - 596-631: `_on_err`, `_rm_tmp`, `_on_exit`, the traps.
  - 634-656: `_mk_gen_dir`, `_run_gens`.
  - 725-763: `do_init`.
  - 861-975: `_build_project_md`; note the markerless branch at 872-880 and the write group + validate + mv at 935-970.
  - 981-997: `do_check` head.
  - 1102-1116: the reverse scan.
- P0 `tests/scripts/gen-ai-context-sandbox.bats`:
  - 1-24: setup/teardown.
  - 150-186: the PATH `find` shim pattern (J4). Mirror it.
  - 2159-2300: `x_l6_lint` and X-L6 with its negative self-tests. Mirror them for X-L7.
- P1 the probe result (bash 5.2.21, `set -Eeuo pipefail`, an ERR trap writing a sentinel when `BASH_SUBSHELL>0`):
  ```
  A: echo "A $(false; echo x)"               → ERR sub=1, marked
  B: [ -n "$(f)" ] && echo                   → NO ERR (conditional), not marked
  C: if [ -n "$(false; echo y)" ]; then      → NO ERR, not marked
  D: local v=$(false)                        → ERR sub=1, marked
  E: done < <(printf a | grep zz | cat)      → ERR sub=1, marked (async: the parent may read EOF first)
  F: echo "F $(printf a | grep zz | cat)"    → ERR sub=1, marked
  ```
  With `inherit_errexit` (already on at :19) a subshell stops at its first failure. Without it, case A would also print `x`; both leave the sentinel.

## 9. Patterns to Mirror

- ERR trap (SOURCE: codebase `scripts/gen-ai-context.sh:601-610`):
  ```bash
  _on_err() { # LINENO
      local rc=$?
      trap - ERR
      if [ "$_SINK_FAIL" -eq 1 ]; then
          printf 'ERROR: output sanitizer failed while generating %s; PROJECT.md not changed\n' "${_GEN_NAME:-output}" >&2
      else
          printf 'ERROR: a command failed (exit %s, line %s)%s; PROJECT.md not changed\n' "$rc" "$1" "${_GEN_NAME:+ while generating $_GEN_NAME}" >&2
      fi
      exit 1
  }
  ```
- Temp cleanup list (SOURCE: :621-623). Add `"$_GEN_DIR/failed"` to the `_rm_tmp` call **before** `rmdir`.
- Fatal before write (SOURCE: :964-966): `if ! _validate_generated …; then exit 1; fi`.
- grep rc discipline (SOURCE: :923-924): `rc=0; old_line=$(grep …) || rc=$?; [ "$rc" -le 1 ] || …`.
- PATH shim test (SOURCE: bats :167-182). Copy this shape:
  ```bash
  REAL_FIND=$(command -v find)
  mkdir -p .shim-bin src/main/java
  cat > .shim-bin/find <<SH
  #!/usr/bin/env bash
  if [ "\$1" = "src/main/java" ]; then … exit 1; fi
  exec "$REAL_FIND" "\$@"
  SH
  chmod +x .shim-bin/find
  export PATH="$PWD/.shim-bin:$PATH"
  ```

## 10. Files to Change

| File | Action | Insert at |
|---|---|---|
| `scripts/gen-ai-context.sh` | UPDATE | header comment 15-18 (#415); `_on_err` 601-610; `_on_exit` 621-623; `_build_project_md` 872-880 (#417-2) and before 964 (#415); `do_check` before 994 (#424); reverse scan :1115 (#417-1) |
| `tests/scripts/gen-ai-context-sandbox.bats` | UPDATE | append the new tests at the end (before the X-L* block or after it; keep the X-L* group together) |
| `CHANGELOG.md` | UPDATE | under `## [Unreleased]` (:34), one bullet per issue, in that issue's commit |

## 11. Integration Points

- `_on_err` runs in every shell via `set -E`. The new line only acts when `BASH_SUBSHELL > 0` **and** `_GEN_DIR` is non-empty **and** it is a directory.
- `_GEN_DIR` is set by `_mk_gen_dir`, which `_run_gens` calls for `--update`/`--init` and `do_check` calls for `--check`. `_build_project_md` is the only reader of the sentinel.
- `_on_exit` already removes the named files in `_GEN_DIR` and then `rmdir`s it. A leftover sentinel would make `rmdir` print a WARNING, which is why `failed` must be on the list.

## 12. NOT Building

- No change to `--check` verdicts or exit codes, and `--check` does not read the sentinel (not stricter, นุด's rule).
- No site-by-site rewrite of the 86 `$(` sites (D2).
- No `wait` on process substitutions: the only one (:1115) is in `--check`, outside I-SUB.
- No change to the installed copies in other repos. They pick this up on the next pf release and install (P4 bumps the version).

## 13. Step-by-Step Tasks

### Commit 1 — #417 (`fix(gen-ai-context): no false ERROR from --check reverse scan; markerless --init says Created (#417)`, body `Closes #417`)

1. **UPDATE `:1115`.**
   - IMPLEMENT: replace `grep -oE '`[^`]+/`'` inside that pipeline with `{ grep -oE '`[^`]+/`' || { r=$?; [ "$r" -eq 1 ] || exit "$r"; }; }`. grep rc 1 (no match) becomes success, and rc ≥ 2 exits that pipeline element with grep's own rc, so exactly one ERR line is printed, with `exit 2`. Edit with the Edit tool (backticks).
   - GOTCHA: not `|| true`, and not `|| [ "$?" -eq 1 ]`. The red-team probe showed the latter prints the ERR line twice and loses rc 2. T-417b pins that rc 2 still errors, once, with `exit 2`.
   - VALIDATE: T-417a, T-417b.
2. **UPDATE `_build_project_md` markerless branch (872-880).**
   - Print "No AUTO-GEN markers found in PROJECT.md. Skipping update." only on the `--update` path (`src == PROJECT_MD`).
   - On the `--init` path, after the `mv`, print `log_c "$YELLOW" "Template has no AUTO-GEN markers — created PROJECT.md without generated sections"` and `return 0` instead of `exit 0`. do_init then prints its "✅ Created PROJECT.md for …" line.
   - The `--update` path keeps `exit 0`.
   - GOTCHA: existing tests at bats :424/:469/:486/:504/:532 assert "Skipping update" is absent in other cases; keep that wording unchanged for `--update`.
   - VALIDATE: T-417c, plus the whole suite.
3. **Tests T-417a/b/c.**
   - T-417a: build a fixture whose AUTO-GEN block has no backticked `x/` entry (reuse the existing `mk_markerless`/X-B53 helpers where they fit), then `run --check`. Assert `status -eq 0` (main also exits 0 here, per the red-team probe) and that the output has no `ERROR:`.
   - T-417b: a grep shim that exits 2 only for `-oE` with the backtick pattern. Assert exactly one line matching `ERROR: a command failed (exit 2`.
   - T-417c: a markerless template (copy templates, strip both AUTO-GEN marker lines), then `--init` → rc 0, stdout has `Created PROJECT.md`, PROJECT.md exists.
4. **CHANGELOG** bullet for #417.

### Commit 2 — #424 (`fix(gen-ai-context): --check names a PROJECT.md symlink instead of looping on --init (#424)`, body `Closes #424`)

5. **UPDATE `do_check`, before the `[ ! -f "$PROJECT_MD" ]` test.**
   ```bash
   if [ -L "$PROJECT_MD" ] && [ ! -f "$PROJECT_MD" ]; then
       log_fatal "PROJECT.md is a symlink that does not resolve to a regular file — replace it with a regular file (--init refuses a symlink)"
       exit 1
   fi
   if [ -L "$PROJECT_MD" ]; then
       log_warn_always "PROJECT.md is a symlink — --update and --init refuse it; checked through the link"
   fi
   ```
   - The exit for these link shapes stays 1. That was main's exit too (the `! -f` branch exits 1). This covers dangling links, links to a directory and links to an unreadable target, and every one of these shapes gets the same accurate message (red-team finding 6).
   - VALIDATE: T-424a/b.
6. **Tests.**
   - T-424a: `ln -s nowhere PROJECT.md`; `run --check` → status 1, output has `does not resolve to a regular file`, output lacks `run: gen-ai-context.sh --init`. Repeat with `mkdir d; ln -s d PROJECT.md` (a link to a directory): same assertions.
   - T-424b: `--init`, `mv PROJECT.md real.md`, `ln -s real.md PROJECT.md`; record `run --check` status S1. Replace the link with a copy (`rm PROJECT.md; cp real.md PROJECT.md`) and record status S2. Assert S1 == S2, and that the first run's stderr has `is a symlink`.
7. **CHANGELOG** bullet for #424.

### Commit 3 — #415 (`fix(gen-ai-context): a tool failure inside a subshell refuses the write (#415)`, body `Closes #415`)

8. **UPDATE `_on_err`.** After `trap - ERR`, before the printf:
   ```bash
   if [ "${BASH_SUBSHELL:-0}" -gt 0 ] && [ -n "$_GEN_DIR" ] && [ -d "$_GEN_DIR" ]; then
       : > "$_GEN_DIR/failed" || printf 'WARNING: could not record a subshell failure\n' >&2
   fi
   ```
9. **UPDATE `_on_exit`.** Add `"$_GEN_DIR/failed"` to the `_rm_tmp` list.
9b. **Sentinel reach (red-team finding 4).**
    - Call `_mk_gen_dir` at the top of `do_init` and `do_update`, before their first `$(`.
    - `_run_gens` reuses an existing `_GEN_DIR` instead of creating a second one: `[ -n "$_GEN_DIR" ] || _mk_gen_dir`. Read `_mk_gen_dir` first and keep its check-mode path untouched.
    - The markerless `--init` branch also checks the sentinel before its `mv`.
9c. **`_WRITTEN` flag (red-team finding 3).**
    - Set `_WRITTEN=1` on the line right after each `mv` that replaces or creates PROJECT.md.
    - In `_on_err`, when `_WRITTEN=1`, the message reads `ERROR: a command failed (exit N, line L) after PROJECT.md was written`, never "not changed".
    - Test T-SUB5: `run bash -c '"$SCRIPT" --update > /dev/full'`. Assert that the output does not contain `not changed`.
10. **UPDATE `_build_project_md`.** Immediately before `if ! _validate_generated "$tmp_md" …` (:964):
    ```bash
    if [ -e "$_GEN_DIR/failed" ]; then
        printf 'ERROR: a command failed inside a subshell (see above); PROJECT.md not changed\n' >&2
        exit 1
    fi
    ```
    The check goes after `_test_corrupt` and before validate/chmod/mv. `_on_exit` removes `$tmp_md` (it is `_TMP_MD`) and `_INIT_TMP`.
11. **UPDATE the header comment 15-18.** Replace the "Out of scope … tracked in #415 …" lines with:
    "Fail-closed on a tool failure (#415, I-SUB): a command that fails with the ERR trap live, in the parent or in any $( ) at any depth, makes --update/--init exit 1 with PROJECT.md unchanged (the subshell's ERR trap leaves $_GEN_DIR/failed, checked before the write). Bash runs no ERR trap in a conditional context; every $( ) there is listed in the X-L7 allowlist and handles its own status."
12. **Tests.**
    - T-SUB1 runs on the PLANTED copy (§4 Verified by).
      - Setup: a `dirname` shim that exits 1 when `$2` ends in `__main__.py`; `mkdir pkg; touch pkg/__main__.py`; `--init` with the real script, then `cp PROJECT.md before.md`.
      - Run: the shim on, then `run bash "$PLANTED" --update`.
      - Expect status 1, `cmp PROJECT.md before.md`, output containing `failed inside a subshell`, and `ls -A` showing no `.PROJECT.md.gen.*` and no `PROJECT.md.tmp.*` left.
    - T-SUB2 runs on the UNPLANTED live script with the same shim.
      - Expect status 1 and PROJECT.md unchanged. This pins today's parent-shell fail-closed at :347.
    - T-SUB3 runs `--init` on the PLANTED copy with the same shim.
      - Expect status 1, `[ ! -e PROJECT.md ]`, and no `PROJECT.md.init.*` left.
    - The mutation self-check for the sentinel runs against the planted copy.
    - T-SUB4: no shim → `--update` status 0 (a regression guard; the whole suite also covers this).
    - X-L7 (inverted, per red-team finding 2) is a lint in the same awk style as `x_l6_lint`.
      - **Allowed shape:** every line outside comments and heredocs that contains `$(` must match a statement-initial `^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=\$\(`, optionally followed later on the line by `|| <handler>`.
      - Every other line containing `$(` must be in a frozen allowlist of exact line texts, each with a `# reason`.
      - The red-team measured about 7 such lines today: 142, 347, 365, 484, 715, 1061, 1088. The implementer re-measures and lists the exact texts.
      - Multi-line `$(` continuations count as part of their starting statement.
    - X-L7 negative self-tests. Each planted line must be flagged:
      - `emit_line "$(tool)"`
      - `local v=$(tool)`
      - `[ -n "$(tool)" ] && x`
      - `if [ -n "$(tool)" ]; then`
    - Tamper test: emptying the allowlist must make the live script fail.
13. **CHANGELOG** bullet for #415. It also says the header out-of-scope note is replaced.

## 14. Testing Strategy

| Test | Covers |
|---|---|
| T-417a | I-417 no false ERROR |
| T-417b | grep rc 2 still fails (not masked) |
| T-417c | markerless --init Created line |
| T-424a | dangling link message, exit 1 |
| T-424b | live link: same exit as a regular file (not stricter) |
| T-SUB1 | BC1 (+BC3/BC4 by mechanism) |
| T-SUB2 | parent-shell failure still rc 1 |
| T-SUB3 | BC6 |
| T-SUB4 | BC7 |
| X-L7 | BC5 freeze |

Mutation self-check (record it in the PR body): for each row in the §4 coverage table, apply the mutation, run that test, confirm it goes red, then revert. At minimum: the sentinel line deleted (T-SUB1 red), the `-L` branch deleted (T-424a red), the grep guard changed to `|| true` (T-417b red).

## 15. Docs Impact

`CHANGELOG.md` only. `--help`/usage text is unchanged. Checked: `grep -rn gen-ai-context docs/ README.md` shows no doc describes these messages.

## 16. Gate Compliance

N/A, enumerated:
- no `packages/web`, no API routes, no schema, no entities, no flags or billing;
- a CLI script used by the post-merge flow, plus bats tests;
- CI runs every bats suite (`.github/workflows/ci.yml` "Run the bats suites"), and its name reconciliation requires every new `@test` name to be reported. Names must be unique.

## 17. Validation Commands

1. Static: `bash -n scripts/gen-ai-context.sh`.
2. Unit: `bats tests/scripts/gen-ai-context-sandbox.bats` — expect the baseline count + the new tests, 0 failures.
3. Full: `bats -r tests/` (or the CI command) — 0 new failures versus baseline.
4. Database: N/A.
5. Browser: N/A.
6. Manual/real input:
   ```bash
   for d in ~/.task-state/psak/tmp/p1-sample/*/; do
     (cd "$d" && git init -q 2>/dev/null; timeout 120 bash /home/goko/wt/pf-p1/scripts/gen-ai-context.sh --update >/dev/null 2>"$d/../$(basename "$d").err"; echo "$? $(basename "$d")")
   done | awk '$1!=0'
   ```
   Expect no output (all rc 0), and `grep -l 'ERROR' ~/.task-state/psak/tmp/p1-sample/*.err` empty.
   - NOTE: the sample copies were already `--update`d once on main, so a second run is an idempotent rewrite. rc 0 is still the check.
   - Delete only the `.err` files you created, by explicit name.

## 18. Confidence

9/10: Patterns 2, Gotchas 2, Integration 2, Validation 2, Testing 1. The X-L7 regex needs care, and the X-L6 self-test pattern is the model for it.

## 19. Acceptance Criteria

- [ ] I-SUB: T-SUB1/T-SUB3 green on the branch and red under the mutation "delete the sentinel write in `_on_err`" (recorded in the PR body).
- [ ] I-417, I-424 tests green; `--check` exit codes unchanged (T-424b, T-417a).
- [ ] X-L7 green on the live script; every self-test probe flagged.
- [ ] Whole gen-ai-context suite green; full bats suite: no new failures versus §24 baseline.
- [ ] Real-input sample: 60/60 rc 0, 0 ERROR lines.
- [ ] Three commits, one per issue, each with `Closes #N`; ≤ 400 counted lines.

## 20. Completion Checklist

Static ✔ · unit ✔ · full suite ✔ · real-input sample ✔ · mutation self-check recorded ✔ · CHANGELOG ✔.

## 21. Risks

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| A benign subshell ERR (grep rc 1 in argument position) now blocks writes | low (sample: 0 ERROR lines on 60 repos on main) | `--update` refuses in some repo | the sample run in §17 step 6; the fix is to guard that site's grep rc like :923, never to weaken the sentinel |
| `_GEN_DIR` unset when a subshell fails before `_run_gens` | n/a | — | pre-generator `$(` sites are plain assignments (the parent ERR already exits); the sentinel line is a no-op when `_GEN_DIR` is empty |
| X-L7 regex over/under-matches | medium | false red, or a site missed | negative self-tests; the allowlist holds exact line text, so an edited line is re-reviewed |

## 22. Technical Design

N/A (no API/DB).

## 23. Threat model / Out of scope

- Inputs: the repo tree being scanned (files and dir names), PATH tools (`find`, `grep`, `jq`, `dirname`, `tr`, `sed`), and env (`TMPDIR`, the `GEN_AI_CONTEXT_TEST*` test hooks). The repo owner controls all of them.
- Out of scope (unreachable by any listed input in CI or on self-hosted runners):
  - a process that deletes `$_GEN_DIR` (mode 0700, owned by the user) mid-run, which would stop the sentinel write. The subshell's own ERROR line still prints.
  - bash < 4.4.
- Conditional-context `$(` sites are outside the ERR trap by bash semantics. They are covered by X-L7 plus explicit rc handling, not by the sentinel.
- A failure after the `mv` (for example stdout to `/dev/full` in the post-write log lines) is pre-existing and outside I-SUB. With this change its message becomes truthful (`_WRITTEN`).
- `--quiet` still prints the live-symlink warning on stderr. That is intended: it is a warning, and the exit code does not change.

## Red-team record (2026-12-21, one adversary pass on the plan)

All 7 findings were applied:
1. T-SUB uses a planted copy, because :347 already fails closed on main.
2. X-L7 is inverted to a statement-shape lint plus an allowlist.
3. I-SUB is scoped to before the `mv`, and `_WRITTEN` makes the message truthful.
4. `_mk_gen_dir` is called early, and the markerless branch gets a sentinel check.
5. The #417 guard keeps grep's rc and prints one ERR line.
6. The #424 check is `-L && ! -f`.
7. T-417a asserts `status 0`.

Also confirmed: the EXIT trap does not run in a `$( )`, nested depth 2 writes the sentinel, `_sink_fatal` runs in the parent only, there are no false refusals today, and `--check` showed no leftover temp files over 10 runs.

## 24. Baseline

- Baseline suite: `bats tests/scripts/gen-ai-context-sandbox.bats` at b1a6c39, measured by psak 2026-12-21: **138/138 ok, 0 not ok, rc 0, 4m06s wall**. The implementer re-measures and records pass/total in the PR body.
- Real-input sample (psak, 2026-12-21): `git archive HEAD` copies of every `~/repos/*/*` repo with a PROJECT.md, plus `~/ops`: 60 repos. `--update` with main's script gave rc 0 for 60/60 and 0 `ERROR` lines (`~/.task-state/psak/tmp/p1-sample/results-main.txt`). The live repos' `--check` (61, 0 symlinks) gave 0 `ERROR: a command failed` lines.
- Callers of the changed symbols:
  - `_on_err` is used only by `trap '_on_err $LINENO' ERR` (:631).
  - `_on_exit` by `trap _on_exit EXIT` (:628).
  - `_build_project_md` by `do_init` (:757) and `do_update` (:776).
  - `do_check` by the mode dispatch at the end of the script.
  - `grep -n '_on_err\|_on_exit\|_build_project_md\|do_check' scripts/gen-ai-context.sh` lists exactly these.
