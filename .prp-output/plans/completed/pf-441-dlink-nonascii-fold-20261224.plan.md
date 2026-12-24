---
status: in-progress
runner: bats
mode: fast-track
---

# Plan: dlink fails closed on non-ASCII case variants of a tracked reviews symlink (#441)

> Plans are written by the orchestrator (psak) and peer-reviewed before implementation; implementers run `/prp-core:prp-implement <plan>`, not `prp-run-all`.

## Summary

`dlink` (9 byte-identical copies in `prompts/review-agents.md`, generated into 6 adapters) decides whether
`.prp-output` / `.prp-output/reviews` is a symlink committed by the reviewed PR. It asks git with the
`:(icase)$p` pathspec and compares with awk `tolower`; both fold ASCII only. On APFS (case-insensitive,
Unicode folding) or HFS+ (also ignores code points such as U+200C), a committed symlink named
`.prp-output/reviewſ` (U+017F) or `.prp-out<U+200C>put` is the same directory entry on disk but is not
matched, so dlink says "untracked" and the review scratch is written through the PR's link.

Fix: list the whole index with `git -c core.quotepath=on ls-files -s` (so every non-ASCII byte arrives as an
octal escape inside a quoted path), and have awk treat a 120000 entry as a match when it has the same
number of components as `$p` and each component is either ASCII-case-equal to `$p`'s, or contains an
escape (a non-ASCII / special byte) and its ASCII remainder is an in-order subsequence of `$p`'s component.
The second arm fails closed and reports `folded`, which dlink turns into "treated as tracked" with a WARNING.

## User Story

As an operator running `prp-review-agents` on a macOS checkout of an untrusted PR,
I want dlink to refuse a committed reviews symlink whatever Unicode spelling it uses,
so that review scratch is never written outside the worktree through a PR-controlled link.

## Problem / Solution

- Problem: dlink's tracked-symlink test is ASCII-only, the filesystem's is not → fail-open on non-ASCII variants.
- Solution: fail closed on any same-depth tracked symlink whose name carries a non-ASCII byte and could
  spell the component; no Unicode tables.

## Invariant

Invariant: a path that the filesystem would resolve to a tracked reviews symlink is never classified
untracked, including non-ASCII case variants on case-insensitive filesystems; behaviour for genuinely
untracked worktree links is unchanged.

Verified by: new bats E6m-E6t in `tests/commands/l2-comments.bats` (red at be2107c's dlink for E6m, E6n,
E6o, E6r, E6s; green before and after for E6p and E6t; E6r-E6t added after review round 1), existing E6-E6l unchanged (E6h stub re-keyed, see Task 3), E6j
byte-identity, and the 6-adapter matrix (`tests/commands/l2-adapters-matrix.bats`).

### Invariant coverage table

| Arm | Expected | Test | Mutation that turns it red |
|-----|----------|------|----------------------------|
| ASCII case variant tracked | refused (tracked) | E6d, E6i | drop `tolower` |
| non-ASCII variant of component 2 (`reviewſ`) | refused (folded) + WARNING | E6m | drop the escape arm |
| non-ASCII ignorable in component 1 (`.prp-out‌put`) | refused (folded) | E6n (depth 1), E6r (depth 2: `.prp-out‌put/reviews`; E6r alone catches the mutation) | compare only last component |
| user `core.quotepath=false` | still refused | E6o | drop `-c core.quotepath=on` |
| unrelated ASCII / other-depth / non-subsequence non-ASCII symlinks | followed as before | E6p | match any escaped name regardless of depth/subsequence |
| `folded` verdict wording | WARNING names `$p` | E6m | change case arm |
| git fails on 2nd component | tracked + names it | E6h (counter stub) | swallow git failure |
| awk no verdict / odd verdict | tracked | E6k, E6l | accept any verdict |

## Design Alternatives

Boundary cases (from the Invariant):

