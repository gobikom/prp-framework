#!/usr/bin/env bats
# E2E tests for install.sh — runs the installer in a real temp sandbox
#
# Strategy: copy the framework into a temp dir so that BASH_SOURCE[0] resolves
# correctly and PROJECT_DIR (parent of FRAMEWORK_DIR) becomes the sandbox root.
#
# FRAMEWORK_DIR = $SANDBOX/prp-framework
# PROJECT_DIR   = $SANDBOX
#
# Requirements: bats-core (https://github.com/bats-core/bats-core)
# Run: bats tests/e2e/install-sandbox.bats

REAL_FRAMEWORK_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    SANDBOX="$(mktemp -d)"
    # Copy framework into sandbox so BASH_SOURCE[0] resolves to sandbox paths
    cp -r "$REAL_FRAMEWORK_DIR" "$SANDBOX/prp-framework"
    INSTALL_SCRIPT="$SANDBOX/prp-framework/scripts/install.sh"
}

teardown() {
    rm -rf "$SANDBOX"
}

# ─────────────────────────────────────────────
# 1. Claude Code adapter installation
# ─────────────────────────────────────────────
# prp-core is a real directory of per-file symlinks, never a directory symlink: a directory
# symlink let writes reach the framework's source files (#110, agent-devops 2026-06-14).
@test "install creates .claude/commands/prp-core/ as a real directory, not a symlink" {
    run bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -d "$SANDBOX/.claude/commands/prp-core" ]
    [ ! -L "$SANDBOX/.claude/commands/prp-core" ]
    ls "$SANDBOX/.claude/commands/prp-core/"prp-*.md >/dev/null 2>&1
}

@test "install prp-core files symlink to their adapter sources" {
    bash "$INSTALL_SCRIPT"
    for f in "$SANDBOX/.claude/commands/prp-core/"prp-*.md; do
        [ -L "$f" ]
        [ "$(readlink "$f")" = "$SANDBOX/prp-framework/adapters/claude-code/$(basename "$f")" ]
    done
}

@test "install replaces a legacy prp-core directory symlink without touching the source" {
    mkdir -p "$SANDBOX/.claude/commands"
    ln -s "$SANDBOX/prp-framework/adapters/claude-code" "$SANDBOX/.claude/commands/prp-core"
    src="$SANDBOX/prp-framework/adapters/claude-code"
    # Every source file's type, path and content, before and after the install.
    snapshot() { (cd "$src" && find . -printf '%y %p\n' | sort && find . -type f -print0 | sort -z | xargs -0 sha256sum); }
    before="$(snapshot)"
    bash "$INSTALL_SCRIPT"
    [ ! -L "$SANDBOX/.claude/commands/prp-core" ]
    [ -d "$SANDBOX/.claude/commands/prp-core" ]
    ls "$SANDBOX/.claude/commands/prp-core/"prp-*.md >/dev/null
    [ -n "$before" ]
    [ "$(snapshot)" = "$before" ]
}

# The marketing and bot commands were removed in v4.0.0 (#457). The upgrade tests use an empty
# HOME so a globally installed Codex plugin on the test host cannot change the layout.
@test "install --full creates no prp-mkt or prp-bot" {
    bash "$INSTALL_SCRIPT" --full
    [ ! -e "$SANDBOX/.claude/commands/prp-mkt" ]
    [ ! -L "$SANDBOX/.claude/commands/prp-mkt" ]
    [ ! -e "$SANDBOX/.claude/commands/prp-bot" ]
    [ ! -L "$SANDBOX/.claude/commands/prp-bot" ]
}

