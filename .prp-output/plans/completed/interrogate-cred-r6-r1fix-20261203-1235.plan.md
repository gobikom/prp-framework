---
status: complete
runner: bats
issues: gobikom/agent-devops#1463
pr: gobikom/prp-framework#317 (R1 fix delta; R1 run 20261203T053119Z-04ae9360, head eb4592e)
---

# Plan: PR #317 R1 fix — scan hits are deleted, fail-closed arms tested, docs stop overclaiming

> Plans are written by psak. Run `/prp-core:prp-implement <this plan>`.
> Fast-ship (นุด 2026-12-02): cap 2. **R2: FULL-DIFF** (the batch has hunks beyond the cited Medium, so a delta round is not allowed at gate tier). R2 is the last round; never R3.

## Summary

R1 had 0 Critical and 0 Important. Policy says a Medium is fixed in the PR, so this delta takes:

- **SFH-M1 / SEC-L2 (Medium):** when `drop_cred` finds a whole copy under `$OUT`, it voids the run but leaves the copy on disk for the token's lifetime. Fix: delete each matched file and verify it is gone. The void stays either way.
- **pr-test-analyzer (conditional pass):**
  - TEST-H1: prove the scan void happens before P7.
  - TEST-M1: test the fail-closed arms (unreadable candidate, incomplete find).
  - TEST-M2: the signal path asserts the copy is gone.
- **COMMENT-M1:** CHANGELOG "removed on every exit path" overclaims (SIGKILL).
- **Cheap Lows:**
  - SFH-L1: an empty reason in the derive void.
  - SEC-L1: Invariant wording.
  - Comment wording: "reaped" → "exited", r6′ partial copies, Host steps chmod.
  - SFH-L4: a P7B mountpoint comment.

Left as Suggestions, with no issue: SFH-L2 scan diagnostics, SFH-L5 launcher rc, the TEST lows, docs-impact lows, comment F1–F4 labels, R22 name, 6-digit wording.

Metadata:
- Runner: bats
- Type Check: `bash -n scripts/review/interrogate/run.sh`
- Test: `nice -n 19 bats tests/scripts/interrogate-run.bats` and `nice -n 19 bats -r tests/scripts`
- Tier: gate. This is a security/filesystem scanner in `scripts/**`.

## Invariant

Invariant: the claude credential that enters any sandbox holds only the access token and exists only while claude's own sandbox runs. chela's and P7's profiles have no path to it. Before P7, the copy is removed and verified removed. Every whole copy found under the out dir is deleted and verified deleted, and the run is voided. An unreadable candidate or an incomplete scan also voids the run. Residual r6′:
- a SIGKILL of run.sh;
- a partial or re-encoded copy;
- a copy a claude tool republishes into the shared `$GD` while claude runs.

Verified by: R28b/R28c (whole and oddname copies are deleted, the run voids, and the void lands before P7); R28u (an unreadable copy is made readable, matched, deleted, and voids); R28d (an incomplete scan voids); R28 (an rm failure voids and names the path); C2b-S1 (SIGTERM leaves no `guard/cred`); the decoy subcase (no hit → done, decoy kept).

## Design Alternatives

### Boundary cases

| # | Case | Expected |
|---|------|----------|
| B1 | whole copy in scratch (`$S/stash.bin`) | deleted, gone, void, before P7 (no `p7.log`, no `evidence.json`) |
| B2 | whole copy under a name with a backslash and a newline | deleted, gone, void; path printed `%q`-escaped on one line |
| B3 | same-size decoy | kept, run done |
| B4 | whole copy at mode 000 | host `chmod u+r` (no symlink: `find -type f`), re-hash, match → deleted, void |
| B5 | candidate still unreadable after chmod | void, path printed, left in place (cannot prove it is a copy) |
| B6 | a dir locked mode 000 under `$S`, so `find` rc ≠ 0 | void ("scan incomplete") |
| B7 | hard link of the copy | each linked name is a separate find hit, and each is deleted |
| B8 | rm of the matched file fails | void, and `credential copy not removed: <path>` on stderr |
| B9 | no candidate | `return 0`, done |
| B10 | SIGTERM during the run | `exit_once` → cleanup → `drop_cred`; no `guard/cred` afterwards |

### D1 — delete inside the scan loop (SELECTED)

On a hash match: `rm -f -- "$f"`, then `[ -e "$f" ] || [ -L "$f" ]` decides whether it was removed or not removed. Both cases print the path. An unreadable candidate gets one `chmod u+r` and a re-hash; if it is still unreadable it stays a hit. Every sandbox has exited by then, so nothing can swap the path between hash and rm.
- Covers B1–B10: yes.
- Trusted channels: the same single find stream that already exists.
- Size: about 12 lines.

### D2 — two-pass: collect a NUL list of hits, delete, then re-scan (REJECTED)

This also covers every case, but it adds a temp list (a host write into a dir a sandbox could write, or an array whose bash 3.2 handling has to be watched) plus a second full find. That means more lines and one more channel for no added coverage: the per-file `[ -e ]` check already verifies removal.

### D3 — quarantine-move hits into a 0700 host dir and shred later (REJECTED)

This keeps the token on disk longer, needs a new dir and cleanup step, and is a new host-write path. It does not improve the invariant (the copy must be gone).

SELECTED: D1. It covers every case with the fewest trusted channels and the fewest lines.

