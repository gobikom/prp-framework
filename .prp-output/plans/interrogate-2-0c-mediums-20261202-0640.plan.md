---
status: pending
runner: bats
mode: full
issue: gobikom/agent-devops#1471
---

# Plan: interrogate 2.0c — five R2 Mediums (agent-devops#1471)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

Follow-up to prp-framework#299 (merged 121dba0). Fixes the five R2 Medium findings in `prompts/review-agents.md` Phase 2.0c and its two timing stamps, then regenerates the 6 adapters:

1. The `Interrogate:` line is written into the aggregate artifact, which aggregated mode posts (`gh pr review --body-file`) and commits. It must be terminal-only in every mode.
2. The `(timing not recorded)` note (`$TN`) is lost on the LAUNCH path.
3. `r1_agents_start` (2.2.0) and `r1_end` (Step C) stamp in every round, not only round 1.
4. `gh pr view` and `git fetch` in 2.0c-pre have no timeout.
5. `select.sh` stderr is thrown away (`2>/dev/null`), so a selector error has no reason.

## User Story

As a reviewer running `/prp-core:prp-review-agents` (with or without `--l2-comments`),
I want the advisory interrogate output never to reach the PR, its timing to be honest, and its failures to say why,
so that ops#144 (nothing advisory feeds a PR comment) holds in both modes and a skipped interrogate can be diagnosed.

## Problem / Solution

- **Problem 1:** `prompts/review-agents.md:1326` says the Round Check lines go into "the terminal output and the local `.prp-output/reviews/` artifact". In aggregated mode that artifact is `pr-{N}-agents-review.md`, the body of `gh pr review` (`:1842-1849`) and the file committed by "Commit Review Artifact" (`:1483-1497`). So the Interrogate line reaches a PR review body and git. **Solution:** the Interrogate line is printed to the terminal only, in every mode, and never written into any file under `.prp-output/`.
- **Problem 2:** `:607` sets `TN`; case `0)` at `:617` prints only `INTERROGATE_LAUNCH=…`. The `INTERROGATE:` line comes later from run.sh, which knows nothing about `TN`. **Solution:** case `0)` also prints `INTERROGATE_TIMING=not recorded` when `TN` is set, and the 2.0c-run prose says to append ` (timing not recorded)` to the run.sh line in that case.
- **Problem 3:** `:768` and `:1824` stamp unconditionally. timing.sh is first-stamp-wins, so a round 2 run stamps `r1_agents_start`/`r1_end` whenever round 1 did not (e.g. R1 stamp failed, or R1 ran on an older prompt). **Solution:** both lines start with a round-1 guard that reads `.prp-output/reviews/pr-{NUMBER}-round`.
- **Problem 4:** `:609` `gh pr view` and `git fetch` can hang forever, blocking the round. **Solution:** run both under `timeout`/`gtimeout` (same lookup as `scripts/review/pass-budget.sh:36-38`) with a bound; no timeout binary → skip with one line (fail closed, never unbounded).
- **Problem 5:** `:614` `2>/dev/null`. **Solution:** capture stderr to a temp file and, for rc ≠ 0/1, append its first line (printable chars only, ≤ 200 chars) to the `INTERROGATE:` line.

## Invariant

**Invariant:** 2.0c's output (any `INTERROGATE*` line, selector text, run report) reaches only the terminal: never a file under `.prp-output/`, a PR comment, a review body, `git add`, or the L2 marker. Every 2.0c-pre exit is bounded in time and exits 0 with exactly one `INTERROGATE:` line or one `INTERROGATE_LAUNCH=` line. The `r1_*` timing stamps are written only in round 1.

**Verified by:**
- T1 (structure): in all 7 files, the Round Check text names the Interrogate line as terminal-only and no sentence puts it into the `.prp-output/reviews/` artifact; the 2.0c invariant line lists `.prp-output/` among the places it never reaches.
- T2–T7 (executable, harness in `tests/commands/review-agents-interrogate.bats`): the boundary cases below.
- Existing tests: `no git add mentions interrogate`, B1–B6, B11 stay green.

## Design Alternatives

Design-first: this changes review-gate-adjacent behaviour (what reaches a PR) and parses selector output.

### Boundary cases (task table)

