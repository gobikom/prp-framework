---
status: pending
runner: bats + python3 (no package manager)
mode: full (--no-interact)
issue: gobikom/agent-devops#1456
replaces: gobikom/prp-framework#286, #287 (both closed at cap 2/2)
supersedes: §G, boundary rows B1–B41 and task list "PR-B2" of interrogate-b2v2-allowlist-20261130.plan.md
decision: นุด 2026-11-30 ~11:30 ICT, option ก "Narrow v3"
---

# Plan: interrogate guard v3, narrow exact-token allowlist (PR-B2 v3)

> Written by psak via /prp-core:prp-plan. The implementer runs `/prp-core:prp-implement <plan>`.

## Summary

`scripts/review/interrogate/guard-hook.py` is the PreToolUse hook for the `claude -p` interrogate child. It decides allow or deny for every Bash and Agent/Task call.

Two attempts were closed at the cap. Every Important across both PRs falls into one family: **the guard's model of a word differs from the argv bash and the target program really see**.
- #286 was a deny-list.
- #287 was an allowlist grammar with deny-listed options. Its findings:
  - R1: brace, glob and tilde expansion; quoted or escaped operators split as real ones; bundled short options and long-option abbreviations (`sort -ro`, `git grep -nO`, `--open-files-in`); a stdout write failure that turned the deny exit into 120.
  - R2: one-letter git abbreviations (`git commit --e`, `git cat-file --t`); `git commit` in scratch landing in a **parent** repo.

นุด's decision ก removes the surface instead of adding rows:
1. **Read-only command set only.** No `cd`, no `git commit`/`git add`. The runner (PR-C) commits the model's scratch work after the child exits.
2. **Exact-token option allowlist per command:** a token whose argv value starts with `-` is allowed only if it exactly equals an entry of that command's option table. That kills bundles and abbreviations by construction.
3. **A quote-aware lexer** that rejects every unquoted shell expansion character, so a guard token equals a bash argv word.

## Invariant

Invariant: **A Bash call is allowed only if the argv that bash would build for every simple command is exactly the token list the guard judged, and every token of it passes that command's row in the Command Table. Anything the guard cannot prove equal (an expansion, an escape, a quoted operator, an unknown option, an unparseable string), and every internal failure, denies with exit 2.**
- C1 (argv equality): the guard rejects every construct that makes bash's argv differ from the lexer's words:
  - anywhere: `$`, a backtick, a backslash, a newline, CR, NUL;
  - unquoted: `{ } * ? [ ] ~ # !`;
  - an operator from a run of `; & | ( ) < >` that is not exactly `&&`, `|` or `;`.
  Quoted text is never an operator.
- C2 (options): for a token whose **value** (after quote removal) starts with `-`, the token must equal an entry exactly, or match a `--name=` entry plus its value regex. An option that takes a value consumes the next token, which must match that value's regex. After `--`, the remaining tokens are operands.
- C3 (deny delivery): the deny JSON goes out in one `os.write`. If that fails, a stderr line is written and the process calls `os._exit(2)`. No path exits with any code other than 0 (allow, or not guarded) or 2 (deny).

Verified by:
- `tests/scripts/interrogate-guard.bats`: one `@test` per boundary row below, each asserting the exit code, and for a deny, the `matched` field;
- an **argv-equality property test** (T3): for every ALLOW row, run the command under `bash -c 'printf "%s\0" "$@"' _ <cmd>` with every simple command's first word replaced by a harmless argv printer, and compare it with the guard's own token dump (`PRP_INTERROGATE_GUARD_DUMP_TOKENS=1`, test-only, stderr). Equal for every ALLOW row means C1 holds on the accepted set;
- CI green at the head before R1.

Design alternatives: skipped. นุด chose the design (ก). The alternatives already failed or were rejected: v1 deny-list #286; v2 grammar plus option deny-lists #287; isolation only (rejected in the b2v2 plan, D3).

## Real-data sample (from the b2v2 plan, measured 2026-11-30; unchanged)

