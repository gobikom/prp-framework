---
status: in-progress
runner: bash
mode: standard
---

# prp-framework#387: install.sh gitignore stage keeps the real git stderr, the first failure and each failure

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
gobikom/prp-framework#387 lists three gaps in how the gitignore stage of `scripts/install.sh` reports git failures, plus one Low:

1. When `--show-toplevel` fails, the stage replaces git's message with a generic "the repo root".
2. When `--git-common-dir` and `--show-prefix` both fail, the second failure is never reported.
3. `_gi_git` runs a failed git command a second time to get its stderr. If that re-run succeeds, the ledger says nothing. If it fails with different text, the ledger shows the re-run's text instead of the first run's.
4. (Low) `echo -e` re-expands escape sequences that come from git's stderr. On goko, a crafted `.git` put a real terminal escape on screen.

This PR fixes all four. The write/refuse decisions do not change; only the reason text and how it is printed change.

## User Story
As an operator whose install refuses to write the gitignore rules, I want the ledger to show git's own words from the call that failed, and every failed call, printed literally. Then I can fix the real cause without reproducing it by hand.

## Problem / Solution
| # | Where (scripts/install.sh @ e8a82ce) | Problem | Solution |
|---|---|---|---|
| 1 | :957 `_gi_git _gi_top rev-parse --show-toplevel \|\| _gi_top="the repo root"` | git's stderr and exit status are dropped | On failure: `_gi_top="the repo root (git rev-parse --show-toplevel exit $rc${_gi_err:+: $_gi_err})"` |
| 2 | :931-955 | `_gi_why` holds the common-dir failure. When `EXCLUDE_FILE` is empty, the `elif` chain never reports the show-prefix failure | Save the show-prefix reason in `_gi_pfx_why` right after its call. When both fail, the message carries both: `…(${_gi_why}; git rev-parse --show-prefix exit N: err)…` |
| 3 | :866-877 `_gi_git` re-runs git for stderr | The stderr comes from a different run | Capture stdout and stderr from ONE run: stderr goes to a private temp file (`mktemp "${TMPDIR:-/tmp}/prp-gi-err.XXXXXX"`, mode 0600 by mktemp); take its first line, then delete the file. If mktemp fails, run git once with stderr dropped and set `_gi_err="(git stderr not captured: mktemp failed)"`. Never run git twice |
| 4 | :797 `echo -e "…$1…"` and :1156 `echo -e "…$_GITIGNORE_WARN…"` | `-e` expands `\e`, `\033` etc. inside git's text | `printf '%b%s%b\n' "$YELLOW" "  ⚠️  .gitignore not updated: $1" "$NC" >&2`; the same at :1156. The colour codes go through `%b`; the text always goes through `%s` |

## Invariant
Invariant:
- (a) Every git failure in the gitignore stage that reaches the ledger shows the stderr line 1 and exit status of THAT call. No call is ever run twice.
- (b) When several calls fail, every failure is named.
- (c) Text that came from git is printed byte-for-byte, with no escape expansion.
- (d) Which files are written or refused, and the exit status, are unchanged for every input.

Verified by: X1-X30 unchanged (d), plus X31-X36 below.

### Invariant coverage
| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| show-toplevel fails while in a subdirectory | refused; message has `--show-toplevel exit 128: fatal: <stub text>` | X31 | restore `\|\| _gi_top="the repo root"` |
| common-dir AND show-prefix both fail | refused; message names both stub texts | X32 | drop `_gi_pfx_why` |
| stub fails on its 1st call and succeeds on a 2nd (counter file) | refused with the 1st call's text; the counter shows exactly 1 call | X33 | restore the re-run |
| stub fails with text A, then B on a re-run | ledger has A, not B | X34 | restore the re-run |
| stub stderr contains a literal `\033[31m` | output contains the literal backslash text and no ESC byte (0x1b) | X35 | restore `echo -e` at :797 or :1156 (both are asserted: stderr and the final summary) |
| mktemp fails (`TMPDIR` is an unwritable dir) and git fails | refused; reason has `git stderr not captured: mktemp failed`; the counter shows 1 call | X36 | drop the fallback |