| # | Boundary case |
|---|---------------|
| B1 | tracked symlink equal to `$p` in ASCII any case (`.PRP-OUTPUT`, `.prp-output/REVIEWS`) → tracked |
| B2 | tracked symlink, component 2 non-ASCII case variant (`.prp-output/reviewſ`, U+017F) → tracked |
| B3 | tracked symlink, component 1 carries an HFS+ ignorable (`.prp-out<U+200C>put`) → tracked |
| B4 | user sets `core.quotepath=false` → B2/B3 still tracked |
| B5 | untracked worktree link, index holds only unrelated symlinks (ASCII other name, other depth, non-ASCII name that cannot spell the component e.g. `.prp-output/résumé`) → untracked, followed as before |
| B6 | git or awk failure → tracked (unchanged) |
| B7 | all 9 copies byte-identical across 7 files |

### D1: fail closed on non-ASCII (quoted index listing + awk component rule)
Invariant: (as above)
| Boundary case | Handled how | Test |
|---|---|---|
| B1 | per-component `tolower` equality | E6d, E6i |
| B2 | escape arm, remainder `review` ⊆ `reviews` | E6m |
| B3 | escape arm on component 1, remainder `.prp-output` | E6n |
| B4 | `-c core.quotepath=on` forces escapes | E6o |
| B5 | depth and subsequence filters | E6p |
| B6 | existing error arms kept | E6e, E6h, E6k, E6l |
| B7 | generator + E6j | E6j |
Est. changed lines: ~9 prompt lines (×7 files generated) + ~70 test lines + changelog fragment · Files: prompts/review-agents.md, 6 adapters (generated), tests/commands/l2-comments.bats, changelog.d/441.md
Covers all boundary cases: yes
Channels trusted: git index (read through git itself), local awk

### D2: Unicode case folding (perl `fc` + NFD + ignorable strip) and compare to `$p`
Invariant: (as above)
| Boundary case | Handled how | Test |
|---|---|---|
| B1 | fc | E6d |
| B2 | fc(ſ)=s | E6m |
| B3 | needs Apple's HFS+ ignorable list re-implemented | E6n |
| B4 | -z listing | E6o |
| B5 | exact compare | E6p |
| B6 | perl failure must be mapped to tracked: new failure arm | new |
| B7 | generator | E6j |
Est. changed lines: ~12 prompt lines + new perl dependency in a reviewed-tree probe · Files: same + perl
Covers all boundary cases: no (missing: B3 is only covered for the code points we list; APFS/HFS+ fold with Apple's own tables, which differ from the perl Unicode version → a missing entry fails OPEN)
Channels trusted: git index, perl + its Unicode tables

(Also considered, not drafted: inode / `-ef` compare of each index symlink path on disk — needs portable
`stat` (GNU vs BSD) and decoding git's quoting in shell; and "refuse any 120000 under `.prp-output`" from
the issue — stricter for unrelated tracked ASCII symlinks such as `.prp-output/plans/x`, breaking B5, and
still misses B3.)

SELECTED: D1 — rule step 1 decided
REJECTED: D2 — step 1: fails B3 for code points outside its table (fails open); also adds a perl dependency

## Metadata

- Type: BUG_FIX (security) · Complexity: MEDIUM · Mode: fast-track
- Runner: bats · Type Check: N/A (markdown/bash) · Lint: `bash -n` on extracted fences (covered by tests)
- Test: `bats tests/commands/l2-comments.bats -f "D-NO-FOLLOW"`; matrix `bats tests/commands/l2-adapters-matrix.bats`
- Build: `python3 scripts/generate-adapters.py`
- Tier: gate — parser/security change in a review gate

## Files to Change

| File | Action | Insert at / note |
|------|--------|------------------|
| `prompts/review-agents.md` | UPDATE | the 9 `dlink() {` lines (138 203 502 655 726 1393 1550 1781 1965): new body, identical |
| `adapters/{claude-code,antigravity,codex,opencode,thclaws,gemini}/…review-agents…` | GENERATED | `python3 scripts/generate-adapters.py` |
| `tests/commands/l2-comments.bats` | UPDATE | E6h stub → counter; add E6m-E6q after E6l (line ~2050) |
| `changelog.d/441.md` | CREATE | `### Security` entry (format: changelog.d/README.md) |

## Integration Points

dlink callers are unchanged (`dlink && …`, `if dlink; then …`); return contract unchanged (0 = refuse /
treat as tracked, 1 = every symlinked component is untracked).

## NOT Building

- No Unicode folding tables; no inode comparison.
- No change to the 9 call sites or messages other than the new `folded` WARNING.
- Sparse-index collapsed directories: `git ls-files` expands the index by default; a path outside the
  sparse cone is not on disk, so not a symlink there — no change.

## Step-by-Step Tasks

1. UPDATE `prompts/review-agents.md` — replace every dlink definition (Edit tool, replace_all) with:
   - `T=$(git -c core.quotepath=on ls-files -s 2>/dev/null) || { T=$(git -c core.quotepath=on ls-files -s 2>&1); echo "WARNING: cannot check whether $p is tracked (git ls-files failed: $T) — treated as tracked" >&2; return 0; }`
   - awk (`-F'\t' -v p="$p"`): for `index($1, "120000 ") == 1`: strip the surrounding quotes of a quoted
     path; same component count as `p` or skip; each component: no `\` → must equal ASCII-lowercased; has
     `\` → drop `\ooo` and `\x` escapes, the rest must be an in-order subsequence of `p`'s component
     (lowercased); all components pass → `f = 1` (all ASCII) or `g = 1` (some escaped). END prints
     `tracked` / `folded` / `untracked`.
   - case adds `folded) echo "WARNING: the index holds a symlink whose non-ASCII name may be a case variant of $p — treated as tracked" >&2; return 0 ;;`
   - trailing comment updated to say non-ASCII names fail closed (#441).
   - GOTCHA: keep the awk program free of `'`; keep `120000` in it (E6k/E6l awk stub keys on it); only
     portable awk (no `{n}` intervals, no gawk functions) — prototyped on gawk, mawk, nawk, busybox awk.
   - VALIDATE: `grep -c 'dlink() {' prompts/review-agents.md` = 9 and one distinct definition.