| # | Case | Expected |
|---|------|----------|
| BC1 | aggregated mode, READY / NEEDS FIXES → `gh pr review --body-file pr-N-agents-review.md` | body has no `INTERROGATE` text |
| BC2 | aggregated mode, NO_COMMIT unset → artifact committed | committed file has no `INTERROGATE` text |
| BC3 | aggregated mode, draft or `gh pr review` failure → `gh pr comment` fallback | same file → no `INTERROGATE` text |
| BC4 | `--l2-comments` mode | per-pass comments and L2 marker have no `INTERROGATE` text; terminal shows the line |
| BC5 | FIRE + timing stamp failed | `INTERROGATE_LAUNCH=` plus `INTERROGATE_TIMING=not recorded` |
| BC6 | FIRE + timing ok | no `INTERROGATE_TIMING` line |
| BC7 | round 2 (round file = 2) | no `r1_agents_start`, no `r1_end` stamp |
| BC8 | round file missing/unreadable | no `r1_*` stamp |
| BC9 | round 1 | both stamps called as today |
| BC10 | `gh pr view` hangs | `INTERROGATE: skipped — cannot compute base$TN` within the bound, exit 0 |
| BC11 | `git fetch` hangs (base not local) | same line within the bound, exit 0 |
| BC12 | no `timeout` and no `gtimeout` on PATH | `INTERROGATE: skipped — no timeout command$TN`, exit 0, gh never called |
| BC13 | selector rc 2 with stderr `error: bad base` | `INTERROGATE: skipped — selector error: error: bad base$TN` |
| BC14 | selector stderr with control chars / ESC / > 200 chars | only printable chars, ≤ 200 chars, one line |
| BC15 | selector rc 2/3 with empty stderr | today's line unchanged (`selector error`, `diff over the selector cap`) |
| BC16 | selector rc 0/1 with stderr noise | stderr not shown (FIRE/SKIP lines unchanged) |

