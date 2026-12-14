---
status: pending
runner: bats
mode: full
issue: gobikom/prp-framework#391 (part A)
---

# Plan: negated-grep scanner + refute_match sweep (prp-framework#391 part A)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Some negated content assertions in `tests/` pass when grep fails to scan. `! grep -q P f` and `run grep …; [ "$status" -ne 0 ]` both pass on grep status 2 (a missing file, an unreadable file or a bad regex). A bare `! cmd` on any line but the last never fails a bats test, because `!` disables errexit. This PR:

1. adds `tests/helpers/refute-match.bash`, which passes only on grep status 1;
2. converts every negated grep assertion in `tests/` to it;
3. adds a scanner test that fails when a negated grep form reappears anywhere in `tests/` outside the helper;
4. fixes the two `parity.bats` findings carried from #390 R2 (Objective block and Gemini dry-run list).

Part B of #391 (the ralph-cleanup docs, family 1) is a separate PR. It is not in this plan.

## User Story

As a prp-framework maintainer
I want a negated content assertion to fail when grep cannot scan its input
So that a broken path or a bad regex turns a test red instead of silently green.

## Problem / Solution

- **Problem:** I prototyped the scanner (`~/.task-state/psak/tmp/pf391a-proto/scan.py`, run 2026-12-14 on origin/main cc19f7c). It reports 96 sites across 12 files:
  - 76 are statement-position `! grep` or `! … | grep`;
  - 20 are `run grep` followed by `[ "$status" -ne 0 ]`.

  A quote-aware scanner also finds `tests/scripts/macos-portability.bats:43`, which the regex prototype missed because its grep pattern contains a quoted `|`. Each of these assertions passes when grep exits 2. #390 converted only the call sites its reviewers named, and R2 then found siblings (`structure.bats` 589–1059). Enumeration does not converge.
- **Solution (mechanism):** one helper that maps grep's status exactly (`1` passes, `0` fails as a match, anything else fails as a scan error). Every site is converted to it. A scanner test in the normal suite makes any new site turn CI red.

## Invariant

Invariant: outside `tests/helpers/refute-match.bash`, no file under `tests/` contains a grep-based negated content assertion. The scanned forms are:
- (N1) a `!` in statement position, i.e. not directly after `if`, `elif`, `while` or `until`, whose pipeline's last command is grep, egrep or fgrep (optionally prefixed by `command`), including `run ! grep`;
- (N2) a `run grep …` whose first later `$status` test is `-ne 0`, `!= 0` or `-gt 0`.

Every converted assertion passes only when grep exits 1.

Verified by:
- scanner fixture tests S1–S18 (one per boundary case below);
- the real-tree test `negated-grep-scan: tests/ has no negated grep assertion` (exit 0 plus `scanned N files`, where N equals an independent runtime count of `.bats`/`.bash`/`.sh` files under `tests/` minus the excluded helper; 49 on cc19f7c);
- the `refute_match` unit tests R1–R8 (status 1 passes; status 0 fails; status 2 fails for a missing file and for a bad regex);
- mutation M1: put `! grep -q x "$f"` back in one converted site and the real-tree test turns red;
- mutation M2: make the helper `return 0` on grep status 2 and R3/R4 turn red;
- mutation M3: delete the `^</process>$` line from a copy of `prp-plan.md` and P2 turns red.

### Invariant coverage table

| Arm | Expected result | Test row | Mutation that turns it red |
|---|---|---|---|
| grep status 1 (no match) | refute_match returns 0 | R1 | helper returns 1 on status 1 |
| grep status 0 (match) | returns 1, matched line on stderr | R2 | helper returns 0 on status 0 |
| grep status 2, missing file | returns 1, `grep error (status 2)` | R3 | M2 |
| grep status 2, bad regex (`-E '('`) | returns 1 | R4 | M2 |
| unsupported option (`-P`) | returns 1, `unsupported option` | R5 | accept any option |
| N1 statement `!` + grep | scanner exit 1, `file:line: negated` | S1, S2, S13–S15 | M1 |
| N2 run grep + `-ne 0` | scanner exit 1, `file:line: run-status` | S4 | drop the status check from the scanner |
| conditional `if ! grep` | not reported | S6 | remove the condition exemption, S6 turns red |
| scanner cannot parse a file | exit 2, `file:line: parse error` | S10, S11 | treat parse error as clean |
| empty root / no files | exit 2 | S12 | return 0 on zero files |

## Design Alternatives

### Boundary cases (the task's table; every design is judged against it)