@test "upgrade removes stale v3 targets" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude/commands/prp-bot" \
        "$SANDBOX/.codex/skills" "$SANDBOX/.thclaws/skills/prp-intent"
    # A v3 symlink install leaves dangling links; a copy install leaves real directories.
    ln -s "$SANDBOX/prp-framework/adapters/claude-code-marketing" "$SANDBOX/.claude/commands/prp-mkt"
    ln -s "$SANDBOX/prp-framework/adapters/codex/prp-landing" "$SANDBOX/.codex/skills/prp-landing"
    echo old > "$SANDBOX/.claude/commands/prp-bot/x.md"
    echo old > "$SANDBOX/.thclaws/skills/prp-intent/SKILL.md"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    for p in .claude/commands/prp-mkt .claude/commands/prp-bot .codex/skills/prp-landing .thclaws/skills/prp-intent; do
        [ ! -e "$SANDBOX/$p" ] && [ ! -L "$SANDBOX/$p" ] || { echo "still present: $p" >&2; return 1; }
    done
    [[ "$output" == *"Removed prp-mkt (removed in v4.0.0)"* ]]
    [[ "$output" == *"Removed prp-bot (removed in v4.0.0)"* ]]
    [[ "$output" == *"Removed .codex/skills/prp-landing (removed in v4.0.0)"* ]]
    [[ "$output" == *"Removed .thclaws/skills/prp-intent (removed in v4.0.0)"* ]]
    [ -e "$SANDBOX/.agents/skills/prp-plan" ]
}

@test "upgrade leaves a user's own files" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.codex/skills/my-skill" "$SANDBOX/.claude/commands"
    echo mine > "$SANDBOX/.codex/skills/my-skill/SKILL.md"
    echo mine > "$SANDBOX/.claude/commands/my-command.md"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ "$(cat "$SANDBOX/.codex/skills/my-skill/SKILL.md")" = mine ]
    [ "$(cat "$SANDBOX/.claude/commands/my-command.md")" = mine ]
    [ -e "$SANDBOX/.claude/commands/prp-core/prp-plan.md" ]
}

@test "upgrade never deletes a stale name through a linked directory into the framework" {
    mkdir -p "$SANDBOX/home"
    # .opencode/commands/prp is a link to adapters/opencode after the install.
    echo keep > "$SANDBOX/prp-framework/adapters/opencode/flow.md"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -L "$SANDBOX/.opencode/commands/prp" ]
    [ "$(cat "$SANDBOX/prp-framework/adapters/opencode/flow.md")" = keep ]
    [[ "$output" == *"Kept .opencode/commands/prp/flow.md"* ]]
}

# v4.0.0: Codex and Antigravity share .agents/skills (I1-I6). Empty HOME, as above.
@test "I1 fresh install writes .agents/skills and neither old target" {
    mkdir -p "$SANDBOX/home"
    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -f "$SANDBOX/.agents/skills/prp-plan/SKILL.md" ]
    [ ! -e "$SANDBOX/.codex/skills/prp-plan" ]
    [ ! -e "$SANDBOX/.agents/workflows" ]
}

@test "I2 upgrade from a copy install removes both old targets" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.codex/skills/prp-plan" "$SANDBOX/.agents/workflows/prp"
    echo old > "$SANDBOX/.codex/skills/prp-plan/SKILL.md"
    echo old > "$SANDBOX/.agents/workflows/prp/prp-plan.md"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -e "$SANDBOX/.codex/skills/prp-plan" ]
    [ ! -e "$SANDBOX/.agents/workflows/prp" ]
    [[ "$output" == *"Removed .codex/skills/prp-plan (moved to .agents/skills in v4.0.0)"* ]]
    [[ "$output" == *"Removed .agents/workflows/prp/prp-plan.md (moved to .agents/skills in v4.0.0)"* ]]
}

@test "I3 upgrade keeps the user's own skills and workflows" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.codex/skills/my-skill" "$SANDBOX/.agents/workflows/prp" \
        "$SANDBOX/.agents/skills/my-skill"
    echo mine > "$SANDBOX/.codex/skills/my-skill/SKILL.md"
    echo mine > "$SANDBOX/.agents/workflows/prp/mine.md"
    echo mine > "$SANDBOX/.agents/skills/my-skill/SKILL.md"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ "$(cat "$SANDBOX/.codex/skills/my-skill/SKILL.md")" = mine ]
    [ "$(cat "$SANDBOX/.agents/workflows/prp/mine.md")" = mine ]
    [ "$(cat "$SANDBOX/.agents/skills/my-skill/SKILL.md")" = mine ]
}

