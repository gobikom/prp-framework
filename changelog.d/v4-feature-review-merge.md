### Changed
- **Breaking (4.0.0)**: `feature-review` now runs specialized agents in parallel by default and takes over `feature-review-agents`. `--single`, or a tool without sub-agents, runs the passes one after another in the current session (the old `feature-review` behaviour). `--focus` and `--quick` work in both modes. See `docs/migration/v3.0-to-v4.0.md`.

### Removed
- **Breaking (4.0.0)**: the `feature-review-agents` command and its five generated adapter files. `scripts/install.sh` removes the old installed targets.
