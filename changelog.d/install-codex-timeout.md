### Fixed
- `scripts/install.sh` checks only `prp-marketplace` and limits how long it waits for Codex. If the check fails or times out, installation continues with the shared skills in `.agents/skills`.