@test "I4 a v3 linked workflows directory loses the link only" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.agents/workflows"
    ln -s "$SANDBOX/prp-framework/adapters/antigravity" "$SANDBOX/.agents/workflows/prp"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -L "$SANDBOX/.agents/workflows/prp" ]
    [ -d "$SANDBOX/.agents/workflows" ]
    [[ "$output" == *"Removed .agents/workflows/prp (moved to .agents/skills in v4.0.0)"* ]]
    [[ "$output" != *"Kept .agents/workflows"* ]]
}

@test "I5 a linked .codex/skills is kept and named" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.codex" "$SANDBOX.outside/prp-plan"
    echo keep > "$SANDBOX.outside/prp-plan/SKILL.md"
    ln -s "$SANDBOX.outside" "$SANDBOX/.codex/skills"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    local kept
    kept="$(cat "$SANDBOX.outside/prp-plan/SKILL.md")"
    rm -rf "$SANDBOX.outside"
    [ "$status" -eq 0 ]
    [ "$kept" = keep ]
    [[ "$output" == *"Kept .codex/skills/prp-plan: its parent directory is a link"* ]]
}

@test "I6 with the Codex plugin, shared skills need PRP_AGENTS_SKILLS=1" {
    mkdir -p "$SANDBOX/home/.codex/plugins/cache/prp-marketplace/prp-core"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -e "$SANDBOX/.agents/skills/prp-plan" ]
    [[ "$output" == *"skipped: Codex prp-core plugin already installed"* ]]

    run env HOME="$SANDBOX/home" PRP_AGENTS_SKILLS=1 bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -f "$SANDBOX/.agents/skills/prp-plan/SKILL.md" ]

    # A later run without the opt-in removes them again, and keeps the user's own skill.
    mkdir -p "$SANDBOX/.agents/skills/my-skill"
    echo mine > "$SANDBOX/.agents/skills/my-skill/SKILL.md"
    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -e "$SANDBOX/.agents/skills/prp-plan" ]
    [ "$(cat "$SANDBOX/.agents/skills/my-skill/SKILL.md")" = mine ]
}

@test "upgrade never deletes the new skills through .codex linked to .agents" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.agents/skills"
    ln -s .agents "$SANDBOX/.codex"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -f "$SANDBOX/.agents/skills/prp-plan/SKILL.md" ]
    [[ "$output" != *"Removed .codex/skills/"* ]]
}

# v4.0.0 merged feature-review-agents into feature-review. Empty HOME, as above.
MERGED_TARGETS=".claude/commands/prp-core/prp-feature-review-agents.md
.agents/skills/prp-feature-review-agents
.codex/skills/prp-feature-review-agents
.thclaws/skills/prp-feature-review-agents
.opencode/commands/prp/feature-review-agents.md
.gemini/commands/prp/feature-review-agents.toml"

