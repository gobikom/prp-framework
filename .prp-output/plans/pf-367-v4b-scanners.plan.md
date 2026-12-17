---
status: pending
runner: bats
mode: full
issue: gobikom/prp-framework#367 (part 2 of 2, "Fixes #367")
base: origin/main ed85121 (#416 merged: sinks, _validate_generated, goldens)
---

# Plan: gen-ai-context scanners — read errors visible, hostile names safe (gobikom/prp-framework#367 part 2)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

#416 shipped the output half of #367 (sinks, validation, goldens). This PR ships the input half, "single-file stack reads silent on error":

1. Each read of `package.json`, `go.mod` and `pyproject.toml` that today ignores its exit code (`2>/dev/null`, unchecked `awk`) warns on failure, also under `--quiet`, and is never read as "not found".
2. Every name taken from the filesystem (the `for dir in */` glob, Context Map entries) reaches `find` / `basename` as `./name` or after `--`, so a directory named `-L`, `--`, `(` or `!` cannot change how the command parses.
3. `--check` keeps origin/main's verdict (exit code) exactly. It only adds warnings. `--update` stops writing a Stack line built from a failed read: it keeps the stored line, the same way it already does for a failed recursive grep (#248).

The fail-closed abort on tool failure (#415) and the #417 Mediums are out of scope.

## User Story

As a maintainer running `gen-ai-context.sh --update/--check` on a repo with an unreadable manifest or odd directory names,
I want read failures to be reported and odd names handled as plain names,
so that PROJECT.md never silently loses a stack entry or a Context Map row.

## Problem / Solution

**Problem (measured at ed85121):**
- `scripts/gen-ai-context.sh:243-246`: the `jq` read of `engines.node` sets `jrc`, then drops it with no warning ("reads as no version").
- `:254`: `awk … go.mod` has no rc check. An unreadable go.mod gives `Go` with no version and no warning.
- `:259-263, :269`: `grep -q '"react"' package.json 2>/dev/null` — rc 2 (read error) reads as "not a React project".
- `:316-317`: `awk … pyproject.toml` has no rc check.
- `:461`, `:957`: `find "$dir" …` where `$dir` comes from the `*/` glob. A dir named `-L` makes `find` treat it as an option and scan `.` instead, and a dir named `(` or `!` is a find expression token: find errors out ("could not scan") or returns the wrong answer.
- `:977`: `basename "$entry"`, where `$entry` comes from PROJECT.md: an entry `-a` or `--help` is taken as an option.

**Solution:** a small helper for "read or warn" (`_read_fail`), rc checks at the 4 read sites, a `STACK_READ_FAILED` flag that `--update` honours the same way it honours `STACK_SCAN_FAILED`, `./` prefixes on the two `find` sites, `--` on `basename`, and one lint test that keeps them that way.

## Invariant

- **I-OPERAND:** each path operand the script passes to `find`, `ls`, `grep`, `basename`, `dirname`, `cat`, `head` or `tail` is a literal in the script source, starts with `./` or `/`, or follows `--`. A name taken from the filesystem or from PROJECT.md is never passed bare.
  **Verified by:** bats B25–B30 (hostile dir names, each `--update` then `--check`) and X-L6 (a static lint over the script, with negative self-tests).
- **I-READ:** a failed read of `package.json`, `go.mod` or `pyproject.toml` prints a warning naming the file. The warning is shown even under `--quiet`, and the failure is never read as "absent" for the Stack line (Entry points and Exports only warn; keeping them is a follow-up).
  **Verified by:** B31–B34.
- **I-VERDICT (no gate made stricter or looser):** for any tree, `--check`'s exit code equals origin/main ed85121's exit code on the same tree. This PR adds warnings only.
  **Verified by:** B31–B34 each run ed85121's script (`git -C "$REPO_ROOT" show ed85121:scripts/gen-ai-context.sh`) on the same tree and assert equal rc. G-GOLDEN stays byte-identical.
- **I-KEEP:** `--update` never writes a Stack line computed from a failed read. It keeps the stored line, exactly as the existing `STACK_SCAN_FAILED` path does (`:796-…`).
  **Verified by:** B31 and B33 (the stored `Node.js >=18` / `Go 1.22` line survives `--update`).

### Invariant coverage table

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| top-level dir `-L` with a `.py` inside | `--update` writes row `\| -L \| \`-L/\` \|`; `--check` rc 0 | B25 | drop the `./` in the map `find` |
| dir `--` | same | B26 | same |
| dir `(` | same | B27 | same |
| dir `!` | same | B28 | same |
| new dir `-L` not in map, `--check` | warns "Directory '-L/' not in Context Map", rc 1 (= origin's rc on a normal new dir) | B29 | drop the `./` in the check `find` |
| Context Map entry `\`-a/\`` | `--check` no basename error, rc equals origin's | B30 | drop `--` from `basename` |
| package.json chmod 000, stored `Node.js >=18` | warning names package.json (also `--quiet`); `--check` rc = ed85121 rc; `--update` keeps stored line | B31 | remove the warn in the jq arm / remove `STACK_READ_FAILED` check in update |
| package.json read error in framework greps (shim grep exit 2 on `package.json` only) | warning "could not read package.json"; no framework silently dropped from a written line | B32 | restore `2>/dev/null` with no rc check |
| go.mod chmod 000, stored `Go 1.22` | warning names go.mod; rc = ed85121 rc; `--update` keeps line | B33 | remove awk rc check |
| pyproject.toml chmod 000 | warning names pyproject.toml; entry rc = ed85121 rc | B34 | remove awk rc check |
| a new bare `find "$x"` / `basename "$x"` | X-L6 fails | X-L6 self-test | delete X-L6 |

## Design Alternatives

### Boundary cases (task table; every design is judged against this)

| # | Case |
|---|---|
| BC1 | dir name starting `-` (`-L`, `-x`) |
| BC2 | dir name `--` |
| BC3 | dir name that is a find expression token (`(`, `!`, `)`) |
| BC4 | Context Map entry starting `-` reaching basename |
| BC5 | unreadable package.json (jq read and grep reads) |
| BC6 | unreadable go.mod |
| BC7 | unreadable pyproject.toml |
| BC8 | `--check` rc unchanged vs ed85121 for BC1–BC7 trees |
| BC9 | `--update` keeps the stored Stack line on BC5/BC6 |
| BC10 | a future bare operand is caught |

### D1: inline fixes at each site + `_read_fail` helper + X-L6 lint
Invariant: I-OPERAND, I-READ, I-VERDICT, I-KEEP as stated.
| Boundary case | Handled how | Test |
|---|---|---|
| BC1–BC3 | `find "./$dir" …` at :461 and :957 (output only tested for non-empty; no strip needed) | B25–B29 |
| BC4 | `basename -- "$entry"` | B30 |
| BC5 | jq arm warns + `STACK_READ_FAILED=1`; framework greps go through `_pkg_has PATTERN LABEL` (rc 0 add, 1 none, else warn + flag) | B31, B32 |
| BC6 | `go_ver=$(awk …) || { _read_fail go.mod $?; go_ver=""; }` + flag | B33 |
| BC7 | pyproject awk rc check → `_read_fail` (entry points; no stack flag) | B34 |
| BC8 | `do_check` unchanged: still compares unless `STACK_SCAN_FAILED`; adds one `log_warn_always "Stack compared on partial data: a manifest read failed (see warnings above)"` when `STACK_READ_FAILED` | B31–B34 rc equality |
| BC9 | in `do_update`, the keep-stored-line branch condition becomes `[ "$STACK_SCAN_FAILED" -eq 1 ] \|\| [ "$STACK_READ_FAILED" -eq 1 ]` | B31, B33 |
| BC10 | X-L6 static lint | X-L6 |
Est. changed lines: ~240 (script ~45, tests ~180, CHANGELOG ~8) · Files: scripts/gen-ai-context.sh, tests/scripts/gen-ai-context-sandbox.bats, CHANGELOG.md
Covers all boundary cases: yes
Channels trusted: none (dir names, file contents and PROJECT.md are all treated as hostile data)

### D2: central wrappers `scan_find`, `scan_jq`, `scan_awk`, `scan_has` (the v3 #411 design)
Invariant: same.
Same coverage via wrappers that every site must call; the lint allows `find` only inside `scan_find`.
Est. changed lines: ~520 (wrappers, rewiring of every site, `${out#./}` strip, more tests) · Files: same 3
Covers all boundary cases: yes
Channels trusted: none

### Selection
SELECTED: D1 — rule step 3 decided (both cover all cases, both trust no channel; D1 ~240 lines vs D2 ~520).
REJECTED: D2 — rule step 3: about twice the changed lines; it also re-touches sinks that #416 just stabilised (the I-SINK family closed #413/#414 at cap).

## Metadata

- Type: BUG_FIX · Complexity: MEDIUM · Systems: `scripts/gen-ai-context.sh` (bash), bats tests
- Runner: bats (no package manager; plain bash repo)
- Type Check: `bash -n scripts/gen-ai-context.sh`
- Lint: `shellcheck -S warning scripts/gen-ai-context.sh` (when installed; CI does not run it — informational)
- Test: `bats tests/scripts/gen-ai-context-sandbox.bats`
- Build: N/A (no build step)
- Tier: gate — scanner behaviour change (Phase 4.1 trigger `*scan*`); expect one clean FULL-DIFF round at the merge head
- Tasks: 6

## UX Design

```
BEFORE  chmod 000 package.json; --update  → "- **Stack:** Node.js"   (version + React silently lost, rc 0, no warning)
AFTER   chmod 000 package.json; --update  → ⚠ could not read package.json (jq exit 2)
                                            stored "- **Stack:** Node.js >=18, React" kept, rc 0

BEFORE  mkdir -- -L; touch -- -L/a.py; --update → find treats -L as an option, scans ".", row may be wrong / missing
AFTER   same tree                                → "| -L | `-L/` |" row written; --check rc 0
```

| Location | Before | After | User action | Impact |
|---|---|---|---|---|
| `--update` stderr | silent | one warning per failed read | none | user sees the partial scan |
| PROJECT.md Stack line | overwritten from partial data | stored line kept | none | no silent loss |
| `--check` exit code | — | unchanged (I-VERDICT) | none | no gate change |

## Mandatory Reading

- P0 `scripts/gen-ai-context.sh:214-283` (`stack_scan`, `detect_stack`)
- P0 `scripts/gen-ai-context.sh:786-830` (`do_update` keep-stored-line branch for `STACK_SCAN_FAILED`)
- P0 `scripts/gen-ai-context.sh:905-985` (`do_check`: stack compare, dir scan, reverse scan with `basename`)
- P1 `scripts/gen-ai-context.sh:290-345` (entry points: jq warn pattern at :296-301, pyproject awk :316)
- P1 `scripts/gen-ai-context.sh:446-470` (map dir scan)
- P1 `tests/scripts/gen-ai-context-sandbox.bats:1-25` (setup/teardown), `:660-720` (grep shim + C-matrix), `:1549-1560` (X-L4/X-L5 static lint style)
- P2 `/home/goko/wt/pf-367v2/.prp-output/plans/pf-367-v3-stacked.plan.md` sections "Invariant", "RA1", "RA2", "RA7" (prior design this one cuts down)

## Patterns to Mirror

SOURCE: codebase `scripts/gen-ai-context.sh:296-302` — read with rc, warn always:
```bash
        main=$(jq -r '.main // ""' package.json 2>/dev/null) || jrc=$?
        ...
            log_warn_always "could not read package.json entry points (jq exit $jrc)"
```

SOURCE: codebase `scripts/gen-ai-context.sh:218-228` — three-way rc + global flag:
```bash
    err=$(grep -rql $EXCL "$2" . --include="*.py" -m1 2>&1 >/dev/null) || rc=$?
    case "$rc" in
        0) stack+=("$1") ;;
        1) ;;
        *) ... log_warn_inert "could not scan for $1 (grep exit $rc)${first:+: $first}"
           STACK_SCAN_FAILED=1 ;;
    esac
```

SOURCE: codebase `scripts/gen-ai-context.sh:620` / `:918` — the flag is reset before each `detect_stack` run (`STACK_SCAN_FAILED=0`). `STACK_READ_FAILED` is reset at both places too.

SOURCE: codebase `tests/scripts/gen-ai-context-sandbox.bats:705-716` — test shape (`init_ok`, run script, assert rc + stderr grep).

## Files to Change

| File | Action | Insert at / what |
|---|---|---|
| `scripts/gen-ai-context.sh` | UPDATE | new `_read_fail FILE RC` + `_pkg_has PATTERN LABEL` after `stack_scan` (:229); `STACK_READ_FAILED=0` beside :235; jq arm :243-246; go awk :254; framework greps :259-263, :269; pyproject awk :316; reset at :620 and :918; update branch :796; check compare :933-940 (add partial-data warning); `find "./$dir"` :461, :957; `basename --` :977 |
| `tests/scripts/gen-ai-context-sandbox.bats` | UPDATE | append B25–B34 and X-L6 before X-L5 (:1549) |
| `CHANGELOG.md` | UPDATE | `## [Unreleased]` → `### Fixed` entry |

## Integration Points

- `_run_gens` (:617-625) and `do_check` (:917-921) both reset the flags before `detect_stack`; `detect_stack` runs inside a `>` redirect in the main shell (not a subshell), so the global flag reaches the caller — same as `STACK_SCAN_FAILED` today. GOTCHA: do not move the call into `$( … )`.
- `detect_entry_points` runs in the main shell too; `_read_fail` there only warns (no stack flag).

## NOT Building

- Fail-closed abort on tool failure inside generators — #415.
- The #417 Mediums.
- The `scan_*` wrapper layer (D2) and a `lint-bodies.py` file (never merged on main; X-L6 is a bats static check in the existing X-L style).
- `_first_dir` / `ls -d` callers: every operand is a literal (:393-429), already I-OPERAND-compliant.
- `ls requirements*.txt` (:249): the operand is a literal glob in the source; no read of a file body.
- `--init` following a dangling PROJECT.md symlink (separate pre-existing issue).

## Step-by-Step Tasks

### T1 — helpers + read sites (detect_stack)
- ACTION: UPDATE `scripts/gen-ai-context.sh`.
- IMPLEMENT:
  ```bash
  # _read_fail FILE RC: a manifest read failed — warn (also under --quiet), never "absent" (#367).
  _read_fail() { log_warn_always "could not read $1 (exit $2)"; }
  # _pkg_has PATTERN LABEL — called only from detect_stack: rc 0 appends LABEL, 1 none,
  # other warns once per call and sets STACK_READ_FAILED.
  _pkg_has() {
      local rc=0
      grep -q -- "$1" package.json 2>/dev/null || rc=$?
      case "$rc" in 0) stack+=("$2") ;; 1) ;; *) _read_fail package.json "$rc"; STACK_READ_FAILED=1 ;; esac
  }
  ```
  jq arm: `if [ "$jrc" -ne 0 ]; then _read_fail package.json "$jrc"; STACK_READ_FAILED=1; node_ver=""; fi` (replace the "reads as no version" comment).
  go: `go_ver=$(awk '…' go.mod) || { _read_fail go.mod $?; STACK_READ_FAILED=1; go_ver=""; }` — keep the `local go_ver` on its own line (it is, :253) so `$?` is awk's.
  Framework lines: `[ -f "package.json" ] && _pkg_has '"react"' React` (same for next/vue/fastify/express/vite, same order — I-SAME).
  Declare `STACK_READ_FAILED=0` next to `STACK_SCAN_FAILED=0` (:235).
- GOTCHA: under `set -e`, `cmd || rc=$?` is the safe form; never `cmd; rc=$?`. `_pkg_has` may print up to 6 identical warnings when package.json is unreadable: acceptable (each names the file) but the implementer may dedupe with a local guard; do not change order of `stack+=`.
- VALIDATE: `bash -n scripts/gen-ai-context.sh && bats tests/scripts/gen-ai-context-sandbox.bats` (all 104 still ok, goldens included).

### T2 — `--update` keeps the stored line; `--check` notes partial data
- ACTION: UPDATE `do_update` (:796) condition → `if [ "$STACK_SCAN_FAILED" -eq 1 ] || [ "$STACK_READ_FAILED" -eq 1 ]; then`. Reset `STACK_READ_FAILED=0` in `_run_gens` (:620) and `do_check` (:918).
- In `do_check` keep the compare exactly (I-VERDICT). After the `if/elif/else` Stack block, add:
  `if [ "$stack_failed" -eq 0 ] && [ "$STACK_READ_FAILED" -eq 1 ]; then log_warn_always "Stack compared on partial data: a manifest read failed (see warnings above)"; fi`
- GOTCHA: do NOT add `STACK_READ_FAILED` to the skip branch — that would turn an origin rc 1 into rc 0 (gate looser) and break I-VERDICT. Read `STACK_READ_FAILED` right after `detect_stack`, before any later generator could reset it (only `detect_stack` runs in check; fine).
- VALIDATE: same as T1.

### T3 — entry-point read
- ACTION: pyproject awk (:316-317) → `pyproject_scripts=$(awk '…' pyproject.toml) || { _read_fail pyproject.toml $?; pyproject_scripts=""; }`. Keep `local pyproject_scripts` on its own line.
- VALIDATE: same.

### T4 — I-OPERAND sites
- ACTION: `:461` and `:957` `find "$dir"` → `find "./$dir"`. The warning text keeps `'${dir}/'`. `:977` `basename "$entry"` → `basename -- "$entry"`.
- GOTCHA: `dir_scan` is only tested with `-n`, so the `./` in find's output changes no byte of PROJECT.md (G-GOLDEN proves it). Do not touch the `.sandbox-*` prune.
- VALIDATE: same.

### T5 — tests B25–B34 + X-L6
- ACTION: UPDATE `tests/scripts/gen-ai-context-sandbox.bats`, mirroring the C-matrix tests (`init_ok`, `bash "$REPO_ROOT/scripts/gen-ai-context.sh" … >stdout.log 2>stderr.log && rc=0 || rc=$?`).
- Helper `orig_rc ARGS…`: `git -C "$REPO_ROOT" show ed85121:scripts/gen-ai-context.sh > "$BATS_TEST_TMPDIR/orig.sh"`, run it on the same tree, echo rc. GOTCHA: CI clones may be shallow — add `git -C "$REPO_ROOT" cat-file -e ed85121 || skip "ed85121 not in clone"` and check `.github/workflows` checkout depth; if shallow, set `fetch-depth: 0` is NOT allowed (a CI change → gate-integrity path). Instead vendor the baseline: commit `tests/scripts/fixtures/gen-ai-context/orig-ed85121.sh` (a byte copy, generated — note it in the PR body as excluded from counted lines). Prefer the vendored copy from the start.
- B25–B28: `mkdir -- "$name"; echo 'x=1' > "./$name/a.py"`; `--update` rc 0, `grep -qxF -- "| $name | \`$name/\` |" PROJECT.md`; then `--check` rc 0 and stdout has the summary line.
- B29: init, then add `-L/a.py`, `--check` → stderr has `Directory '-L/' not in Context Map`, rc equals `orig_rc --check` on a tree with a normal new dir `zz/a.py` (both 1).
- B30: hand-edit PROJECT.md Context Map row to `` | x | `-a/` | ``; `--check` → stderr has no `basename:` error; rc == `orig_rc --check` on the same tree … NOTE origin errors here; assert only "no `basename:` usage error in stderr" and `[ "$rc" -le 1 ]`.
- B31: `package.json` = `{"engines":{"node":">=18"},"dependencies":{"react":"1"}}`; init; `chmod 000 package.json`; `--update` → stderr `could not read package.json`, stored `- **Stack:** Node.js >=18, React` still present; `--check` and `--check --quiet` → warning present, rc == `orig_rc --check`. `[ "$(id -u)" -eq 0 ] && skip "root reads 000 files"`.
- B32: grep shim (copy the existing `grep_shim` style) that exits 2 only when an argument equals `package.json`; `--update` → warning; Stack line kept; `--check` rc == orig rc.
- B33: `printf 'module m\n\ngo 1.22\n' > go.mod`; init (Stack has `Go 1.22`); chmod 000; `--update` keeps `Go 1.22`, warns `could not read go.mod`; `--check` rc == orig.
- B34: `printf '[project.scripts]\ncli = "m:main"\n' > pyproject.toml`; init; chmod 000; `--check` warns `could not read pyproject.toml`, rc == orig.
- X-L6 (static, like X-L4/X-L5): fail if `grep -nE '\b(find|basename|dirname|cat|head|tail|ls)( -[A-Za-z0-9]+)* "\$[A-Za-z_]' scripts/gen-ai-context.sh` matches a line that is not `-- "`-guarded and not a `"./$`/`"$_GEN_DIR` form. Self-test: run the same regex over a here-string `find "$d" -maxdepth 1` and `basename "$e"` and assert both match.
- VALIDATE: `bats tests/scripts/gen-ai-context-sandbox.bats` → 115/115 ok. Then each coverage-table mutation in a scratch copy (`cp scripts/gen-ai-context.sh "$BATS_TEST_TMPDIR"/…` — never edit the tracked file for this) turns its row red; record the table in the PR body.

### T6 — CHANGELOG + PR
- `### Fixed` under `[Unreleased]`: "gen-ai-context: a failed read of package.json, go.mod or pyproject.toml now warns (also under --quiet) instead of reading as absent; --update keeps the stored Stack line on such a failure; --check's exit code is unchanged and it notes 'Stack compared on partial data'. Directory and Context Map names are passed to find/basename as ./name or after --, so names like -L, --, ( and ! are handled as names (#367)."
- PR body: `Fixes #367`, plan path, Invariant set + coverage table + mutation results, counted lines, "Out of scope: #415, #417".
- VALIDATE: `git diff --stat origin/main...HEAD`.

## Testing Strategy

| Test | Covers |
|---|---|
| B25–B30 | I-OPERAND, BC1–BC4 |
| B31–B34 | I-READ, I-KEEP, I-VERDICT, BC5–BC9 |
| X-L6 | BC10 |
| existing 104 (incl. G-GOLDEN, C1–Cn) | I-SAME and #248 behaviour unchanged |

Edge cases: root user (skip chmod tests), shallow clone (vendored baseline), BSD tools (existing macos-portability.bats untouched; `find ./x` and `basename --` are POSIX).

## Docs Impact

N/A for `packages/docs/` — this repo has no docs site. CHANGELOG.md is updated (T6). No command/skill text describes these internals (checked: `grep -rn "gen-ai-context" adapters/ docs/ 2>/dev/null` lists only invocation lines).

## Gate Compliance

Gate Compliance: N/A — checked: no web pages, no `/api` routes, no schema/entities, no feature flags or billing, no deploy, no CI workflow change (the vendored baseline is a test fixture, not under `.github/`). The change is a repo-local script plus bats tests, run by the existing "bats tests" CI job.

## Threat model / Out of scope

- **Inputs:** directory and file names and contents in the scanned repo (attacker-controlled); PROJECT.md (repo-controlled).
- **Not defended:** a host where `find`, `grep`, `jq` or `awk` is missing (fail-closed for that is #415); a symlinked PROJECT.md (pre-existing, separate issue); file names with newlines in the Context Map reverse scan (unchanged from main).
- CI and self-hosted runners are in scope.

## Baseline

- `bats tests/scripts/gen-ai-context-sandbox.bats` at ed85121: 104/104 ok (psak, 2026-12-17, worktree /home/goko/wt/pf-367v4b).
- Callers: every changed function is internal to `scripts/gen-ai-context.sh` (`detect_stack` ← `_run_gens`:621, `do_check`:919; `detect_entry_points` ← `_run_gens`:622; `generate_context_map` ← `_run_gens`:623). `grep -rn gen-ai-context.sh` outside the script finds only tests and docs that run it as a command.

## Risks

| Risk | L | I | Mitigation |
|---|---|---|---|
| Duplicate warnings from 6 `_pkg_has` calls | M | L | optional local dedupe; warnings name the file |
| `$?` captured from `local` instead of awk | M | M | `local` on its own line (GOTCHA in T1/T3); B33/B34 catch it |
| X-L6 false positives on `"$_GEN_DIR/…"` / `"$PROJECT_MD"` | M | L | allow-list those script-owned paths in the regex; self-tests |
| Accidentally making `--check` looser | L | H | I-VERDICT rc-equality asserts in B31–B34 |

## Acceptance Criteria

- B25–B34 and X-L6 green; existing 104 green; G-GOLDEN byte-identical.
- Every coverage-table mutation turns its row red (recorded in the PR body).
- ≤ 400 counted lines (vendored baseline excluded as generated).
- One clean FULL-DIFF `--l2-comments` round at the merge head; review cap 2.
- #367 closed by this PR; verified on origin/main before `[RESOLVED]`.

## Completion Checklist

- [ ] `bash -n` ok · [ ] bats sandbox suite all ok · [ ] full `bats tests/scripts/` ok · [ ] mutations recorded · [ ] CHANGELOG · [ ] PR body (Invariant + Verified by)

## Confidence Score

8/10 (Patterns 2 + Gotchas 2 + Integration 2 + Validation 1 + Testing 1)

## Red-team amendments (binding, psak 2026-12-17; override anything above where they conflict)

The red-team pass reproduced every item below on scratch copies of ed85121.

- **RT1 (Critical): I-VERDICT is rescoped.** The exit code of `--check` equals ed85121's on every tree EXCEPT the trees where a name that reaches :324, :461, :957 or :977 starts with `-` or is a find token (`(` `)` `!` `--`). On those trees ed85121 gives rc 1 or aborts because of the operand bug itself: find scans `.` for `-L`, find fails on `(`, basename aborts on `-L/`. The fix makes those rc 1→0 cases correct. psak decision under นุด's mandate: these are **intended bug fixes, not a gate weakening**. The rc 1 came from parsing the name as an option, not from a stale PROJECT.md. List every 1→0 case in the CHANGELOG and the PR body under "Intended verdict changes". Nothing becomes stricter.
- **RT2 (Critical): go.mod and pyproject.toml keep failing closed.** At ed85121 an unreadable go.mod (:254) or pyproject.toml (:316) already aborts through the ERR trap (rc 1, PROJECT.md unchanged). Keep that behaviour and add a named warning:
  `go_ver=$(awk '…' go.mod) || { rc=$?; _read_fail go.mod "$rc"; return "$rc"; }`. pyproject uses the same form. Declare `local rc` beside each. `STACK_READ_FAILED` is NOT set for go.mod. BC6 leaves I-KEEP: the fail-closed path is BC6's coverage. `STACK_READ_FAILED` is set only by the package.json jq arm and by `_pkg_has`.
- **RT3 (Important): B34 → `--update`.** An unreadable pyproject.toml gives: warning `could not read pyproject.toml`, rc ≠ 0, PROJECT.md byte-unchanged (cmp). B33 is changed the same way: go.mod chmod 000 gives the warning, rc ≠ 0 for both `--update` and `--check`, and PROJECT.md is unchanged.
- **RT4 (Important): the missed site at :324, and X-L6.**
  - Add `dirname -- "$f"` at :324 to T4, and a test with a dir `-s` containing `__main__.py` (`--update` rc 0, entry row present).
  - X-L6 allow-list: `"$PROJECT_DIR"`, `"$PROJECT_MD"`, `"$_GEN_DIR/…"`, and `$dir` inside `find_project_root` (absolute paths).
  - The regex also matches `"${var}"` and options that take an argument (`head -n 5 "$e"`). Drop `grep` from the I-OPERAND tool list: its operands are literals or `"$PROJECT_MD"`, and the `-e`/`--` style pattern args are out of scope.
  - X-L6's self-test copies the real script to `$BATS_TEST_TMPDIR`, reinserts a bare `find "$dir"`, runs the same lint function on it, and asserts that it fails.
- **RT5 (Important): hostile-name tests must go red under mutation.** Each name (`-L`, `--`, `(`, `!`) gets two arms:
  - (a) the name dir with NO code (`readme.txt` only) next to `app/a.py`: `--update` writes no row for it, and `--check` gives rc 0 with no "not in Context Map" warning for it;
  - (b) the name dir with `a.py`: the row is written and `--check` gives rc 0.
  - Arm (a) is the one the mutation turns red.
- **RT6 (Medium): the existing S1-STREAMS / S-J4 find shim** compares `"$1" = "foo"`. In T4, update it to `./foo` (tests:199) and update the comment at :164. Then run the full suite: 104 must stay ok before the new tests are added.
- **RT7 (Medium): B31 needs a jq-specific arm.** Malformed `package.json` (e.g. `{"engines":` truncated): jq exits 5 while the greps still succeed. Assert the jq-specific text `could not read package.json (exit 5)`. Definition: a jq parse error counts as a read failure for I-KEEP, so `--update` keeps the stored Stack line. The `_pkg_has` warning text must differ, e.g. `could not read package.json (grep exit 2)`, so that each mutation has its own red assertion.
- **RT8 (Medium): no ed85121 baseline at test time.** Drop `orig_rc` and the vendored fixture. Hard-code the expected rc in each test: these are the values red-team measured against ed85121 and psak re-measures before the PR. Write the measured ed85121 rc beside each test as a comment.
- **RT9 (Low):**
  - Never assert "no ERROR" in stderr: ed85121 `--check` prints a spurious line-857 ERROR even at rc 0.
  - Use the existing `skip_root` helper.
  - Name the new tests X-B56…X-B6x and X-L6 (B25–B34 already exist in other suites).

Size after the amendments: about 280 counted lines (no vendored fixture). Still under 400.
