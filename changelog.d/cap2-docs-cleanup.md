### Fixed
- Review round cap texts (`prompts/run-all.md`, `docs/WORKFLOWS.md`, `docs/USER-GUIDE.md`, `README.md`, the `prp-core-runner` skill) now say 2, matching the round guard, which clamps a higher value; `scripts/prp-state.sh` stores and displays 2 by default.
- The feature table in `AGENTS.md` and `adapters/generic/AGENTS.md` now lists the advanced commands as available in Codex, OpenCode, Gemini and Antigravity, and `README.md` counts 5 generated adapters.
- Removed the stray `adapters/codex/prp-plan.md`; a test in `tests/adapters/parity.bats` keeps files the generator does not produce out of generated adapter directories.
- `scripts/generate-adapters.py` runs on Python 3.9.