@test "upgrade from a copy install removes the feature-review-agents targets" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.agents/skills/my-skill"
    echo mine > "$SANDBOX/.agents/skills/my-skill/SKILL.md"
    for p in $MERGED_TARGETS; do
        case $p in
            */skills/*) mkdir -p "$SANDBOX/$p"; echo old > "$SANDBOX/$p/SKILL.md" ;;
            *) mkdir -p "$SANDBOX/$(dirname "$p")"; echo old > "$SANDBOX/$p" ;;
        esac
    done

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    for p in $MERGED_TARGETS; do
        [ ! -e "$SANDBOX/$p" ] && [ ! -L "$SANDBOX/$p" ] || { echo "still present: $p" >&2; return 1; }
    done
    for p in .agents/skills .codex/skills .thclaws/skills; do
        [[ "$output" == *"Removed $p/prp-feature-review-agents (merged into feature-review in v4.0.0)"* ]]
    done
    [ "$(cat "$SANDBOX/.agents/skills/my-skill/SKILL.md")" = mine ]
}

@test "upgrade from a link install removes the dangling feature-review-agents links" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude/commands/prp-core" "$SANDBOX/.agents/skills" \
        "$SANDBOX/.thclaws/skills"
    c=.claude/commands/prp-core/prp-feature-review-agents.md
    a=.agents/skills/prp-feature-review-agents
    t=.thclaws/skills/prp-feature-review-agents
    ln -s "$SANDBOX/prp-framework/adapters/claude-code/prp-feature-review-agents.md" "$SANDBOX/$c"
    ln -s "$SANDBOX/prp-framework/adapters/codex/prp-feature-review-agents" "$SANDBOX/$a"
    ln -s "$SANDBOX/prp-framework/adapters/thclaws/prp-feature-review-agents" "$SANDBOX/$t"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    for p in "$c" "$a" "$t"; do
        [ ! -L "$SANDBOX/$p" ] || { echo "still present: $p" >&2; return 1; }
        [[ "$output" == *"Removed $p (merged into feature-review in v4.0.0)"* ]]
    done
}

@test "fresh install has feature-review and no feature-review-agents" {
    mkdir -p "$SANDBOX/home"
    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -e "$SANDBOX/.claude/commands/prp-core/prp-feature-review.md" ]
    [ -f "$SANDBOX/.agents/skills/prp-feature-review/SKILL.md" ]
    for p in $MERGED_TARGETS; do
        [ ! -e "$SANDBOX/$p" ] && [ ! -L "$SANDBOX/$p" ] || { echo "present: $p" >&2; return 1; }
    done
    [[ "$output" != *"feature-review-agents"* ]]
}

# The 15 business agents were cut: an upgrade removes only what the framework itself delivered
# (a link into its agents directory, or an unmodified copy). The fixture is byte-identical to the
# last shipped financial-agent.md. Empty HOME, as above.
CUT_AGENTS="automation-agent business-context-agent case-study-agent content-marketing-agent
customer-discovery-agent customer-success-agent financial-agent outreach-agent partnership-agent
personal-brand-agent positioning-strategy-agent pricing-strategy-agent proposal-agent
sales-enablement-agent seo-sem-agent"

@test "cut agents: upgrade removes a framework symlink" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude/agents"
    for n in $CUT_AGENTS; do
        ln -s "$SANDBOX/prp-framework/adapters/claude-code-agents/$n.md" "$SANDBOX/.claude/agents/$n.md"
    done

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    for n in $CUT_AGENTS; do
        [ ! -L "$SANDBOX/.claude/agents/$n.md" ] || { echo "still present: $n" >&2; return 1; }
        [[ "$output" == *"Removed .claude/agents/$n.md (agent removed in this release)"* ]]
    done
}

@test "cut agents: upgrade removes an unmodified copy" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude/agents"
    cp "$REAL_FRAMEWORK_DIR/tests/fixtures/cut-agents/financial-agent.md" "$SANDBOX/.claude/agents/"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -e "$SANDBOX/.claude/agents/financial-agent.md" ]
    [[ "$output" == *"Removed .claude/agents/financial-agent.md (agent removed in this release)"* ]]
}

@test "cut agents: upgrade keeps an edited copy and warns" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude/agents"
    cp "$REAL_FRAMEWORK_DIR/tests/fixtures/cut-agents/financial-agent.md" "$SANDBOX/.claude/agents/"
    echo "my own note" >> "$SANDBOX/.claude/agents/financial-agent.md"
    cp "$SANDBOX/.claude/agents/financial-agent.md" "$SANDBOX/edited.before"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    cmp "$SANDBOX/edited.before" "$SANDBOX/.claude/agents/financial-agent.md"
    [[ "$output" == *".claude/agents/financial-agent.md: edited copy kept — delete it by hand if unwanted"* ]]
}

@test "cut agents: upgrade keeps kept and user agents" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude/agents"
    fixture="$REAL_FRAMEWORK_DIR/tests/fixtures/cut-agents/financial-agent.md"
    echo mine > "$SANDBOX/.claude/agents/my-custom-agent.md"
    cp "$fixture" "$SANDBOX/.claude/agents/my-financial-agent.md"
    ln -s "$SANDBOX/prp-framework/adapters/claude-code-agents/code-reviewer.md" \
        "$SANDBOX/.claude/agents/my-reviewer.md"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ "$(cat "$SANDBOX/.claude/agents/my-custom-agent.md")" = mine ]
    cmp "$fixture" "$SANDBOX/.claude/agents/my-financial-agent.md"
    [ -L "$SANDBOX/.claude/agents/my-reviewer.md" ]
    # A delivered agent whose name also ends in -agent stays.
    [ -e "$SANDBOX/.claude/agents/docs-impact-agent.md" ]
    [ -e "$SANDBOX/.claude/agents/codebase-analyst.md" ]
    [[ "$output" != *"Removed .claude/agents/"* ]]
}

@test "cut agents: upgrade removes nothing through a linked agents directory" {
    mkdir -p "$SANDBOX/home" "$SANDBOX/.claude" "$SANDBOX/shared-agents"
    fixture="$REAL_FRAMEWORK_DIR/tests/fixtures/cut-agents/financial-agent.md"
    cp "$fixture" "$SANDBOX/shared-agents/"
    ln -s "$SANDBOX/prp-framework/adapters/claude-code-agents/outreach-agent.md" \
        "$SANDBOX/shared-agents/outreach-agent.md"
    ln -s "$SANDBOX/shared-agents" "$SANDBOX/.claude/agents"

    run env HOME="$SANDBOX/home" bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    cmp "$fixture" "$SANDBOX/shared-agents/financial-agent.md"
    [ -L "$SANDBOX/shared-agents/outreach-agent.md" ]
    [[ "$output" == *"Kept financial-agent.md in "*"shared-agents: .claude/agents was a link"* ]]
    [[ "$output" == *"Kept outreach-agent.md in "*"shared-agents: .claude/agents was a link"* ]]
    [[ "$output" != *"Removed .claude/agents/"* ]]
}

# ─────────────────────────────────────────────
# 2. Shared directory installation (per-file)
# ─────────────────────────────────────────────
@test "install creates .claude/agents/ with PRP agent files" {
    bash "$INSTALL_SCRIPT"
    [ -d "$SANDBOX/.claude/agents" ]
    # At least one prp agent file should exist (as symlink or copy)
    ls "$SANDBOX/.claude/agents/"*.md >/dev/null 2>&1
}

@test "install no longer creates .claude/hooks/ or settings.local.json (ralph hook retired)" {
    bash "$INSTALL_SCRIPT"
    [ ! -e "$SANDBOX/.claude/hooks" ]
    [ ! -e "$SANDBOX/.claude/settings.local.json" ]
}

# ─────────────────────────────────────────────
# 3. Artifact directory structure
# ─────────────────────────────────────────────
@test "install creates .prp-output/ directory structure" {
    bash "$INSTALL_SCRIPT"
    [ -d "$SANDBOX/.prp-output" ]
    [ -d "$SANDBOX/.prp-output/prds/drafts" ]
    [ -d "$SANDBOX/.prp-output/plans" ]
    [ -d "$SANDBOX/.prp-output/reports" ]
    [ -d "$SANDBOX/.prp-output/reviews" ]
}

# ─────────────────────────────────────────────
# 4. Idempotency
# ─────────────────────────────────────────────
@test "install idempotent: second run skips already-correct symlinks" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    run bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Already up-to-date"* ]]
}

@test "install preserves custom agent file on re-install" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    # Add a custom (non-PRP) agent after first install
    echo "# My Custom Agent" > "$SANDBOX/.claude/agents/my-custom-agent.md"
    # Re-run install
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    # Custom agent must still exist
    [ -f "$SANDBOX/.claude/agents/my-custom-agent.md" ]
}

# ─────────────────────────────────────────────
# 5. .gitignore configuration
# ─────────────────────────────────────────────
@test "install adds PRP rules to .gitignore" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    [ -f "$SANDBOX/.gitignore" ]
    grep -q "PRP Framework" "$SANDBOX/.gitignore"
}

# v3 review-scratch rules: per-round prp-review-agents files are ignored (a --l2-comments run
# leaves `git status --porcelain` empty), gate evidence in the same dir stays visible.
v3_status_after_files() {  # creates the files under $SANDBOX/.prp-output/reviews, prints porcelain
    git -C "$SANDBOX" init -q 2>/dev/null
    mkdir -p "$SANDBOX/.prp-output/reviews"
    for f in "$@"; do
        mkdir -p "$(dirname "$SANDBOX/.prp-output/reviews/$f")"
        : > "$SANDBOX/.prp-output/reviews/$f"
    done
    git -C "$SANDBOX" status --porcelain --untracked-files=all -- .prp-output/reviews
}

@test "v3: review scratch files leave git status clean on a fresh install" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    out=$(v3_status_after_files pr-12-agents-review.md pr-12-agents-review-r2.md pr-context-feat-x.md \
        pr-12-l2-code-reviewer.md pr-12-l2-security-reviewer.md pr-12-reviewed-head pr-12-round \
        pr-12-round-invariants review-metrics.jsonl pr-12-l2-run.env pr-12-l2-run.env.used \
        pr-12-mode pr-12-tier pr-12-tier.err pr-12-rounds.err)
    [ -z "$out" ]
}

# Drift guard, Invariant A of the PR #253 re-plan: the per-round file set is DERIVED from the
# prompt and the review scripts it calls, so a new `pr-{NUMBER}-<x>` or `pr-context-<branch>` file written by prp-review-agents
# fails here until install.sh's v3 block covers it. Placeholders: {NUMBER}/${NUMBER}/$NUMBER ->
# 12, $PASS and * -> a pass name, a trailing '-' (`pr-{NUMBER}-l2-<pass>.md` cut at '<') -> a
# pass body name. Branch placeholders take every boundary case: no '/', one '/', several '/'
# with a dot, and the empty name of a detached HEAD.
@test "v3: every per-round file named in prompts/review-agents.md is ignored, for every branch shape" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    prompt="$REAL_FRAMEWORK_DIR/prompts/review-agents.md"
    # the prompt's bash moves into scripts/review/ (which spells the number $PR): read both
    sources=("$prompt" "$REAL_FRAMEWORK_DIR"/scripts/review/*.sh)
    names=$(grep -ohE 'pr-(\{NUMBER\}|\$\{NUMBER\}|\$NUMBER|\$\{PR\}|\$PR)-[A-Za-z0-9_.$*-]*' "${sources[@]}" | sort -u \
        | sed -E 's/\{NUMBER\}|\$\{NUMBER\}|\$NUMBER|\$\{PR\}|\$PR/12/; s/\$PASS|\*/code-reviewer/g; s/-$/-code-reviewer.md/')
    ctx=$(grep -ohE 'pr-context-(\{BRANCH\}|\$\{BRANCH[A-Z_]*\}|\*)\.md' "${sources[@]}" | sort -u)
    # `--single` writes pr-{NUMBER}-review-{TOOL}.md: the single-session artifact that `review`
    # has always written. It is a kept review record, not a per-round scratch file, and the v3
    # block has never ignored it. It is the one name left out, by exact match; it must be present
    # in the derivation so this exclusion cannot go stale silently.
    printf '%s\n' "$names" | grep -qx 'pr-12-review-code-reviewer.md'
    names=$(printf '%s\n' "$names" | grep -vx 'pr-12-review-code-reviewer.md')
    # the derivation must not go vacuous if the prompt's path spelling changes
    [ "$(printf '%s\n' "$names" | grep -c .)" -ge 10 ]
    printf '%s\n' "$names" | grep -qx 'pr-12-l2-run.env'
    [ "$(printf '%s\n' "$ctx" | grep -c .)" -ge 2 ]
    files=()
    while IFS= read -r n; do files+=("$n"); done <<< "$names"
    for branch in feat-x fix/x fix/a/b.c ''; do
        while IFS= read -r c; do
            files+=("$(printf '%s' "$c" | sed -E "s#\\{BRANCH\\}|\\\$\\{BRANCH[A-Z_]*\\}|\\*#${branch}#")")
        done <<< "$ctx"
    done
    printf '%s\n' "${files[@]}" | grep -qx 'pr-context-fix/a/b.c.md'
    printf '%s\n' "${files[@]}" | grep -qx 'pr-context-.md'
    out=$(v3_status_after_files "${files[@]}")
    echo "not ignored: $out"
    [ -z "$out" ]
}