| # | Boundary case | Required result |
|---|---|---|
| B1 | `! grep -q P f` as a statement | reported (negated) |
| B2 | `! cmd \| grep -q P` (pipeline ends in grep) | reported |
| B3 | `! grep P f \| wc -l` (pipeline ends in wc) | not reported |
| B4 | `run grep …` then `[ "$status" -ne 0 ]` / `!= 0` / `-gt 0` on the same or a later line | reported (run-status), at the run line |
| B5 | `run grep …` then `[ "$status" -eq 1 ]` | not reported |
| B6 | `if ! grep …`, `elif ! grep`, `while ! grep`, `until ! grep` | not reported |
| B7 | `! grep` inside a quoted string (`echo "use ! grep"`, multi-line `"…"`) | not reported |
| B8 | `! grep` in a comment | not reported |
| B9 | `! grep` inside a heredoc body (`<<EOF`, `<<'EOF'`, `<<-EOF`) | not reported; the terminator line ends the body |
| B10 | unterminated quote or heredoc at end of file | exit 2 with `file:line: parse error` (fail closed) |
| B11 | a file that cannot be read or decoded as UTF-8 | exit 2 |
| B12 | root has no `.bats`/`.bash`/`.sh` files | exit 2 |
| B13 | backslash-continued statement (`! grep -q P \` + newline + `f`) | reported |
| B14 | `run ! grep …` | reported |
| B15 | `x && ! grep …`, `x \|\| ! grep …`, `{ ! grep …; }` | reported |
| B16 | the helper is excluded by its exact path; another file named `refute-match.bash` elsewhere is scanned | as stated |
| B17 | `egrep`, `fgrep`, `command grep` | reported like grep |
| B18 | `run grep` followed by another `run` before any `$status` test | the pending check resets (the second run is evaluated alone) |

### D1: Python quote-and-heredoc-aware line scanner (`python3 -I`) + bats tests
Invariant: (as stated in § Invariant, verbatim)

| Boundary case | Handled how | Test |
|---|---|---|
| B1, B2, B3, B13, B15, B17 | mask quoted text, split the logical line into pipelines at unquoted `;` `&&` `\|\|`; a pipeline that starts with `!` is reported when its last command word is grep/egrep/fgrep after an optional `command` | S1, S2, S3, S13, S15, S17 |
| B4, B5, B18 | after a `run [-N] [--separate-stderr] grep` command, look for the first later `$status` test until the next `run`, `@test` or column-0 `}`; report `-ne 0`, `!= 0`, `-gt 0` | S4, S5, S18 |
| B6 | a `!` directly after `if`, `elif`, `while` or `until` is a condition and is not reported | S6 |
| B7, B8 | quote state carried across lines; `'…'`, `"…"` (with `\"` escapes) and `$'…'` masked; `#` at a word start outside quotes ends the line | S7, S8 |
| B9, B10 | an unquoted `<<[-~]?\s*(['"]?)WORD\1` starts a heredoc; body lines are skipped until the terminator (leading tabs stripped for `<<-`); end of file inside a quote or heredoc → exit 2 | S9, S10 |
| B11, B12 | `open(…, encoding="utf-8")` errors → exit 2 with path; zero scanned files → exit 2 | S11, S12 |
| B14 | `run ! grep` is a `!` in statement position (after `run`) | S14 |
| B16 | exclusion compares `Path.resolve()` to the one helper path | S16 |

Est. changed lines: about 560 (scanner ~120, scanner tests ~120, helper + tests ~80, 97 site conversions ~200 counting +/−, parity fixes ~40) · Files: tests/helpers/refute-match.bash, tests/helpers/negated-grep-scan.py, tests/scripts/refute-match.bats, tests/scripts/negated-grep-scan.bats, plus the 13 suites with sites.
Covers all boundary cases: yes
Channels trusted: file content under `tests/` (read-only); `python3` on PATH. The suite already requires it: `ci.yml` installs a venv and `fence.bash` calls `python3 -I`.

### D2: grep/awk-only scanner in bash
Invariant: (as stated in § Invariant, verbatim)

| Boundary case | Handled how | Test |
|---|---|---|
| B1, B4, B5, B14, B17 | line regexes | S1, S4, S5, S14, S17 |
| B2, B13, B15 | regex on raw text; a quoted `\|` or `;` (macos-portability.bats:43) splits wrongly | S2 fails on the real site |
| B7, B8, B9, B10 | no quote or heredoc state | none |

Est. changed lines: about 480 · Files: same set, with a `.bash` scanner instead of `.py`.
Covers all boundary cases: no (missing: B2 with quoted metacharacters, B7, B9, B10, B13)
Channels trusted: file content; grep/awk on PATH.

### D3: shellcheck SC2251 (`! cmd` outside a condition skips errexit) with `--shell=bats`
Invariant: (as stated in § Invariant, verbatim)

| Boundary case | Handled how | Test |
|---|---|---|
| B1, B2, B14, B15 | SC2251 fires on any statement `!`, grep or not | S1 |
| B4, B5, B18 | not detected (no rule for run-status) | none |
| B3 | reported anyway (not grep-specific), so a false positive | none |