## Metadata
- Type: BUG_FIX · Complexity: LOW-MEDIUM · Tasks: 4
- Runner: bash/bats · Type Check: `bash -n scripts/install.sh` · Lint: `shellcheck -S warning scripts/install.sh` (if installed) · Test: `bats tests/install/gitignore-exclude.bats tests/install/gitignore-append.bats` · Full: `bats -r tests` (CI runs every suite) · Build: N/A
- Tier: normal. These are error-message paths in the installer. No gate, policy or parser change, and the write/refuse decisions are unchanged.
- Design alternatives: not triggered (not Design-first).
  - APPROACH_CHOSEN: a single run with stderr captured to a temp file.
  - Rejected: (i) keep the re-run and label its text "from a re-run". It is still lossy when the re-run succeeds. (ii) Swapping file descriptors into two variables. That needs a delimiter or a process substitution and is racy or unreadable.

## Baseline (origin/main e8a82ce)
- `nice -n 10 bats tests/install/gitignore-exclude.bats tests/install/gitignore-append.bats`. The result is recorded in the PR; the implementer re-measures it before changing anything.
- Callers of `_gi_git`, from `grep -n '_gi_git ' scripts/install.sh`: rev-parse --is-inside-work-tree (:898), ls-files (:907), --git-common-dir (:934), --show-prefix (:951), --show-toplevel (:957), check-ignore (~:1090). The callers read `_gi_err` only right after their own call.
- Tests that assert the reason text: X28 (`detected dubious ownership`), X29 (`git rev-parse exit 128: fatal: not a git repository: broken HEAD`), X30, X16, X20. All must stay green.

## Mandatory Reading
- P0 `scripts/install.sh` :790-800 (`_gitignore_fail`), :855-962 (`_gi_git` and the tracked branch), :1085-1100 (check-ignore), :1150-1158 (summary)
- P0 `tests/install/gitignore-exclude.bats` :1-42 (helpers `refused`, `continued`, `lacks`), :355-415 (`git_stub`, X26-X30)
- P1 issue gobikom/prp-framework#387, and the #386 review comment linked in it

## Patterns to Mirror
- Reason format (install.sh:936): `_gi_why="git rev-parse --git-common-dir exit $_gi_rc${_gi_err:+: $_gi_err}"`
- mktemp with the error captured (install.sh:203): `if ! tmp=$(mktemp "$d/.prp-tmp.XXXXXX" 2>&1); then …`
- Test stub (bats:355-359) `git_stub <case pattern> <stderr> <exit>`, and run with `PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp`, then `refused '<text>'`

## Files to Change
| File | Action |
|---|---|
| `scripts/install.sh` | UPDATE: `_gi_git` (:866-877), :951-958, :797, :1156 |
| `tests/install/gitignore-exclude.bats` | UPDATE: append X31-X36 after X30 (:415) |

## NOT Building
- Changing any other `echo -e` in install.sh. Those lines carry no git or external text.
- Escaping paths in the ledger line (:1140). That is a separate class; file a follow-up only if a review finds it.
- Changing any write/refuse decision.

## Step-by-Step Tasks

### Task 1: `_gi_git` runs once
- IMPLEMENT:
  ```bash
  _gi_git() {
      local _gi_v=$1 _gi_o _gi_r=0 _gi_ef
      shift
      _gi_err=""
      if _gi_ef=$(mktemp "${TMPDIR:-/tmp}/prp-gi-err.XXXXXX" 2>/dev/null); then
          _gi_o=$(git -C "$_gi_dir" "$@" 2>"$_gi_ef") || _gi_r=$?
          if [ "$_gi_r" -ne 0 ]; then
              IFS= read -r _gi_err < "$_gi_ef" || :
          fi
          rm -f -- "$_gi_ef"
      else
          _gi_o=$(git -C "$_gi_dir" "$@" 2>/dev/null) || _gi_r=$?
          [ "$_gi_r" -eq 0 ] || _gi_err="(git stderr not captured: mktemp failed)"
      fi
      printf -v "$_gi_v" '%s' "$_gi_o"
      return "$_gi_r"
  }
  ```
  - `rm -f -- "$_gi_ef"` deletes exactly the file this function created, by its variable.
  - Update the comment at :863-864 to say "one run; stderr line 1 from that run".