# Invariant B of the PR #253 re-plan: a .gitignore install.sh cannot read or write never stops the
# install, whatever arm of the .gitignore section it reaches. Since #137 it is also an undelivered
# path: exit 1 with one ledger entry. One case per arm; each asserts exit 1, the warning, the summary line, a later step reached, and the file byte-identical.
gitignore_blocked_case() {  # $1 = chmod mode, rest = .gitignore lines
    [ "$(id -u)" -ne 0 ] || skip "root ignores file permissions"
    mode=$1; shift
    printf '%s\n' "$@" > "$SANDBOX/.gitignore"
    before=$(sha256sum < "$SANDBOX/.gitignore")
    chmod "$mode" "$SANDBOX/.gitignore"
    run bash "$INSTALL_SCRIPT"
    chmod 644 "$SANDBOX/.gitignore"
    echo "$output"
    [ "$status" -eq 1 ]
    echo "$output" | grep -q 'path(s) not installed:.*\.gitignore'
    echo "$output" | grep -q '.gitignore not updated:'
    echo "$output" | grep -q '.gitignore was NOT fully configured'
    echo "$output" | grep -q 'Installed preset:'
    [ "$(sha256sum < "$SANDBOX/.gitignore")" = "$before" ]
}

@test "gitignore blocked: read-only, no PRP marker (fresh arm)" {
    gitignore_blocked_case 444 'node_modules/'
}

