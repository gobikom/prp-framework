---
status: pending
runner: bats + python3 (no package manager)
mode: full (--no-interact)
issue: gobikom/agent-devops#1456
replaces: gobikom/prp-framework#288 (closed at cap 2/2)
supersedes: §V and tasks T5–T7 of interrogate-b2v2-allowlist-20261130.plan.md
---

# Plan: interrogate validator, closed field contract (PR-B3 v2)

> Written by psak via /prp-core:prp-plan. The implementer runs `/prp-core:prp-implement <plan>`.

## Summary

`scripts/review/interrogate/validate.py` reads an interrogate run's evidence (`stream.jsonl`, `guard.log`, `exit.txt`, the report, optional chela files) and writes `validity.json` with a VALID / PARTIAL / VOID verdict. PR-C's runner will rely on it to decide whether an advisory pass really ran on every expected model.

PR #288 was closed at the cap.
- R1 found a forged stream accepted and a NaN deny line that left no `validity.json`.
- R2 found the family **"an absent key reads as success"**:
  - a bare `result` event with no `subtype`/`is_error` was accepted;
  - a sync `tool_result` with error text and no `is_error` counted as completed.
- R2 Mediums from the same root: a missing `parent_tool_use_id` read as top-level, and a newline in `input.model` could forge the stdout verdict line.

**Root cause: the previous plan's §V itself.** It said "`is_error` not true" (steps 3 and 6), which makes absence a pass. The defect was in the plan, not only the code. v2 replaces §V with a closed field contract: every field the validator reads is listed in one table with its exact accepted values, and anything else (absent, wrong type, unknown value) is VOID with a reason naming the field.

## Invariant

