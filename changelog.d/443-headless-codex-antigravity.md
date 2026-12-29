### Changed
- `docs/quickstart/codex.md`, `docs/quickstart/antigravity.md`: how to run the skills headless (`codex exec`, `agy -p`), the permissions they need, and what each sandbox does not stop. Tested on macOS with PRP 4.2.1, codex-cli 0.180.0 and agy 1.6.4.

### Fixed
- `docs/quickstart/codex.md`, `docs/WORKFLOWS.md`: Codex runs `prp-review-agents` with sub-agents; the docs said it had no parallel agents.
- `prp-review-agents`: the Pass budget paragraph now names the word that voids a report (`timebox`, in any form and any section), so a reviewer no longer has to guess what the posting check rejects (#443).