### D1: terminal-only everywhere (single rule)
Invariant: as above, verbatim.
| Boundary case | Handled how | Test |
|---|---|---|
| BC1–BC3 | Round Check prose: Interrogate line goes to terminal only, in every mode; the artifact gets only Re-route + Next step | T1 |
| BC4 | same rule; L2 already excludes it | T1 |
| BC5–BC6 | case `0)` adds `[ -n "$TN" ] && echo "INTERROGATE_TIMING=not recorded"`; 2.0c-run prose appends | T2 |
| BC7–BC9 | prefix `[ "$(cat .prp-output/reviews/pr-{NUMBER}-round 2>/dev/null)" = 1 ] &&` on both stamp lines | T3 (structure over 7 files + executable fence run of 2.2.0 first line and Step C last line) |
| BC10–BC12 | `TO=$(command -v timeout || command -v gtimeout)`; `NS=${PRP_INTERROGATE_NET_SECS:-60}` numeric-guarded; `"$TO" "$NS" gh …`, `"$TO" "$NS" git fetch …` | T4, T5 |
| BC13–BC16 | `SE=$(mktemp)`; `2>"$SE"`; `ERR=$(head -n1 "$SE" | tr -cd '[:print:]' | cut -c1-200)`; `rm -f "$SE"`; rc 2/3/* lines append `: $ERR` when non-empty | T6, T7 |
Est. changed lines: ~45 prompt + ~70 tests (adapters generated, excluded) · Files: prompts/review-agents.md, tests/commands/review-agents-interrogate.bats, 6 generated adapters
Covers all boundary cases: yes
Channels trusted: none new (selector stderr is treated as data: sanitized, terminal-only)

### D2: mode-conditional artifact line
Write the Interrogate line into the artifact only when `L2_COMMENTS=1` (artifact is then untracked and never posted); terminal-only otherwise. Items 2–5 as D1.
Covers all boundary cases: yes for BC1–BC3, but relies on the artifact never being posted under L2 — a second rule to keep true (`:1655`), and any future path that posts the L2-mode artifact re-opens ops#144.
Channels trusted: `L2_COMMENTS` flag state (1)
Est. changed lines: ~55 prompt + ~70 tests.

### D3: sidecar file in the git dir
Write the Interrogate line to `$(git rev-parse --absolute-git-dir)/prp-interrogate/pr-N/line` and print it; Phase 6 reads it back. Items 2–5 as D1.
Covers all boundary cases: yes, but adds a file channel that Phase 6 must trust (a stale file from an earlier run would be reported as this run's).
Channels trusted: sidecar file on disk (1)
Est. changed lines: ~65 prompt + ~80 tests.

SELECTED: D1 — rule step 2 decided (trusts no new channel; D2 trusts the flag state, D3 a file)
REJECTED: D2 — step 2: trusts `L2_COMMENTS` state to keep the artifact unposted
REJECTED: D3 — step 2: trusts a sidecar file; also larger (step 3)

## Metadata

- Type: BUG_FIX · Complexity: MEDIUM (one prompt section + tests, 5 items)
- Systems: `prompts/review-agents.md` (2.0c, 2.2.0, Round Check, Step C), adapters (generated), bats tests
- Runner: bats (bats-core 1.13.0, as CI) + python3
- Type Check: N/A (bash/markdown) — `bash -n` on extracted fences (task 7)
- Lint: `python3 scripts/generate-adapters.py --diff` must report `0 differ` after regeneration
- Test: `nice -n 19 bats tests/commands/review-agents-interrogate.bats tests/commands/review-rounds.bats tests/scripts/interrogate-timing.bats tests/scripts/interrogate-select.bats`
- Full suite: `nice -n 19 bats -r tests`
- Build: `python3 scripts/generate-adapters.py`
- Tier: gate — changes review-agents (review tooling). Machine tier decides.
- Task count: 8

## UX Design

```
BEFORE (aggregated mode)                     AFTER
terminal: Re-route / Next / Interrogate      terminal: Re-route / Next / Interrogate
artifact: Re-route / Next / Interrogate ───► artifact: Re-route / Next
gh pr review body: ...Interrogate: ...       gh pr review body: (no Interrogate)

BEFORE (2.0c-pre FIRE, stamp failed)         AFTER
INTERROGATE_PRE=…                            INTERROGATE_PRE=…
INTERROGATE_LAUNCH=…                         INTERROGATE_LAUNCH=…
(note lost)                                  INTERROGATE_TIMING=not recorded
                                             → run.sh line reported "… (timing not recorded)"

BEFORE: selector rc 2 → "skipped — selector error"
AFTER:  selector rc 2 → "skipped — selector error: error: <first stderr line>"
```

| Location | Before | After | Impact |
|---|---|---|---|
| aggregated review body | carries Interrogate line | never | ops#144 holds in aggregated mode |
| 2.0c-pre hang | unbounded | ≤ 60 s per call (`PRP_INTERROGATE_NET_SECS`) | round never blocks on network |
| R2 timing.json | can get R2 times under r1_* keys | untouched in R2 | timing data honest |

## Mandatory Reading

- P0 `prompts/review-agents.md:595-636` — 2.0c (pre, run, post) and its invariant line.
- P0 `prompts/review-agents.md:1322-1334` — Round Check intro and the Interrogate bullet.
- P0 `prompts/review-agents.md:764-772` — 2.2.0 first fence line (`r1_agents_start`).
- P0 `prompts/review-agents.md:1810-1826` — Step C post loop, last line (`r1_end`).
- P1 `prompts/review-agents.md:1465`, `:1483-1497`, `:1838-1849` — why the aggregate artifact is posted and committed.
- P1 `tests/commands/review-agents-interrogate.bats` (all 109 lines) — structure tests + executable harness (`setup_repo`, `pre`, `post`).
- P1 `tests/helpers/fence.bash` — `fence FILE HEADING` extracts the first bash fence after a heading.
- P2 `scripts/review/pass-budget.sh:34-38` — timeout/gtimeout lookup.
- P2 `scripts/review/interrogate/select.sh:5,9` — exit codes; errors go to stderr as `error: …`.
- P2 `scripts/review/interrogate/timing.sh:2` — first stamp wins.

## Patterns to Mirror

- TIMEOUT LOOKUP — SOURCE: codebase `scripts/review/pass-budget.sh:36-38`
  ```bash
  if command -v timeout >/dev/null 2>&1; then echo timeout
  elif command -v gtimeout >/dev/null 2>&1; then echo gtimeout
  else die "no timeout command (timeout/gtimeout) — refusing to run an unbounded probe"; fi
  ```
- TEST-OVERRIDABLE BOUND — SOURCE: codebase `prompts/review-agents.md:777` ("`PRP_PASS_BUDGET_SECS` overrides it for tests").
- ONE-LINE SKIP — SOURCE: codebase `prompts/review-agents.md:610`
  ```bash
  … || { echo "INTERROGATE: skipped — cannot compute base$TN"; exit 0; }
  ```
- BEST-EFFORT STAMP — SOURCE: codebase `prompts/review-agents.md:1824`
  ```bash
  T="$(git rev-parse --absolute-git-dir)/prp-interrogate/pr-{NUMBER}" && mkdir -p "$T" && bash "$PRP_DIR/scripts/review/interrogate/timing.sh" stamp "$T/timing.json" r1_end >/dev/null 2>&1 || true
  ```
- HARNESS TEST — SOURCE: codebase `tests/commands/review-agents-interrogate.bats:97-100`
  ```bash
  @test 'B4 and B11 a gh failure or conflicting flags skip with one line and exit 0' {
    setup_repo; GH_FAIL=1 pre; [ "$status" -eq 0 ]; [ "$output" = 'INTERROGATE: skipped — cannot compute base' ]
  ```

## Files to Change

| File | Action | Insert At | Why |
|---|---|---|---|
| `prompts/review-agents.md` | UPDATE | `:597` invariant line; `:599-621` 2.0c-pre fence; `:625` 2.0c-run prose; `:768` 2.2.0 first line; `:1326` + `:1332` Round Check; `:1824` Step C last line | items 1–5 |
| `adapters/*` (6 files) | REGENERATE | via `python3 scripts/generate-adapters.py` | never hand-edit |
| `tests/commands/review-agents-interrogate.bats` | UPDATE | update the `no git add … r1_end` test regexes (`:48-58`); extend `setup_repo` gh stub; add tests after `:108` | T1–T7 |

## Integration Points

- 2.0c-pre output is read by the agent (prose) — new `INTERROGATE_TIMING=` line is consumed by the 2.0c-run paragraph and the 2.0c-post paragraph ("repeat the one `INTERROGATE:` line").
- Round Check (`:1326-1334`) is the only place the Interrogate line enters the summary.
- `tests/commands/review-rounds.bats` also greps Round Check — run it (task 8) to catch wording collisions.

## NOT Building

- No change to run.sh, select.sh, timing.sh or guard-hook.py (the fixes are in the caller).
- No new timing keys; no change to how `r1_start` is stamped (already inside the round-1 gate).
- Not removing the Interrogate line from the terminal — นุด still sees it.
- No change to the L2 per-pass comment format.

## Step-by-Step Tasks

### Task 1 — Item 1: Round Check and invariant (terminal-only)
- ACTION: UPDATE `prompts/review-agents.md`.
- IMPLEMENT:
  - `:597` invariant: change "its output never feeds Step C, `git add`, a PR comment, a review body or the L2 marker" to "its output reaches only the terminal: never a file under `.prp-output/`, Step C, `git add`, a PR comment, a review body or the L2 marker".
  - `:1326`: replace "It writes two lines (three in a run whose 2.0c printed an `INTERROGATE:` line) into the aggregate summary — the terminal output and the local `.prp-output/reviews/` artifact — and nowhere else" with "It writes two lines into the aggregate summary — the terminal output and the local `.prp-output/reviews/` artifact — and nowhere else; in a run whose 2.0c printed an `INTERROGATE:` line it prints a third line to the terminal only, in every mode (the aggregated artifact is posted as the review body and may be committed)".
  - `:1332` bullet: "… This line is printed to the terminal only: never into the `.prp-output/reviews/` artifact, a per-pass comment, a review body or a commit."
- GOTCHA: `tests/commands/review-rounds.bats` may grep the old "two lines (three …" phrase — run it; update its expectation only if it asserts the old wording.
- VALIDATE: `cd ~/repos/agents/prp-1471 && grep -n 'terminal only' prompts/review-agents.md`

### Task 2 — Item 2: carry TN on the LAUNCH path
- ACTION: UPDATE 2.0c-pre fence case `0)` and the 2.0c-run paragraph.
- IMPLEMENT: case `0)` becomes `0) echo "INTERROGATE_LAUNCH=$(printf '%q ' …)"; [ -z "$TN" ] || echo "INTERROGATE_TIMING=not recorded";;`. 2.0c-run paragraph: add "If 2.0c-pre also printed `INTERROGATE_TIMING=not recorded`, append ` (timing not recorded)` to the `INTERROGATE:` line you report, including a void line."
- VALIDATE: task 7 T2.

### Task 3 — Item 3: round-1 guard on r1_agents_start and r1_end
- ACTION: UPDATE `:768` and `:1824`.
- IMPLEMENT: prefix each with `[ "$(cat .prp-output/reviews/pr-{NUMBER}-round 2>/dev/null)" = 1 ] && ` keeping the rest byte-identical (still ends `>/dev/null 2>&1 || true`).
- GOTCHA: the `|| true` must still cover a false guard (it does: `A && B && C || true`). Keep each a single line so the `fence` first/last-line tests work.
- VALIDATE: task 7 T3.

### Task 4 — Item 4: bounded network calls
- ACTION: UPDATE 2.0c-pre fence, before the `BASE_TIP=` line, after the conflict check.
- IMPLEMENT:
  ```bash
  TO=$(command -v timeout || command -v gtimeout) || { echo "INTERROGATE: skipped — no timeout command$TN"; exit 0; }
  NS=${PRP_INTERROGATE_NET_SECS:-60}; [[ $NS =~ ^[1-9][0-9]{0,3}$ ]] || NS=60
  BASE_TIP=$("$TO" "$NS" gh pr view {NUMBER} --json baseRefOid -q .baseRefOid) && { git cat-file -e "$BASE_TIP^{commit}" 2>/dev/null || "$TO" "$NS" git fetch -q origin "$BASE_TIP"; } \
  ```
  (rest of the line unchanged).
- GOTCHA: `command -v` in `$( )` with `||` — if `timeout` is missing, `command -v timeout` exits 1 and prints nothing, then `gtimeout` is tried. A bad `PRP_INTERROGATE_NET_SECS` falls back to 60, never unbounded.
- VALIDATE: task 7 T4, T5.

### Task 5 — Item 5: selector stderr reason
- ACTION: UPDATE the `SEL=` line and the case arms 2, 3, `*`.
- IMPLEMENT:
  ```bash
  SE=$(mktemp) || SE=/dev/null
  SEL=$(bash "$PRP_DIR/scripts/review/interrogate/select.sh" --repo "$PWD" --base "$BASE" --head "$HEAD_SHA" {INTERROGATE_FLAG} 2>"$SE"); RC=$?
  ERR=$(head -n1 "$SE" 2>/dev/null | tr -cd '[:print:]' | cut -c1-200); [ "$SE" = /dev/null ] || rm -f "$SE"; [ -z "$ERR" ] || ERR=": $ERR"
  ```
  arms: `2) echo "INTERROGATE: skipped — selector error$ERR$TN";; 3) echo "INTERROGATE: skipped — diff over the selector cap$ERR$TN";; *) echo "INTERROGATE: skipped — selector rc $RC$ERR$TN";;`. Arms 0 and 1 do not use `$ERR`.
- GOTCHA: `SEL`'s rc must be captured before any other command (keep `RC=$?` right after). `tr -cd '[:print:]'` drops ESC and newlines. Never `rm -f /dev/null`.
- VALIDATE: task 7 T6, T7.

### Task 6 — Regenerate adapters
- ACTION: `cd ~/repos/agents/prp-1471 && python3 scripts/generate-adapters.py && python3 scripts/generate-adapters.py --diff`
- VALIDATE: last command prints `0 differ`.

### Task 7 — Tests (`tests/commands/review-agents-interrogate.bats`)
- Update the `no git add mentions interrogate and Step C only stamps r1_end` test: both regexes must allow the guard prefix, e.g. `'^\[ "\$\(cat \.prp-output/reviews/pr-\{NUMBER\}-round 2>/dev/null\)" = 1 \] && T=.*timing\.sh" stamp .* r1_agents_start >/dev/null 2>&1 \|\| true$'` (and the same for `r1_end` in Step C).
- `setup_repo`: gh stub honours `GH_SLEEP` (`[ -n "$GH_SLEEP" ] && sleep "$GH_SLEEP"`); select stub writes `${SEL_ERR}` to stderr when set (`printf '%s\n' "$SEL_ERR" >&2`); timing stub fails when `TIMING_FAIL` is set (`[ -n "$TIMING_FAIL" ] && exit 2`).
- New tests:
  - **T1** (structure, 7 files): Round Check section (`section "$f" '### Round Check' '```bash'`) contains `terminal only`; the 2.0c section contains `never a file under \`.prp-output/\``; no line in the Round Check section contains both `Interrogate` and `artifact` without `never`.
  - **T2** BC5/BC6: `TIMING_FAIL=1 pre` → output has `INTERROGATE_LAUNCH=` and last line `INTERROGATE_TIMING=not recorded`; plain `pre` → no `INTERROGATE_TIMING` line. 7 files: 2.0c-run paragraph contains `append \` (timing not recorded)\``.
  - **T3** BC7–BC9: extract the first line of the 2.2.0 fence and the last line of the Step C fence (`fence "$ROOT/prompts/review-agents.md" '### 2.2.0 Pass Budget' | head -1`; for Step C use the fence after `**Step C`, `tail -1`), substitute `{PRP_DIR}`/`$PRP_DIR` with `$FW`, run in `$W` with round file 1 → `$LOG` has `timing stamp … r1_agents_start` / `r1_end`; round file 2 → no `timing` line; round file removed → no `timing` line; exit 0 in all.
  - **T4** BC10: `PRP_INTERROGATE_NET_SECS=1 GH_SLEEP=5 pre` → exit 0, last line `INTERROGATE: skipped — cannot compute base`, elapsed < 4 s (`SECONDS`).
  - **T5** BC12: PATH with a bin dir containing only symlinks to bash, git, cat, sha256sum, awk, paste, readlink, mkdir, date, head, tr, cut, rm, mktemp, printf and the gh stub (no `timeout`/`gtimeout`) → `INTERROGATE: skipped — no timeout command`, and no `gh` call recorded (gh stub logs `gh $*` to `$LOG`). BC11 (fetch hang) is covered by the same `"$TO" "$NS"` wrapper: assert structurally that the fetch is wrapped (`grep -qF '"$TO" "$NS" git fetch'`).
  - **T6** BC13/BC15/BC16: `SEL_RC=2 SEL_ERR='error: bad base' pre` → `INTERROGATE: skipped — selector error: error: bad base`; `SEL_RC=2 pre` → `… selector error` (unchanged); `SEL_RC=1 SEL_OUT='SKIP x' SEL_ERR=noise pre` → `INTERROGATE: not run — SKIP x`.
  - **T7** BC14: `SEL_RC=3 SEL_ERR=$'\e[31mred\e[0m'"$(printf 'x%.0s' {1..300})" pre` → last line matches `^INTERROGATE: skipped — diff over the selector cap: ` with no ESC byte and the reason part ≤ 200 chars.
- Keep existing B2 assertions (empty stderr keeps today's strings).
- VALIDATE: `cd ~/repos/agents/prp-1471 && nice -n 19 bats tests/commands/review-agents-interrogate.bats`

### Task 8 — Full validation
- `cd ~/repos/agents/prp-1471 && source tests/helpers/fence.bash && fence prompts/review-agents.md '#### 2.0c-pre' | bash -n && fence prompts/review-agents.md '#### 2.0c-post' | bash -n`
- `cd ~/repos/agents/prp-1471 && nice -n 19 bats tests/commands/review-agents-interrogate.bats tests/commands/review-rounds.bats tests/scripts/interrogate-timing.bats tests/scripts/interrogate-select.bats`
- `cd ~/repos/agents/prp-1471 && nice -n 19 bats -r tests` (full suite; logs to `~/.task-state/psak/tmp`, never /tmp)
- `cd ~/repos/agents/prp-1471 && python3 scripts/generate-adapters.py --diff` → `0 differ`
- `cd ~/repos/agents/prp-1471 && git diff --stat origin/main -- . ':!adapters'` → ≤ 400 counted lines

## Testing Strategy

| Test | Boundary cases | Kind |
|---|---|---|
| T1 | BC1–BC4 | structure, 7 files |
| T2 | BC5, BC6 | executable + structure |
| T3 | BC7, BC8, BC9 | executable |
| T4 | BC10 | executable (timed) |
| T5 | BC11, BC12 | executable + structure |
| T6 | BC13, BC15, BC16 | executable |
| T7 | BC14 | executable |

Edge cases: bad `PRP_INTERROGATE_NET_SECS` (`abc`, `0`, `99999`) → 60 s (covered by the guard regex; add one assertion in T4 that `PRP_INTERROGATE_NET_SECS=abc GH_SLEEP=0 pre` still launches).

## Docs Impact

N/A — `prompts/review-agents.md` is the documentation of this command and is the file changed; README/CHANGELOG mention 2.0c only by name (checked: `grep -rn '2.0c' README.md docs 2>/dev/null` → no behaviour description to update). No `packages/docs/` in this repo.

## Gate Compliance

N/A — enumerated: no web pages, no API routes, no schema/entities, no feature flags, no billing; the change is one review prompt section plus its tests. CI-observable: the bats suite (CI `bats tests` job) — covered by task 8.

## Validation Commands

1. Static: `cd ~/repos/agents/prp-1471 && source tests/helpers/fence.bash && fence prompts/review-agents.md '#### 2.0c-pre' | bash -n && fence prompts/review-agents.md '#### 2.0c-post' | bash -n`
2. Unit: `cd ~/repos/agents/prp-1471 && nice -n 19 bats tests/commands/review-agents-interrogate.bats`
3. Full suite: `cd ~/repos/agents/prp-1471 && nice -n 19 bats -r tests > ~/.task-state/psak/tmp/bats-1471.log 2>&1; tail -3 ~/.task-state/psak/tmp/bats-1471.log`
4. Database: N/A (no DB)
5. Browser: N/A (CLI prompt)
6. Manual: `cd ~/repos/agents/prp-1471 && python3 scripts/generate-adapters.py --diff` → `0 differ`; read the rendered 2.0c section in `adapters/claude-code/prp-review-agents.md`.

## Confidence Score

9/10 (Patterns 2 + Gotchas 2 + Integration 2 + Validation 2 + Testing 1 — T5's PATH-isolation test is the fiddliest).

## Acceptance Criteria

- [ ] AC1: the Interrogate line is terminal-only in every mode (T1, all 7 files).
- [ ] AC2: FIRE with a failed timing stamp prints `INTERROGATE_TIMING=not recorded` and the run prose appends the note (T2).
- [ ] AC3: `r1_agents_start` and `r1_end` stamp only when the round file reads 1 (T3).
- [ ] AC4: `gh pr view` and `git fetch` are bounded; no timeout binary → one skip line (T4, T5).
- [ ] AC5: selector rc 2/3/* lines carry the sanitized first stderr line; rc 0/1 unchanged (T6, T7).
- [ ] AC6: adapters regenerated, `--diff` → 0 differ; full bats suite green.
- [ ] AC7: ≤ 400 counted changed lines (adapters excluded).

## Completion Checklist

- [ ] Static (bash -n on both fences)
- [ ] Unit (interrogate bats)
- [ ] Full suite
- [ ] Database: N/A
- [ ] Browser: N/A
- [ ] Manual (adapter diff + read)

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| review-rounds.bats asserts the old "two lines (three …" wording | M | L | run it in task 8; update only the wording assertion |
| macOS without coreutils has neither timeout nor gtimeout → interrogate always skipped there | M | L | intended fail-closed (same as pass-budget.sh); the skip line says why |
| `fence` picks the wrong fence for Step C | L | M | T3 asserts the extracted line contains `r1_end` before running it |

## Threat model / Out of scope

- Inputs: `select.sh` stderr (framework code, but treated as data — sanitized, terminal-only); `gh` output (GitHub, checked against `^[0-9a-f]{40}$` via merge-base as today); env `PRP_INTERROGATE_NET_SECS` (operator, guarded to 1–9999).
- Not defended: a host where `head`, `tr` or `cut` are missing from PATH (the reason is then empty and today's line prints). A hostile `.prp` checkout is out of scope here (2.1.1 limit, prp-framework#252).

## Baseline

- `nice -n 19 bats tests/commands/review-agents-interrogate.bats tests/scripts/interrogate-timing.bats tests/scripts/interrogate-select.bats` at e387b39 → 56 ok, 0 not ok (2026-12-02).
- `python3 scripts/generate-adapters.py --diff` at e387b39 → `192 checked, 0 differ`.
- Callers: `grep -rn 'r1_agents_start\|r1_end' prompts adapters tests scripts` → prompt `:768`, `:1824`, the 6 adapters (generated), `tests/commands/review-agents-interrogate.bats:55-57`, `scripts/review/interrogate/timing.sh` (key list). `grep -rn 'selector error' tests` → `review-agents-interrogate.bats:105` only.
