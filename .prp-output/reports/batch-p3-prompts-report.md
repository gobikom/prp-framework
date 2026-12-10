# Batch P3 report — prompt wording, helper order, advisory coverage table (#223, #216, #220 Part A)

Branch fix/batch-p3-prompts, base origin/main a597945. Plan: `.prp-output/plans/batch-p3-prompts.plan.md`.

Invariant: every gate outcome (plan checkpoints, run-all Step 1/resume/Step 8 verify decisions, qa env handling, review severity) is identical to main for every input.
Verified by: `generate-adapters.py --diff` 0 differ; 15 new structure.bats pins (prompt + all 6 adapters); existing suites green; the one loosened pin (B11) is tested against old and new spellings.

## Files changed

Hand-written (vs origin/main): CHANGELOG.md (+2), prompts/plan.md (+10/-4), prompts/qa.md (+1/-1), prompts/run-all.md (+2/-2), prompts/verify.md (+14/-5), tests/commands/structure.bats (+138/-3). Total +167/-15.
Generated: 24 adapter files (plan, verify, qa, run-all x 6 adapters; the claude-code-plugin dirs are symlinks to codex). +162/-72.

## Per item

#223 (prompts/plan.md)
- 2 pins: done (threat model, baseline, PR stack, Channels trusted, Fewer input channels, Tier, rule step, rule 1 unchanged).
- 4 `--fast` sentence: done (wording only).
- 8 Tier sentence: done.
- 9 how to choose Tier / `{reason}` placeholder: done.
- 10 conditional header line: done.
- 1 and 3 as advisory: done (3 advisory checkpoint lines plus `Tier:` (advisory) in item 6; none refuses).
- 5, 6, 7, 3 as a required field, 1 as refusing checkpoints, 11 (other repo): SKIPPED (gate-tightening or out of repo; per plan NOT-building).

#216
- Step 1 / resume wording: best-effort in the sense that Step 8 is the authoritative backstop; the STOP on a git error stays as on main (2 sites; Step 8 fail-closed clause unchanged; the B11 pin still finds "A git error is never read as").
- verify.md head-map export: REMOVED after R1 (#375 re-plan); subcommands run against the checkout map as on main. #216 stays open for it.
- qa.md unreadable-map record line: done (record only).
- `match` text: the agent writes it with its file-write tool to a `mktemp` path (no heredoc), `match` reads it back, `rm -f` after (verify.md, qa.md). verify.md: unwritten/empty file or non-zero `match` exit = UNVERIFIED with a visible line; qa.md: records the unreadable-map line on the same conditions or any non-zero exit (record only).
- Trust-boundary sentence (verify.md): done, advisory text.
- B11 pin loosened: done (`-f[[:space:]]*"?[./]*prp-verify/feature-map`; `[./]*` instead of the plan's `\.?/?` so `./.prp-verify` is also caught).
- SKIPPED per plan: local==head TOCTOU guard, treating unreadable-map envs as unconfirmed, Step 1 exit-code discrimination.

#220 Part A
- Invariant coverage table: done as advisory in section 4 plus an advisory checkpoint line. Parts B and C: SKIPPED (gate changes, need นุด).

## Tests
- `bats tests/commands/structure.bats`: 153/153 ok (was 138 + 15 new; B11 modified).
- `bats tests/adapters tests/run-all tests/scripts/generate-adapters.bats tests/scripts/verify-map.bats tests/commands/structure.bats`: 390/390 ok, 0 not ok.
- NOT run: tests/commands/l2-comments.bats, l2-adapters-matrix.bats, review-rounds.bats, review-clone-wiring.bats, review-agents-interrogate-retired.bats (review-agents prompts untouched; the l2-comments suite alone exceeded 20 min on the host and was stopped).
- `python3 scripts/generate-adapters.py --diff`: 180 checked, 0 differ.

## Minimal-Code Notes
- Reused: 1 — the existing `grep -qF` pin style and the Phase 4.1 `--fast` paragraph pattern (one pin helper pair added to the bats file instead of 7 copies per test); the existing quoted-heredoc convention for the `match` text.
- Cut: 4 — no new script, no new gate check, no local==head guard, no new refusal wording (every added checkpoint line carries "(advisory)").
- SECURITY-RELEVANT cuts: 0. The `match` heredoc and trust-boundary text reduce an injection surface; the local==head TOCTOU guard was NOT built by design (plan NOT-building list, นุด hard rule: no stricter gate).