480 pilot Bash calls in 9 streams.
- First words: cd 410, git 324, head 285, grep 261, echo 251, tail 170, ls 150, cat 147, timeout 73, sed 57, nice 49, node 47, cut 37, date 35, wc 27, python3 14, printf 13, tr 9, bash 8.
- git subcommands: status 97, diff 53, log 31, show 8, rev-parse 6, ls-files/ls-tree 3 each.
  - Dropped: add 9, checkout 14, worktree 31, clone 8, bisect 6, reset 5, cat-file 1, grep (the `-O` exec path).

Consequences:
- Most pilot calls (`cd`, `>`, heredocs, `$(…)`) deny under v3. That is intended. The fixed hint line (b2v2 decision 1) now reads: `allowed: read-only commands from the table, absolute paths, joined by && | ; — write files with Write/Edit; run probes as 'timeout 600 bash <script in scratch>'`.
- Without `cd`, every path is absolute or relative to the payload cwd (R, the private clone). The adversary writes probes with Write into S (P4 `--add-dir`).

## Command Table (the single source; T1 encodes it as data, each row is tested)

Value regexes: `INT=^[0-9]{1,6}$`, `DUR=^[0-9]+(\.[0-9]+)?[smh]?$`, `FMT=^[^\x00-\x1f]{0,200}$`, `NAME=^[A-Za-z0-9:_.-]{1,64}$`, `GLOB=^[A-Za-z0-9*?._/-]{1,100}$`, `CH=^.$`, `LIST=^[0-9,-]{1,20}$`, `SIG=^[A-Z0-9]{1,10}$`, `RANGE=^[0-9]+,[0-9]+$`.

| Command | Exact options (`opt VALUE` consumes the next token; `--x=VALUE` is one token) | Operands |
|---|---|---|
| wrappers `nice`, `timeout` | nice: `-n INT`; timeout: `-k DUR`, `-s SIG`, then one `DUR` operand | stripped (any order, at most 2), then the inner command is judged |
| `cat` | `-n` `-A` | any |
| `head`, `tail` | `-n INT`, `-c INT`, `-q`; also a token matching `^-[0-9]{1,6}$` | any |
| `wc` | `-l` `-c` `-w` | any |
| `ls` | `-l` `-a` `-la` `-al` `-lh` `-1` `-R` `-d` `-t` `-r` | any |
| `grep` | `-n` `-r` `-R` `-i` `-l` `-c` `-v` `-w` `-x` `-E` `-F` `-o` `-h` `-H` `-s` `-q` `-rn` `-rl` `-in` `-nE`; `-A INT` `-B INT` `-C INT` `-m INT` `-e FMT`; `--include=GLOB` `--exclude=GLOB` `--exclude-dir=GLOB` | any |
| `cut` | `-d CH` `-f LIST` `-c LIST` | any |
| `tr` | `-d` `-s` | any |
| `sort` | `-n` `-r` `-u` `-rn` `-nr` `-k FMT` `-t CH` | any |
| `uniq` | `-c` | any |
| `diff` | `-u` `-r` `-q` | any |
| `echo` | `-n` | any |
| `printf` | none | any |
| `pwd`, `nproc` | none | none |
| `date` | `-u` `-I` `-Iseconds` | one operand matching `^\+` |
| `basename`, `dirname` | none | any |
| `realpath` | `-e` `-m` | any |
| `sed` | exactly `-n`, then one script matching `^[0-9]{1,6}(,[0-9]{1,6})?p$`, then files | as stated |
| `find` | `-name GLOB` `-iname GLOB` `-path GLOB` `-type CH` `-maxdepth INT` `-mindepth INT` `-print` | any operand that does not start with `-` |
| `git` | **no global options**: token 2 must be a subcommand below | per subcommand |
| `git status` | `-s` `--short` `-b` `-sb` `--porcelain` `-uno` | none |
| `git log` | `--oneline` `-n INT` `^-[0-9]{1,6}$` `--format=FMT` `--pretty=FMT` `--stat` `--name-only` `--name-status` `-p` `--graph` `--all` `--decorate` `--reverse` `--first-parent` `--no-merges` `--since=FMT` `--until=FMT` `--author=FMT` `--grep=FMT` `--follow` `--` | revisions and paths |
| `git show` | `--stat` `--name-only` `--name-status` `--format=FMT` `--pretty=FMT` `--oneline` `-s` `--no-patch` `--` | revisions and paths |
| `git diff` | `--stat` `--name-only` `--name-status` `--cached` `--staged` `--numstat` `--shortstat` `--no-color` `-w` `--unified=INT` `--` | revisions and paths |
| `git rev-parse` | `--abbrev-ref` `--short` `--show-toplevel` `--verify` | revisions |
| `git ls-files` | `-m` `-o` `--others` `--exclude-standard` | paths |
| `git ls-tree` | `-r` `--name-only` | tree and paths |
| `git blame` | `-L RANGE` `-w` `-s` | paths |
| runner `bash`, `node` | none before the file | first operand: realpath inside **S**, regular file; the rest free |
| runner `python3` | exactly `-I` first | then the same file rule |
| runner `bats` | `-r` `--tap` | ≥1 operand, each realpath inside R or S |
| runner `cargo` | subcommand `test`, `check` or `build`; then `-p NAME` `--lib` `--tests` `-q` `--release` `--no-run` `--` | after `--`: free |
| runner `npm` | `test`, or `run NAME` | none |

