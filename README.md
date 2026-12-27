# PRP Framework

PRP (Prompt-Run-Perfect) is a set of development workflows for AI coding tools. You call a command, the tool follows a written process, and the results go into files in your project. The same workflows are available in several tools.

**Latest release:** v4.2.1 — see [CHANGELOG](CHANGELOG.md)

## What it is

The core loop is **plan → implement → review → fix**:

1. **Plan**: read the codebase and write an implementation plan.
2. **Implement**: follow the plan and run its validation commands.
3. **Review**: review the pull request.
4. **Fix**: fix what the review found.

There are 20 commands. Their source is in `prompts/`, and a script generates them for 5 adapters: Claude Code, Codex, OpenCode, Gemini CLI and thClaws. Google Antigravity reads the Codex skills. Kimi and other tools use the hand-written [adapters/generic/AGENTS.md](adapters/generic/AGENTS.md), which covers the main workflows. Claude Code also gets 16 agents, used for work such as code review and codebase analysis.

## Install

Run these from the root of your project.

**Git submodule.** Choose this when the whole team should get the same framework version from the repository.

```bash
git submodule add https://github.com/gobikom/prp-framework .prp
cd .prp && ./scripts/install.sh && cd ..
```

**Local clone.** Choose this when the framework should stay out of your repository and your CI/CD, for example on projects deployed to Railway or Vercel.

```bash
git clone https://github.com/gobikom/prp-framework .prp
cd .prp && ./scripts/install.sh && cd ..
```

The install script links the files into the folders each tool reads, and copies them if links do not work.

Claude Code asks for permission often during long workflows. See [Permissions & Unattended Mode](docs/USER-GUIDE.md#permissions--unattended-mode-claude-code).

## How to call a command

| Tool | The `plan` command |
|------|------|
| Claude Code | `/prp-core:prp-plan` |
| Codex | `$prp-plan` |
| OpenCode | `/prp:plan` |
| Gemini CLI | `/prp:plan` |
| Antigravity | `prp-plan` |
| thClaws | `/prp-plan` |
| Kimi and others | Ask in plain language: "Create a plan for adding JWT authentication" |

## Commands

| Group | Command | Purpose |
|-------|---------|---------|
| Build | `prd` | Write a product requirements document by asking you questions |
| Build | `design` | Write a technical design document from a PRD (optional reference) |
| Build | `plan` | Analyze the codebase and write an implementation plan |
| Build | `implement` | Execute a plan and validate as it goes |
| Build | `commit` | Stage files and commit them |
| Build | `pr` | Create a pull request from the current branch |
| Build | `project-context` | Generate `PROJECT.md`, a short description of the project |
| Review | `review-agents` | Review a pull request with several specialized agents (`--single`: one session) |
| Review | `review-fix` | Fix the findings of a review |
| Review | `review` | Deprecated alias for `review-agents --single` |
| Review | `feature-review` | Review a package or folder, not a pull request |
| Review | `verify` | Check that a pull request meets its acceptance criteria |
| Review | `qa` | Test acceptance criteria against a running application |
| Review | `done` | Check the completion gates, then close the issue |
| Debug | `debug` | Find the root cause of a problem |
| Debug | `issue-investigate` | Investigate a GitHub issue and write a fix plan |
| Debug | `issue-fix` | Implement the fix from an investigation |
| Automate | `run-all` | Run the whole workflow, from a request or issue to a reviewed pull request |
| Automate | `rollback` | Undo changes on the current branch (`--soft`, `--hard`, `--restore`) |
| Automate | `cleanup` | After a merge, delete the merged branches |

The [User Guide](docs/USER-GUIDE.md) has examples. Each command file in `prompts/` lists all of its options.

## Typical use

In Claude Code:

```bash
/prp-core:prp-plan "Add user authentication"
/prp-core:prp-implement .prp-output/plans/<name>.plan.md
/prp-core:prp-review-agents 25            # 25 is the pull request number
/prp-core:prp-review-fix 25
/prp-core:prp-run-all --issue 87 --merge  # the whole workflow for issue 87, then merge
/prp-core:prp-cleanup
```

## Artifacts

Commands write their results to `.prp-output/` in your project (debug and issue commands add `debug/` and `issues/`):

- `prds/`: product requirements documents, with drafts in `prds/drafts/`
- `designs/`: technical design documents
- `plans/`: implementation plans, moved to `plans/completed/` when done
- `reports/`: implementation reports
- `reviews/`: review results

## Update

For a submodule or a local clone:

```bash
cd .prp && git pull --rebase origin main && ./scripts/install.sh && cd ..
```

If your install uses copies instead of links, `./scripts/sync.sh` (run inside `.prp`) refreshes them. Your own files in `.claude/agents/` and an `AGENTS.md` you wrote or edited are kept. The other framework folders are replaced whole, so keep your own files out of them.

See the [scripts reference](docs/SCRIPTS-REFERENCE.md) and the [migration guides](docs/migration/).

## Documentation

- [Getting Started](docs/GETTING_STARTED.md): setup and troubleshooting
- [User Guide](docs/USER-GUIDE.md): command reference
- [Agents Guide](docs/AGENTS-GUIDE.md): the 16 agents
- [Workflows](docs/WORKFLOWS.md): what each workflow does, step by step
- [Changelog](CHANGELOG.md): version history

## Contributing

Edit `prompts/`, then run `python3 scripts/generate-adapters.py`; see the [Contributing Guide](docs/CONTRIBUTING.md).

## Attribution

This framework is derived from [PRPs-agentic-eng](https://github.com/Wirasm/PRPs-agentic-eng) by Wirasm. The gobikom team has changed and extended it, including the design document workflow and the adapters for other tools.

## License

MIT License, see [LICENSE](LICENSE).

Original work Copyright (c) 2024 Wirasm
Modified work Copyright (c) 2025 gobikom

## Issues

Report problems in [GitHub Issues](https://github.com/gobikom/prp-framework/issues).