## Tasks

### T1 — `scripts/review/interrogate/run.sh` `drop_cred` scan (SFH-M1)

Replace the loop body (currently lines ~108–118) with:

```bash
  local f h hit=0 st=""
  while IFS= read -r -d '' f; do
    case $f in find-rc=*) st=$f; continue;; esac
    if ! h=$(sha256sum < "$f" 2>/dev/null); then
      # same-uid code may have chmod-ed a copy to 000; -type f never follows a symlink
      chmod u+r -- "$f" 2>/dev/null
      h=$(sha256sum < "$f" 2>/dev/null) || { hit=1; printf 'interrogate: drop_cred: unreadable candidate: %q\n' "$f" >&2; continue; }
    fi
    [ "${h%% *}" = "$CRED_SUM" ] || continue
    hit=1; rm -f -- "$f" 2>/dev/null
    if [ -e "$f" ] || [ -L "$f" ]; then printf 'interrogate: credential copy not removed: %q\n' "$f" >&2
    else printf 'interrogate: drop_cred: credential copy deleted: %q\n' "$f" >&2; fi
  done < <(...unchanged...)
```

Keep the final generic line `credential copy found outside the credential dir (or scan incomplete)` and `CRED_LEFT=1` on any hit. Update the comment above it to say that matched copies are deleted and the run still voids. Only paths are printed, never contents. `printf %q` works in bash 3.2.

### T2 — run.sh small fixes

- cred-derive void (about line 203): `rc=$?` first; `reason=$(head …)`; if it is empty, use `exit status $rc`.
- Comment before the `drop_cred || final` line: "reaped" → "exited".
- P7B comment: `--tmpfs $GD/cred` makes bwrap recreate an empty `$OUT/guard/cred` mountpoint on the host; cleanup removes it.
- Header Host steps: "…and deletes only with rm -rf (rm -f for a scan hit) and restores permissions only with chmod u+…, after every sandbox exited".
- Header r6′:
  - "chela's and P7's profiles have no path to $GD/cred; a copy a claude tool republishes into the shared $GD while claude runs is r6′".
  - Add "a partial or re-encoded copy is not detected".
  - "a whole copy found elsewhere under $OUT is deleted and voids the run".

### T3 — fixture `tests/scripts/fixtures/interrogate/claude`

- Add `unreadable)`: `cp` whole copy to `$S/stash.bin` then `chmod 000 "$S/stash.bin"`.
- Add `lockeddir)`: `mkdir -m 000 "$S/locked"`.
- Update the doc line 5 list.

### T4 — `tests/scripts/interrogate-run.bats`

- **R28b:** also assert `[ ! -e "$S/stash.bin" ]`, `[ ! -e "$OUT/p7.log" ]`, `[ ! -e "$OUT/evidence.json" ]`, and stderr contains `credential copy deleted`. The decoy subcase asserts `[ -e "$O/scratch/stash.bin" ]` (the decoy is kept).
- **R28c:** assert no `*.bin` is left in `$S` other than none (`[ -z "$(find "$S" -maxdepth 1 -name 'a*c.bin')" ]`), plus the no-P7 asserts.
- **R28:** add the no-P7 asserts.
- **New R28u:** `STUB_CREDCOPY=unreadable` → final void, `$S/stash.bin` gone, stderr `credential copy deleted`.
- **New R28d:** `STUB_CREDCOPY=lockeddir` → final void, stderr `scan incomplete`. Afterwards run `chmod u+rwx "$S/locked"` so bats can clean the tmpdir.
- **C2b-S1:** add `[ ! -e "$OUT/guard/cred" ]`.
- If `p7.log` is created before P7 by something else, check first (`grep -n p7.log run.sh`) and use the earliest P7-only artifact instead.

### T5 — CHANGELOG.md (Security entry, line ~46)

- Replace "The copy is removed on every exit path" with "The copy is removed on every exit path except a SIGKILL of the runner".
- Add: "A whole copy found elsewhere under the out dir is deleted and voids the run; an unreadable candidate or an incomplete scan also voids."
- Add: "claude and its tools can still read the access token while claude runs (residual r6′)."
- Replace "chela's sandbox never sees it" wording with "chela's profile has no path to the copy".

### T6 — PR body (`~/.task-state/psak/tmp/r6-pr-body.md`)

- Change the Invariant line to match this plan.
- Add Verified-by rows R28u, R28d and C2b-S1, and the delete asserts.
- Update the test counts.

## Validation Commands

```bash
bash -n scripts/review/interrogate/run.sh
nice -n 19 bats tests/scripts/interrogate-run.bats
nice -n 19 bats -r tests/scripts
```

## Acceptance Criteria

- [x] B1–B10 behave as in the table (bats rows above).
- [x] No output line contains credential content; paths only.
- [x] bash 3.2 constructs only in the new code (`printf %q`, `read -d ''` were already used).
- [x] Full `tests/scripts` green (658/658). CI at the pushed head: checked after push.
- [ ] R2 FULL-DIFF run with `/prp-core:prp-review-agents 317 --l2-comments`.

## NOT building

- r7 tool isolation (PR-B, agent-devops#1467).
- Scan diagnostics log (SFH-L2) and launcher rc (SFH-L5): left as Suggestions.
- Detecting partial or re-encoded copies: residual r6′.
