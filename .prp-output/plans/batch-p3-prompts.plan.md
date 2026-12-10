# Plan: batch P3 — prompt wording, helper order, advisory coverage table (#223, #216, #220 Part A)

Issues: gobikom/prp-framework#223, #216, #220 (Part A advisory only). Base: origin/main a597945.
Runner: bats; `python3 scripts/generate-adapters.py` + `--diff` 0 differ. Tier forecast: normal (prompt text; no gate script).
Hard rule (นุด 2026-12-10): no change may make any gate stricter for valid input. Every item below was classified against it; items that would refuse/rank-down a plan or block a run are in NOT building.

Invariant: every gate outcome (plan checkpoints, run-all Step 1/resume/Step 8 verify decisions, qa env handling, review severity) is identical to main for every input; the batch only changes wording, adds advisory text, quotes untrusted text when passing it to a helper, runs a helper against the head copy of a file it already reads, and adds/loosens text pins in tests.
Verified by: `generate-adapters.py --diff` 0 differ; new structure.bats pins for each added sentence (in prompts/ and every adapter); existing bats suites unchanged and green (no existing assertion deleted except the B11 pin being loosened, which must still match the old strings — test both old and new spellings).

## Items

### #223 (prompts/plan.md) — non-tightening subset
- 2: bats pins for "Threat model / Out of scope", "## Baseline", "## PR stack", "Channels trusted:", "Fewer input channels", "Tier:", "rule step {1-5}"; assert "covers ALL boundary cases" stays rule 1.
- 4: one sentence stating whether items 23–25 and `Tier:` apply under `--fast` (follow the Phase 4.1 `--fast` paragraph pattern; say they are included in the compact plan when they apply — wording only, no new refusal).
- 8: replace the ambiguous Tier sentence (`:153` area) with: "The forecast never lowers the machine tier; when they differ, the higher tier applies."
- 9: one line on how to choose `Tier:` (gate when the change touches gate/security/policy/parser paths per Phase 4.1 trigger list, else normal) and note `{reason}` is a placeholder to fill.
- 10: make the fixed header line conditional ("when written by psak") so it is true inside `prp-run-all`.
- 1/3 as ADVISORY only: add the items to the checkpoint lists as "- [ ] (advisory) …" lines — they never refuse a plan.

### #216 (run-all / verify / qa prompts) — wording + helper order, no TOCTOU guard
- Step 1 / `--resume` detection: state explicitly that these detections are best-effort and Step 8 is authoritative (correct the CHANGELOG-style claim in the prompt text if it says "fail-closed" for all three). No behaviour change.
- verify.md head-map: export the head map with `git show "$PR_HEAD_SHA:.prp-verify/feature-map.yaml"` to a temp file and run `match`/`run`/`sync` against that file (helper order), instead of the cwd copy. NO new check that local == head (that would be the TOCTOU guard = NOT building).
- qa.md: when `match` exits non-zero with empty stdout, record the line "feature map present but unreadable — env requirements NOT applied" in the QA report (wording/record only; QA proceeds exactly as today).
- `match` criterion text: pass issue-controlled AC text via the quoted-heredoc convention already used by run-all Step 2.5 (same argument value for valid input; removes the injection surface).
- Trust-boundary sentence: map entries from a foreign PR are untrusted input — never rewrite attacker content in place; execute `exercise` code only where the prompt already runs it (advisory text; no new block).
- B11 pin: loosen structure.bats pattern to `-f[[:space:]]*"?\.?/?prp-verify/feature-map` (and `[[ -f`) — still matches the old fixed strings.

### #220 Part A — advisory
- prompts/plan.md section 4: when a plan states an `Invariant:`, it SHOULD carry an Invariant coverage table (`arm → expected exit/result → test row id → mutation that turns that row red`). PHASE_4 checkpoint gets an advisory line. It never refuses a plan. Parts B and C stay in #220 (gate changes, need นุด).

## NOT building (gate-tightening or out of scope)
- #223 5 (rank designs with no `Channels trusted:` last), 6 (count only non-owner channels), 7 (require unreachable-env statement for downgrade), 3 as a required field, 1 as refusing checkpoints, 11 (other repo).
- #216: a local==head map check (TOCTOU guard); treating unreadable-map envs as unconfirmed (would block QA); Step 1 exit-code discrimination that changes the decision.
- #220 Parts B and C.

## After merge
Close #223 and #216 with the NOT-building list as the reason (gate-tightening items need a separate นุด decision); comment on #220 that Part A (advisory) shipped, B/C remain.

## #375 R1 re-plan
Round-1 findings were fixed by shrinking the batch, not by patching. Hard rule unchanged: no gate stricter for valid input; every gate outcome identical to main for valid input.
1. verify.md head-map export is REMOVED (0.4 MAP_PRESENT, every `$HEAD_MAP` use, the `sync --write` copy-back, the temp-copy sentences). Subcommands run against `.prp-verify/feature-map.yaml` in the checkout, as on main; the prompt already requires the checkout at `PR_HEAD_SHA`. The advisory "foreign-PR map entries are untrusted input" sentence stays, with no mention of a temp copy.
2. AC text for `match` (verify.md 2.0, qa.md 0.2): the agent writes the criterion text to a `mktemp` path with its own file-write tool (no shell, no heredoc), then `match <map> "$(cat "$AC_FILE")"`, then `rm -f "$AC_FILE"`. The PRP_AC_EOF heredoc is gone; structure.bats pins the rule ("file-write tool", no heredoc for AC text), not a literal.
3. Failure visibility, no stricter outcome for valid input (valid input always writes the file and `match` exits 0 as today): verify.md marks an AC 🔍 UNVERIFIED with a visible line when the AC file was not written, is empty for a non-empty criterion, or `match` exits other than 0 (matches main's "any other exit = UNVERIFIED, never PASS"); qa.md records the "unreadable — env requirements NOT applied" line on an unwritten/empty AC file or ANY non-zero `match` exit (record only; QA proceeds).
4. run-all resume/Step 1: the sentence now says the early check is best-effort in the sense that Step 8 is the authoritative backstop, and that the STOP below on a git error stays as on main. No behaviour change.
5. P3-advisory pin: count `-ge 3` instead of `-eq 3`.

### NOT building (added)
- head-map export: removed after R1 — four failure arms (empty-file fallback, copy-back over local edits, symlink follow, /tmp sync-tmp) for no gain, since the checkout is already pinned to PR_HEAD_SHA; #216 stays open for it.