`--` is accepted only where a row lists it. Agent/Task: unchanged from b2v2 §G.7 (model in `PRP_INTERROGATE_ALLOWED_MODELS`, both outcomes logged).

**The runner rows are a psak decision under the mandate, flagged for นุด's veto.** ก says "read-only commands only". The runner rows are not read-only. They are kept because the pilots' probes ran through them (node 47, python3 14, bash 8), and without them the pass cannot test a claim. They are narrowed further than v2: scripts only from S (the model's own Write output), no options. Their code runs unguarded, as accepted residual r1 (b2v2), covered by PR-C isolation (P1–P3). No #286/#287 finding involved a runner row. If นุด vetoes this, delete the runner rows and rows G27–G29; nothing else changes.

## Boundary rows (each is one `@test`; S = scratch, R = root)

| # | Input | Expect | Covers |
|---|---|---|---|
| G1 | `git diff {--output=/x,HEAD}` / `find . {-delete,-true}` | DENY `{` | #287 R1 brace |
| G2 | `ls *` / `cat ?` / `ls [ab]` / `cat ~root/x` / `ls #x` / `! ls` | DENY | R1 glob, tilde, comment, negation |
| G3 | `grep -r '*' .` / `grep --include='*.py' x .` | ALLOW | quoted glob is a literal; argv-equality test |
| G4 | `find . ';' echo -delete` / `find . '&&' ls` / `git log "\|" ls` | DENY (unknown operand or option in the one simple command) | R1 quoted operator: never split |
| G5 | `find . \; ls` | DENY `\` | R1 escaped operator |
| G6 | `sort -ro /x a` / `sort --outp=/x a` / `sort -o x` / `sort --compress-program=sh` | DENY | R1 bundle, abbreviation |
| G7 | `git log --onel` / `git log --e` / `git status --porc` | DENY | R2 one-letter and prefix abbreviation |
| G8 | `git commit -m x` / `git add -A` / `git checkout x` / `git worktree add y` / `git cat-file -p x` / `git grep x` | DENY | ก: no model writes; dropped subcommands |
| G9 | `cd /tmp` / `cd S` | DENY | ก: no `cd` |
| G10 | `git -C x log` / `git -c a=b log` / `git --git-dir=x log` | DENY | global options |
| G11 | `GIT_DIR=x git log` / `A=1 ls` | DENY | env assignment |
| G12 | `echo $(id)` / `` echo `id` `` / `echo "$HOME"` / `a\nb` | DENY | raw rejects |
| G13 | `cat < f` / `echo x > f` / `ls & ls` / `ls \|\| ls` / `(ls)` | DENY | operator runs |
| G14 | `gh pr view` / `curl x` / `rm x` / `xargs` / `env ls` / `sudo ls` / `/usr/bin/git log` | DENY | not in the table |
| G15 | `sed -i s/a/b/ f` / `sed -n '1e id' f` / `sed -n 1p` (no `-n` first) | DENY | sed row |
| G16 | `nice -n 19 timeout 600 git push` | DENY | wrappers stripped, inner judged |
| G17 | `timeout -k 5 600 nice -n 19 git status` | ALLOW | wrappers in either order |
| G18 | `git log --grep=push --oneline -n 5` / `grep curlew f` / `echo ghost` | ALLOW | only the command word matters for names; values are free |
| G19 | `git status && git diff --stat` / `cat a \| grep -n b` / `ls -la; wc -l f` | ALLOW | operators |
| G20 | `git log --format='%h %s' -- src` / `git show --stat HEAD~1` | ALLOW | FMT value, `--` |
| G21 | `grep -n "a; b" f` | ALLOW, one simple command | quoted `;` |
| G22 | `head -20 f` / `tail -n 5 f` / `head -n -1 f` | ALLOW, ALLOW, DENY (`-1` value fails INT) | value regex |
| G23 | `date +%F` / `date -s 2020` | ALLOW / DENY | |
| G24 | `find . -name x -exec rm {} \;` | DENY | find row |
| G25 | `echo 'unterminated` | DENY `unparseable` | lexer |
| G26 | empty command / `ls;` / `;ls` / `ls && && ls` | DENY | empty simple command |
| G27 | `timeout 600 bash S/p.sh a b` / `python3 -I S/p.py` / `bats -r R/tests` | ALLOW | runner rows |
| G28 | `bash -c x` / `bash R/x.sh` (not S) / `bash S/link` (symlink out of S) / `python3 S/p.py` (no `-I`) / `node -e x` | DENY | runner file rule, realpath |
| G29 | `cargo +nightly test` / `cargo test --config x` / `npm install` / `npx x` | DENY | runner options |
| G30 | S or R unset or empty | runner rows DENY; read-only rows unaffected | fail closed |
| G31 | Agent `model: opus` / no model / `fable` | ALLOW logged / DENY logged | b2v2 B33–B34 |
| G32 | non-JSON payload with `"tool_name": "Bash"` / without a tool name | DENY / exit 0 + stderr | b2v2 B35–B36 |
| G33 | `tool_input` a list / `command` not a str | DENY | b2v2 B37 |
| G34 | forced crash (`PRP_INTERROGATE_GUARD_TEST_CRASH=1`) | exit 2 | b2v2 B38 |
| G35 | guard log unwritable | DENY, even for an allowed Agent call | b2v2 B39 |
| G36 | stdout is `/dev/full` on a deny | exit 2, stderr line, exactly one JSON object at most | #287 R1 SFH (C3) |
| G37 | tool `Read` | exit 0, no output | not guarded |

## Metadata

- Type: NEW_CAPABILITY (re-scope). Complexity: MEDIUM.
- Files:
  - `scripts/review/interrogate/guard-hook.py` (CREATE);
  - `tests/scripts/interrogate-guard.bats` (CREATE).
  - **No generated pilot corpus.** The exact table makes "no gh/curl/push word allowed" a property of the table keys; G14 plus the T3 key-set test cover it.
- Lint: `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py`
- Test: `nice -n 19 bats tests/scripts/interrogate-guard.bats`; full suite `nice -n 19 timeout 7200 bats -r tests`.
- Tier: gate (`scripts/**`, label `ci-change`). Fast-ship: ONE full-diff round.
- **Size target ≤ 450 counted lines** (#287 was 665 plus a 482-line corpus). Over 600 ⇒ stop and report before the PR.

## Mandatory Reading

- P0: this plan (Invariant, Command Table, rows).
- P1 reference: `git show origin/feat/interrogate-b2v2:scripts/review/interrogate/guard-hook.py` (4a62739).
  - Reuse: the payload handling, the Agent/Task branch, the guard-log writer, the crash handler.
  - Rewrite: the lexer, the command check, the deny writer.
- P1: the #287 R1/R2 per-pass comments (issuecomment-7261442695/-7261443079/-7261443550, -7268468172/-7268468650).
- P1: `.github/workflows/ci.yml:150-220` (declared test names). Test names use only letters, digits, spaces and `,.:()/_-`.

## Step-by-Step Tasks

**T1. Lexer.** A hand-written scanner over the raw string with states plain / single-quote / double-quote.
- Check the raw rejects first (C1 "anywhere").
- In plain state, a run of `;&|()<>` is an operator, kept only if it is exactly `&&`, `|` or `;`, and the unquoted expansion characters deny.
- A word is the concatenation of its segments; its value is the quote-removed text. An unterminated quote means `unparseable`.
- Output: a list of simple commands, each a list of values.
- No `shlex`.

**T2. Checker.** Command Table as a Python dict: `{cmd: (options, operand_rule)}`; git subcommands are a nested dict.
- Apply wrappers, then C2.
- Runner file rule: `os.path.realpath`, then containment `p == root or p.startswith(root + os.sep)`, then `os.path.isfile`.
- Deny reasons name `matched` (the token) and the hint line.

**T3. Tests.**
- One `@test` per G1–G37.
- Plus a key-set test: the table keys contain none of `gh curl wget rm cd xargs env sudo pkill killall`, and the git subcommands contain none of `commit add push checkout worktree config remote fetch`.
- Plus the argv-equality property test (Invariant, Verified by) over every ALLOW row.

**T4. Deny writer (C3).** `os.write(1, payload)` once. On `OSError`: write a stderr line and call `os._exit(2)`. The whole `main` sits under `try/except BaseException` and ends in `os._exit(2)` on any escape.

**T5. Validate, PR, review.**
- Fresh worktree from origin/main, branch `feat/interrogate-b2v3`. Never push main.
- PR body: plan path, Invariant + Verified-by lines, "Replaces #286 and #287", "Part 2b of the agent-devops#1456 stack (PR-B2 v3)", the runner-row decision paragraph verbatim, accepted residuals r1–r5 from b2v2 with these changes: r4 kept; r5 extended to "unquoted globs, braces and `~` deny; quote them".
- Label `ci-change`. **CI green before R1.**
- Then `/prp-core:prp-review-agents <PR> --l2-comments`, full-diff, recording r1_start.
- An R1 finding that is an argv mismatch is a missing C1 character or a table entry. Fix it as a row in the one fix commit. Two findings of one family ⇒ `[DELEGATE-ESCALATE]` before the fix.

## PR-C changes this plan creates (PR-C's plan must carry them)

- **P1 amended:** `$OUT` must not be inside any git work tree. The runner checks that `git -C "$OUT" rev-parse --is-inside-work-tree` fails, or else voids. This closes #287 R2 security even though the model no longer commits.
- **P4:** `--add-dir "$S"` stays (Write/Edit into S). The `cd` persistence clause is dropped.
- **P7 (new):** after the child exits, the runner commits S/wt on the model's behalf:
  - `git --git-dir="$S/wt/.git" --work-tree="$S/wt" -c core.hooksPath=/dev/null add -A`, then a commit with a fixed message;
  - the result is recorded in the evidence;
  - a failure is a void reason.

## NOT Building

- The validator (B3 v2), B1 v2, the runner and isolation (PR-C), and the brief text (PR-D). PR-D must teach the hint line and "no cd, absolute paths".

## Acceptance Criteria

- AC1: G1–G37, the key-set test and the argv-equality test each pass.
- AC2: `grep -nE 'shlex|startswith\("--output|commit|"cd"' scripts/review/interrogate/guard-hook.py` shows no deny-list option prefixes, no `commit`/`cd` allow path, and no shlex.
- AC3: CI green at the head before R1 and at the merge head; ≤ 450 counted lines, or a stop + report over 600.

## Assumptions (`--no-interact`)

- The runner rows stay (see the flagged paragraph); นุด may veto.
- `printf` with a format operand cannot write files in bash (no `-v`; `%n` is not supported by bash printf). It stays in the any-operands class.