- GOTCHA:
  - `read` returns 1 when the stderr file has no trailing newline, but `_gi_err` is still set; hence `|| :`.
  - Keep `IFS=` so leading spaces are kept.
  - `set -e` state: install.sh does not use `set -e` here (check `head -20 scripts/install.sh`); keep the `|| _gi_r=$?` form either way.
- VALIDATE: `bash -n scripts/install.sh && nice -n 10 bats tests/install/gitignore-exclude.bats`

### Task 2: every failure is named (#387 items 1 and 2)
- IMPLEMENT:
  - After the show-prefix call (:951), set `_gi_pfx_why=""`, and if `_gi_rc -ne 0`, set `_gi_pfx_why="git rev-parse --show-prefix exit $_gi_rc${_gi_err:+: $_gi_err}"`.
  - The empty-EXCLUDE_FILE branch: `_gitignore_fail "cannot resolve the repo-local exclude${_gi_why:+ ($_gi_why${_gi_pfx_why:+; $_gi_pfx_why})}…"`. If `_gi_why` is empty but `_gi_pfx_why` is set, still include it. Build a local `_gi_reasons` by joining the non-empty reasons with `; `.
  - The show-prefix branch uses `_gi_pfx_why`.
  - Toplevel:
    ```bash
    _gi_rc=0
    _gi_git _gi_top rev-parse --show-toplevel || _gi_rc=$?
    [ "$_gi_rc" -eq 0 ] || _gi_top="the repo root (git rev-parse --show-toplevel exit $_gi_rc${_gi_err:+: $_gi_err})"
    ```
- VALIDATE: same as Task 1.

### Task 3: literal printing (Low)
- IMPLEMENT:
  - :797 → `printf '%b%s%b\n' "$YELLOW" "  ⚠️  .gitignore not updated: $1" "$NC" >&2`
  - :1156 → `printf '%b%s%b\n' "$YELLOW" "⚠️  .gitignore was NOT fully configured: $_GITIGNORE_WARN" "$NC"`
- GOTCHA: `refused()` matches `'.gitignore was NOT fully configured:'*"$1"*` in `$output`; the text is unchanged.
- VALIDATE: `nice -n 10 bats tests/install/gitignore-exclude.bats tests/install/gitignore-append.bats`

### Task 4: tests X31-X36 (append after X30)
- Use `git_stub` where it fits. For a counting stub, write the stub with `cat > … <<'STUB'` the way X26 does. The counter file is `$BATS_TEST_TMPDIR/calls`; the stub appends one line per matching call.
- X31:
  - setup: `v2; commit_ignore; mkdir "$project/sub"; git_stub '*show-toplevel*' 'fatal: toplevel stub' 128`;
  - run `PATH=… run install_at "$project/sub"`;
  - assert `[ "$status" -eq 1 ]` and `[[ $output == *'--show-toplevel exit 128: fatal: toplevel stub'* ]]`.
- X32: a stub that fails BOTH `*git-common-dir*` (text `fatal: cd stub`) and `*show-prefix*` (text `fatal: pfx stub`), each exit 128. Assert `refused 'fatal: cd stub'` and that the output also contains `fatal: pfx stub`.
- X33:
  - counting stub on `*git-common-dir*`: the first call echoes `fatal: first` to stderr and exits 128; later calls run the real git;
  - assert `refused 'fatal: first'`;
  - assert `[ "$(grep -c . "$BATS_TEST_TMPDIR/calls")" -eq 1 ]`.
