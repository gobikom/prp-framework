### Added
- `review-agents --single`: run the review passes one after another in the current session (no sub-agents, no L2 comments, no marker). The artifact is `pr-<N>-review-<tool>.md` and it is not multi-agent evidence; `--single` with `--l2-comments` is refused. `run-all --review-single-agent` and its re-verify rounds now use it. The `review` command is unchanged in this release step.
