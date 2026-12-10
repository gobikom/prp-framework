# Plan: Batch P2: prompt follow-ups (#229, #264, #237, #225 non-K)

Mode: fast-track (Design-first: review-gate prompt text)
Runner: bats (`bats tests/...`), generator `python3 scripts/generate-adapters.py`
Tier: gate (forecast). `prompts/review-agents.md` is review-gate text, and `pr-risk-tier` decides the tier.
Base: origin/main 1154e55
Constraint (นุด 2026-12-10): no change may make any merge or review gate stricter for valid input.

## Invariant

**Invariant P2:** for every input, the merge-gate and review-gate outcomes match origin/main. These outcomes are the UNCHANGED-HEAD refusal (Phase 2.0 `CLEAN_ROWS`), the Step C refusals and the safe-merge/merger evidence. Every change in this PR is one of the following:
- (a) prompt wording;
- (b) a stderr diagnostic;
- (c) a fail-safe that moves the advisory `Review-mode:` label to `full`;
- (d) advisory Round Check output (the Round Check is advice only, `prompts/review-agents.md` ~:1311);
- (e) tests and comments.

**Verified by:** the existing Phase 2.0, Step C and l2-comments suites pass unchanged, as do `l2-adapters-matrix.bats`, `review-rounds.bats` B11, `parity.bats` and `structure.bats` B6. Each change also has a boundary row that pins its own arm (table below). No existing assertion is edited, except the B6 fix in #264-6, which keeps the same meaning.

## Real inputs

Explore mapping at 1154e55, quoted per item in the batch log. The current lines are: review-agents `:496` and `:632` (TRUSTED_LOGIN), `:643` (G2 numstat), `:476` (push voids round), `:534-561` (dirty awk), `:1313-1362` (Round Check); `pr.md:37`, `:166-171`, `:203-212`, `:361`; `review-fix.md:525-528`; `issue-fix.md:346-350`; `structure.bats:398-400` and `:875`; `l2-comments.bats:446`.

## Scope

| # | Item | Change | Class | Boundary test |
|---|---|---|---|---|
| 1 | #229 (a) | G2: `git diff --numstat` failure gives `MODE=full` (capture git's own rc: `NUMSTAT=$(git diff …) && CUM=$(… awk …) \|\| CUM=`). Today's regex guard then leaves MODE full. | c | git shim that fails on `diff --numstat` → MODE full; control: normal git with a small delta → delta, as today |
| 2 | #229 (b) | Both TRUSTED_LOGIN sites (2.0 and 2.0a) print `WARNING: cannot read our own gh login — <which check> skipped (fail-open)` to stderr on failure. Behaviour is unchanged. | b | gh shim where `api user` fails → stderr has the WARNING, outcome the same as today |
| 3 | #264-1 | `pr.md:37`: the `--no-interact` reuse line says "apply 2.5a and push first (§1.2), then Phase 5". | a | structure grep row |
| 4 | #264-2 | `pr.md` Phase 3: state the manual recovery for an already-pushed branch that was rebased (operator runs `git push --force-with-lease`; the workflow never force-pushes). CHANGELOG note that review-fix/issue-fix keep their existing `--force-with-lease` steps. Their behaviour is unchanged. | a | structure grep row |
| 5 | #264-3 | `pr.md` 2.5a: if `pr-risk-tier` is missing, errors, or lacks `--size`, count with `git diff --numstat` against the merge base (today's pre-PR method). Batch mode is not refused for that reason, so behaviour is not made stricter. | a | structure grep row |
| 6 | #264-4 | `pr.md` Phase 3: the skip check is a command, `[ "$(git ls-remote origin "refs/heads/$BRANCH" \| cut -f1)" = "$(git rev-parse HEAD)" ]`, not a stale `origin/<branch>`. | a | structure grep row |
| 7 | #264-5 | review-agents `:476` and pr.md PUSH-ONCE name the one exception: the artifacts-commit re-bind (link to "Commit artifacts BEFORE the marker"). | a | structure grep row |
| 8 | #264-6 | `structure.bats:875` and `:398-400`: replace `! grep -q` with `run ! grep -q …` (or `[[ ]]`) so the assertion counts. | e | each line red if the generator printed a hunk (shim) |
| 9 | #237 | Phase 2.0 dirty awk: on each `dirty[run]=1`, print `note: round <run> not clean: <reason>` to stderr. The regex and CRLF handling are unchanged. | b | a dirty-round fixture shows the reason on stderr, and stdout/outcome are identical to today |
| 10 | #237 | `l2-comments.bats`: the section comment says "B1–B14". Add rows for a duplicate Critical heading and a missing Important heading (the `999` path → dirty → runs). | e | the new rows themselves |
| 11 | #225 M1 | Round Check: "write the invariants file with the Write tool or a quoted `<<'EOF'` heredoc; names are untrusted PR text". | a | structure grep row |
| 12 | #225 M2 | Phase 2.0 deletes a stale `pr-{N}-round-invariants`; Round Check prints `check by hand` when the tag lines outnumber `RI`. | d | fixture: a stale file from an earlier round at the same head is not compared |
| 13 | #225 M3 | Round Check prints `(Criticals are not compared)` when the round has a Critical. | d | fixture row |
| 14 | #225 L1 | Round Check reads only comments by `TRUSTED_LOGIN` (when empty: `check by hand`). | d | forged-comment fixture no longer forces RE-ROUTE |
| 15 | #225 L2 | "Newest run" is the greatest run id (timestamp-sortable), not the last API row. | d | out-of-order fixture |
| 16 | #225 L3 | `grep -vix 'unstated'`. | d | `Unstated` fixture |
| 17 | #225 L4 | Round Check block says "run with bash". | a | grep row |
| 18 | #225 L6 | `mkdir -p "$D"` before the `.err` redirect; WHY includes the first line of the error. | b | fixture with no reviews dir |

