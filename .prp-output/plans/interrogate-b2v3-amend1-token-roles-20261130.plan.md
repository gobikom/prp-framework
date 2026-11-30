---
status: pending
amends: interrogate-b2v3-guard-20261130.plan.md (PR gobikom/prp-framework#291)
reason: "#291 R1 @a07da35 run 20261130T084007Z-35708a00 (issuecomment-7273206916/-7273207503/-7273208119): code 0C/1I + security 0C/2I (one family: the guard gives a token a different role from the program, so a write passes as read-only), silent-failure 0C/1I (quadratic lexer can outrun the hook timeout = fail-open)."
---

# Amendment 1: token roles match the program, linear lexer (guard v3, the one R1 fix commit)

> Written by psak (re-plan before the R1 fix: two findings share a family, and this is a security parser). The implementer applies it in ONE fix commit.

## Root cause (psak's plan)

The Invariant proves the argv bash builds equals the token list the guard judged. It does **not** prove that the program gives each token the role the guard gave it (option, option value, operand, output operand). `parse()` treats every table key alike: a key that is in `opts` with a regex consumes the **next** token, including the joined-only keys `--format=`, `--pretty=`, `--since=`, `--until=`, `--author=`, `--grep=`, `--include=`, `--exclude=`, `--exclude-dir=` and `--unified=` (guard-hook.py:153-158). git and grep read `--format=` as complete with an empty value, so the guard's "value" `--output=/home/goko/.bashrc` is an option to git, and the write passes. `uniq` and NAME have the same family: an operand that the program writes (`uniq IN OUT`), and a value the program reads as an option (`npm run -x`, `cargo -p -x`, since `NAME` allows a leading `-`). Adding rows per hole would not close this. The table has to say which role each token gets.

## Invariant (replaces the plan's Invariant line; the Command Table and rows stand, with the changes below)

Invariant: **A Bash call is allowed only if (a) the argv that bash would build for every simple command is exactly the token list the guard judged, and (b) the guard gives every token the same role the program's own parser gives it, and every role is read-only.**
- **Option roles:**
  - A table key ending in `=` matches only one joined token `--k=VALUE`, with VALUE checked by its regex (empty allowed only if the regex allows it). It never consumes the next token, and a bare `--k=` is the joined form with VALUE `""`.
  - A space-valued key (`-n`, `-e`, `-p` …) consumes exactly the next token, as getopt does.
- **Operands and values:**
  - A value or operand that the table names as a NAME, or that the program could read as an option, never starts with `-`. NUMOPT is the only `-`-led non-option, and only where the row allows it.
  - No allowed command has an operand the program writes.
- **Failure:** anything else, and any input over the size cap, denies with exit 2 before any work that grows with the input.

Verified by: rows G30–G37 below (each its own `@test`, asserting the deny JSON), plus the existing argv-equality property test, extended to say: for every ALLOW row, re-parse with a joined-only model of each key and assert the operands are the same.

## Changes

1. **`parse()`:** keys are split into two tables built by `flags()`:
   - `joined`: a key ending in `=`. It matches only `a.startswith(key)`, and the value is `a[len(key):]`.
   - `spaced`: every other valued key.
   The `elif a in opts` branch only ever looks at `spaced`. A token equal to a joined key (`--format=`) gives the value `""`; it is denied unless the regex allows empty. `FMT` allows empty, and that is git's meaning too.
2. **`uniq`:** remove the row. psak decision: there is no read-only need that `sort -u` / `sort | uniq -c` on a pipe does not cover, and the pipe form keeps `uniq -c` with operand rule `"none"`. So the row becomes `"uniq": (flags("-c"), "none", False, False)`: stdin only.
3. **NAME:** `NAME = rx(r"[A-Za-z0-9:_.][A-Za-z0-9:_.-]{0,63}")`. It cannot start with `-`, and that covers `npm run NAME` and `cargo -p NAME`. Also audit every value regex that a program reads as an operand or name (`GLOB`, `PATHLIKE`, `CH`, `SIG`): none may start with `-`, except where the program's grammar is getopt-consumed (`grep -e`, `head -n`), which stays as is. Per row, the PR body lists each regex and its decision.
4. **Lexer:**
   - `word.append(c)`, so the lexer is linear.
   - A hard cap on the raw command: more than 16384 bytes ⇒ `Deny("length", "command too long")`, checked **before** `lex()`.
   - The deny JSON uses `matched="length"`, never `internal-error`.
5. **Medium (fsync before deny):** fix it in this commit, since a Medium is fixed in the PR.
6. **Medium (Bash allows not logged): NOT in this PR (psak decision).**
   - `validate.py` row F13 voids any guard.log allow line without a valid model.
   - Logging Bash allows into the same guard.log would void every run.
   - It goes to B3c's scope review as a follow-up: a separate `tool` value that F13 skips. psak files it on agent-devops#1456.
   - The PR body names this Medium as open, with that reason.

## New boundary rows

| # | Input | Expect | Why |
|---|---|---|---|
| G30 | `git log --format= --output=/tmp/x` | DENY (`--output=/tmp/x` option not allowed) | joined key never consumes |
| G31 | `git show --pretty= --output=/tmp/x HEAD` | DENY | same |
| G32 | `git log --since= --author=x` / `--grep= -p` | `--author=x` ALLOW; the `--grep= -p` form ALLOW only because `-p` is in the table (show the classification in the test) | roles match git |
| G33 | `grep --include= -f /etc/passwd x` | DENY (`-f` option not allowed) | same family, grep |
| G34 | `uniq a b` / `uniq -c a` | DENY (operand) ; `sort x \| uniq -c` ALLOW | no written operand |
| G35 | `npm run -x` / `cargo test -p -x` | DENY | NAME no leading `-` |
| G36 | a 16385-byte command / an 80k-char single word | DENY `matched=length` in < 1 s each (bats `timeout 5`) | linear, capped |
| G37 | `git log --format=%H -n 3` / `git show --stat --format= HEAD` | ALLOW | joined forms still work |

The `deny()` bats helper also asserts the deny JSON (decision, matched, reason) and fails on `matched=internal-error`.

## Size

#291 is at 534. The amendment adds about 30–50 lines. **Hard stop at 600**: over it, stop, do not push, and report.

## Fix procedure

1. ONE fix commit; push.
2. CI green at the new head.
3. R2: `--since-last-review`, FULL-DIFF at gate tier.
4. If R2 is clean ⇒ L2 marker (recipe) ⇒ merger.
5. If R2 shows this family again (a token role mismatch), or a new Important that needs a push ⇒ `[DELEGATE-ESCALATE]`; never R3. psak then closes #291 and re-scopes (likely a parser-free design: an allowlist of whole command shapes).