2. Regenerate: `python3 scripts/generate-adapters.py`; VALIDATE `git diff --stat` shows the 6 adapters.
3. UPDATE tests: E6h stub fails every `git` call after the first (counter in `$BATS_TEST_TMPDIR`); the
   first call is `.prp-output`'s check, so the failure lands on `.prp-output/reviews` as before. Add:
   - E6m: `nf_nested; nf_idx_link $'.prp-output/reviewſ'` → p1.sh and p20.sh refuse, WARNING
     contains "may be a case variant of .prp-output/reviews", `$NF/e` empty.
   - E6n: `.prp-output` untracked link on disk + index entry `$'.prp-out‌put'` → p1.sh refuses.
   - E6o: E6m with `git config core.quotepath false`.
   - E6p: untracked nested links + index symlinks `.prp-output/plans`, `.prp-output/reviews2`,
     `.prp-output/other/reviewſ` (implementation note: not under `plans`, git refuses a path under a symlink entry), `.prp-output/résumé` → p1.sh and p20.sh succeed, write
     lands in `$NF/e`, no "symlink" in output.
   - E6q: ASCII variant `.Prp-Output/Reviews` under the nested links still refused (regression for B1 at depth 2 with both components mixed-case).
   - No `skip`; names built with bash `$'\u…'` under `LC_ALL=C.UTF-8`-independent byte literals (use `$'\xc5\xbf'` etc.).
4. CREATE `changelog.d/441.md`.
5. VALIDATE: run `bats tests/commands/l2-comments.bats -f "D-NO-FOLLOW"` and the full l2-comments + adapter
   parity/generator tests (Validation Commands).

## Testing Strategy

Real path samples from the existing tests: `.PRP-OUTPUT` (E6d, l2-comments.bats:1952), `.prp-output/REVIEWS`
(E6i, :2010), `nf_nested` layout `.prp-output -> $NF/d`, `$NF/d/reviews -> $NF/e` (:1970), index-only
entries via `git update-index --add --cacheinfo "120000,$S,<path>"` (:1971). The new non-ASCII names are
built the same way, so Linux (case-sensitive) runners exercise the classifier deterministically without an
APFS volume: the test asserts on the verdict, not on filesystem folding.

