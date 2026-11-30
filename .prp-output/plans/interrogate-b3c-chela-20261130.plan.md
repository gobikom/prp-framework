---
status: pending
issue: gobikom/agent-devops#1456 (PR-B3c)
base: origin/main f64cf31 (after #290)
branch: feat/interrogate-b3c (from origin/main)
mode: fast-track (design-first: validator/parser, Phase 4.1 run)
tier: gate (scripts/**, tests/**; pr-risk-tier at the head decides)
runner: bats (tests/scripts/*.bats), python3 -I
author: psak (plan only; implementer = dev-claude-opus via /prp-core:prp-implement)
---

# PR-B3c: chela contract for `scripts/review/interrogate/validate.py`

## Summary

#290 made validate.py read parsed JSON only through `take`/`take_opt`, and cut chela: any `--expect-chela` is a usage error plus VOID (`parse_args`, validate.py:248-249, row C8). This PR replaces that stub with a real `check_chela`, under the same typed reader and the same T3' ast audit, and adds the `partial` verdict. PR-C (runner) passes `--expect-chela` and **must not merge before this PR**.

## Invariant

Invariant: **with `--expect-chela <dir>` the verdict is `valid` only if the Claude part is valid AND every chela row CH1-CH9 holds. If the Claude part is valid and any chela row fails, the verdict is `partial`. If the Claude part is void, the verdict is `void` whatever chela says. A chela input that is absent, a symlink, not a regular file (or, for the dir, not a real directory), unreadable, over its cap, mistyped, or a value outside the closed sets below is a failing row, never OK. Without `--expect-chela` nothing changes (no chela file is opened).**

Verified by: one `@test` per row CH1-CH9 and per boundary case below (each asserts the exact verdict and reason), the C9 happy paths, C10 (Claude void + chela OK stays void), and T3' extended with the CH labels (every chela JSON read goes through `take`/`take_opt` with a CH label).

## Real inputs (sampled 2026-11-30, re-measured this session)

Two pilot runs, `~/.task-state/psak/pilot-pstack/so-console-2/063279a0-gptsol/chela` and `.../chela-1164/9efbbe8c-gptsol/chela`:

| File | Sample 1 | Sample 2 |
|---|---|---|
| `done` | regular, 26 B, `2026-11-29T18:32:57+07:00\n` | regular, 26 B, same shape |
| `exit.txt` | regular, 7 B, bytes `exit=0\n` | same |
| `findings.md` | regular, 4751 B, starts `# ` | 4652 B, starts `# ` |
| `result.json` | 1099 B, dict | 1100 B, dict |
| `interrogate-report.md` (in `<out>`) | 7 lines contain `gpt-sol` | 5 lines |

`result.json` keys and types (both): `schema` int 1, `task_id` str, `session_id` str, `status` str `stopped`, `exit_reason` str `assistant_stopped`, `exit_code` int 0, `summary` str, `artifacts`/`decisions`/`pending` list, `git` dict, `chain_depth` int, `context_pct_at_exit` int, `cost` dict (`usd` null), `duration_secs` float, `truncated` bool true, `persisted` bool true. The chela dir also holds `home/` (dir), logs and a large `wt-leftover.tgz`; none are read.

Source of the closed sets (chela @b988c32):
- `crates/chela-context/src/worker_result.rs` `WorkerStatus` = `completed | stopped | failed | context_exhausted | migrated | blocked | error`.
- `crates/chela/src/main.rs` `status_for`: Done→completed; AssistantStopped, DuplicateSkipped, Interrupted→stopped; DoneFailed→failed; ContextExhausted→context_exhausted. `stop_reason_for` (`exit_reason`) = `done | done_failure | assistant_stopped | context_exhausted | duplicate_skipped | interrupted`.

Previous reference (#290 history @4d604e6 `check_chela`, validate.py:258-282): untyped (`isinstance(dict)` only, `.strip()` on exit.txt, no status/exit_code read). Not reused; only its reason vocabulary.

## psak decisions

1. **Success pair** (`status`, `exit_reason`) ∈ {(`completed`, `done`), (`stopped`, `assistant_stopped`)} only. `stopped`+`interrupted` (cut short) and `stopped`+`duplicate_skipped` (no work) fail. Any value outside the two source enums fails as `unknown`.
2. `schema` must be int 1 (`type(v) is int`, so `true` fails).
3. `exit_code` must be int 0 (`true`, `1`, `"0"` fail).
4. `done`: regular, ≤ 4096 B, content is exactly one line matching `^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)\n?$` (bytes, ASCII). `exit.txt`: the whole read (cap 4096 + 1 byte probe) must equal `b"exit=0\n"` or `b"exit=0"`; a file longer than the cap fails (`over cap`), no `.strip()`. This also fixes the #290 R1 Medium on F15's strip-and-truncate: **F15 gets the same exact-bytes check** (it is the same contract; one helper `read_capped`).
5. `findings.md`: regular, ≤ 1 MiB, non-empty after `strip()` of the decoded text (UTF-8, `errors="strict"`; undecodable fails).
6. Report marker: `<out>/interrogate-report.md` contains `gpt-sol`, read once through `read_capped` with a 1 MiB cap (over cap fails, not "not found").
7. Every chela file is opened relative to a directory fd: the chela dir is opened with `O_RDONLY|O_DIRECTORY|O_NOFOLLOW`, each file with `os.open(name, O_RDONLY|O_NONBLOCK|O_NOFOLLOW, dir_fd=dfd)` + `fstat` regular check (extend `open_regular` with an optional `dir_fd`). So a symlinked chela dir, or a file swapped for a symlink, fails.
8. `--expect-chela` takes exactly one non-empty path argument, at most once (repeat or missing value = usage VOID, as `--expect-models`).
9. `validity.json` gains `"chela": null` (not expected) or `{"ok": bool, "status": <str|null>, "exit_reason": <str|null>}`; `status`/`exit_reason` are recorded only if they are in the closed sets (else null), so no input-derived token outside a closed set reaches the doc unescaped. Chela reasons are prefixed `chela: CHn ...` and go into `reasons` like the others (CAP rules unchanged). The stdout line becomes `PARTIAL ...` for partial.

## Field Contract (chela rows; labels for T3')

| Row | Input | Holds when | Fail reason |
|---|---|---|---|
| CH1 | chela dir | real directory, not a symlink | `chela: CH1 dir missing or not a directory` |
| CH2 | `done` | regular, ≤ cap, one ISO-8601 line | `chela: CH2 done <missing|not regular|over cap|not a timestamp>` |
| CH3 | `exit.txt` | regular, bytes `exit=0\n` or `exit=0` | `chela: CH3 exit.txt <...|'exit=1'>` |
| CH4 | `result.json` | regular, ≤ 64 KiB, UTF-8 JSON object | `chela: CH4 result.json <missing|over cap|unparseable|not an object>` |
| CH5 | `result.json.schema` | `take(…, k_one)` int 1 | `chela: CH5 schema invalid True` |
| CH6 | `status`, `exit_reason` | both `take` with `one_of(enum)`, pair in the success set | `chela: CH6 status invalid 'ok'` / `chela: CH6 (stopped, interrupted) not a success` |
| CH7 | `result.json.exit_code` | `take(…, k_zero)` int 0, not bool | `chela: CH7 exit_code invalid '0'` |
| CH8 | `findings.md` | regular, ≤ 1 MiB, UTF-8, non-blank | `chela: CH8 findings.md <missing|empty|over cap|not utf-8>` |
| CH9 | `<out>/interrogate-report.md` | contains `gpt-sol` (≤ 1 MiB) | `chela: CH9 report never mentions gpt-sol` |

CH5-CH7 are read with `take`; a `Void` raised inside `check_chela` is caught **there** and becomes a chela reason (chela never voids the Claude part — that is the `partial` arm). New kinds: `k_one = lambda v: type(v) is int and v == 1`, `k_zero = lambda v: type(v) is int and v == 0`. Rows are independent: all nine are evaluated and every failing one is listed (CAP still applies per row).

## Design alternatives (Phase 4.1)

- **D1 — path-based opens (`os.path.join(cdir, name)` + existing `open_regular`).** Smallest diff. REJECTED: a symlinked chela dir is followed (O_NOFOLLOW only guards the last component), so CH1 cannot hold; the out dir is agent-writable.
- **D2 — dir-fd opens (decision 7).** One `os.open(cdir, O_DIRECTORY|O_NOFOLLOW)`, every file opened `dir_fd=dfd`; `open_regular` grows an optional `dir_fd`. **SELECTED**: closes the symlinked-dir and swapped-file cases with ~10 lines, and reuses the existing regular-file check.
- **D3 — chela as more Claude rows (any chela failure voids).** Simplest verdict logic. REJECTED: contradicts the parent plan (`partial` = chela missing/failed while Claude valid, plan 1905 lines 92/345) and would make every codex-auth outage look like a broken Claude pass.

## Boundary cases (one `@test` each; build with `mkstream.py` + a new `mkchela` mutation set)

| # | Case | Expect |
|---|---|---|
| CH1a | chela dir absent | `partial`, CH1 |
| CH1b | chela dir is a symlink to a good dir | `partial`, CH1 |
| CH2a-d | `done` absent / symlink / a directory / empty / `garbage\n` | `partial`, CH2 |
| CH3a-d | `exit.txt` `exit=1\n` / `exit=0 \n` / 5000 B starting `exit=0\n` / symlink | `partial`, CH3 |
| CH4a-c | `result.json` not JSON / `[]` / absent | `partial`, CH4 |
| CH5 | `schema: true`, `schema: 2` | `partial`, CH5 |
| CH6a-d | status `ok`; `failed`+`done_failure`; `stopped`+`interrupted`; `stopped`+`duplicate_skipped` | `partial`, CH6 |
| CH7 | `exit_code` `true` / `1` / `"0"` | `partial`, CH7 |
| CH8 | findings empty / whitespace only / absent | `partial`, CH8 |
| CH9 | report without `gpt-sol` | `partial`, CH9 |
| C9a | happy (`stopped`, `assistant_stopped`) | `valid`, `chela.ok` true |
| C9b | happy (`completed`, `done`) | `valid` |
| C10 | Claude void (e.g. `exit124`) + chela OK | `void`, no `partial` |
| C11 | `--expect-chela` repeated / missing value / empty | usage `void` |
| F15' | top-level `exit.txt` `exit=0 \n` and 5000 B | `void`, F15 (strip removed) |
| C8 (replaced) | the old "not implemented" test is removed | — |

Fixture: the happy chela files are copies of the real-sample shapes above (timestamp, `exit=0\n`, `# Findings\n…`, a `result.json` with the full key set from sample 1, values synthetic).

## Files to change

| File | Action | Insert at |
|---|---|---|
| `scripts/review/interrogate/validate.py` | UPDATE | docstring (lines 1-18: usage + invariant + `partial`); kinds after `one_of` (l.54); `open_regular` gets `dir_fd=None` (l.120); new `read_capped`, `check_chela` after `read_guard` (l.241); `parse_args` (l.243-257) returns `(models, chela_dir)`; `validate` (l.260-317) F15 via `read_capped`, `chela`, verdict; `main` print handles `partial` |
| `tests/scripts/interrogate-validate.bats` | UPDATE | C8 replaced; CH*/C9-C11/F15' tests; T3' `ROWS` += `{"CH%d" % n for n in range(1, 10)}`, `ALLOW` only if a new non-JSON local is subscripted (each with a reason) |
| `tests/scripts/fixtures/interrogate/mkstream.py` | UPDATE | optional chela dir builder + mutations added to `KNOWN` |

## Tasks

1. Branch `feat/interrogate-b3c` from `origin/main` (f64cf31 or later); confirm the PR diff lists only the three files.
2. Write the CH/C9-C11/F15' tests first (red against the stub).
3. Implement D2 + rows + verdict; extend T3' labels; all of `interrogate-validate.bats` green.
4. Evidence (in the PR body, not committed): run `validate.py` on copies of both pilot run dirs with `--expect-chela <copy>/chela` → chela part `ok: true` on both (the Claude part may differ: the pilot used the pre-#290 stream; quote the `chela` object).
5. PR body: Invariant + `Verified by:`, this plan path, the D2 choice, the size count. Then CI green → R1 `--l2-comments` (full-diff, gate tier).

## Validation commands

```bash
nice -n 10 timeout 600 bats tests/scripts/interrogate-validate.bats
nice -n 10 timeout 900 bats tests/scripts/          # whole suite once, one heavy job at a time
python3 -I -m py_compile scripts/review/interrogate/validate.py
git diff --stat origin/main...HEAD                  # only the 3 files
```

## Size

Target ≤ 300 counted lines (code ~110, tests ~150, fixture ~40). Over 400 ⇒ stop, do not push, report to psak.

## Fast-ship procedure

One review round, cap 2, never R3. R1 Critical/Important ⇒ one fix commit; a second round only as `--since-last-review` delta (full-diff if pr-risk-tier requires). Same family in R2 or a new pushed Important ⇒ `[DELEGATE-ESCALATE]`. No interrogate output posted in PR comments. Merge only via merger approval + safe-merge.

## Confidence

8/10 — the contract is small and fully sampled; the risk is T3' audit friction on the new helpers (mitigated: chela JSON reads are only `take` calls).