Est. changed lines: about 450 (no scanner code, but a shellcheck install step in `ci.yml`, a gate path) · Files: `.github/workflows/ci.yml` plus the sites.
Covers all boundary cases: no (missing: B3, B4, B5, B18; also adds a CI dependency)
Channels trusted: file content; shellcheck version on the runner (not installed by `ci.yml` today).

SELECTED: D1 — rule step 1 decided (the only design covering every boundary case)
REJECTED: D2 — step 1: no quote or heredoc state; misses the quoted-pipe site and fails B7/B9/B10
REJECTED: D3 — step 1: no run-status rule (B4/B5/B18) and B3 is a false positive; it would also edit a CI workflow

## Metadata

- Type: BUG_FIX (test honesty) + test infrastructure
- Complexity: MEDIUM. One new helper, one scanner and a mechanical sweep across 13 suites; no product code.
- Systems: `tests/` only
- Runner: bats 1.13.0 (CI pins this exact commit) + python3 (stdlib only)
- Type Check: N/A (no TypeScript in this repo)
- Lint: `bash -n tests/helpers/refute-match.bash && python3 -I -m py_compile tests/helpers/negated-grep-scan.py`
- Test: `bats -r tests` (CI: `.github/workflows/ci.yml` "Run the bats suites")
- Build: N/A
- Tier: gate. A scanner is parser-path work (`*scan*`), so the review needs a full-diff clean round at the head.
- Task count: 8

## UX Design

```
BEFORE                                     AFTER
! grep -q P missing.txt   → test PASS     refute_match P missing.txt → FAIL "grep error (status 2)"
run grep -E '(' f; [ $status -ne 0 ] → PASS  refute_match -E '(' f    → FAIL
new `! grep` added by a later PR → silent   negated-grep-scan test     → FAIL "file:line: negated"
```

| Location | Before | After | Impact |
|---|---|---|---|
| any negated grep assertion | passes on scan error | fails on scan error | broken paths surface |
| a new `! grep` in a later PR | merges green | CI red with file:line | the family cannot reappear |

## Mandatory Reading

