---
status: pending
plan: pf-412-symlink-refusal
issues: "Closes gobikom/prp-framework#412"
source: commit b528e05 (branch fix/pf-412-419-gen-ai-context) — reviewed in #421 R1/R2 and #422 R1/R2 with no Critical/Important on it
runner: bats
Tier: gate — refusal path in a generator script
estimate: ~70 counted lines
---

# #412: --init/--update refuse a PROJECT.md symlink

## Invariant

**Invariant (I-LINK):** `--init`/`--update` never replace, follow or write through a PROJECT.md symlink. When `-L PROJECT.md`
holds, the run exits 1, the link (its `readlink` text) and its target bytes are unchanged, and no `PROJECT.md.tmp.*`,
`PROJECT.md.init.*` or `.PROJECT.md.gen.*` is left behind.
**Verified by:** X-B67/X-B68/X-B69 from b528e05; full bats suite.

## Tasks

1. `git cherry-pick b528e05` (do_init/do_update `-L` guard + X-B67..X-B69). Keep its message.
2. CHANGELOG: create `## [Unreleased]` above `## [3.0.3]` with `### Fixed`: "#412: a PROJECT.md symlink is refused by
   `--init`/`--update` (rc 1, link and target unchanged). Stricter by design: before, the run replaced the link."
   Separate commit or amend into one — one commit total is fine (`Closes #412` in the body).
3. Validation: `bash -n scripts/gen-ai-context.sh`; `bats tests/scripts/gen-ai-context-sandbox.bats` → origin/main count + 3,
   all ok; report the number.

## PR

Title `fix(gen-ai-context): refuse a PROJECT.md symlink in --init/--update (#412)`; body: `Closes #412`, plan path,
Invariant + Verified by, "split out of #421/#422 (closed, lint re-planned separately)". Fresh R1 full diff, cap 2.
