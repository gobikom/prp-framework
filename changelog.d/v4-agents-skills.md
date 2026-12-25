
### Changed
- **Breaking (4.0.0)**: Codex and Antigravity share one skill set in `.agents/skills/prp-<name>/`. `scripts/install.sh` installs it there and removes the framework's names from `.codex/skills` and `.agents/workflows/prp`, keeping other files and anything behind a linked directory. With the Codex `prp-core` plugin installed, the skills are skipped unless `PRP_AGENTS_SKILLS=1`. `scripts/sync.sh` writes the new target and removes nothing. Antigravity users invoke `prp-<name>` instead of `/prp-<name>`. See `docs/migration/v3.0-to-v4.0.md`.
- `adapters.yml` accepts an `args_note` string on a markdown adapter; the generator writes it below the frontmatter. The Codex skills use it to explain `$ARGUMENTS`, and refer to other commands by plain `prp-<name>`.

### Removed
- **Breaking (4.0.0)**: the separate Antigravity adapter, `adapters/antigravity/`.