Prototype output (gawk/mawk/nawk/busybox, index holding `.PRP-OUTPUT`, `.prp-output/review\305\277`,
`.prp-out\342\200\214put/reviews`, `日本`, `.prp-output/a"b`, `.prp-output/tab<TAB>x`, `plain`):
`.prp-output` tracked, `.prp-output/reviews` folded, `.prp-output/plans` untracked, `x/y` untracked — identical on all four.

## Docs Impact

N/A for docs pages — the behaviour lives in the prompt itself (dlink comment updated); CHANGELOG via fragment.

## Gate Compliance

Gate Compliance: N/A — checked: no `packages/web` pages, no `/api` routes, no schema/entities, no feature
flags/billing; change is a prompt bash helper plus tests in a CLI framework repo.

## Validation Commands

1. Static: `bash -n` of each extracted fence — exercised by the bats tests.
2. Unit: `bats tests/commands/l2-comments.bats -f "D-NO-FOLLOW"`
3. Full (local, touched files): `bats tests/commands/l2-comments.bats tests/adapters/parity.bats tests/scripts/generate-adapters.bats tests/commands/structure.bats`; `python3 scripts/generate-adapters.py --diff` empty after generate.
4. Matrix: `bats tests/commands/l2-adapters-matrix.bats` (CI).
5. Database / Browser: N/A. 6. Manual: none.

Local note: on goko, `~/.local/bin/git` is the git-guard shim; E6h's `exec real-git` stub fails under it at
be2107c already. Run bats with `~/.local/bin` removed from PATH (CI is unaffected).

## Threat model / Out of scope

- Attacker controls: the PR's tree and index (names, modes, symlink targets). Reviewer controls: git, awk,
  PATH, global git config (except quotepath, now forced).
- Out of scope: a host whose git or awk is replaced by a hostile binary; filesystems that fold ASCII
  punctuation; a repo with a tracked same-depth non-ASCII symlink whose ASCII letters happen to be a
  subsequence (e.g. `日本` at top level when `.prp-output` is a symlink) — that is refused (fail-closed
  false positive, WARNING names it); accepted.

## Baseline

`bats tests/commands/l2-comments.bats -f "D-NO-FOLLOW E6"` at be2107c: 13/13 pass with real git (E6h fails
only under the local git-guard shim). dlink callers: 9 per file × 7 files (`grep -c 'dlink() {'`); tests:
l2-comments.bats E6-E6l (run by l2-adapters-matrix for 6 adapters).

## Acceptance Criteria

- [ ] B1-B7 each have a passing test; E6m/E6n/E6o red on be2107c dlink.
- [ ] 9 identical definitions per file; generator diff clean.
- [ ] CI green at head.

## Risks

| Risk | L | I | Mitigation |
|------|---|---|-----------|
| awk dialect difference (BSD awk) | L | H | portable subset; prototyped on 4 awks incl. nawk (one-true-awk family) |
| large index → big shell var | L | L | only when a component is a symlink on disk |
| false positive on unrelated non-ASCII symlink | L | L | fail-closed by design; WARNING names `$p` |

## Confidence Score

8/10 (P:2 G:2 I:2 V:1 T:1)

## Adversary pass (pre-implement)

1. `core.quotepath=false` in user/global config → raw UTF-8 reaches awk and locale-dependent `tolower`
   could misbehave → forced `-c core.quotepath=on` + E6o. 
2. `GIT_LITERAL_PATHSPECS` / `GIT_GLOB_PATHSPECS` could change how `:(icase)` is read → no pathspec is used anymore.
3. Literal `\` or `"` in an ASCII name → git quotes it → escape arm → at worst a fail-closed refusal.
4. Removing the pathspec breaks E6h's argv-keyed stub → re-key on call count (Task 3), same assertion text.
5. Awk stub E6k/E6l keys on `120000` in argv → keep the literal in the program.
6. An escaped component whose remainder is empty (all non-ASCII) is a subsequence of anything → treated as a
   match (fail closed); documented in Threat model, not narrowed with Unicode facts.
7. Mixed-stage conflict entries (stage 1-3) still begin with `120000 ` → matched.
8. Depth confusion `.prp-output/reviews/x` (depth 3) never matches depth 2 → E6p covers `.prp-output/other/reviewſ`.
Amendments made from this pass: items 1, 4, 5 added to Tasks/GOTCHA; E6q added for mixed-case two-component.
