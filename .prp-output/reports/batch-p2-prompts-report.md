# Implementation Report: Batch P2 prompt follow-ups (#229, #264, #237, #225 non-K)

Plan: `.prp-output/plans/batch-p2-prompts.plan.md` · Branch: `fix/batch-p2-prompts` · Base: origin/main 1154e55

## Summary

All 18 Scope rows are implemented in `prompts/review-agents.md` and `prompts/pr.md`. The 12 adapters were regenerated with `python3 scripts/generate-adapters.py`, and `--diff` reports `192 checked, 0 differ`. Each row has a boundary test. Nothing from the plan's "NOT building" table was implemented.

**Invariant P2:** for every input, the merge-gate and review-gate outcomes match origin/main: the Phase 2.0 UNCHANGED-HEAD/UNCHANGED-TREE refusals, the round cap, Step C and the markers.
**Verified by:** all existing Phase 2.0, Step C, l2-comments, B11, parity and structure assertions pass unedited. The exceptions are the B6 and `{name}` `|| false` fix, which keeps the same meaning, and the matrix TAP-count pin. P2-9 shows that the dirty-round notes go to stderr only, with stdout and the saved head unchanged. P2-2a shows that the login warning comes before the same fail-closed cap FATAL.

## Per-row status

| # | Item | Status | Boundary test |
|---|---|---|---|
| 1 | #229 (a) G2 numstat rc | done | `P2-1` (l2-comments): a git shim that fails `diff --numstat` gives full; the control with normal git gives delta. RED→GREEN |
| 2 | #229 (b) TRUSTED_LOGIN warnings | done (2.0 + 2.0a) | `P2-2a`: still fails closed at the cap. `P2-2b`: mode stays full. RED→GREEN |
| 3 | #264-1 pr.md :37 | done | `P2-3` (structure) grep |
| 4 | #264-2 rebased-branch manual recovery | done, plus a CHANGELOG note that review-fix and issue-fix are unchanged | `P2-4` grep |
| 5 | #264-3 2.5a fallback | done (never refuses batch mode for a missing tool) | `P2-5` grep |
| 6 | #264-4 ls-remote skip check | done (prose command in PUSH-ONCE; the push block is unchanged) | `P2-6` grep |
| 7 | #264-5 artifacts re-bind exception | done (review-agents CI-ordering sentence + pr.md PUSH-ONCE) | `P2-7` grep; ship-faster B1 still passes |
| 8 | #264-6 `! grep -q` | **partial**: B6 (`:875`) done with `… \|\| false`. `:398-400` reverted to main: once those lines count, they fail on real prompt text (see Deviations) | manual RED/GREEN for both (below) |
| 9 | #237 dirty reason on stderr | done (`notclean()` awk function, `> "/dev/stderr"`) | `P2-9`: the note is in stderr only, stdout has `REVIEWED_HEAD_SHA=… ROUND=2`. RED→GREEN |
| 10 | #237 B1–B14 comment + 999 rows | done | `B18` (repeated Critical heading), `B19` (missing Important heading): both run. Pins: green before and after |
| 11 | #225 M1 Write tool / quoted heredoc | done | `P2-11` grep |
| 12 | #225 M2 stale invariants | done (2.0 `rm -f`, WARNING only on failure; Round Check `check by hand` when tag lines > RI) | `P2-12a` (2.0 deletes the file), `RC5` (more tags than RI). RED→GREEN |
| 13 | #225 M3 Criticals note | done (new `{ROUND_CRITICAL}` placeholder, `Re-route note:` line, summary template line) | `RC6` RED→GREEN |
| 14 | #225 L1 trusted login only | done | `RC2`: a forged round no longer forces RE-ROUTE; an unreadable login means `check by hand`. RED→GREEN. `RC1` control is green before and after |
| 15 | #225 L2 greatest run id | done | `RC3`: out-of-order rows. RED→GREEN |
| 16 | #225 L3 `grep -vix` | done | `RC4`: `Unstated`. RED→GREEN |
| 17 | #225 L4 run with bash | done (prose + fence comment) | `P2-17` grep |
| 18 | #225 L6 mkdir + first error line | done | `RC7`: the first error line appears in WHY. `RC8`: no reviews dir, the dir is created and both lines print. RED→GREEN |

No row needed a gate change. Half of row 8 (`:398-400`) was left at main because it exposed live violations (Deviations 0).

## Red/green proofs

Each new l2-comments test was run against the origin-head (8780186) claude-code adapter, copied aside, with `L2_ADAPTER` pointing at it. Each was then run against the new adapter.