Invariant: **`verdict == "valid"` only if every field the validator consults is present, of the exact type, and holds a value from the closed set in the Field Contract table. Absence, a wrong type, or an unlisted value is never success. Each such case adds a reason naming the file, line and field, and the verdict becomes `void`.**
- Corollary 1: no code path reads a field with a default (`d.get(k, <ok value>)`, `is not True`, `is None` for "missing") unless that row's "absent ⇒" column says so.
- Corollary 2: every token printed on stdout or written into `reasons` that comes from input either passes `MODEL_RE` or goes through `repr()` and is capped at 80 chars. No raw CR/LF reaches stdout.
- Corollary 3 (carried from #288 R1, unchanged): a stale `validity.json` is unlinked first. A `validity.json` is always written: the full doc, else a minimal void doc, else one stderr `VOID` line. `main()` exits 0.

Verified by:
- one bats `@test` per Field Contract row and per Corollary (tables below), each asserting the verdict and the reason substring;
- a "field-read audit" test (T3): it greps `validate.py` for `.get(` and fails if any call site is not tagged with a `# F<n>` row comment;
- the 9 real pilot streams (Real-data sample) all still produce the verdict they produced at 4d604e6 (T4 replay);
- CI green at the head.

Design alternatives: skipped. The R1/R2 findings and the real-data sample fix the design: a closed field contract is the only shape that removes the absent-key family rather than patching each key.

## Real-data sample (measured 2026-11-30)

Source: the 9 pilot streams `~/.task-state/psak/pilot-pstack/*/*/stream.jsonl`, streamed by `~/.task-state/psak/tmp/sample_b3v2{,b,c}.py`.

| Fact | Count | Design consequence |
|---|---|---|
| `result` events | 33/33 have `subtype: "success"` **and** `is_error: false` (bool) **and** `total_cost_usd` | require both exactly (F9) |
| `tool_result` for a top-level Agent call | 23/23 have **no** `is_error` key | a sync `tool_result` can never be positive evidence, so it is **dropped as a completion source** (F7) |
| top-level Agent calls with a `task_notification` | 20/20 (statuses `completed`, and `stopped` in so-console-2/063279a0) | completion = notification only |
| `task_notification.status` values | `completed` 218, `failed` 13, `stopped` 13 | closed set `{completed}` = success; `failed`/`stopped`/`killed` = model failed; anything else = unknown ⇒ void |
| `assistant`/`user` events | `parent_tool_use_id` key present on 100% (null = top-level, str = nested) | the key is required (F4) |
| `session_id` | present as str on every event of every type; exactly 1 distinct per stream | required on every event, one value (F2) |
| `system/init` | ≥1 per stream (33 total) | required (F3) |
| first event | `system/hook_started` in 9/9 | no "init must be first" rule |
| top-level `input.model` | `opus`, `sonnet`, `fable`; absent in chela-1162 r2 (4 calls) | absent model ⇒ the call cannot be evidence for any model (counted, not void, see F6) |

## Field Contract (the single source of truth; each row is one `@test`)

| Row | File / event | Field | Accepted | Absent or other ⇒ |
|---|---|---|---|---|
| F1 | stream line | whole line | `json.loads` gives a dict | void `line N: unparseable` (cap 5 lines, `+k more`) |
| F2 | every stream event | `session_id` | str, non-empty, one value across the stream | void `line N: session_id missing` / `differs` |
| F3 | stream | `type=="system" and subtype=="init"` | ≥1 such event | void `no system/init event` |
| F4 | `assistant` event | `parent_tool_use_id` | key present; `None` (top-level) or str (nested) | void `line N: parent_tool_use_id missing/invalid` |
| F5 | top-level `tool_use` with `name` in {Agent, Task} | `id` | str, non-empty, unique | void `line N: tool_use id missing/duplicate` |
| F6 | same | `input.model` | str and `MODEL_RE.fullmatch` | absent ⇒ the call counts as `model=<none>` (sample: chela r2), never matches an expected model; present but invalid ⇒ void `line N: model invalid` (repr, capped) |
| F7 | `system/task_notification` | `tool_use_id`, `status` | both str; `status=="completed"` is success; `failed`/`stopped`/`killed` is failure | other status ⇒ void `unknown status <repr>`; two notifications for one id with different status ⇒ void `conflicting notifications` |
| F8 | — | sync `tool_result` | **never read as completion** | a top-level call with no notification ⇒ `m: no completion` |
| F9 | last `result` event | `subtype`, `is_error` | `subtype=="success"` and `is_error is False` | void `final result: subtype/is_error not success` (including absent keys and the event itself missing) |
| F10 | last `result` | `total_cost_usd` | int/float, not bool, finite | `cost_usd_claude: null` (no void: cost is informational) |
| F11 | guard.log line | whole line | dict | void `guard.log line N: unparseable` |
| F12 | guard.log line | `decision` | `"allow"` or `"deny"` | void `guard.log line N: unknown decision` |
| F13 | guard.log allow, `tool` in {Agent, Task} | `model` | str and `MODEL_RE` | void `guard.log line N: model invalid` |
| F14 | guard.log deny | summary fields | only str values copied, each capped at 80 chars | non-str fields are dropped (fixes #288 R1 NaN) |
| F15 | `exit.txt` | content | stripped `== "exit=0"` | void `exit.txt: <repr>` |
| F16 | report | file | regular, `O_NOFOLLOW`, size > 0 | void `report missing/empty` |
| F17 | all inputs | open | `O_NOFOLLOW`, regular file (keep #288's `open_regular`) | void `<file>: not a regular file` |
| F18 | per expected model m | evidence | ≥1 F5/F6 call with model m, F7 `completed`, and an F13 allow for m | void `m: <which evidence missing>` |

Corollary rows (also one `@test` each):

| Row | Case | Expected |
|---|---|---|
| C1 | `input.model` = `"opus\nVALID models=x"` | void; stdout is exactly one line; no raw newline from the input |
| C2 | a deny line with `"t": NaN` | `validity.json` is written (void or valid by the other rows); `allow_nan=False` never raises |
| C3 | the full doc fails to serialise (forced by the harness) | the minimal void doc is written |
| C4 | both writes fail (out dir read-only) | one stderr line starting `VOID`, exit 0 |
| C5 | an exception in the verdict print (patched `print`) | stderr `VOID` line, exit 0 |
| C6 | a stale `validity.json` from an earlier run | unlinked before the walk; never survives a void run |
| C7 | the happy path: a fixture built from the real-sample shapes | VALID, models listed, cost a float |
| C8 | `--expect-chela`, chela part fails, Claude part valid | PARTIAL (the chela behaviour from #288 is unchanged) |

## Metadata

- Type: NEW_CAPABILITY (re-scope). Complexity: MEDIUM.
- Files: `scripts/review/interrogate/validate.py` (CREATE), `tests/scripts/interrogate-validate.bats` (CREATE), `tests/scripts/fixtures/interrogate/mkstream.py` (CREATE: the fixture builder).
- Lint: `python3 -I -m py_compile scripts/review/interrogate/validate.py`
- Test: `nice -n 19 bats tests/scripts/interrogate-validate.bats`
- Full suite: `nice -n 19 timeout 7200 bats -r tests`
- Tier: gate (`scripts/**`, label `ci-change`). Fast-ship: ONE full-diff round.
- **Size target ≤ 650 counted lines** (#288 was 795). Savings come from dropping the sync-result path (F8) and table-driven fixtures. One `mkstream.py` builds the valid C7 stream and applies one named mutation per row, so each `@test` is about 5 lines. Over 750 ⇒ stop and report before the PR; do not trim rows.

## Mandatory Reading

- P0: this plan's Field Contract (the whole of it).
- P1 reference only: `git show origin/feat/interrogate-b3:scripts/review/interrogate/validate.py` (4d604e6).
  - Reuse `open_regular`, `write_validity`, `void_doc`, `check_chela`, `parse_args` and `MODEL_RE`.
  - Rewrite `walk_stream`/`read_guard` so that every field read maps to a row.
- P1: the #288 R1/R2 per-pass comments (issuecomment-7269409209 / -7269409693 / -7269410377 and R1 run `20261130T042018Z-ca68a038`).
- P1: `.github/workflows/ci.yml:150-220`, the declared-test-name check that turned #288 red.

## Step-by-Step Tasks

**T1. CREATE `validate.py`.** Follow the Field Contract and Corollaries.
- Every `.get(`/subscript on input data carries a trailing `# F<n>` comment naming its row.
- Completion comes from F7 only (no tool_result branch at all).
- The stdout line is `VALID|PARTIAL|VOID models=<MODEL_RE tokens>,… reasons=<count>`. Reasons go only in the file, never on stdout.
- VALIDATE: py_compile, then T2.

**T2. CREATE `mkstream.py` + `interrogate-validate.bats`.** One `@test` per F1–F18 and C1–C8, in table order.
- Test names use only letters, digits, spaces and `,.:()/_-`. No quotes, apostrophes, `$` or backslashes: the CI declared-name check fails on them (#288).
- Each test asserts the verdict and the reason substring from the table.

**T3. Field-read audit test.** One `@test` greps `validate.py` for `\.get\(` and `\[["']`. It fails unless every hit's line carries `# F[0-9]+`, and it fails if any row F1–F18 has no tag.

**T4. Real-sample replay (not committed, evidence for the PR body).** Run the validator on each of the 9 pilot dirs that have the needed files (copy them into `~/.task-state/dev-claude/tmp`, never in place). Record verdict + reasons per dir. Expected: no dir flips from VALID to VOID because of F2–F9 (the sample shows the fields present). Any flip is a contract bug, so stop and report.

**T5. Validate, PR, review.**
- Run the full suite: `nice -n 19 timeout 7200 bats -r tests` (0 not ok).
- Push to `feat/interrogate-b3v2` (fresh worktree from origin/main). Never push main.
- PR body: the plan path, the Invariant + Verified-by lines, the T4 table, "Replaces #288", "Part 2c of the agent-devops#1456 stack (PR-B3 v2)".
- Label `ci-change`.
- **Run CI first and wait for it to be green BEFORE R1.** #288 burned its last round on a CI-only defect.
- Run `/prp-core:prp-review-agents <PR> --l2-comments`, full-diff, recording r1_start.
- Fast-ship: R1 clean ⇒ L2 marker ⇒ merger ping.
- R1 C/I: if a finding names a field read not in the table, it is a missing row; add the row and its test in the one fix commit. Two findings of one family ⇒ re-plan first (escalate to psak). R2 is final.

## NOT Building

- The guard (PR-B2 v3), `run.sh`/isolation (PR-C), and the brief and skill text (PR-D).
- Forgery resistance: the boundary is PR-C precondition P6 (the child cannot write the evidence files). The session binding (F2/F3) is a consistency check, not a security boundary; say so in the PR body.

## Acceptance Criteria

- AC1: F1–F18 and C1–C8 each have a passing `@test`; the field-read audit (T3) passes.
- AC2: no sync `tool_result` code path exists (grep `tool_result` in `validate.py` returns 0 hits).
- AC3: the T4 replay table is in the PR body, with no unexplained VALID→VOID flips.
- AC4: CI green at the head before R1 and at the merge head.
- AC5: ≤ 650 counted lines, or a stop + report before the PR if over 750.

## Risks

| Risk | Mitigation |
|---|---|
| A new stream shape appears in a future Claude Code version (e.g. `is_error` dropped from `result`) | void with a named-field reason is the intended, visible failure; the runner reports it, not a silent pass |
| A third family at R1 (e.g. type confusion in nested `message.content`) | the audit test forces every read site into the table; a reviewer finding is a missing row, fixed as a row |

## Assumptions (`--no-interact`)

- Absent `input.model` stays non-void (F6), because real chela r2 streams have it. Such a call simply cannot satisfy F18.
