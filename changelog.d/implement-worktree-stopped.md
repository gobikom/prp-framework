### Fixed
- `implement`: a `STOP:` from the worktree-creation step now ends the command with a `STOPPED: worktree-setup` result line and no report or review context, so `run-all` no longer continues past it. Test: E19 in `tests/commands/early-prp-check.bats`.