- RED on the old prompt, each at its intended assertion: P2-9 (no note in err.txt), P2-2a and P2-2b (no WARNING), P2-12a (file still present), P2-1 (`mode = full` failed: the old prompt gave delta when numstat failed), RC2/RC3/RC4/RC5 (`!= *RE-ROUTE REQUIRED*` failed), RC6 (no note), RC7 (no error line), RC8 (no dir created).
- GREEN on the old prompt (pins and controls): B18, B19, RC1.
- GREEN on the new prompt: all 15.
- Item 8 was tested in a throwaway tree with prompts containing `{kebab-case-name}` in prd.md and a fake `generate-adapters.py` that prints `@@ -1 +1 @@` plus a `0 differ` Results line. The old structure.bats gave `ok` for both tests, a vacuous pass. The new one gave `not ok` for both, failing on `! grep -q '{kebab-case-name}' … || false` and `! grep -q '^@@' <<< "$output" || false`.

## Validation

- `python3 scripts/generate-adapters.py --diff`: `Results: 192 checked, 0 differ — no files written (--diff), 0 skipped, 0 errors`
- Targeted: the six files gave 434 tests. The first run had 433 ok and 1 not ok: test 215, the `{name}` check exposed by item 8 (Deviation 0). After the revert, `structure.bats` gave 137/137. All six files are also part of the full run below at the same head.
- Full `bats tests/`: `bats -r tests/` at 80a3bd2 gave `1..1413`: 1413 ok, 0 not ok, 0 skipped. Plain `bats tests/` runs only the 5 top-level files, so `-r` was used.

## Minimal-Code Notes

- **Reused: 7.** The `fence()` extractor (new `roundcheck()` wraps it); the gh stub's real-`--jq` path and its `api user` and `USER_API_FAIL` arms; the pr-risk-tier stub; the `clean_run_json`/`dirty_run_json`/`rounds_json`/`expect_runs` fixtures; `fake_mode_comment`/`run_20a`; Phase 2.0's own `TRUSTED_LOGIN` + `env.TRUSTED_LOGIN` jq pattern (copied into the Round Check); the existing `CUM` regex guard (left as is: an empty CUM already keeps `full`).
- **Cut: 1.** Item 6 is a documented command in PUSH-ONCE, not a rewrite of the 3.1 push block into an if/else. Skipping `git push -u` in code would also skip setting the upstream, which `gh pr create` can rely on. Not SECURITY-RELEVANT.

## Deviations from plan

0. **Item 8, `structure.bats:398-400` not changed.** With `|| false`, all three lines fail on the real prompts. `prompts/prd.md:175,178` uses `{kebab-case-name}`, `prompts/design.md:200,203` uses `{feature}-design`, and `prompts/plan.md:539,542,603,618` uses `{kebab-case-feature-name}`; the adapters carry the same text. The test "prompts use consistent {name} variable for artifacts" has been passing vacuously. Renaming artifact-path placeholders in three prompts is out of scope for this batch and outside the plan's size, so the lines are reverted to main (commit 80a3bd2). This needs a follow-up issue: rename the placeholders, then make the lines count. The first targeted run caught it at test 215; the rerun of structure.bats gave 137/137.
1. **Item 8 idiom:** `! grep -q … || false` replaces `run ! grep -q …`. `run` would overwrite `$output`, which B6 reads again on the next two lines. The plan allows `[[ ]]`-style equivalents, and the meaning is unchanged.
2. **Item 8 boundary test is a manual proof, not a permanent bats row.** A permanent shim row would need B6 refactored into a function (editing an existing test). The proof script is described above.
3. **`l2-adapters-matrix.bats` TAP-plan pin 128 → 143.** This pin exists to catch tests being added. Adding 15 l2-comments tests requires it, so it is an existing count assertion that changed, beyond the B6 exception.
4. **Item 13 adds a placeholder `{ROUND_CRITICAL}`** next to `{ROUND_IMPORTANT}`, plus a summary-template line for the `Re-route note:` output. An unfilled placeholder prints no note (numeric check), so the change is advisory only.
5. **Item 12 (2.0 half):** the stale-file `rm -f` is a separate line that only WARNs on failure. It was not added to the existing FATAL `rm -f` line, so no new FATAL path exists in Phase 2.0.
6. **Item 18 mkdir half:** RC8 is red because the old prompt leaves no reviews directory. In the old prompt the `.err` redirect on a missing directory was not reachable, because `H` is read from that same directory and short-circuits to "no saved reviewed head". The redirect-failure symptom itself therefore has no separate red case; RC7 covers the error-line half.
7. The 2.0a login WARNING prints whenever the lookup fails, even when the gate-tier check already forces `full`. That is a stderr diagnostic only.

## pr-risk-tier

`pr-risk-tier` is on PATH (`/home/goko/ops/bin/pr-risk-tier`), but it takes a PR number and no PR exists yet, because PSak opens it. Local count from `git diff --numstat origin/main`: prompts + CHANGELOG 46+/20-, adapters 252+/120- (generated), tests about 240+/8-. That is about 686 changed lines in total, or about 314 without the adapters.. The gate tier is forecast in the plan (`prompts/review-agents.md` is review-gate text).
