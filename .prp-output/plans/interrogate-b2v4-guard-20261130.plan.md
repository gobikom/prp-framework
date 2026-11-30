---
status: pending
replaces: PR gobikom/prp-framework#291 (closed at cap 2/2; head c5e77c9 kept on feat/interrogate-b2v3)
base: interrogate-b2v3-guard-20261130.plan.md + interrogate-b2v3-amend1-token-roles-20261130.plan.md (both stand, except where this plan changes them)
reason: "#291 R2 run 20261130T090554Z-76afb8d6 @c5e77c9 (FULL-DIFF): code 0C/1I. It repeats the R1 family (token role mismatch): `find . -name a , -print` is allowed because PATHLIKE accepts ',' as a path, but GNU find reads it as its comma operator. Amendment 1 rule: same family in R2 ⇒ close and re-scope."
branch: feat/interrogate-b2v4 from origin/main
tier: gate
---

# Guard v4: only commands whose argv is option-then-operand (agent-devops#1456, PR-B2 v4)

> Written by psak. Fresh PR, fresh R1 (full-diff). Fast-ship: cap 2, no R3.

## Root cause of the repeat

Amendment 1 fixed how the guard reads **options**. It did not cover commands that have **their own expression grammar inside argv**. Those commands give operands roles that a flat option table cannot model: `find` (`,` `!` `-o` `(` and primaries anywhere in the expression). A flat table can only be right about a command whose argv grammar is "getopt options, then operands that are files it reads". Patching `,` would leave `!`, `-o`, and the next primary as the third round of the same family.

## Invariant (replaces v3's Invariant + amendment 1 (b))

Invariant: **The guard allows a Bash call only if all of the following hold:**
- **(a)** bash's argv for every simple command is exactly the token list the guard judged;
- **(b)** every command in the table has a plain argv grammar: getopt options with values (space form consumes exactly the next token; joined `--k=` form never consumes), then operands. No command has an expression language, a sub-command language, or an operand that it writes, except `git <sub>`, `sed -n Np`, `date +FMT`, which are fixed shapes checked whole;
- **(c)** every operand and value the guard accepts is read by the program in the role the guard gave it.

Commands outside (b) are not in the table. Anything else denies with exit 2.

Verified by:
- a **role re-parse property test** (the Medium #291 R2 said was promised and missing). For every ALLOW row in the bats file, a second, independent getopt-style classifier written in the test re-splits the argv, using the row's spaced and joined key sets. It asserts that the operand list equals the one the guard returned, and that no operand starts with `-` or equals a token in `{",", "!", "(", ")", "-o", "-a"}`;
- rows G1–G37 from v3 and amendment 1, minus the `find` rows, plus G38–G40 below.

## Changes from #291 head c5e77c9 (start from that tree; it is the v3 + amendment 1 implementation)

1. **Remove the `find` row** and the `"path"` operand rule. The 9 pilot streams contain 0 top-level `find` calls (measured 2026-11-30 with a `grep '"command":"find'` over `~/.task-state/psak/pilot-pstack/*/*/stream.jsonl`). For listing, use `ls -R` / `git ls-files`. Update the hint line only if it names `find` (it does not today).
2. **Table audit, written into the PR body:** one line per row stating which grammar class it is (plain / fixed-shape) and why (e.g. `sort -k FMT`: value consumed by getopt; `tr`: stdin only, operands are sets; `printf`/`echo`: bash builtins, `-v` denied by the table). If any other row has an expression or sub-language, drop it and list it.
3. **Mediums from #291 R2, fixed in this PR (Medium = fixed in the PR):**
   - the hint goes to stderr as well as the stdout JSON, because exit 2 shows stderr;
   - narrow the SIGALRM claim in the header: it cannot interrupt a kernel-blocked fsync, so state that this is out of contract.
4. **Mediums moved to the PR-C plan (runner scope, not guard code), with psak tracking them on agent-devops#1456:**
   - `GIT_OPTIONAL_LOCKS=0` in the run env (`git status` refreshes `.git/index`);
   - a tool allowlist for non-Bash/Agent/Task tools (`Monitor` …);
   - Agent `isolation` key checks.

## New rows

| # | Input | Expect |
|---|---|---|
| G38 | `find . -name a , -print` / `find . -print` | DENY (`find`: command not in the table) |
| G39 | `ls -R /x` / `git ls-files -o` | ALLOW |
| G40 | property test over every ALLOW row (above) | pass; plus a planted negative: a fake row with an expression operand `,` must fail the property |

## Size

#291 was at 592 lines. Dropping `find` saves about 10; the property test plus G38–G40 add about 40–60. **Hard stop at 650**: over it, stop and report.

## Procedure

1. Branch `feat/interrogate-b2v4` from `origin/main`. Bring in the c5e77c9 versions of the two files (`git checkout c5e77c9 -- scripts/review/interrogate/guard-hook.py tests/scripts/interrogate-guard.bats`), then apply the changes above.
2. The PR diff lists only those 2 files.
3. The PR body has:
   - this plan path, plus the v3 plan and amendment 1;
   - the Invariant and `Verified by:` lines;
   - "Replaces #291 (closed at cap)";
   - the runner-row paragraph from v3, verbatim (still open to นุด's veto);
   - the table audit;
   - the open Medium "Bash allows not logged" (F13), tracked on #1456.
4. CI green ⇒ R1 `--l2-comments` FULL-DIFF ⇒ clean: L2 recipe + merger.
5. R1 Critical/Important: one fix commit + R2, only if it is a **new** family. If (b)/(c) repeats ⇒ `[DELEGATE-ESCALATE]`; psak then re-scopes to the whole-command-shape allowlist (no option parsing at all).
