### Added
- `implement`, `run-all` and `issue-fix` (agent-devops#1413): a tracked `.prp` is now reported before any work starts, not first by the PR review after implementation and CI. A missing, dangling or not-ignored `.prp` prints a warning and the work continues. Tests: `tests/commands/early-prp-check.bats`.