All prompt edits go to `prompts/` only. The adapters are regenerated with `python3 scripts/generate-adapters.py`, then `--diff` must report 0 differ. Never hand-edit the adapters.

## NOT building

The rows below change a gate, or are already fixed:

| Item | Reason |
|---|---|
| #229 (c) | Fixed in 778346a (#228); close the item with that note. |
| #237 footer pass-name regex | Tightening it drops odd comments instead of marking their run dirty. |
| #237 CRLF strip | Would let more rounds count clean, so the UNCHANGED-HEAD refusal fires more often. |
| #225 item K | Severity downgrade; needs its own plan. |
| #225 L5 | `RI` cross-check, deferred. |
| #225 §3 | Obsolete or fixed by #228; CRLF there only yields `full`. |
| #225 §4 | safe-merge author filter is a merge-gate change in gobikom/ops and needs a merger-policy review. |
| #264-3 "refuse batch mode" | Stricter for valid input. |

## Tasks

1. Edit `prompts/review-agents.md` for items 1, 2, 7, 9, 11-18, and `prompts/pr.md` for items 3-7.
2. Regenerate the adapters; `--diff` must report 0 differ.
3. Tests: `tests/commands/l2-comments.bats` (items 1, 2, 9, 10, 12-16, 18 fixtures, using the existing Phase 2.0 / Round Check extraction harness), `tests/commands/structure.bats` (items 3-8, 11, 17).
4. CHANGELOG `[Unreleased]` entries.
5. Validation: `bats tests/commands/l2-comments.bats tests/commands/structure.bats tests/commands/l2-adapters-matrix.bats tests/commands/review-rounds.bats tests/adapters/parity.bats tests/commands/review-agents-interrogate-retired.bats`, then the full `bats tests/` on goko (unset SSH_CONNECTION SSH_CLIENT).

## Estimate

Source prompts ~120 lines, tests ~200, CHANGELOG ~10, plus 6 regenerated adapter copies (~120 each). If `pr-risk-tier --size` counts the adapters, the total goes over 800 → size-exception label (adapters are generated byte copies).

## Confidence

7/10. The risk is in the Phase 2.0/Round Check extraction harness for the new fixtures, and in the B11 and l2-adapters-matrix byte-identity regions moving.

## Round 1 fixes

Invariant P2 unchanged (gate outcomes identical to main for valid input; every new fail-safe arm emits a stderr diagnostic). Round 1 found the 2.0a chain printed nothing on tool failure.

- Important (G2): every 2.0a arm that lands on full because a TOOL failed now prints `WARNING: ... Review-mode stays full` to stderr: pr-risk-tier missing, pr-risk-tier --rounds failing, gh api user (kept), comments listing, last-full listing, git merge-base --is-ancestor exit >1 (exit 1 = not an ancestor stays silent), gh pr view size, non-numeric size, git diff --numstat. Gate tier 2, no PREV/LAST_FULL, not an ancestor, over 40%, total 0 stay silent. 2.0: the tree-lookup failure (fail-open, review runs) is named. No MODE outcome changed.
- Medium (pr.md 2.5a): size must be KNOWN, say which tool produced it, both fail = batch mode not available; known count unchanged.
- Lows: invariants file by Write tool only; "refuses batch mode on size by itself"; push-skip needs non-empty HEAD_SHA; unfilled RC prints check-by-hand; mkdir failure note; gh first stderr line kept in own-login WARNINGs (2.0, 2.0a); P2-5 retitled.
- Tests: l2-comments 143 -> 153 (G2-W1..W6, G2-C1 control, P2-2c, RC9, RC10), structure +3 (P2-5b/c/d); matrix pin 153.
