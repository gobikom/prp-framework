---
status: complete
runner: bats
mode: fast-track
---

# Plan: #451 — resolv.conf bind test asserts both host shapes, no skip

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

`tests/scripts/sandbox.bats:750` ("#377 /etc/resolv.conf: physical source, logical destination")
starts with `[ -L /etc/resolv.conf ] || skip`. Hosted `ubuntu-24.04` runners vary (symlink on some
machines, regular file on others), and `ci.yml` (~line 310, `n["skipped"] == 0`) fails the bats job
on any skip, so CI is red at random (run 51504005768, 51506600385; PR #450 blocked). Replace the
host-dependent test with two deterministic tests that build each `/etc/resolv.conf` shape inside an
outer real `bwrap` and assert what `sandbox.sh` binds for that shape. Tests only.

## User Story

As a release author, I want the bats job to be deterministic on every hosted runner, so that the
zero-skip rule stays and a release PR is not red for a host-shape reason.

## Problem / Solution

- Problem: the only test for the resolv.conf bind depends on the host shape and skips on one shape.
- Solution: fake both host shapes per test, independent of the real host; no `skip` anywhere.

## Code under test (cited)

- `scripts/review/sandbox.sh:73-77` — `for p in /etc/resolv.conf /etc/nsswitch.conf /etc/hosts /etc/ssl; do if [[ -e "$p" ]]; then _bind --ro-bind "$p" "$p" || exit 1; fi; done` (comment line 74: "src is physical ... dst stays logical").
- `scripts/review/bind-guard.sh` `_bind` → `_src`: source = `realpath -e -- "$raw"`; dst = the given logical path.
- So: **symlink host** → `--ro-bind <realpath target> /etc/resolv.conf`; **regular-file host** → `--ro-bind /etc/resolv.conf /etc/resolv.conf` (bound as itself); missing → not bound.
- The paths are literals in `sandbox.sh`; there is no injectable fake `/etc` root (grep `resolv` in `scripts/`: only `sandbox.sh:74-75`). Approach (b) therefore needs a mount namespace, not a script flag.

## Invariant

Invariant: the bats job keeps the zero-skip rule; the resolv.conf behavior is asserted on BOTH host shapes (symlink and regular file) with no skip.

Verified by: (1) `grep -n 'skip' tests/scripts/sandbox.bats` shows no `skip` in the two new tests and `git diff origin/main -- .github/` is empty; (2) `bats tests/scripts/sandbox.bats` passes with 0 skipped locally (host = symlink) AND both new tests run on CI regardless of runner shape (their shape is built, not read from the host); (3) each test first asserts, inside the fake host, that the shape it built is the one it claims (`[ -L ]` / `[ -f ] && [ ! -L ]`), so a broken fixture fails instead of passing vacuously; (4) mutation: changing `_bind --ro-bind "$p" "$p"` to bind the logical path for symlinks, or dropping `/etc/resolv.conf` from the loop, turns the corresponding test red.

### Invariant coverage table

| Arm | Expected | Test | Mutation that turns it red |
|---|---|---|---|
| symlink host (relative `..` target, like the real `../run/systemd/resolve/stub-resolv.conf`) | src = physical target `$P/run/stub-resolv.conf`, dst = `/etc/resolv.conf`, all binds safe | T1 | bind `"$p"` without `_src` resolution / remove resolv.conf from loop |
| regular-file host | src = `/etc/resolv.conf` (its own realpath in that host), dst = `/etc/resolv.conf` | T2 | remove resolv.conf from loop / skip binding regular files |
| fixture built the wrong shape | test fails | T1/T2 shape pre-check | `--symlink` ↔ `--ro-bind` swap in the fixture |

## Design Alternatives

Boundary cases (task table):

| # | Boundary case |
|---|---|
| BC1 | host shape symlink → physical source, logical destination |
| BC2 | host shape regular file → bound as itself |
| BC3 | runner where the real `/etc/resolv.conf` is a symlink — both BC1 and BC2 still asserted |
| BC4 | runner where the real `/etc/resolv.conf` is a regular file — both BC1 and BC2 still asserted |
| BC5 | fixture fails to build the shape → red, never green/skip |

### D1: per-shape branch on the real host (approach a)
Invariant: (as above)
| Boundary case | Handled how | Test |
|---|---|---|
| BC1 | `if [ -L ]` branch | T-real |
| BC2 | `else` branch | T-real |
| BC3 | only BC1 arm runs | — |
| BC4 | only BC2 arm runs | — |
| BC5 | n/a | — |
Est. changed lines: ~8 · Files: tests/scripts/sandbox.bats
Covers all boundary cases: no (missing: BC3, BC4 — each runner exercises only ONE arm; the other is never asserted on that run)
Channels trusted: host `/etc/resolv.conf` shape

### D2: build both shapes in an outer real bwrap (approach b)
Invariant: (as above)
| Boundary case | Handled how | Test |
|---|---|---|
| BC1 | outer `bwrap --dev-bind / / --tmpfs /etc --ro-bind /etc/ld.so.cache /etc/ld.so.cache --symlink ..$P/run/stub-resolv.conf /etc/resolv.conf` runs sandbox.sh under the stub bwrap | T1 |
| BC2 | same, with `--ro-bind $P/regular.conf /etc/resolv.conf` | T2 |
| BC3/BC4 | the shape is built, the host's own `/etc/resolv.conf` is hidden by the tmpfs | T1+T2 |
| BC5 | shape pre-check inside the namespace; outer bwrap failure → non-zero status | T1+T2 |
Est. changed lines: ~35 · Files: tests/scripts/sandbox.bats
Covers all boundary cases: yes
Channels trusted: none from the host shape (needs real `bwrap` + unprivileged userns, which CI already provides: `ci.yml:53-60`, and other sandbox.bats tests already require)

SELECTED: D2 — rule step 1 decided
REJECTED: D1 — rule 1: on any single runner only one arm is asserted (BC3/BC4 uncovered)

## Metadata

Type: BUG_FIX (test flake) · Complexity: LOW · Systems: tests/scripts/sandbox.bats · Tasks: 3
Runner: bats · Test: `bats tests/scripts/sandbox.bats` · Lint/Type/Build: N/A (shell tests)
Tier: normal — tests only, no gate/CI file touched (machine tier decides)

## Files to Change

- UPDATE `tests/scripts/sandbox.bats` — replace the test at line 750-757 with a helper `_resolv_host <symlink|regular>` plus two tests (Insert At: same position, after "#377 B14").
- CREATE this plan file.

## Integration Points

Reuses `_b0` (line 536), `_run0` argv stub semantics, `_src_for` (553), `_assert_binds_safe` (561). The outer bwrap wraps `env PATH="$TEST_TMPDIR/stub0:$HOST/pathbin:$PATH" "$SANDBOX" ...` exactly like `_run0`, so the inner `bwrap` is still the stub that writes `$BWRAP_ARGV`.

## NOT Building

- No change to `sandbox.sh`, `bind-guard.sh`, `ci.yml` or any skip allow-list.
- No `/etc/nsswitch.conf`, `/etc/hosts`, `/etc/ssl` shape tests (not part of #451).

## Tasks

1. UPDATE sandbox.bats: add `_resolv_host <shape>`: `_b0`; create `$P/run/stub-resolv.conf` and `$P/regular.conf`; mount args per shape; run `run bwrap --dev-bind / / --tmpfs /etc --ro-bind /etc/ld.so.cache /etc/ld.so.cache <shape args> -- bash -c '<shape check> && realpath -e /etc/resolv.conf > "$1" && exec env PATH=... "$SANDBOX" --harness claude-code --bundle ... -- claude'`. GOTCHA: `--tmpfs /etc` hides `ld.so.cache`; re-bind it (bwrap sources resolve in the original root). GOTCHA: the regular-file source `/etc/resolv.conf` is physical only inside the namespace, so `_assert_binds_safe` (host realpath) is used only in T1; T2 checks physicality with the in-namespace `realpath -e` capture.
2. T1 "#377 /etc/resolv.conf on a symlink host: physical source, logical destination (#451)": status 0, `_assert_binds_safe`, `_src_for /etc/resolv.conf` = `$P/run/stub-resolv.conf`, in-ns realpath capture equals it.
3. T2 "#377 /etc/resolv.conf on a regular-file host: bound as itself (#451)": status 0, `_src_for /etc/resolv.conf` = `/etc/resolv.conf`, in-ns realpath capture = `/etc/resolv.conf`.
VALIDATE: `bats tests/scripts/sandbox.bats`; `bats -f 'resolv' tests/scripts/sandbox.bats`; `python3 scripts/ci/verify-bats-name-reconciliation.py`; `scripts/scan-dead-asserts.sh tests/scripts/sandbox.bats`; `bats tests/scripts/scan-dead-asserts.bats tests/scripts/harness-hops.bats tests/scripts/bind-guard.bats`.

## Testing Strategy

Edge cases: relative symlink target with `..` (real-host form); fixture shape mismatch; mutation check by temporarily editing a scratch copy of sandbox.sh (not committed).

## Docs Impact

N/A — test-only change; no user-facing behaviour, no docs page describes this test.

## Gate Compliance

Gate Compliance: N/A — checked: no `packages/web` pages, no `/api` routes, no schema/entities, no flags/billing, no `.github/**`, no product script change; one bats file only.

## Validation Commands

1. Static: `bash -n` not applicable to bats; `scripts/scan-dead-asserts.sh tests/scripts/sandbox.bats` (advisory).
2. Unit: `bats -f resolv tests/scripts/sandbox.bats`
3. Full suite (touched file): `bats tests/scripts/sandbox.bats`
4. Database: N/A
5. Browser: N/A
6. Manual: CI bats job at the PR head reports 0 skipped.

## Acceptance Criteria

- No `skip` in the resolv.conf tests; both shapes asserted on every runner.
- `ci.yml` unchanged; sandbox.bats passes in full locally with 0 skipped; CI green at head.

## Threat model / Out of scope

Inputs: only test fixtures under `$TEST_TMPDIR`. Out of scope: hosts without unprivileged user namespaces or without `bwrap` (CI installs both; other sandbox.bats tests already need them — there the test fails, it never skips).

## Baseline

`bats tests/scripts/sandbox.bats` on origin/main dfb3318 (goko, symlink host): 70/70 ok, 0 skipped (the old test ran because goko is a symlink host). After the change: 71/71 ok, 0 skipped. Mutations (scratch edits of sandbox.sh, reverted, `git diff -- scripts/` empty): drop resolv.conf from the loop → T1+T2 red; bind the logical path for a symlink → T1 red; fixture builds a regular file for T1 → T1 red. Callers: `_src_for`/`_assert_binds_safe`/`_b0` used only in sandbox.bats (`grep -rn '_src_for\|_assert_binds_safe' tests/` → sandbox.bats only).

## Adversary pass (plan)

- Outer bwrap could fail on a runner → status ≠ 0 → red (not skip); acceptable, matches existing real-bwrap tests.
- `/etc/ld.so.cache` missing on host → `--ro-bind` fails → red; Ubuntu runners ship it. Amend: use `--ro-bind-try` is NOT used, to keep failure loud.
- `bash` inside needs `/etc/passwd`? No (verified by prototype: sandbox.sh ran rc=0 in both shapes).
- Vacuous pass if the fixture binds the wrong shape → shape pre-check inside the namespace (BC5).
- `/run/systemd/resolve` on the host is still bound by sandbox.sh — unrelated to the asserted source; fine.

## Confidence Score

9/10 (P:2 G:2 I:2 V:2 T:1) — prototype confirmed both shapes produce the expected argv.