@test "gitignore blocked: read-only, v1 marker (migration arm)" {
    gitignore_blocked_case 444 '# PRP Framework - artifacts' '.prp-output/'
}

@test "gitignore blocked: read-only, v2 marker, no v3, no .prp/ (R2 reproduction)" {
    gitignore_blocked_case 444 '# PRP artifacts — runtime state ignored' '.prp-output/state/'
}

@test "gitignore blocked: read-only, v2 + v3, no .prp/ (.prp/ arm alone)" {
    gitignore_blocked_case 444 '# PRP artifacts — runtime state ignored' '.prp-output/state/' \
        '# PRP review scratch (v3)'
}

@test "gitignore blocked: unreadable" {
    gitignore_blocked_case 000 '# PRP artifacts — runtime state ignored' '.prp-output/state/'
}

@test "v3: a marker string inside another comment does not suppress the block" {
    printf '%s\n' '# PRP artifacts — runtime state ignored' '.prp-output/state/' \
        '# note: see # PRP review scratch (v3) upstream' > "$SANDBOX/.gitignore"
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    [ "$(grep -cx '# PRP review scratch (v3)' "$SANDBOX/.gitignore")" -eq 1 ]
}

@test "v3: gate evidence in reviews/ stays visible (not ignored)" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    out=$(v3_status_after_files prod-gate-audit-v1.2.3.md plan-walk-v1.2.3.md pr-12-fix-summary-20261117.md)
    echo "$out" | grep -q 'prod-gate-audit-v1.2.3.md'
    echo "$out" | grep -q 'plan-walk-v1.2.3.md'
    echo "$out" | grep -q 'pr-12-fix-summary-20261117.md'
}

