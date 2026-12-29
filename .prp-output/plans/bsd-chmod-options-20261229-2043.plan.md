---
status: pending
runner: bash + bats
mode: fast-track
---
# Portable chmod option order

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary
`chmod MODE -- FILE` works with GNU chmod only. BSD chmod (macOS) stops reading options at MODE and takes `--` as a file name: `chmod: --: No such file or directory`, exit 1. On macOS `scripts/install.sh` therefore cannot write its stamp files and ends with exit 1, and `scripts/gen-ai-context.sh --init` cannot create PROJECT.md. `chmod -- MODE FILE` works on both (measured on macOS: exit 1 for the old form, 0 for the new).

## Invariant
Invariant: every chmod call in the scripts puts `--` before the mode, so it means the same on GNU and BSD, and a real chmod failure is still reported.
Verified by: `tests/scripts/bsd-chmod.bats`.

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| install.sh stamp write | exit 0, `.claude/prp-preset` written | M1 | old order at install.sh:207 |
| gen `--init`, normal template | exit 0, PROJECT.md mode 644 | M2 | old order at gen-ai-context.sh:1044 |
| gen `--init`, template without AUTO-GEN markers | exit 0, PROJECT.md mode 644 | M3 | old order at gen-ai-context.sh:950 |
| stub really acts like BSD | stub exits 1 for `644 -- f`, 0 for `-- 644 f` | M4 | stub passes everything through |

## Metadata
Type: BUG_FIX. Complexity: LOW. Type Check / Lint / Build: N/A (shell). Test: `bats tests/scripts/bsd-chmod.bats`. Tier: normal — option order only.

## Files to Change
| File | Change |
|---|---|
| `scripts/install.sh:207` | `chmod -- "$mode" "$tmp"` |
| `scripts/gen-ai-context.sh:950` | `chmod -- 0644 "$src"` |
| `scripts/gen-ai-context.sh:1044` | `chmod -- 0644 "$tmp_md"` |
| `tests/scripts/gen-ai-context-sandbox.bats:2710` | `chmod -R -- u+w "$g"` |
| `tests/scripts/bsd-chmod.bats` | CREATE, tests M1-M4 |
| `changelog.d/bsd-chmod-options.md` | CREATE, `### Fixed`, one bullet |

## Integration Points
None new. CI picks up `tests/scripts/*.bats` as it does today.

## Tasks
1. Change the four lines above. Nothing else on those lines changes.
2. Create `tests/scripts/bsd-chmod.bats`. `setup` puts a `chmod` stub first on PATH. The stub walks its arguments: options before the first operand are skipped; a `--` before any operand ends the check; a `--` after the first operand prints `chmod: --: No such file or directory` to stderr and exits 1. Otherwise it execs the real chmod, resolved before PATH changes. M1 mirrors `install_prp` and `setup` in `tests/install/fs-write.bats:4-16` (temp HOME, `--minimal --no-inject`). M2 and M3 mirror `setup` in `tests/scripts/gen-ai-context-sandbox.bats:6-18`; M3 deletes the AUTO-GEN marker lines from the copied template. Read modes with `stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f"`. Every assertion must be able to fail the test (no bare `! cmd` except as the last command). Do not name a variable `stderr`, `output`, `lines` or `status`.
3. Write the changelog fragment in the style of `changelog.d/install-codex-timeout.md`.

## Validation Commands
- `bash -n scripts/install.sh && bash -n scripts/gen-ai-context.sh`
- `git grep -nE 'chmod [^|;&]*[^ ] -- ' -- scripts tests` shows only lines where `--` comes before the mode (and the stub's own text)
- `bats tests/scripts/bsd-chmod.bats tests/scripts/gen-ai-context-sandbox.bats tests/install/fs-write.bats` (bats is not installed on the Mac; the orchestrator runs it on Linux, with the mutations)
- On macOS: `bash scripts/install.sh <temp git repo> --minimal --no-inject` exits 0

## Docs Impact
N/A — no documented behaviour, flag or command changes; the changelog fragment covers it.

## Gate Compliance
N/A — checked: no web pages, API routes, schema, flags or billing in this repo's change; two shell scripts and tests only.

## Threat model / Out of scope
Paths come from `mktemp` inside the project. Other GNU-only calls (`mv -T`, `stat -c`) already have BSD fallbacks and are not touched. A host without chmod is out of scope.

## Baseline
At 34310e1: `git grep` finds four `chmod ... --` calls outside Markdown, all listed above. Linux tests for these files pass there; macOS `install.sh` exits 1.

## Confidence Score
9/10
