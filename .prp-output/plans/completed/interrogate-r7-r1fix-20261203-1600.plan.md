---
status: complete
pr: gobikom/prp-framework#319
issue: gobikom/agent-devops#1467
parent-plan: .prp-output/plans/completed/interrogate-r7-pidns-b8walk-20261203-1410.plan.md
round: R1 fix (one commit), then R2 delta (cap 2)
---

# Plan: interrogate r7 — R1 fix for the B8 walk guard (PR #319)

## Summary

R1 found two Important findings with the same invariant. HIGH-1 (security-reviewer): `walk()` resolves `..` the way the kernel does, but claude's file tools open the lexical form (`path.resolve`, so `X/..` is dropped). `Read /dev/log/../fd/0` is therefore allowed while `/dev/fd/0` is denied. HIGH-2 (silent-failure-hunter): a Read/Write/Edit payload with no usable path key, or a Glob `pattern`/`path` that is not a string, is silently dropped and allowed. This plan fixes both in `guard-hook.py`. It also fixes the in-scope Mediums: a bad `cwd`, scan `islink`/`lstat` errors, and hook exit statuses outside {0, 2}.

## Metadata

| Field | Value |
|---|---|
| Runner | bash / python3 (stdlib only) |
| Test | `nice -n 19 bats tests/scripts/interrogate-guard.bats` |
| Lint | `python3 -I -m py_compile scripts/review/interrogate/guard-hook.py && bash -n scripts/review/interrogate/run.sh` |
| Type Check | N/A (python stdlib script, no type checker in repo) |
| Build | N/A |
| Tier | gate — scripts/** security guard (machine tier decides) |
| Mode | full, Design-first (security + parser) |

## Invariant

**Invariant: namespace-independent verdict.** The guard's verdict for a file-tool path equals the verdict for the path the tool actually opens, under both the kernel reading (raw walk, `l/..` = the parent of l's target) and the lexical reading (`normpath`, then kernel resolve). A payload shape the guard does not recognise is never allowed.

**Verified by:** new bats rows G-B8-15..19 (below). Each one fails on head 1ce62e8 and passes after the fix: the planted lexical-escape link pair, the host `/dev/log/../fd/0` row (when `/dev/log` is a link), and the malformed-shape and bad-cwd rows. The existing G-B8-1..14 stay green, so the kernel reading is still enforced.

## Boundary cases

| # | Input (fake data only) | Kernel reading | Lexical reading | Expected |
|---|---|---|---|---|
| BC16 | `Read $S/m/../fd/0`, with `$S/m -> $S/t/u` and `$S/fd -> /proc/self/fd` | `$S/t/fd/0` (missing) → allow today | `$S/fd/0` → /proc | **deny** |
| BC17 | `Read $S/a/../l2/x.json`, with `$S/a -> $S/t/u` and `$S/l2 -> $H/.claude` | `$S/t/l2/x.json` (missing) | `$S/l2/x.json` → $H/.claude | **deny** |
| BC18 | `Grep path=$S/m/../fd` and `Glob path=$S/m/.. pattern=fd/*` | missing | /proc | **deny** |
| BC19 | host `/dev/log/../fd/0` (only when `/dev/log` is a symlink) | `/run/systemd/journal/fd/0` (missing) | `/dev/fd/0` → /proc | **deny** |
| BC20 | `Read {}`; `Write {"filePath": "/x"}`; `Edit {"file_path": ""}`; `Read {"file_path": 5}`; `Read {"file_path": ["a"]}` | — | — | **deny** (malformed payload) |
| BC21 | `Glob {}`; `Glob {"pattern": 5}`; `Glob {"pattern": "*", "path": []}`; `Grep {"pattern": "x", "path": 5}` | — | — | **deny** |
| BC22 | `Glob {"pattern": "*.md"}` at a clean cwd; `Grep {"pattern": "x"}` at a clean cwd | — | — | allow (the explicit no-path cases) |
| BC23 | relative `file_path=x` with `cwd` missing, `"rel"` or `5`; Grep with no path and `cwd` missing | — | — | **deny** (malformed payload: cwd) |
| BC24 | absolute `file_path=$R/x` with `cwd` missing | — | — | allow (no relative base needed) |
| BC25 | `$R/usr -> /usr/share`, `Read $R/usr/../share` (existing G-B8-10 row) | `/usr/share` | `$R/share` (missing) | allow, unchanged |
| BC26 | hook command when python3 exits 1/127, or is killed | — | — | hook exits 2 |

## Design alternatives (HIGH-1)

- **D1: walk both readings.** For every file-tool path, Grep/Glob search root and Glob anchor+prefix, run the existing check on `full(p)` (the kernel reading) and on `normpath(full(p))` (the lexical reading). Deny if either one denies. Cost: one extra lstat walk, plus one scan only when the two forms differ (deduped).
  - Covers BC16–BC19 and BC25 (both readings allow there).
  - Keeps legitimate `..` paths such as `Read ../sibling/f`.
- **D2: deny any `..` segment** in a file-tool path or Glob prefix.
  - Closes BC16–BC19 with three lines.
  - Breaks legitimate relative reads (`../README.md` from a subdirectory cwd), which review agents do use. It also changes G-B8-10 (`$R/usr/../share`) from allow to deny.
- **D3: deny `..` only after a symlink component.** During the walk, deny when `..` follows a component that was a symlink.
  - Narrower than D2, and needs walk state.
  - Still denies the benign BC25 shape.
  - Its reasoning ("is the lexical form safe?") is indirect, whereas D1 checks the lexical form itself.

**SELECTED: D1.** It checks the verdict for exactly the two paths the tool can open, so the invariant holds by construction, and it keeps legitimate `..` reads.
**REJECTED: D2.** It changes allowed behaviour (BC25, `../` reads) for no extra safety over D1.
**REJECTED: D3.** It needs more state, still has false denies, and verifies the invariant only indirectly.

## Other fixes (in scope)

1. **HIGH-2, payload shape.** In `file_tool`:
   - Any key of `FILE_KEYS` that is present but not a non-empty `str` denies with `malformed payload: <key>`.
   - For Read/Write/Edit, no usable path denies with `malformed payload: no file path`.
   - For Glob, a `pattern` that is missing or not a non-empty `str` denies with `malformed payload: pattern`. The `path` key is already covered by FILE_KEYS.
   - Grep with no path and Glob with no `path` stay allowed (they use cwd), which is BC22.
2. **cwd (Medium).** `base` becomes None when `cwd` is not an absolute `str`. `full(p)` raises B8 `malformed payload: cwd` when `base` is None and `expanduser(p)` is relative. Grep with no path, or Glob with no `path`, under a None base denies the same way (BC23). Absolute paths still work (BC24).
3. **scan islink (Medium).** Replace `os.path.islink(p)` with `os.lstat(p)` + `stat.S_ISLNK`. An `OSError` raises B8 `search tree cannot be scanned (<type>)`.
4. **scan lstat(real) (Low).** Wrap it the same way.
5. **Hook exit status (Medium).** In `run.sh`, the PreToolUse hook command becomes `python3 -I <guard> || exit 2`. Any guard status other than 0 (1, 127, or a signal-killed python) then reaches claude as 2, the blocking deny. `tool-ns.sh` stays unchanged, because Bash tool commands need their real exit statuses (grep's 1 versus 2).
6. **Swallowed log failure (Low).** The `except BaseException: pass` around the internal-error record becomes `warn("internal-error record not logged")`.

## NOT building

- **Recursing into scan link targets (Medium, one link deep).** Repos carry legitimate links that leave the search root, such as `.prp -> prp-framework` (32 tracked links in prp-framework, per the parent plan's sample). Denying them, or rescanning whole target trees, would break normal Grep. claude's Grep is ripgrep, which does not follow links by default. A Read of any name found that way is still walked by B8. This is recorded as a stated residual in the guard docstring.
- **A probe of the hook allow/deny round trip in run.sh.** The `|| exit 2` mapping removes the fail-open status class, and a new probe would add a claude-in-sandbox dependency.

## Files to change

| File | Action | Insert at |
|---|---|---|
| `scripts/review/interrogate/guard-hook.py` | UPDATE | `file_tool` (424-456): base/full/shape checks, D1 loop; `scan` (358-383): lstat guards; `__main__` (610-611): warn; module docstring: D1 + the one-link residual |
| `scripts/review/interrogate/run.sh` | UPDATE | line 264 hook command string: append `" \|\| exit 2"` |
| `tests/scripts/interrogate-guard.bats` | UPDATE | after G-B8-14: helper `fr` (raw JSON) + rows G-B8-15..19 |

## Tasks

1. **RED.** Add `fr() { run --separate-stderr env HOME="$H" bash -c 'printf %s "$1" | python3 -I "$2"' _ "$1" "$G8"; }` and the rows below. Run them on the unchanged guard and confirm 15/16/17 fail.
   - G-B8-15: BC16, BC17 and BC18 (planted links, Read/Grep/Glob).
   - G-B8-16: BC19, the host `/dev/log/../fd/0`. It skips unless `[ -L /dev/log ]`; `/dev/ptmx` gets the same row when it is a link.
   - G-B8-17: BC20 and BC21, malformed shapes via `fr`, each with status 2 and a `malformed payload` stderr.
   - G-B8-18: BC22, BC23 and BC24 (cwd and no-path cases).
   - G-B8-19: BC26. `tool-ns.sh`-free: `bash -c "python3 -I /nonexistent.py || exit 2"` gives status 2, and run.sh's settings builder contains `|| exit 2`.
2. **GREEN, guard-hook.py.**
   - Apply fixes 1–4 and 6.
   - Apply the D1 loop: `for f in dict.fromkeys((full(p), os.path.normpath(full(p)))):` then scan or walk.
   - Update the docstring.
3. **GREEN, run.sh.** Apply fix 5.
4. **Validate.**
   - Lint, then the full bats file under `nice -n 19`, then `bash tests/run-all.sh`-equivalent CI targets if they are cheap.
   - Log to `~/.task-state/psak/tmp/r319-r1fix-bats.log`.
5. Commit once (`fix(interrogate): verdict holds for lexical and kernel readings; malformed payloads deny (R1 #319)`), with the Invariant and Verified-by lines in the body. Then push to `HEAD:refs/heads/fix/interrogate-r7-1467`.

## Validation commands

```bash
cd ~/.task-state/psak/tmp/wt-prp-r7
python3 -I -m py_compile scripts/review/interrogate/guard-hook.py && bash -n scripts/review/interrogate/run.sh
nice -n 19 bats tests/scripts/interrogate-guard.bats > ~/.task-state/psak/tmp/r319-r1fix-bats.log 2>&1; tail -5 ~/.task-state/psak/tmp/r319-r1fix-bats.log
git diff --stat origin/main...HEAD   # PR total stays under 800 changed lines
```

## Acceptance criteria

- [ ] BC16–BC26 behave as the table says (bats G-B8-15..19 green; 15/16/17 shown red on 1ce62e8 first).
- [ ] G-B8-1..14 and all other rows in the file still pass.
- [ ] The delta is at most about 250 lines, and the PR stays under 800.
- [ ] Tests use only fake JSON, and no credential value is printed.

## Confidence

8/10. The D1 change is a few lines inside an existing loop. The main risk is a false deny from the new shape checks on a payload claude really sends (for example `path: ""`). Mitigation: claude's Grep and Glob schemas say to omit `path`, not send it empty, and a false deny fails closed, which is visible in the guard log.