- X34: counting stub; call 1 → `fatal: A` exit 128; call 2 → `fatal: B` exit 128. Assert the output contains `fatal: A`; then `lacks -F 'fatal: B' <<<"$output"`, or check with `[[ $output != *'fatal: B'* ]]`.
- X35:
  - `git_stub '*git-common-dir*' 'fatal: \033[31mred' 128`. The printf in `git_stub` writes `echo "%s"` into the stub. The stub's `/bin/sh` echo may expand `\033` itself (dash does), so write this stub with a heredoc using `printf '%s\n' 'fatal: \033[31mred' >&2` to emit literal backslash text;
  - assert `[[ $output == *'\033[31mred'* ]]`;
  - assert no 0x1b byte: `! printf '%s' "$output" | grep -q $'\x1b'`. Watch out for bats `!` semantics: use `run`, or `[[ $output != *$'\e'* ]]`. The latter is preferred because bats ignores a non-final bare `!` (see #385).
  - Note: `$output` has stderr merged, because bats `run` captures both streams.
- X36:
  - `mkdir "$BATS_TEST_TMPDIR/ro"; chmod 500 "$BATS_TEST_TMPDIR/ro"`;
  - a counting stub failing `*git-common-dir*`;
  - `TMPDIR="$BATS_TEST_TMPDIR/ro" PATH=… run install_prp`;
  - assert `refused 'git stderr not captured: mktemp failed'` and that the calls count is 1;
  - `chmod 700` the dir back at the end of the test so bats can clean it up.
  - GOTCHA: other mktemp calls in install.sh use `$d` (the project dir), not TMPDIR, so the rest of the install is unaffected. Confirm with `grep -n mktemp scripts/install.sh`.
- VALIDATE: `nice -n 10 bats tests/install/gitignore-exclude.bats`. All rows must pass. Then run the mutation proof for each row from the coverage table, on a scratch copy under `~/.task-state/psak/tmp/pf387/mut/`, never in the worktree. Report each mutation's red row.

## Testing Strategy
See the Invariant coverage table.

Edge cases:
- a stderr without a trailing newline (the `read` rc);
- an empty stderr on failure. `_gi_err` is empty, so the `${_gi_err:+…}` keeps today's text;
- a successful call leaves `_gi_err` empty.

## Docs Impact
N/A. The ledger reason text is not documented in docs/ or the README; checked with `grep -rn 'show-toplevel\|not fully configured' docs README.md CHANGELOG.md`. Add a CHANGELOG "Unreleased → Fixed" line only if CHANGELOG has an Unreleased section.

## Gate Compliance
Gate Compliance: N/A.
- Checked: no commands/*.md, no adapters, no CI workflow, no flags or billing.
- The change is limited to installer error-message text plus tests.

## Threat model / Out of scope
- Inputs: the target repo's `.git` (it can be crafted, which is why item 4 exists), `TMPDIR`, and `PATH` (git).
- Out of scope: a host where `mktemp` is missing entirely. That is handled by the fallback branch anyway.

## Validation Commands
1. Static: `bash -n scripts/install.sh`
2. Unit: `nice -n 10 bats tests/install/gitignore-exclude.bats tests/install/gitignore-append.bats`
3. Full: `nice -n 10 bats -r tests/install`. CI runs everything.
4. Database / Browser: N/A
5. Manual: the mutation proof (Task 4), and `ls "${TMPDIR:-/tmp}" | grep -c prp-gi-err` is unchanged before and after a run (no leaked temp files).

## Acceptance Criteria
- [ ] X1-X30 pass unchanged; X31-X36 pass; each X31-X36 row goes red under its mutation
- [ ] git is never run twice for one `_gi_git` call
- [ ] No `echo -e` prints a git failure reason (stderr text)
- [ ] No temp file is leaked

## Confidence Score
8/10 (P:2 G:2 I:2 V:1 T:1)

## Risks
| Risk | Mitigation |
|---|---|
| dash `echo` in a stub expands `\033` itself | X35 uses a heredoc stub with printf `%s` |
| `TMPDIR` unwritable also breaks bats | Set it only on the install command (X36), and chmod the dir back |
