---
status: pending
runner: bats
mode: fast-track
---

# install.sh does not hang on the Codex plugin check

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
`scripts/install.sh` runs `codex plugin list` when `~/.codex/plugins/cache/prp-marketplace/prp-core` is absent. That command asks every remote marketplace and can hang. Measured 2026-12-29 with codex-cli 0.173.0: no output after 60 s on Linux and on macOS, while `codex plugin list -m prp-marketplace` answered in under 1 s on both.

- Ask only for our marketplace: `codex plugin list -m prp-marketplace`.
- Limit the wait, so any later hang costs seconds and prints a warning.

## Invariant
Invariant: install.sh finishes whatever `codex` does, and skips the shared skills only when Codex reports prp-core as installed.
Verified by: the coverage table below.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| stub `codex` never returns (`exec sleep 60`), limit 1 s | rc 0 in under 20 s, skills installed, warning on stderr, the stub process is gone | C1 | remove the limit |
| stub ignores TERM, limit 1 s | same as C1 (killed with KILL) | C2 | drop the KILL step |
| stub prints `prp-core@prp-marketplace  installed, enabled  4.2.2` only when its arguments are exactly `plugin list -m prp-marketplace` | skills skipped, "already installed" line, no warning | C3 | drop `-m prp-marketplace` |
| stub prints `prp-core@prp-marketplace  not installed` | skills installed | C4 | go back to `prp-core.*installed` |
| stub exits 2 | rc 0, skills installed, warning on stderr with the exit code | C5 | drop the warning |
| `codex` not on PATH | rc 0, skills installed, no warning | C6 | drop the `command -v` check |
| cache directory present | skills skipped and the stub is never called | C7 | call `codex` first |

## Metadata
Runner: bats · Test: `bats tests/install/codex-plugin-check.bats` · Static: `bash -n scripts/install.sh` · Lint, type check, build: none in this repo for shell
Tier: normal — installer detection step, no gate or policy path

## Files to Change
| File | Change |
|---|---|
| `scripts/install.sh` | helper `_codex_has_prp_plugin` just above the check at line 683, used in the `elif` at line 686 |
| `tests/install/codex-plugin-check.bats` | CREATE, C1-C7 |
| `changelog.d/install-codex-timeout.md` | CREATE, one `### Fixed` entry (format: `changelog.d/README.md`) |

## Tasks
1. Helper `_codex_has_prp_plugin`:
   - return 1 silently when `command -v codex` finds nothing;
   - limit in seconds from `PRP_CODEX_TIMEOUT`, default 10; a value that is not a positive integer means 10;
   - output to a `mktemp` file in `${TMPDIR:-/tmp}`, never a pipe: a grandchild that survives would keep a pipe open and hang the reader. Remove the file on every path. If `mktemp` fails, warn and return 1;
   - start `codex plugin list -m prp-marketplace` in the background with stdin from `/dev/null` and stderr discarded, poll with `kill -0` every 0.2 s, `wait` for the exit code;
   - at the limit send TERM, wait up to 1 s, then KILL, by PID only. Then warn and return 1;
   - non-zero exit: warn with the code and return 1;
   - return 0 only if a line matches `^[[:space:]]*prp-core@prp-marketplace[[:space:]]+installed`.
   GOTCHA: macOS has no `timeout`, and `/bin/bash` there is 3.2. The script has `set -e`; a `kill` or `wait` that fails must not end it. Job-control messages such as "Terminated" must not reach the output.
   MIRROR: warnings use `printf '%b  ⚠️  …%b\n' "$YELLOW" … "$NC" >&2`; writes outside the project carry a `# fs-ok:` comment as at line 1074.
2. The warning says what happened and what follows: the shared skills are installed into `.agents/skills`, and Codex lists each skill twice if its prp-core plugin is installed.
3. Tests C1-C7. Setup as in `tests/install/ralph-cleanup.bats` (`HOME` in `$BATS_TEST_TMPDIR`, `install_prp` with `--minimal --no-inject`), stubs in `$BATS_TEST_TMPDIR/bin` as in its R8. C6 needs a PATH without the host's `codex`: build a directory of symlinks to the tools on PATH, leaving `codex` out.
4. Changelog fragment.

## Baseline
`codex` is called once in `scripts/` (`install.sh:686`); `scripts/sync.sh` runs install.sh once per project, so one hang stops the whole sync. No existing test calls `plugin list`; `tests/e2e/install-sandbox.bats:181` covers only the cache directory. The bats suite runs on Linux and in CI, because bats is not installed on the Mac.

## NOT Building
No change to `sync.sh` or the cache-directory check, no use of `CODEX_HOME`, no retry.

## Validation Commands
- `bash -n scripts/install.sh`
- `bats tests/install/codex-plugin-check.bats` and the rest of `tests/install/` (run by the orchestrator on Linux)
- `python3 scripts/changelog-assemble.py 9.9.9 --dry-run`

## Acceptance Criteria
- AC1: C1-C7 pass, and each listed mutation turns its test red.
- AC2: the rest of `tests/install/` and `tests/e2e/install-sandbox.bats` keep passing.
- AC3: on the Mac, with the real `codex`, install.sh into a throwaway project ends without a warning.

## Docs Impact
N/A: no documented command or output changes; `PRP_CODEX_TIMEOUT` is described in the comment above the helper.

## Gate Compliance
N/A: installer script only. Checked: no web pages, no API routes, no schema, no flags, no billing.

## Threat model / Out of scope
`codex` on PATH and `HOME` belong to the user running the installer. Out of scope: a hostile `codex` binary, which already runs with the user's rights.

## Confidence Score
9/10
