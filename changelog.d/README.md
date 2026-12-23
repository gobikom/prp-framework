# Changelog fragments

Each PR records its changelog entry in its own file here instead of editing `## [Unreleased]`
in `CHANGELOG.md`. Two PRs in review at once then never touch the same lines, so the first to
merge cannot make the other unmergeable (prp-framework#362).

## Writing a fragment

- Name: `<issue>.md`, or `<issue>-<slug>.md` when one issue has more than one PR
  (for example `362.md`, `377-bind-guard.md`). Use a name no other open PR uses.
- Content: one or more `### <Section>` headings, each followed by its entries, in the same
  style as `CHANGELOG.md`. Section is one of Added, Changed, Deprecated, Removed, Fixed,
  Security.

```markdown
### Fixed
- `scripts/example.sh` (#999): what changed, for whom, and the tests that cover it.
```

- No other line may start with `#`.

A fragment is optional: no check requires one, and an entry added under `## [Unreleased]`
the older way is still released.

## Releasing

The release PR runs:

```bash
scripts/changelog-assemble.py X.Y.Z --dry-run   # preview
scripts/changelog-assemble.py X.Y.Z             # write CHANGELOG.md, remove folded fragments
```

It moves every `[Unreleased]` entry and every fragment into a new `## [X.Y.Z] — <date>`
section under an empty `## [Unreleased]`, in the order Added, Changed, Deprecated, Removed,
Fixed, Security (older `[Unreleased]` entries first, then fragments by file name), and then
removes the fragments it folded. A malformed fragment, or a `changelog.d/` it cannot write to,
stops the run with `error: ...` and exit 1, and nothing is written. If a fragment still cannot be
removed after `CHANGELOG.md` was written, the run is rolled back and exits 1, so the same entry
is never folded twice.