- P0 `tests/helpers/fence.bash` (helper style: comment header, `>&2` messages, `return 1`)
- P0 `git show 19b13e7:tests/helpers/refute-match.bash` (the #390 reference helper; extend it as below)
- P0 `tests/adapters/parity.bats` lines 656–662 (Gemini dry-run) and 734–743 (Objective)
- P0 `tests/commands/structure.bats` lines 585–635, 735–800, 900–1060 (run-status sites)
- P1 `tests/scripts/generate-adapters.bats` lines 140–155 (the temp tree copies `tests/helpers/fence.bash` for `tests/commands/review-rounds.bats`; that file has no sites, so no copy change)
- P1 `.github/workflows/ci.yml` lines 76–110 (CI runs `bats -r tests` and requires every declared @test in the JUnit report)
- P2 `~/.task-state/psak/tmp/pf391a-proto/hits.txt` (the 96 prototype hits, file:line)

## Patterns to Mirror

- HELPER STYLE (`tests/helpers/fence.bash:16-24`, SOURCE: codebase):
  ```bash
  if ! text="$(prompt_text "$1")"; then
    echo "fence: cannot read prompt text from $1" >&2
    return 1
  fi
  ```
- PYTHON IN TESTS (`tests/helpers/fence.bash:9`, SOURCE: codebase): `python3 -I -c '…' "$1"`. Always run with `-I`.
- PATH ROOT (`tests/adapters/parity.bats:9`): `FRAMEWORK_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"`
- HELPER TEST FILE (`tests/scripts/fence-helper.bats:1-10`): a direct-test suite for a helper in `tests/helpers/`, which sources it with a shellcheck `source=` comment.
- REFERENCE HELPER (`19b13e7:tests/helpers/refute-match.bash`), quoted in full in Task 1.

## Files to Change

| Action | File | Insert at / justification |
|---|---|---|
| CREATE | `tests/helpers/refute-match.bash` | the helper |
| CREATE | `tests/helpers/negated-grep-scan.py` | the scanner (D1) |
| CREATE | `tests/scripts/refute-match.bats` | R1–R8 |
| CREATE | `tests/scripts/negated-grep-scan.bats` | S1–S18 + the real-tree test |
| UPDATE | `tests/adapters/parity.bats` | 26 sites; Objective test (734–743) → P1–P5; Gemini dry-run (656–662) |
| UPDATE | `tests/commands/structure.bats` | 9 negated + 16 run-status sites |
| UPDATE | `tests/scripts/gen-ai-context-sandbox.bats` | 27 sites |
| UPDATE | `tests/scripts/generate-adapters.bats` | 3 sites (529, 549, 599, mid-chain `&& !`) + 868 |
| UPDATE | `tests/commands/review-clone-wiring.bats` | 3 sites (92, 99, 233: function producers) |
| UPDATE | `tests/commands/review-agents-interrogate-retired.bats` | 3 sites |
| UPDATE | `tests/install/install.bats`, `tests/run-all/state-file.bats` | 2 run-status sites each |
| UPDATE | `tests/install/gitignore-exclude.bats` | `lacks()` (line 27) |
| UPDATE | `tests/bench/review-rounds.bats`, `tests/commands/l2-comments.bats`, `tests/scripts/interrogate-validate.bats`, `tests/scripts/verify-map.bats`, `tests/scripts/macos-portability.bats` | 1 site each |

The authoritative site list is whatever the final scanner reports on origin/main. The prototype list is a guide.

## Integration Points

- Each converted suite loads the helper once at file scope, after its existing root variable: `load ../helpers/refute-match`. bats resolves the path relative to the test file; all affected suites sit one directory below `tests/`.
- `negated-grep-scan.bats` calls `python3 -I "$ROOT/tests/helpers/negated-grep-scan.py" "$ROOT/tests"`.
- Nothing outside `tests/` changes. `ci.yml` already runs every suite recursively.

## NOT Building

- #391 part B (family 1: the ralph-cleanup docs and install.sh claims). It gets its own plan and PR.
- Positive-form conditionals (`if grep -q P f; then fail; fi`). On a scan error the then-branch is skipped, so the test passes. This form is not detected; 4 sites exist (`grep -rnE '\bif +grep' tests`), and they are recorded for a follow-up issue in the PR body.
- `run grep` whose status is never checked (that is no assertion at all), and `grep -c … -eq 0` (an empty count already fails `[`).
- No CI workflow edit and no new dependency.

## Step-by-Step Tasks

### Task 1 — CREATE `tests/helpers/refute-match.bash`
- IMPLEMENT: start from the 19b13e7 helper (quoted here) and change three things:
  ```bash
  # Assert that grep scanned the input without finding a match.
  refute_match() {
      local -a options=(-q)
      if [[ $1 == -r ]]; then
          options+=(-r)
          shift
      fi
      local pattern=$1 status=0
      shift

      grep "${options[@]}" -- "$pattern" "$@" || status=$?
      case "$status" in
          1) return 0 ;;
          0) printf 'unexpected match: %s in %s\n' "$pattern" "$*" >&2 ;;
          *) printf 'grep error (status %s) scanning %s\n' "$status" "$*" >&2 ;;
      esac
      return 1
  }
  ```
  1. Options: while `$1` matches `^-[rFEixwv]+$`, append it to `options` and shift. Any other argument starting with `-` before the pattern makes the helper print `refute_match: unsupported option <arg>` to stderr and return 1. `--` ends options.
  2. No `-q`. grep's stdout goes to stderr (`… >&2`), so a match shows its lines in the bats failure output. Keep `-n` out of the allow-list; callers that used `-nE` become `-E`.
  3. No pattern (`$# -eq 0` after the options) prints `refute_match: missing pattern` and returns 1. No file arguments means grep reads stdin (here-strings and pipes).
- GOTCHA: under `-v`, grep exits 1 when every line matches, and also on empty input. Callers using `-v` must assert non-empty input separately (see Task 6).
- VALIDATE: `bash -n tests/helpers/refute-match.bash`

### Task 2 — CREATE `tests/scripts/refute-match.bats` (R1–R8)
- R1: no match → status 0.
- R2: match → status 1 and the matched line in output.
- R3: missing file → status 1 and `grep error (status 2)`.
- R4: `-E '('` → status 1.
- R5: `-P x` → status 1 and `unsupported option`.
- R6: here-string input, both match and no match.
- R7: `-r` over a directory.
- R8: `-v` and the combined cluster `-xF`.

Use `run refute_match …` and assert `[ "$status" -eq 0 ]` / `-eq 1`.
- MIRROR: `tests/scripts/fence-helper.bats:1-10` (header, `source`).
- VALIDATE: `bats tests/scripts/refute-match.bats`

### Task 3 — CREATE `tests/helpers/negated-grep-scan.py` (D1)
- IMPLEMENT: stdlib only, run as `python3 -I negated-grep-scan.py <root>`.
  - Walk `<root>` with `sorted(Path(root).rglob("*"))` over regular files whose suffix is `.bats`, `.bash` or `.sh`. Skip the file whose `resolve()` equals `<root>/helpers/refute-match.bash`.
  - Per file, run a character-level state machine over the whole text. States: normal, `'…'`, `"…"` (with `\` escapes), `$'…'` (with `\` escapes), comment to end of line (a `#` at a word start in the normal state), and heredoc.
  - Produce logical lines with quoted content masked: replace each quoted character with `x` and keep the quote characters. Join backslash-newline continuations. Record each logical line's starting line number.
  - When an unquoted `<<`, `<<-` or `<<~` is followed by an optional quote, a word and the matching quote, that is a heredoc: after the current logical line ends, skip lines until one equals the word (with leading tabs stripped for `<<-`). A here-string `<<<` is not a heredoc.
  - End of file inside a quote or heredoc → print `path:line: parse error: unterminated <kind>` and exit 2. `OSError` or `UnicodeDecodeError` → `path: read error: …` and exit 2.
  - N1: split each masked logical line at unquoted `;`, `&&`, `||`, `{`, `}`, `(`, `)`, and the words `then` and `do`.
    - A segment whose first token is `!`, or `run` then `!`, is a negated pipeline. The exception is a segment directly preceded by the word `if`, `elif`, `while` or `until`; treat `if ! …` as one segment whose first word is `if`.
    - Split the pipeline at single `|`. When the last command's first word, after an optional `command`, is `grep`, `egrep` or `fgrep`, report `path:line: negated: <original line text>`.
  - N2: a segment whose words start with `run`, then any `-N` or `--separate-stderr`, then grep/egrep/fgrep, opens a pending check. On the same or a later logical line, the first segment containing `$status` or `${status}` closes it: report `path:line(run): run-status: …` when it matches `(-ne|!=|-gt)\s*"?0"?\b`. A new `run`, an `@test` line or a column-0 `}` drops the pending check.
  - Finish with `scanned N files, M findings` on stderr. Exit 1 if M > 0, exit 0 if M = 0, exit 2 if N = 0.
- GOTCHA: line numbers must point at the original file line where the logical line starts, so the output can be clicked.
- GOTCHA: do not use `shlex`. It raises on the unbalanced apostrophes found in heredoc bodies and has no heredoc support.
- VALIDATE: `python3 -I -m py_compile tests/helpers/negated-grep-scan.py && python3 -I tests/helpers/negated-grep-scan.py tests; echo "rc=$?"` (before the sweep: rc=1, about 97 findings)

### Task 4 — CREATE `tests/scripts/negated-grep-scan.bats` (S1–S18 + real tree)
- IMPLEMENT: one @test per boundary case B1–B18. Each writes a fixture under `$BATS_TEST_TMPDIR/root/` using a quoted heredoc (`cat > f.bats <<'FIX'`, so this suite's own fixtures sit in heredoc bodies the scanner skips). Each then runs the scanner on that root and asserts the exit code and, for reported cases, the `file:line: kind` text.
- Real-tree test: `run python3 -I "$ROOT/tests/helpers/negated-grep-scan.py" "$ROOT/tests"` must give `[ "$status" -eq 0 ]`, and `$output` must match `scanned ([0-9]+) files, 0 findings` where the captured N must equal `$(find "$ROOT/tests" -type f \( -name '*.bats' -o -name '*.bash' -o -name '*.sh' \) | wc -l) - 1` (the helper is excluded), computed inside the test. R1 amendment 2026-12-14: the earlier fixed floor of 100 was unmeasured; the real count on cc19f7c is 50 files, 49 scanned. Record N in the PR body.
- VALIDATE: `bats tests/scripts/negated-grep-scan.bats` (the real-tree test stays red until Task 5)

### Task 5 — UPDATE all reported sites (mechanical sweep)
Conversion table (apply exactly):

| Before | After |
|---|---|
| `! grep -q P F` | `refute_match P F` |
| `! grep -qF / -qi / -rq / -nE P F` | `refute_match -F / -i / -r / -E P F` |
| `! grep -q P <<< "$x"` | `refute_match P <<< "$x"` |
| `! echo "$v" \| grep -q P` / `! printf '%s\n' "$v" \| grep …` | `refute_match … P <<< "$v"` |
| `! producer args \| grep -qF P` (a function or command) | `local out; out=$(producer args)` then `refute_match -F P <<< "$out"`, so a failing producer fails the test |
| `run grep OPTS P F` + `[ "$status" -ne 0 ]` | `refute_match OPTS P F` (delete the status line; if `$output` is used afterwards, keep the run and assert `[ "$status" -eq 1 ]` instead) |
| `A && ! echo "$e" \| grep -q T \|\| { diag; }` | split into separate statements, each with its own `\|\| { diag; return 1; }` |
| trailing `\|\| false` after a converted call | delete it; keep `\|\| { echo …; return 1; }` diagnostics |
| `lacks() { ! grep -q "$@" 2>/dev/null; }` | `lacks() { refute_match "$@"; }` (callers pass `-xF` or a bare pattern plus a file; the line-177 caller guards existence) |

- Add `load ../helpers/refute-match` once per converted suite, right after its root-variable line (or at the top when it has none).
- GOTCHA: `parity.bats` 328–332 are `! grep -rq …` across adapter directories. They become `refute_match -r "\.ai-workflows/" "$dir"`, and the regex stays as written.
- GOTCHA: some sites are the last line of a test and so worked before; convert them anyway (the scanner flags the form, not its position).
- VALIDATE: `python3 -I tests/helpers/negated-grep-scan.py tests; echo "rc=$?"` → `rc=0`, then `bats` on each touched suite.

### Task 6 — UPDATE `tests/adapters/parity.bats` Gemini dry-run test (656–662)
- IMPLEMENT: capture `OUTPUT=$(python3 … --adapter gemini --dry-run 2>&1)` as today (a failing generator fails the assignment). Then:
  - `grep -F 'DRY RUN' <<< "$OUTPUT" > "$BATS_TEST_TMPDIR/rows"` (status must be 0, i.e. at least one row);
  - keep the count check against `yml_cmd_count`;
  - `refute_match -v gemini "$BATS_TEST_TMPDIR/rows"`;
  - uniqueness: `LC_ALL=C sort "$BATS_TEST_TMPDIR/rows" > "$BATS_TEST_TMPDIR/sorted"`, then `uniq -d "$BATS_TEST_TMPDIR/sorted" > "$BATS_TEST_TMPDIR/dups"`, then `[ ! -s "$BATS_TEST_TMPDIR/dups" ] || { cat "$BATS_TEST_TMPDIR/dups" >&2; return 1; }`. Each step is its own statement, so a producer failure fails the test (the #390 R2 Medium about producer statuses).
- VALIDATE: `bats tests/adapters/parity.bats --filter 'gemini --dry-run'`

### Task 7 — UPDATE `tests/adapters/parity.bats` Objective test (734–743) → P1–P5
- IMPLEMENT: add a file-local function `process_block <file> <out>`:
  - exactly one line equal to `<process>` and exactly one equal to `</process>` (`grep -cx`, each count must be 1);
  - the open line number must be lower than the close line number;
  - the body between them must contain at least one non-blank line;
  - write the body to `<out>`; otherwise print the reason to stderr and return 1.

  The real test calls `process_block "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md" "$BATS_TEST_TMPDIR/proc"` and then `refute_match '## Objective' "$BATS_TEST_TMPDIR/proc"`.
- Fixture tests for `process_block`, each on a file in `$BATS_TEST_TMPDIR`:
  - P2: missing close → 1;
  - P3: tag-only block (open line directly followed by close) → 1;
  - P4: two `<process>` lines → 1;
  - P5: a well-formed block → 0 and the body written.

  P1 is the real test.
- GOTCHA: today's real file has one `<process>` and one `</process>` at column 0. Check with `grep -nx '<process>\|</process>' adapters/claude-code/prp-plan.md` before writing the counts.
- VALIDATE: `bats tests/adapters/parity.bats --filter 'process|Objective|skip_before'`

### Task 8 — Full suite and mutations
- VALIDATE:
  - `nice -n 10 bats -r tests` (compare against the Baseline; no new failures);
  - M1/M2/M3 from § Invariant, each applied to a scratch copy (or reverted with `git checkout -- <file>` inside the worktree), with the red test captured in the report.

## Testing Strategy

| Test | Covers |
|---|---|
| R1–R8 (`refute-match.bats`) | helper status mapping, options, stdin |
| S1–S18 (`negated-grep-scan.bats`) | boundary cases B1–B18 |
| real-tree scan | the invariant on today's tree and in every future PR |
| P1–P5 (`parity.bats`) | Objective block completeness (#390 R2 Important) |
| Gemini dry-run | rows exist, all gemini, unique, producers checked (#390 R2 Mediums) |
| every converted suite | unchanged pass/fail versus the Baseline |

Edge cases: an empty input under `-v` (Task 6 guards row existence); a here-string with a trailing newline; a pattern starting with `-` (the helper passes `--` before the pattern).

## Docs Impact

N/A. The change is test-only: no file under `docs/`, `prompts/`, `adapters/` or `scripts/` changes, no command, flag or artifact format changes, and nothing in the user-facing install output changes. No CHANGELOG entry, following #384, which added none for its test-only part.

## Gate Compliance

Gate Compliance: N/A. I checked for user-facing pages, API routes, schemas, entities, feature flags, billing, deploy workflows and `.github/**` edits, and this PR has none of them. It changes only `tests/**`, which CI already runs (`bats -r tests`).

## Validation Commands

1. Static: `bash -n tests/helpers/refute-match.bash && python3 -I -m py_compile tests/helpers/negated-grep-scan.py`
2. Unit: `bats tests/scripts/refute-match.bats tests/scripts/negated-grep-scan.bats`
3. Full suite: `nice -n 10 bats -r tests`
4. Database: N/A
5. Browser: N/A
6. Manual: `python3 -I tests/helpers/negated-grep-scan.py tests; echo rc=$?` → `rc=0` and `scanned N files, 0 findings`

## Confidence Score

8/10 (Patterns 2 + Gotchas 2 + Integration 2 + Validation 1 + Testing 1). The scanner's state machine is the main risk: a real file may hold a construct the masking mishandles, and that would show up as a parse error (fail closed, visible), not as a silent miss.

## Acceptance Criteria

- [ ] The scanner reports 0 findings on the PR head and exits 0, and the real-tree test asserts it.
- [ ] Every boundary case B1–B18 has a passing fixture test.
- [ ] R1–R8 pass. M1, M2 and M3 each turn their named test red (output quoted in the PR body).
- [ ] P1–P5 and the Gemini test pass.
- [ ] `bats -r tests` shows no new failures versus the Baseline.
- [ ] Unit tests cover ≥ 90% of the new helper and scanner branches (each B and R row).
- [ ] The PR body lists the 4 positive-conditional sites (`if grep … then fail`) under a follow-up issue.

## Completion Checklist

- [ ] Level 1 static
- [ ] Level 2 unit
- [ ] Level 3 full suite
- [ ] Level 4–5 N/A
- [ ] Level 6 manual scan

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| The scanner mis-parses a real construct | M | a parse error makes CI red | fail-closed exit 2 with file:line; fix the state machine and add a fixture |
| A converted site changes meaning (`-v`, pipelines) | M | a test weakens | the conversion table, per-suite runs against the Baseline, and R8 for `-v` |
| The helper load path is wrong in one suite | L | the suite fails at load | CI requires every declared @test in JUnit, so a load failure is red |
| The PR exceeds 800 lines | L | stack required | estimate about 560; if over, split the scanner and its tests into PR A2 after the sweep |

## Threat model / Out of scope

- **Inputs:** test source under `tests/`, written by repo contributors (via PR). The scanner only reads it and executes none of it.
- **Not defended:**
  - a contributor who edits the scanner or helper itself (review covers that);
  - positive-form conditionals (`if grep …; then fail`), listed in NOT Building;
  - shell constructs beyond the state machine (`eval`-built commands, aliases, `grep` reached through a variable such as `$GREP`).
- **Environments:** CI (`ubuntu`, bats 1.13.0, python3 venv) and the goko host are in scope. A host without `python3` is out of scope, since the suite already requires it.

## Baseline

- Full suite on origin/main cc19f7c: `nice -n 15 bats -r tests --report-formatter junit` → stopped by its 2400 s `timeout` (rc=124) after writing a JUnit report covering 715 tests: 707 pass, 8 fail, 0 skipped (output `~/.task-state/psak/tmp/pf391a-baseline/`). The 8 failures are the 7 `commands/l2-adapters-matrix.bats` "l2-comments.bats passes in full against …" rows plus `commands/l2-comments.bats` "P2-1: 2.0a forces full when git diff --numstat fails…". These are the same eight local failures #390 reported; CI on main is green. Compare by test name: a failure outside these eight is new. On this host run the converted suites one at a time instead of the whole tree.
- Callers: `refute_match` has none on main (`grep -rn refute_match tests` → empty). The 96 prototype sites are listed in `~/.task-state/psak/tmp/pf391a-proto/hits.txt` (`file:line: kind`). `fence.bash` copies: `grep -rn 'helpers/' tests/scripts/generate-adapters.bats` → line 149–151 only (review-rounds.bats in tests/commands, which has no site).

## R1 re-plan (PR #393, run 20261214T032939Z-35940d80: 0 Critical / 4 Important)

Families: (a) a missed negated site in a subshell form (`! ( … grep … )`, found by two passes); (b) the helper treats a failed stderr redirection as grep status 1; (c) absence checks in other shapes (empty output, downstream zero count) are outside N1/N2.

Invariant (restated, narrower and exact): outside `tests/helpers/refute-match.bash`, no file under `tests/` contains a negated grep assertion of form N1 (statement-position `!` before a pipeline or subshell whose scan is grep) or N2 (`run grep` + nonzero `$status` test); every converted assertion passes only when grep itself exits 1. Other absence shapes (empty-output and count checks) are NOT covered by this PR; they go to follow-up #392.
Verified by: R1–R9 in `refute-match.bats` (R9 new); S2 rejects a scan error; the `! ( … grep … )` form is added to the PR #394 scanner (out of this PR).

Fixes (single R1 fix commit, no gate change: the edits only make existing tests fail on scan errors):
- F1 `tests/commands/review-agents-interrogate-retired.bats:98`: replace `! (cd "$ROOT" && grep -rqF '### 2.0c Advisory Interrogate' prompts adapters)` with `refute_match -rF '### 2.0c Advisory Interrogate' "$ROOT/prompts" "$ROOT/adapters"` (same `|| { … }` tail).
- F2 `tests/helpers/refute-match.bash:26`: send grep stdout to `/dev/null` instead of `>&2` so no redirection to a closed stderr can yield status 1; keep the status cases. New test R9: a file that contains the pattern, called with `2>&-`, returns non-zero.
- F3: no code; PR body and this plan state the narrower invariant above. The sites listed by silent-failure-hunter go to #392.

## R2 outcome and re-scope (PR #393 closed → replacement PR)

R2 (run 20261214T034710Z-dd088975): 0 Critical, 1 Important — same family as R1 F2: Bash can fail to open the helper's stdout redirection (e.g. file descriptors exhausted) and return 1 without running grep, which the helper reads as "no match". A repeated family in R2 closes the PR under the cap.

Design change (removes the family instead of patching it): the helper runs `grep -q` with NO redirection on the grep command. `-q` writes nothing to stdout, so there is no redirection that can fail before grep runs; status 1 can then only come from grep itself. grep's own error messages still go to the inherited stderr. With `-q`, a match plus an error exits 0 (reported as a match → assertion fails) and an error without a match exits 2 (→ fails). Behaviour for callers is unchanged.
Verified by: R1–R9 unchanged and passing; a static test R10 asserts the helper's grep line carries `-q` and no `>` redirection, so a future edit cannot reintroduce the family silently.

## R1 re-plan for PR #395 (run 20261214T040819Z-2bd3832b: 0 Critical / 3 Important)

Common cause (one family, "an assertion can pass on zero or wrong input"): (1) R10 inspects one physical line, so a redirection on a continuation line escapes; (2) the Gemini dry-run check matches `gemini` anywhere in a row, not the destination; (3) `p3_all` feeds loops through process substitution, whose failure the loop never sees, so zero paths means zero scans and a pass.

Fix rule applied to all three: check the input set first (count and identity), then assert on it.
- F1 `tests/scripts/refute-match.bats` R10: source the helper and inspect `declare -f refute_match` (Bash prints the normalized function, continuation lines joined). Require exactly one line that invokes grep, containing ` -q ` and no `>`. Negative control: a temporary copy of the helper with `\`-continued `>/dev/null` on the grep call makes the check fail (do it in a test against a fixture copy in `$BATS_TEST_TMPDIR`, not by mutating the real helper).
- F2 `tests/adapters/parity.bats` Gemini dry-run test: parse each `DRY RUN` row's destination path, require every destination to lie under the repo's `adapters/gemini/` directory (resolved path prefix, not a substring), and dedupe on destinations (not whole rows). Keep the producer-status checks.
- F3 `tests/commands/structure.bats`: add `p3_files <name>` that runs `p3_all`, checks its exit status, loads the paths into an array, requires exactly 7 entries and that each is a regular file, and fails otherwise. `p3_pin` and the three negative loops iterate that checked array instead of `< <(p3_all …)`. Regression: a test that makes `p3_files` see a missing root fails.
No CI gate becomes stricter: only existing tests stop passing on missing input.

## Re-scope after #395 (closed at cap, R2 run 20261214T043814Z-184c5e61: 0 Critical / 4 Important)

#395 R2 repeated two families: the static R10 guard (new redirection shapes each round) and input-set completeness (P3 count vs exact set, Gemini destinations, Bash 3.2 portability of `mapfile`/`realpath -m`). Per the early re-route rule this PR ships only the core whose findings converged:

- `tests/helpers/refute-match.bash` exactly as at fff93fa (`grep -q`, no output redirection, status 0 → fail with message, 1 → pass, ≥2 → fail as grep error).
- `tests/scripts/refute-match.bats` R1–R9 (behaviour only). **R10 and its negative control are dropped** — no static guard on the helper's own source.
- Direct single-file conversions only: `! grep -q P "$fixed_file"` → `refute_match P "$fixed_file"` in review-rounds, l2-comments, review-agents-interrogate-retired, gitignore-exclude, install, state-file, interrogate-validate, macos-portability, verify-map, generate-adapters (S2 + the `<<<` Traceback sites).
- **Excluded → #392:** structure.bats P3 loops, parity.bats Gemini dry-run + Objective block, gen-ai-context-sandbox.bats, review-clone-wiring.bats, every positive-form / empty-output / count-shape site. #392 designs one shared, portable file-set helper first.

Invariant: every converted absence assertion fails when the pattern matches **and** when grep itself errors (missing file, bad regex), and passes only on grep status 1 — independent of `set -e` and of the `!` negation quirk.
Verified by: R1–R9 (match → fail, no match → pass, missing file → fail, bad option rejected, stdin, recursive, -v/-x/-F, stderr closed) plus the 11 converted suites green.

Gate impact: none stricter — tests only, no CI step or policy added; #394 (scanner) stays draft until made advisory.
Known pre-existing: l2-comments `P2-1: 2.0a forces full …` fails on this host on origin/main too (env-specific), unchanged by this PR.