@test "v3: an existing v2 .gitignore gets the v3 block appended once" {
    printf '%s\n' '# PRP Framework - generated adapters' '.claude/' '' \
        '# PRP artifacts — runtime state ignored, everything else trackable for GitHub links' \
        '.prp-output/state/' > "$SANDBOX/.gitignore"
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    [ "$(grep -c '^# PRP review scratch (v3)' "$SANDBOX/.gitignore")" -eq 1 ]
    [ "$(grep -c '^# PRP artifacts' "$SANDBOX/.gitignore")" -eq 1 ]
    out=$(v3_status_after_files pr-7-agents-review.md pr-7-round)
    [ -z "$out" ]
}

@test "v3: an already-tracked review file stays tracked (rules only affect new files)" {
    bash "$INSTALL_SCRIPT" >/dev/null 2>&1
    git -C "$SANDBOX" init -q
    mkdir -p "$SANDBOX/.prp-output/reviews"
    echo a > "$SANDBOX/.prp-output/reviews/pr-3-agents-review.md"
    git -C "$SANDBOX" add -f .prp-output/reviews/pr-3-agents-review.md
    git -C "$SANDBOX" -c user.email=t@t -c user.name=t commit -q -m t
    echo b > "$SANDBOX/.prp-output/reviews/pr-3-agents-review.md"
    git -C "$SANDBOX" status --porcelain -- .prp-output/reviews | grep -q 'pr-3-agents-review.md'
}

