---
status: pending
plan: pf-419-lint-v3-fail-closed (#419 part 1, third design)
issues: "Refs gobikom/prp-framework#419 (part 1: X-L6 lint). Part 2 (keep on failed package.json read) is a later PR."
replaces: closed PRs #421 and #422 (I-OPERAND-LINT failed open in 4 review findings)
runner: bats
Tier: gate — a lint/parser helper in the test suite
estimate: ~150 counted lines
---

# X-L6 lint v3: fail closed, no tokenizer

## 1. Why a third design

Four Important findings across #421 R1, #422 R1 and #422 R2 had one root cause: `x_l6_lint` was a hand-written
shell token walker that stopped checking (failed OPEN) at every syntax it did not model — multi-token `$((…))`,
`${PROJECT_DIR}<suffix>` treated as owned, redirections (`<in`, `>out`), and the `)` of `<(…)`. Patching each arm
found the next. This design has no walker: anything it cannot prove safe is a hit.

## 2. Invariant

**Invariant (I-OPERAND-LINT v3):** for every non-comment logical line of `scripts/gen-ai-context.sh` (backslash
continuations joined), at EVERY occurrence of a command word `find|basename|dirname|cat|head|tail|ls` (preceded by line
start or a char outside `[A-Za-z0-9_-]`, so `/bin/cat` and `\cat` count; followed by a char outside `[A-Za-z0-9_-]` or
line end): let REST be the rest of the line after the word. If REST contains a `$`, REST must match the anchored ERE
`^([ \t]+-[A-Za-z0-9-]+([ \t]+[0-9]+)?)*[ \t]+--([ \t]|$)` — i.e. only option tokens (each optionally followed by a bare
number) sit between the word and its ` -- `. Otherwise the line is reported, unless the whole trimmed logical line is
in the exact-line allow-list. No segment splitting, no owned-name exemption, no tokenizer, no quote tracking:
a quote, redirection, substitution or anything else between the word and ` -- ` is a hit.

(Red-team of the first draft, 2026-12-18: splitting on `| ; && ||` failed open on a separator inside quotes
(`cat "x|$f"`), ` -- ` inside quotes (`cat " -- " "$f"`), a `--` belonging to an inner command
(`cat <(grep -- y z) "$f"`), and the char-class excluded `/bin/cat`. The anchored-prefix rule flags all four.)

Failure direction: a construct the rule does not understand produces a HIT (false positive, visible, fixed by adding
`--` or an allow-list entry with a reason), never a silent pass.

**Verified by:** the X-L6 self-tests in §5 (each prior finding is a fixture that must be flagged), the script itself
passing, and the full bats suite.

## 3. Real input (sampled 2026-12-18, origin/main 6c075b9)

A Python prototype of exactly this rule (`l6proto2.py`) (`~/.task-state/psak/tmp/`, measurement only, not shipped) run on
`scripts/gen-ai-context.sh` reports 6 lines: 26 `dir=$(dirname "$dir")`, 44 `PROJECT_NAME=$(basename "$PROJECT_DIR")`,
192 `tail -n +"$((b + 1))" "$file"`, 401 `ls -d "$@"`, 481 and 983 `find "./$dir" -maxdepth 2 …`.
Run on the 14 probe lines from the review findings: every finding is flagged (`cat <in "$f"`, `cat >out "$f"`,
`head -n 1 <in "$f"`, `find . -name x >out "$d"`, `cat <(echo x) "$f"`, `x=$(cat <(echo a) "$f")`,
`cat "${PROJECT_DIR}x"`, `tail -n +$((b + 1)) "$e"`, `cat 2>err "$f"`, `cat -- "$a" | head "$b"`, a backslash-continued
`cat`), and `cat -- "$f"`, `x=$(basename -- "$e")` pass. Known false positive: `echo "find failed" "$x"` (word inside
a string) — accepted; reword or allow-list.

## 4. Changes

1. `scripts/gen-ai-context.sh`: add `--` at :401 (`ls -d -- "$@"`) and :192 (`tail -n +"$((b + 1))" -- "$file"`).
   No other script change.
2. `tests/scripts/gen-ai-context-sandbox.bats`: replace `x_l6_lint` (:1717-1726) with an awk implementation of §2
   (POSIX awk: join `\`-continued lines, skip lines whose first non-blank char is `#`, loop over every command-word
   match with `match()` on the remaining substring, test REST with the anchored ERE from §2). Print `<lineno>: <line>`
   per hit (first physical line of the logical line), rc 1 if any.
   Exact-line allow-list: a here-string of trimmed lines inside the helper, each preceded by a `# reason:` comment line:
   - `dir=$(dirname "$dir")` — loop variable built from `$PROJECT_DIR`, absolute
   - `PROJECT_NAME=$(basename "$PROJECT_DIR")` — `$PROJECT_DIR` is the resolved absolute project path
   - `tail_out=$(tail -n +"$((b + 1))" -- "$file") || return 3` — the `$` before `--` is arithmetic
   - the two `find "./$dir" -maxdepth 2 …` lines (exact text) — operand starts with `./`
   The allow-list compares the WHOLE trimmed logical line (string equality), never a substring.
3. X-L6 @test: keep its name; replace the self-tests with §5.

## 5. Self-tests (inside X-L6; each `if x_l6_lint F >/dev/null; then false; fi` unless "passes")

Flagged: each of the 11 finding probes in §3, plus the 4 red-team probes `cat "x|$f"`, `cat " -- " "$f"`,
`cat <(grep -- y z) "$f"`, `/bin/cat "$f"` (one file each, or one file per line and assert each line number is
reported); an allow-listed line with one extra character appended (`dir=$(dirname "$dir")x`); an allow-listed line
followed by `; cat "$f"` on the same line; the script copy with `x=$(find "$dir" -maxdepth 2)` appended.
Passes: `cat -- "$f"`, `x=$(basename -- "$e")`, `head -n 1 -- "$f"`, a comment line `# cat "$f"`, `ls -d -- "$@"`, and the live script.
Mutation check (state in PR body): removing ` -- ` from the :401 fix makes X-L6 fail; widening the allow-list compare to
a substring makes the "+x" self-test fail.

## 6. CHANGELOG

`## [Unreleased]` → `### Fixed`: "#419 (part 1): the X-L6 lint fails closed — any variable after find/basename/
dirname/cat/head/tail/ls that is not after `--` is reported unless its exact line is allow-listed with a reason; `--`
added at two script lines." (If #412's PR has already created `[Unreleased]`, add the bullet under it.)

## 7. Validation

`bash -n scripts/gen-ai-context.sh`; `bats tests/scripts/gen-ai-context-sandbox.bats` (expect origin/main's count, all
ok — no new @test); report the measured count.

## 8. PR

Title `test(gen-ai-context): fail-closed X-L6 operand lint (#419 part 1)`; body: `Refs #419`, plan path,
Invariant + Verified by, the 4-finding history with links to #421/#422 review comments, measured bats count.
Gate Compliance: N/A (test helper + two `--`).