# ─────────────────────────────────────────────
# AGENTS.md ownership guard (agent-devops#1337)
# ─────────────────────────────────────────────
@test "install keeps a generated regular AGENTS.md (codex-only agent home, PRP-only CLAUDE.md)" {
    printf '<!-- PRP-FRAMEWORK:BEGIN -->\nprp\n<!-- PRP-FRAMEWORK:END -->\n' > "$SANDBOX/CLAUDE.md"
    printf '<!-- Generated by soul-orchestra generate-agents-md.py — do not edit manually -->\n# AGENTS.md — Identity\n' > "$SANDBOX/AGENTS.md"
    before="$(sha256sum "$SANDBOX/AGENTS.md")"
    run bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -L "$SANDBOX/AGENTS.md" ]
    [ "$(sha256sum "$SANDBOX/AGENTS.md")" = "$before" ]
    [[ "$output" == *"skipped: soul-orchestra agent home"* ]]
}

@test "install still symlinks AGENTS.md when it is a symlink and CLAUDE.md is PRP-only" {
    printf '<!-- PRP-FRAMEWORK:BEGIN -->\nprp\n<!-- PRP-FRAMEWORK:END -->\n' > "$SANDBOX/CLAUDE.md"
    printf '<!-- Generated by soul-orchestra generate-agents-md.py — do not edit manually -->\nshared\n' > "$SANDBOX/elsewhere.md"
    before="$(sha256sum "$SANDBOX/elsewhere.md")"
    ln -s "$SANDBOX/elsewhere.md" "$SANDBOX/AGENTS.md"
    run bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -L "$SANDBOX/AGENTS.md" ]
    [ "$(readlink "$SANDBOX/AGENTS.md")" = "$SANDBOX/prp-framework/adapters/generic/AGENTS.md" ]
    [ "$(sha256sum "$SANDBOX/elsewhere.md")" = "$before" ]
}

@test "install keeps AGENTS.md when CLAUDE.md carries the generate-claude-md marker" {
    printf '<!-- Generated by soul-orchestra generate-claude-md.py — do not edit manually -->\n# identity\n' > "$SANDBOX/CLAUDE.md"
    printf 'hand written agents\n' > "$SANDBOX/AGENTS.md"
    before="$(sha256sum "$SANDBOX/AGENTS.md")"
    run bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ ! -L "$SANDBOX/AGENTS.md" ]
    [ "$(sha256sum "$SANDBOX/AGENTS.md")" = "$before" ]
    [[ "$output" == *"CLAUDE.md marker"* ]]
}

@test "install symlinks AGENTS.md when none exists" {
    run bash "$INSTALL_SCRIPT"
    [ "$status" -eq 0 ]
    [ -L "$SANDBOX/AGENTS.md" ]
}
