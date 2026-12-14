#!/usr/bin/env bats
# Tests for cross-adapter command parity
#
# Verifies all adapters have the required core commands and features.
#
# Requirements: bats-core (https://github.com/bats-core/bats-core)
# Run: bats tests/adapters/parity.bats

FRAMEWORK_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
load ../helpers/refute-match

# Counts come from adapters.yml, not from literals (prp-framework#128): the hardcoded
# 19/28/5/95 rotted the moment thclaws and four core commands were added, and because
# nobody ran bats the suite sat red on main. `$1` is a Python expression over `c`
# (the parsed adapters.yml) whose value is printed.
yml_eval() {
    python3 -c "import yaml; c = yaml.safe_load(open('$FRAMEWORK_DIR/adapters.yml')); print($1)"
}
# Core = commands with no `group:` (marketing/bot commands live in their own dirs).
yml_core_count()  { yml_eval "len([k for k, v in c['commands'].items() if not v.get('group')])"; }
yml_group_count() { yml_eval "len([k for k, v in c['commands'].items() if v.get('group') == '$1'])"; }
yml_cmd_count()   { yml_eval "len(c['commands'])"; }
yml_adapter_count() { yml_eval "len(c['adapters'])"; }

# ─────────────────────────────────────────────
# 1. Core command existence per adapter
# ─────────────────────────────────────────────
# Floor for the count tests below: with an empty or missing `commands:` (and no generated
# dirs) every equality would pass vacuously at 0 == 0.
@test "adapters.yml declares at least one core, marketing and bot command" {
    [ "$(yml_core_count)" -gt 0 ]
    [ "$(yml_group_count marketing)" -gt 0 ]
    [ "$(yml_group_count bot)" -gt 0 ]
}

@test "claude-code has every core command from adapters.yml" {
    [ "$(ls "$FRAMEWORK_DIR/adapters/claude-code"/prp-*.md | wc -l)" -eq "$(yml_core_count)" ]
}

@test "claude-code has every marketing command in its separate dir" {
    [ "$(ls "$FRAMEWORK_DIR/adapters/claude-code-marketing"/prp-*.md | wc -l)" -eq "$(yml_group_count marketing)" ]
    # Verify specific commands exist
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-marketing/prp-landing.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-marketing/prp-demo.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-marketing/prp-pitch.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-marketing/prp-competitor.md" ]
}

@test "claude-code has every bot command in its separate dir" {
    [ "$(ls "$FRAMEWORK_DIR/adapters/claude-code-bot"/prp-*.md | wc -l)" -eq "$(yml_group_count bot)" ]
    # Verify specific commands exist
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-bot/prp-intent.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-bot/prp-flow.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-bot/prp-prompt-eng.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-bot/prp-voice-ux.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/claude-code-bot/prp-integration.md" ]
}

@test "claude-code total commands across all dirs equals adapters.yml command count" {
    CC_CORE=$(ls "$FRAMEWORK_DIR/adapters/claude-code"/prp-*.md | wc -l)
    CC_MKT=$(ls "$FRAMEWORK_DIR/adapters/claude-code-marketing"/prp-*.md | wc -l)
    CC_BOT=$(ls "$FRAMEWORK_DIR/adapters/claude-code-bot"/prp-*.md | wc -l)
    TOTAL=$((CC_CORE + CC_MKT + CC_BOT))
    [ "$TOTAL" -eq "$(yml_cmd_count)" ]
}

@test "codex/opencode/gemini/antigravity each carry every adapters.yml command" {
    N=$(yml_cmd_count)
    [ "$(ls -d "$FRAMEWORK_DIR/adapters/codex"/prp-*/ | wc -l)" -eq "$N" ]
    [ "$(ls "$FRAMEWORK_DIR/adapters/opencode"/*.md | wc -l)" -eq "$N" ]
    [ "$(ls "$FRAMEWORK_DIR/adapters/antigravity"/prp-*.md | wc -l)" -eq "$N" ]
    [ "$(ls "$FRAMEWORK_DIR/adapters/gemini"/*.toml | wc -l)" -eq "$N" ]
}

@test "all 9 mkt+bot commands exist in cross-adapters by name" {
    for cmd in landing demo pitch competitor intent flow prompt-eng voice-ux integration; do
        [ -d "$FRAMEWORK_DIR/adapters/codex/prp-$cmd" ]
        [ -f "$FRAMEWORK_DIR/adapters/opencode/$cmd.md" ]
        [ -f "$FRAMEWORK_DIR/adapters/gemini/$cmd.toml" ]
        [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-$cmd.md" ]
    done
}

@test "marketing commands route to claude-code-marketing not claude-code" {
    for cmd in landing demo pitch competitor; do
        [ -f "$FRAMEWORK_DIR/adapters/claude-code-marketing/prp-$cmd.md" ]
        [ ! -f "$FRAMEWORK_DIR/adapters/claude-code/prp-$cmd.md" ]
    done
}

@test "bot commands route to claude-code-bot not claude-code" {
    for cmd in intent flow prompt-eng voice-ux integration; do
        [ -f "$FRAMEWORK_DIR/adapters/claude-code-bot/prp-$cmd.md" ]
        [ ! -f "$FRAMEWORK_DIR/adapters/claude-code/prp-$cmd.md" ]
    done
}

@test "prompts/ has all 9 mkt+bot canonical prompt files" {
    for cmd in landing demo pitch competitor intent flow prompt-eng voice-ux integration; do
        [ -f "$FRAMEWORK_DIR/prompts/$cmd.md" ]
    done
}

# review-agents and feature-review-agents are full parallel-agents commands, not aliases
# (since 0651358): each adapter must carry its own prompt's title as a whole "# <title>"
# heading line. Content beyond the title is covered by "generated adapters are idempotent".
REVIEW_AGENTS_TITLE="PRP Review Agents — Parallel Multi-Agent PR Code Review"
FEATURE_REVIEW_AGENTS_TITLE="Feature Review Agents — Parallel Multi-Agent Feature & Code Review"

@test "review-agents and feature-review-agents titles come from their prompts" {
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/prompts/review-agents.md"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/prompts/feature-review-agents.md"
}

@test "codex has review-agents and feature-review-agents commands" {
    [ -d "$FRAMEWORK_DIR/adapters/codex/prp-review-agents" ]
    [ -d "$FRAMEWORK_DIR/adapters/codex/prp-feature-review-agents" ]
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/codex/prp-review-agents/SKILL.md"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/codex/prp-feature-review-agents/SKILL.md"
}

@test "all non-CC adapters have review-agents and feature-review-agents commands" {
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/opencode/review-agents.md"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/opencode/feature-review-agents.md"
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/antigravity/prp-review-agents.md"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/antigravity/prp-feature-review-agents.md"
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/gemini/review-agents.toml"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/gemini/feature-review-agents.toml"
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/thclaws/prp-review-agents/SKILL.md"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/thclaws/prp-feature-review-agents/SKILL.md"
}

@test "claude-code has review-agents and feature-review-agents commands" {
    grep -qxF "# $REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/claude-code/prp-review-agents.md"
    grep -qxF "# $FEATURE_REVIEW_AGENTS_TITLE" "$FRAMEWORK_DIR/adapters/claude-code/prp-feature-review-agents.md"
}

@test "opencode has all 9 core commands" {
    [ -f "$FRAMEWORK_DIR/adapters/opencode/prd.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/design.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/plan.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/implement.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/commit.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/pr.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/review.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/review-fix.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/opencode/run-all.md" ]
}

@test "gemini has all 9 core commands" {
    [ -f "$FRAMEWORK_DIR/adapters/gemini/prd.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/design.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/plan.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/implement.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/commit.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/pr.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/review.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/review-fix.toml" ]
    [ -f "$FRAMEWORK_DIR/adapters/gemini/run-all.toml" ]
}

@test "antigravity has all 9 core commands" {
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-prd.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-design.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-plan.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-implement.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-commit.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-pr.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-review.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-review-fix.md" ]
    [ -f "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md" ]
}

@test "generic AGENTS.md exists" {
    [ -f "$FRAMEWORK_DIR/adapters/generic/AGENTS.md" ]
}

# ─────────────────────────────────────────────
# 2. Generic base (prompts/) has all 9 files
# ─────────────────────────────────────────────
@test "prompts/ base has all 9 core files" {
    [ -f "$FRAMEWORK_DIR/prompts/prd.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/design.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/plan.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/implement.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/commit.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/pr.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/review.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/review-fix.md" ]
    [ -f "$FRAMEWORK_DIR/prompts/run-all.md" ]
}

# ─────────────────────────────────────────────
# 3. Feature parity checks (coverage)
# ─────────────────────────────────────────────
@test "all implement files mention coverage" {
    grep -qi "coverage" "$FRAMEWORK_DIR/adapters/claude-code/prp-implement.md"
    grep -qi "coverage" "$FRAMEWORK_DIR/adapters/codex/prp-implement/SKILL.md"
    grep -qi "coverage" "$FRAMEWORK_DIR/adapters/opencode/implement.md"
    grep -qi "coverage" "$FRAMEWORK_DIR/adapters/gemini/implement.toml"
    grep -qi "coverage" "$FRAMEWORK_DIR/adapters/antigravity/prp-implement.md"
    grep -qi "coverage" "$FRAMEWORK_DIR/prompts/implement.md"
}

@test "all run-all files mention --resume" {
    grep -q "\-\-resume" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
    grep -q "\-\-resume" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    grep -q "\-\-resume" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    grep -q "\-\-resume" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    grep -q "\-\-resume" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
    grep -q "\-\-resume" "$FRAMEWORK_DIR/prompts/run-all.md"
}

@test "all run-all files mention --fix-severity" {
    grep -q "\-\-fix-severity" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
    grep -q "\-\-fix-severity" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    grep -q "\-\-fix-severity" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    grep -q "\-\-fix-severity" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    grep -q "\-\-fix-severity" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
    grep -q "\-\-fix-severity" "$FRAMEWORK_DIR/prompts/run-all.md"
}

@test "all run-all files mention state management" {
    grep -qi "state" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
    grep -qi "state" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    grep -qi "state" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    grep -qi "state" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    grep -qi "state" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
    grep -qi "state" "$FRAMEWORK_DIR/prompts/run-all.md"
}

@test "all implement files mention pr-context" {
    grep -qi "pr-context\|review.context\|review context" "$FRAMEWORK_DIR/adapters/claude-code/prp-implement.md"
    grep -qi "pr-context\|review.context\|review context" "$FRAMEWORK_DIR/adapters/codex/prp-implement/SKILL.md"
    grep -qi "pr-context\|review.context\|review context" "$FRAMEWORK_DIR/adapters/opencode/implement.md"
    grep -qi "pr-context\|review.context\|review context" "$FRAMEWORK_DIR/adapters/gemini/implement.toml"
    grep -qi "pr-context\|review.context\|review context" "$FRAMEWORK_DIR/adapters/antigravity/prp-implement.md"
    grep -qi "pr-context\|review.context\|review context" "$FRAMEWORK_DIR/prompts/implement.md"
}

# ─────────────────────────────────────────────
# 4. Quality enhancement parity
# ─────────────────────────────────────────────
@test "all plan files mention Technical Design" {
    grep -qi "Technical Design" "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    grep -qi "Technical Design" "$FRAMEWORK_DIR/adapters/codex/prp-plan/SKILL.md"
    grep -qi "Technical Design" "$FRAMEWORK_DIR/adapters/opencode/plan.md"
    grep -qi "Technical Design" "$FRAMEWORK_DIR/adapters/gemini/plan.toml"
    grep -qi "Technical Design" "$FRAMEWORK_DIR/adapters/antigravity/prp-plan.md"
    grep -qi "Technical Design" "$FRAMEWORK_DIR/prompts/plan.md"
}

@test "all implement files mention TDD" {
    grep -qi "TDD\|test first\|Write Test First\|RED.*GREEN" "$FRAMEWORK_DIR/adapters/claude-code/prp-implement.md"
    grep -qi "TDD\|test first\|Write Test First\|RED.*GREEN" "$FRAMEWORK_DIR/adapters/codex/prp-implement/SKILL.md"
    grep -qi "TDD\|test first\|Write test first\|RED.*GREEN" "$FRAMEWORK_DIR/adapters/opencode/implement.md"
    grep -qi "TDD\|test first\|Write test first\|RED.*GREEN" "$FRAMEWORK_DIR/adapters/gemini/implement.toml"
    grep -qi "TDD\|test first\|Write test first\|RED.*GREEN" "$FRAMEWORK_DIR/adapters/antigravity/prp-implement.md"
    grep -qi "TDD\|test first\|Write Test First\|RED.*GREEN" "$FRAMEWORK_DIR/prompts/implement.md"
}

@test "all implement files mention security checks" {
    grep -qi "security check\|SAST\|hardcoded secret" "$FRAMEWORK_DIR/adapters/claude-code/prp-implement.md"
    grep -qi "security check\|SAST\|hardcoded secret" "$FRAMEWORK_DIR/adapters/codex/prp-implement/SKILL.md"
    grep -qi "security check\|SAST\|hardcoded secret" "$FRAMEWORK_DIR/adapters/opencode/implement.md"
    grep -qi "security check\|SAST\|hardcoded secret" "$FRAMEWORK_DIR/adapters/gemini/implement.toml"
    grep -qi "security check\|SAST\|hardcoded secret" "$FRAMEWORK_DIR/adapters/antigravity/prp-implement.md"
    grep -qi "security check\|SAST\|hardcoded secret" "$FRAMEWORK_DIR/prompts/implement.md"
}

@test "all prd files mention Backward Compatibility" {
    grep -qi "Backward Compatibility" "$FRAMEWORK_DIR/adapters/claude-code/prp-prd.md"
    grep -qi "Backward Compatibility" "$FRAMEWORK_DIR/adapters/codex/prp-prd/SKILL.md"
    grep -qi "Backward Compatibility" "$FRAMEWORK_DIR/adapters/opencode/prd.md"
    grep -qi "Backward Compatibility" "$FRAMEWORK_DIR/adapters/gemini/prd.toml"
    grep -qi "Backward Compatibility" "$FRAMEWORK_DIR/adapters/antigravity/prp-prd.md"
    grep -qi "Backward Compatibility" "$FRAMEWORK_DIR/prompts/prd.md"
}

@test "all commit files mention pre-commit check" {
    grep -qi "pre-commit\|PRE-COMMIT\|Phase 0\|quality check" "$FRAMEWORK_DIR/adapters/claude-code/prp-commit.md"
    grep -qi "pre-commit\|PRE-COMMIT\|Phase 0\|quality check" "$FRAMEWORK_DIR/adapters/codex/prp-commit/SKILL.md"
    grep -qi "pre-commit\|PRE-COMMIT\|Phase 0\|quality check" "$FRAMEWORK_DIR/adapters/opencode/commit.md"
    grep -qi "pre-commit\|PRE-COMMIT\|Phase 0\|quality check" "$FRAMEWORK_DIR/adapters/gemini/commit.toml"
    grep -qi "pre-commit\|PRE-COMMIT\|Phase 0\|quality check" "$FRAMEWORK_DIR/adapters/antigravity/prp-commit.md"
    grep -qi "pre-commit\|PRE-COMMIT\|Phase 0\|quality check" "$FRAMEWORK_DIR/prompts/commit.md"
}

# ─────────────────────────────────────────────
# 5. --no-interact parity (P1)
# ─────────────────────────────────────────────
@test "all run-all files mention --no-interact" {
    grep -q "\-\-no-interact" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
    grep -q "\-\-no-interact" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    grep -q "\-\-no-interact" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    grep -q "\-\-no-interact" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    grep -q "\-\-no-interact" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
    grep -q "\-\-no-interact" "$FRAMEWORK_DIR/prompts/run-all.md"
}

# ─────────────────────────────────────────────
# 6. review-fix --severity parity (P2)
# ─────────────────────────────────────────────
@test "all review-fix files mention --severity" {
    grep -q "\-\-severity" "$FRAMEWORK_DIR/adapters/claude-code/prp-review-fix.md"
    grep -q "\-\-severity" "$FRAMEWORK_DIR/adapters/codex/prp-review-fix/SKILL.md"
    grep -q "\-\-severity" "$FRAMEWORK_DIR/adapters/opencode/review-fix.md"
    grep -q "\-\-severity" "$FRAMEWORK_DIR/adapters/gemini/review-fix.toml"
    grep -q "\-\-severity" "$FRAMEWORK_DIR/adapters/antigravity/prp-review-fix.md"
    grep -q "\-\-severity" "$FRAMEWORK_DIR/prompts/review-fix.md"
}

# ─────────────────────────────────────────────
# 7. review pr-context parity (P4)
# ─────────────────────────────────────────────
@test "all review files mention pr-context" {
    grep -qi "pr-context\|context.*detect" "$FRAMEWORK_DIR/adapters/claude-code/prp-review.md"
    grep -qi "pr-context\|context.*detect" "$FRAMEWORK_DIR/adapters/codex/prp-review/SKILL.md"
    grep -qi "pr-context\|context.*detect" "$FRAMEWORK_DIR/adapters/opencode/review.md"
    grep -qi "pr-context\|context.*detect" "$FRAMEWORK_DIR/adapters/gemini/review.toml"
    grep -qi "pr-context\|context.*detect" "$FRAMEWORK_DIR/adapters/antigravity/prp-review.md"
    grep -qi "pr-context\|context.*detect" "$FRAMEWORK_DIR/prompts/review.md"
}

# ─────────────────────────────────────────────
# 8. Negative parity — deprecated paths (P5)
# ─────────────────────────────────────────────
@test "no adapter files reference deprecated .ai-workflows/ path" {
    refute_match -r "\.ai-workflows/" "$FRAMEWORK_DIR/adapters/claude-code/"
    refute_match -r "\.ai-workflows/" "$FRAMEWORK_DIR/adapters/codex/"
    refute_match -r "\.ai-workflows/" "$FRAMEWORK_DIR/adapters/opencode/"
    refute_match -r "\.ai-workflows/" "$FRAMEWORK_DIR/adapters/gemini/"
    refute_match -r "\.ai-workflows/" "$FRAMEWORK_DIR/adapters/antigravity/"
}

# ─────────────────────────────────────────────
# 9. Cross-reference integrity parity
# ─────────────────────────────────────────────
@test "all review files use wildcard glob for report discovery" {
    grep -q "\*-report\*" "$FRAMEWORK_DIR/prompts/review.md"
    grep -qi "report\*\|report.*md" "$FRAMEWORK_DIR/adapters/codex/prp-review/SKILL.md"
    grep -qi "report\*\|report.*md" "$FRAMEWORK_DIR/adapters/opencode/review.md"
    grep -qi "report\*\|report.*md" "$FRAMEWORK_DIR/adapters/gemini/review.toml"
    grep -qi "report\*\|report.*md" "$FRAMEWORK_DIR/adapters/antigravity/prp-review.md"
}

@test "all run-all files pass --context to review" {
    grep -qi "context" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    grep -qi "context" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    grep -qi "context" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    grep -qi "context" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
    grep -qi "context" "$FRAMEWORK_DIR/prompts/run-all.md"
}

# ─────────────────────────────────────────────
# 10. Commit Success Criteria + Edge Cases parity
# ─────────────────────────────────────────────
@test "all commit files have Success Criteria" {
    grep -qi "Success Criteria" "$FRAMEWORK_DIR/adapters/claude-code/prp-commit.md"
    grep -qi "Success Criteria" "$FRAMEWORK_DIR/adapters/codex/prp-commit/SKILL.md"
    grep -qi "Success Criteria" "$FRAMEWORK_DIR/adapters/opencode/commit.md"
    grep -qi "Success Criteria" "$FRAMEWORK_DIR/adapters/gemini/commit.toml"
    grep -qi "Success Criteria" "$FRAMEWORK_DIR/adapters/antigravity/prp-commit.md"
    grep -qi "Success Criteria" "$FRAMEWORK_DIR/prompts/commit.md"
}

@test "all commit files have Edge Cases" {
    grep -qi "Edge Case" "$FRAMEWORK_DIR/adapters/claude-code/prp-commit.md"
    grep -qi "Edge Case" "$FRAMEWORK_DIR/adapters/codex/prp-commit/SKILL.md"
    grep -qi "Edge Case" "$FRAMEWORK_DIR/adapters/opencode/commit.md"
    grep -qi "Edge Case" "$FRAMEWORK_DIR/adapters/gemini/commit.toml"
    grep -qi "Edge Case" "$FRAMEWORK_DIR/adapters/antigravity/prp-commit.md"
    grep -qi "Edge Case" "$FRAMEWORK_DIR/prompts/commit.md"
}

# ─────────────────────────────────────────────
# 11. Flag name consistency parity (GAP 1)
# ─────────────────────────────────────────────
@test "all run-all files use --prp-path not --plan-path" {
    refute_match "\-\-plan-path" "$FRAMEWORK_DIR/prompts/run-all.md"
    refute_match "\-\-plan-path" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
    refute_match "\-\-plan-path" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    refute_match "\-\-plan-path" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    refute_match "\-\-plan-path" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    refute_match "\-\-plan-path" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
}

# ─────────────────────────────────────────────
# 12. TRANSITION marker parity (GAP 4)
# ─────────────────────────────────────────────
@test "all run-all files have transition instructions after commit step" {
    # Each adapter should tell AI to proceed after commit (not stop)
    grep -qi "TRANSITION\|proceed.*Step 5\|immediately proceed\|IGNORE.*suggestion" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
    grep -qi "TRANSITION\|proceed.*Step 5\|immediately proceed\|IGNORE.*suggestion" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
    grep -qi "TRANSITION\|proceed.*Step 5\|immediately proceed\|IGNORE.*suggestion" "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
    grep -qi "TRANSITION\|proceed.*Step 5\|immediately proceed\|IGNORE.*suggestion" "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
    grep -qi "TRANSITION\|proceed.*Step 5\|immediately proceed\|IGNORE.*suggestion" "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md"
    grep -qi "TRANSITION\|proceed.*Step 5\|immediately proceed" "$FRAMEWORK_DIR/prompts/run-all.md"
}

# ─────────────────────────────────────────────
# 13. v2.1.0 Content Parity — Phase Checkpoints
# ─────────────────────────────────────────────

# Helper: check section exists in all 6 locations (5 adapters + prompts)
check_all_6() {
    local pattern="$1" cmd="$2"
    grep -qi "$pattern" "$FRAMEWORK_DIR/adapters/claude-code/prp-${cmd}.md" || { echo "FAIL: claude-code/prp-${cmd}.md missing '${pattern}'"; return 1; }
    grep -qi "$pattern" "$FRAMEWORK_DIR/adapters/codex/prp-${cmd}/SKILL.md" || { echo "FAIL: codex/prp-${cmd}/SKILL.md missing '${pattern}'"; return 1; }
    grep -qi "$pattern" "$FRAMEWORK_DIR/adapters/opencode/${cmd}.md" || { echo "FAIL: opencode/${cmd}.md missing '${pattern}'"; return 1; }
    grep -qi "$pattern" "$FRAMEWORK_DIR/adapters/gemini/${cmd}.toml" || { echo "FAIL: gemini/${cmd}.toml missing '${pattern}'"; return 1; }
    grep -qi "$pattern" "$FRAMEWORK_DIR/adapters/antigravity/prp-${cmd}.md" || { echo "FAIL: antigravity/prp-${cmd}.md missing '${pattern}'"; return 1; }
    grep -qi "$pattern" "$FRAMEWORK_DIR/prompts/${cmd}.md" || { echo "FAIL: prompts/${cmd}.md missing '${pattern}'"; return 1; }
}

@test "all implement files have phase checkpoints" {
    check_all_6 "CHECKPOINT" "implement"
}

@test "all review-fix files have phase checkpoints" {
    check_all_6 "CHECKPOINT" "review-fix"
}

@test "all pr files have phase checkpoints" {
    check_all_6 "CHECKPOINT" "pr"
}

@test "all commit files have phase checkpoints" {
    check_all_6 "CHECKPOINT" "commit"
}

@test "all cleanup files have phase checkpoints" {
    check_all_6 "CHECKPOINT" "cleanup"
}

@test "all plan files have phase checkpoints" {
    check_all_6 "CHECKPOINT" "plan"
}

# ─────────────────────────────────────────────
# 14. v2.1.0 Content Parity — New Features
# ─────────────────────────────────────────────

@test "all pr files mention implementation report enrichment" {
    check_all_6 "Implementation Report\|implementation report\|REPORT_ENRICHED" "pr"
}

@test "all commit files mention plan-aware context" {
    check_all_6 "Plan-Aware\|plan-aware\|PLAN_CONTEXT\|Phase 1.5" "commit"
}

@test "all cleanup files mention manifest-first discovery" {
    check_all_6 "manifest\|MANIFEST" "cleanup"
}

@test "all cleanup files mention orphaned state cleanup" {
    check_all_6 "state file\|STATE_CLEANED\|prp-run-all.state" "cleanup"
}

@test "all run-all files mention dry-run mode" {
    check_all_6 "dry-run\|DRY_RUN\|dry.run" "run-all"
}

@test "all run-all files mention --since-last-review" {
    check_all_6 "since-last-review\|incremental.*re-verify\|INCREMENTAL_REVIEW" "run-all"
}

@test "all run-all files carry the --ralph removal warning (warn and run implement, never an error)" {
    check_all_6 "ralph was removed (prp-framework#209); running implement" "run-all"
}

# ─────────────────────────────────────────────
# 15. v2.1.0 Prompts — Tool-agnostic Placeholders
# ─────────────────────────────────────────────

@test "prompts/ use {ARGS} not \$ARGUMENTS" {
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/review.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/implement.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/review-fix.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/pr.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/commit.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/cleanup.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/run-all.md"
    refute_match '\$ARGUMENTS' "$FRAMEWORK_DIR/prompts/plan.md"
}

@test "prompts/ have no tool-specific suffixes" {
    for cmd in review implement review-fix pr commit cleanup run-all plan; do
        refute_match '\-codex' "$FRAMEWORK_DIR/prompts/${cmd}.md"
        refute_match '\-opencode' "$FRAMEWORK_DIR/prompts/${cmd}.md"
        refute_match '\-antigravity' "$FRAMEWORK_DIR/prompts/${cmd}.md"
        refute_match '\-gemini' "$FRAMEWORK_DIR/prompts/${cmd}.md"
    done
}

# ─────────────────────────────────────────────
# 16. Content-level parity — Success Criteria in all commands
# ─────────────────────────────────────────────

@test "all review files have Success Criteria" {
    check_all_6 "Success Criteria" "review"
}

@test "all implement files have Success Criteria" {
    check_all_6 "Success Criteria" "implement"
}

@test "all review-fix files have Success Criteria" {
    check_all_6 "Success Criteria" "review-fix"
}

@test "all pr files have Success Criteria" {
    check_all_6 "Success Criteria" "pr"
}

@test "all cleanup files have Success Criteria" {
    check_all_6 "Success Criteria" "cleanup"
}

@test "all run-all files have Success Criteria" {
    check_all_6 "Success Criteria" "run-all"
}

@test "all plan files have Success Criteria" {
    check_all_6 "Success Criteria\|success_criteria" "plan"
}

@test "all debug files have Success Criteria" {
    check_all_6 "Success Criteria" "debug"
}

# ─────────────────────────────────────────────
# 17. Content-level parity — Edge Cases
# ─────────────────────────────────────────────

@test "all review files have Edge Cases" {
    check_all_6 "Edge Case" "review"
}

@test "all review-fix files have Edge Cases" {
    check_all_6 "Edge Case" "review-fix"
}

@test "all pr files have Edge Cases" {
    check_all_6 "Edge Case\|Handling Edge" "pr"
}

@test "all cleanup files have Edge Cases" {
    check_all_6 "Edge Case" "cleanup"
}

@test "all run-all files have Edge Cases" {
    check_all_6 "Edge Case" "run-all"
}

# ─────────────────────────────────────────────
# 18. Artifact suffix — adapters use their own tool suffix
# ─────────────────────────────────────────────

@test "codex review uses -codex suffix" {
    grep -q "\-codex" "$FRAMEWORK_DIR/adapters/codex/prp-review/SKILL.md"
}

@test "opencode review uses -opencode suffix" {
    grep -q "\-opencode" "$FRAMEWORK_DIR/adapters/opencode/review.md"
}

@test "antigravity review uses -antigravity suffix" {
    grep -q "\-antigravity" "$FRAMEWORK_DIR/adapters/antigravity/prp-review.md"
}

@test "gemini review uses -gemini suffix" {
    grep -q "\-gemini" "$FRAMEWORK_DIR/adapters/gemini/review.toml"
}

@test "prompts review uses -{TOOL} suffix" {
    grep -q "\-{TOOL}" "$FRAMEWORK_DIR/prompts/review.md"
}

# ─────────────────────────────────────────────
# 19. Prompt drift detection — key section counts
# ─────────────────────────────────────────────

@test "prompts/ and codex have similar checkpoint counts for implement" {
    PROMPT_COUNT=$(grep -c "CHECKPOINT" "$FRAMEWORK_DIR/prompts/implement.md")
    CODEX_COUNT=$(grep -c "CHECKPOINT" "$FRAMEWORK_DIR/adapters/codex/prp-implement/SKILL.md")
    # Allow ±1 difference
    [ "$(( PROMPT_COUNT - CODEX_COUNT ))" -le 1 ] && [ "$(( CODEX_COUNT - PROMPT_COUNT ))" -le 1 ]
}

@test "prompts/ and codex have similar checkpoint counts for review-fix" {
    PROMPT_COUNT=$(grep -c "CHECKPOINT" "$FRAMEWORK_DIR/prompts/review-fix.md")
    CODEX_COUNT=$(grep -c "CHECKPOINT" "$FRAMEWORK_DIR/adapters/codex/prp-review-fix/SKILL.md")
    [ "$(( PROMPT_COUNT - CODEX_COUNT ))" -le 1 ] && [ "$(( CODEX_COUNT - PROMPT_COUNT ))" -le 1 ]
}

@test "prompts/ and codex have similar checkpoint counts for run-all" {
    PROMPT_COUNT=$(grep -c "CHECKPOINT" "$FRAMEWORK_DIR/prompts/run-all.md")
    CODEX_COUNT=$(grep -c "CHECKPOINT" "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md")
    [ "$(( PROMPT_COUNT - CODEX_COUNT ))" -le 1 ] && [ "$(( CODEX_COUNT - PROMPT_COUNT ))" -le 1 ]
}

# ─────────────────────────────────────────────
# 20. Claude Code-specific commands exist
# ─────────────────────────────────────────────
@test "claude-code has prp-rollback command" {
    [ -f "$FRAMEWORK_DIR/adapters/claude-code/prp-rollback.md" ]
}

@test "claude-code run-all has --dry-run flag" {
    grep -q "\-\-dry-run" "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
}

# ─────────────────────────────────────────────
# 21. Auto-generation infrastructure
# ─────────────────────────────────────────────
@test "adapters.yml config exists" {
    [ -f "$FRAMEWORK_DIR/adapters.yml" ]
}

@test "generate-adapters.py script exists and is valid Python" {
    [ -f "$FRAMEWORK_DIR/scripts/generate-adapters.py" ]
    python3 -m py_compile "$FRAMEWORK_DIR/scripts/generate-adapters.py"
}

@test "generate-adapters.py --dry-run lists adapters × commands files" {
    OUTPUT=$(python3 "$FRAMEWORK_DIR/scripts/generate-adapters.py" --dry-run 2>&1)
    COUNT=$(echo "$OUTPUT" | grep -c "DRY RUN")
    # Derive expected count from config
    EXPECTED=$(python3 -c "
import yaml
c = yaml.safe_load(open('$FRAMEWORK_DIR/adapters.yml'))
print(len(c['adapters']) * len(c['commands']))
")
    [ "$COUNT" -eq "$EXPECTED" ]
}

@test "adapters.yml command count equals core + marketing + bot" {
    # The three groups partition the command set; a command with an unknown group
    # would be generated into no claude-code dir and this sum would fall short.
    CORE=$(yml_core_count); MKT=$(yml_group_count marketing); BOT=$(yml_group_count bot)
    [ "$((CORE + MKT + BOT))" -eq "$(yml_cmd_count)" ]
}

@test "every adapter in adapters.yml has a generated directory" {
    for name in $(yml_eval "' '.join(c['adapters'])"); do
        [ -d "$FRAMEWORK_DIR/adapters/$name" ]
    done
    # Floor so an empty/missing `adapters:` cannot pass the loop above vacuously.
    [ "$(yml_adapter_count)" -gt 0 ]
}

@test "claude-code plan overlay exists" {
    [ -f "$FRAMEWORK_DIR/prompts/overlays/claude-code/plan.md" ]
}

@test "generate-adapters.py --adapter gemini --dry-run lists one file per command" {
    local rows="$BATS_TEST_TMPDIR/rows" sorted="$BATS_TEST_TMPDIR/sorted" dups="$BATS_TEST_TMPDIR/dups"
    local destinations="$BATS_TEST_TMPDIR/destinations"
    local output count expected gemini_dir row dest
    local prefix='  [DRY RUN] Would write: '
    output=$(python3 "$FRAMEWORK_DIR/scripts/generate-adapters.py" --adapter gemini --dry-run 2>&1)
    grep -F 'DRY RUN' <<< "$output" > "$rows"
    count=$(wc -l < "$rows")
    expected=$(yml_cmd_count)
    [ "$count" -eq "$expected" ]
    gemini_dir=$(realpath -m -- "$FRAMEWORK_DIR/adapters/gemini")
    while IFS= read -r row; do
        [[ "$row" == "$prefix"?* ]] || { echo "invalid dry-run row: $row" >&2; return 1; }
        dest=$(realpath -m -- "${row#"$prefix"}") || return 1
        [[ "$dest" == "$gemini_dir/"* ]] || { echo "destination outside Gemini adapter: $dest" >&2; return 1; }
        printf '%s\n' "$dest"
    done < "$rows" > "$destinations"
    LC_ALL=C sort "$destinations" > "$sorted"
    uniq -d "$sorted" > "$dups"
    [ ! -s "$dups" ] || { cat "$dups" >&2; return 1; }
}

@test "generate-adapters.py rejects unknown --adapter name" {
    run python3 "$FRAMEWORK_DIR/scripts/generate-adapters.py" --adapter nonexistent
    [ "$status" -ne 0 ]
}

@test "claude-code adapters use \$ARGUMENTS placeholder" {
    grep -q '\$ARGUMENTS' "$FRAMEWORK_DIR/adapters/claude-code/prp-review.md"
}

@test "gemini adapters use {{args}} placeholder" {
    grep -q '{{args}}' "$FRAMEWORK_DIR/adapters/gemini/review.toml"
}

@test "claude-code uses /prp-core:prp- tool prefix" {
    grep -q '/prp-core:prp-' "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md"
}

@test "codex uses \$prp- tool prefix" {
    grep -q '\$prp-' "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md"
}

@test "opencode uses /prp: tool prefix" {
    grep -q '/prp:' "$FRAMEWORK_DIR/adapters/opencode/run-all.md"
}

@test "gemini uses / tool prefix (no prp namespace)" {
    grep -q '`/plan' "$FRAMEWORK_DIR/adapters/gemini/run-all.toml"
}

@test "all gemini .toml files are valid TOML" {
    for f in "$FRAMEWORK_DIR"/adapters/gemini/*.toml; do
        python3 -c "
import tomllib
with open('$f', 'rb') as fh:
    tomllib.load(fh)
" || {
            echo "FAIL: Invalid TOML in $f"
            return 1
        }
    done
}

@test "generated adapters are idempotent (running twice produces same output)" {
    # Regenerate in a throwaway copy, never in the checkout: run in place, a drifted adapter
    # was rewritten (dirtying tracked files) and the next run passed on the polluted tree,
    # so the drift healed itself instead of being reported (prp-framework#131 review).
    local fw="$BATS_TEST_TMPDIR/fw"
    mkdir -p "$fw"
    cp -R "$FRAMEWORK_DIR/scripts" "$FRAMEWORK_DIR/prompts" "$FRAMEWORK_DIR/adapters" "$FRAMEWORK_DIR/adapters.yml" "$fw/"
    # --diff makes the generator name each drifted file ([CHANGED]/[NEW]).
    run python3 "$fw/scripts/generate-adapters.py" --diff
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    # Check the whole results line: skips and errors do not count as differences.
    echo "$output" | grep -qxE 'Results: [0-9]+ checked, 0 differ — no files written \(--diff\), 0 skipped, 0 errors' \
        || { echo "$output" | grep -E '\[(CHANGED|NEW)\]|WARNING|ERROR|Results:'; false; }
}

# ─────────────────────────────────────────────
# 22. Overlay output verification (from #34 review)
# ─────────────────────────────────────────────
@test "claude-code plan has XML sections from overlay" {
    grep -q '<objective>' "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    grep -q '</objective>' "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    grep -q '<context>' "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    grep -q '<process>' "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    grep -q '<success_criteria>' "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    grep -q '<verification>' "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
}

process_block() { # <file> <out>
    local file=$1 out=$2 open_count close_count open close
    if ! open_count=$(grep -cx '<process>' "$file") || [ "$open_count" -ne 1 ]; then
        printf '%s: expected exactly one <process> line\n' "$file" >&2
        return 1
    fi
    if ! close_count=$(grep -cx '</process>' "$file") || [ "$close_count" -ne 1 ]; then
        printf '%s: expected exactly one </process> line\n' "$file" >&2
        return 1
    fi
    if ! open=$(grep -nx '<process>' "$file") || ! close=$(grep -nx '</process>' "$file"); then
        printf '%s: could not locate process tags\n' "$file" >&2
        return 1
    fi
    open=${open%%:*}
    close=${close%%:*}
    if [ "$open" -ge "$close" ]; then
        printf '%s: process tags out of order\n' "$file" >&2
        return 1
    fi
    if [ "$((open + 1))" -eq "$close" ]; then
        printf '%s: empty <process> body\n' "$file" >&2
        return 1
    fi
    if ! sed -n "$((open + 1)),$((close - 1))p" "$file" > "$out"; then
        printf '%s: could not extract <process> body\n' "$file" >&2
        return 1
    fi
    if ! grep -q '[^[:space:]]' "$out"; then
        printf '%s: empty or unreadable <process> body\n' "$file" >&2
        return 1
    fi
}

@test "P1: claude-code plan skip_before removes header (no duplicate Objective)" {
    local proc="$BATS_TEST_TMPDIR/proc"
    process_block "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md" "$proc"
    refute_match '## Objective' "$proc"
}

@test "P2: process block rejects a missing closing tag" {
    local plan="$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md"
    local proc="$BATS_TEST_TMPDIR/proc"
    # Establish that removing the closing tag is what makes the scan fail.
    process_block "$plan" "$proc"
    sed '\|^</process>$|d' "$plan" > "$BATS_TEST_TMPDIR/missing-close.md"
    run process_block "$BATS_TEST_TMPDIR/missing-close.md" "$proc"
    [ "$status" -eq 1 ]
    [[ "$output" == *'expected exactly one </process> line'* ]]
}

@test "P3: process block rejects a tag-only block" {
    printf '%s\n' '<process>' '</process>' > "$BATS_TEST_TMPDIR/tags"
    run process_block "$BATS_TEST_TMPDIR/tags" "$BATS_TEST_TMPDIR/proc"
    [ "$status" -eq 1 ]
    [[ "$output" == *'empty <process> body'* ]]
}

@test "P4: process block rejects duplicate opening tags" {
    printf '%s\n' '<process>' '<process>' 'body' '</process>' > "$BATS_TEST_TMPDIR/duplicate"
    run process_block "$BATS_TEST_TMPDIR/duplicate" "$BATS_TEST_TMPDIR/proc"
    [ "$status" -eq 1 ]
    [[ "$output" == *'expected exactly one <process> line'* ]]
}

@test "P5: process block writes only the body of a well-formed block" {
    printf '%s\n' 'before' '<process>' 'body' '</process>' 'after' > "$BATS_TEST_TMPDIR/valid"
    run process_block "$BATS_TEST_TMPDIR/valid" "$BATS_TEST_TMPDIR/proc"
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/proc")" = 'body' ]
}

# ─────────────────────────────────────────────
# 23. Monorepo support
# ─────────────────────────────────────────────
@test "plan.md has monorepo detection section" {
    grep -q "Detect Monorepo" "$FRAMEWORK_DIR/prompts/plan.md"
    grep -q "\-\-package" "$FRAMEWORK_DIR/prompts/plan.md"
}

@test "implement.md has monorepo detection section" {
    grep -q "Detect Monorepo" "$FRAMEWORK_DIR/prompts/implement.md"
}

@test "run-all.md supports --package flag" {
    grep -q "\-\-package" "$FRAMEWORK_DIR/prompts/run-all.md"
    grep -q "MONOREPO_PACKAGE" "$FRAMEWORK_DIR/prompts/run-all.md"
}

@test "commit.md has monorepo scope for conventional commits" {
    grep -q "Monorepo scope" "$FRAMEWORK_DIR/prompts/commit.md"
    grep -q '{type}({package})' "$FRAMEWORK_DIR/prompts/commit.md"
}

@test "all adapters have monorepo detection in plan" {
    for adapter in claude-code codex opencode antigravity; do
        case "$adapter" in
            codex) file="$FRAMEWORK_DIR/adapters/$adapter/prp-plan/SKILL.md" ;;
            opencode) file="$FRAMEWORK_DIR/adapters/$adapter/plan.md" ;;
            *) file="$FRAMEWORK_DIR/adapters/$adapter/prp-plan.md" ;;
        esac
        grep -qi "Detect Monorepo" "$file" || {
            echo "FAIL: $adapter plan missing monorepo detection"
            return 1
        }
    done
    grep -q "Detect Monorepo" "$FRAMEWORK_DIR/adapters/gemini/plan.toml"
}

@test "all adapters have monorepo detection in implement" {
    for adapter in claude-code codex opencode antigravity; do
        case "$adapter" in
            codex) file="$FRAMEWORK_DIR/adapters/$adapter/prp-implement/SKILL.md" ;;
            opencode) file="$FRAMEWORK_DIR/adapters/$adapter/implement.md" ;;
            *) file="$FRAMEWORK_DIR/adapters/$adapter/prp-implement.md" ;;
        esac
        grep -qi "Detect Monorepo" "$file" || {
            echo "FAIL: $adapter implement missing monorepo detection"
            return 1
        }
    done
    grep -q "Detect Monorepo" "$FRAMEWORK_DIR/adapters/gemini/implement.toml"
}

@test "plan and implement have consistent monorepo types" {
    # Both should support all 5 types: pnpm, turbo, nx, lerna, yarn/npm
    for keyword in pnpm-workspace turbo.json nx.json lerna.json workspaces; do
        grep -q "$keyword" "$FRAMEWORK_DIR/prompts/plan.md" || {
            echo "FAIL: plan.md missing $keyword"
            return 1
        }
        grep -q "$keyword" "$FRAMEWORK_DIR/prompts/implement.md" || {
            echo "FAIL: implement.md missing $keyword"
            return 1
        }
    done
}

@test "all plan files carry Phase 4.1 and all run-all files handle blocked-design" {
    for f in \
        "$FRAMEWORK_DIR/prompts/plan.md" \
        "$FRAMEWORK_DIR/adapters/antigravity/prp-plan.md" \
        "$FRAMEWORK_DIR/adapters/claude-code/prp-plan.md" \
        "$FRAMEWORK_DIR/adapters/codex/prp-plan/SKILL.md" \
        "$FRAMEWORK_DIR/adapters/gemini/plan.toml" \
        "$FRAMEWORK_DIR/adapters/opencode/plan.md" \
        "$FRAMEWORK_DIR/adapters/thclaws/prp-plan/SKILL.md"; do
        grep -q "Phase 4.1: DESIGN ALTERNATIVES" "$f"
        grep -q "blocked-design" "$f"
    done
    for f in \
        "$FRAMEWORK_DIR/prompts/run-all.md" \
        "$FRAMEWORK_DIR/adapters/antigravity/prp-run-all.md" \
        "$FRAMEWORK_DIR/adapters/claude-code/prp-run-all.md" \
        "$FRAMEWORK_DIR/adapters/codex/prp-run-all/SKILL.md" \
        "$FRAMEWORK_DIR/adapters/gemini/run-all.toml" \
        "$FRAMEWORK_DIR/adapters/opencode/run-all.md" \
        "$FRAMEWORK_DIR/adapters/thclaws/prp-run-all/SKILL.md"; do
        grep -q "STOPPED: blocked-design" "$f"
        grep -q "status:escalated" "$f"
    done
}

@test "all implement adapters refuse blocked-design plans" {
    count=$(grep -rl "STOPPED: blocked-design" \
        "$FRAMEWORK_DIR/adapters/antigravity/prp-implement.md" \
        "$FRAMEWORK_DIR/adapters/claude-code/prp-implement.md" \
        "$FRAMEWORK_DIR/adapters/codex/prp-implement/SKILL.md" \
        "$FRAMEWORK_DIR/adapters/gemini/implement.toml" \
        "$FRAMEWORK_DIR/adapters/opencode/implement.md" \
        "$FRAMEWORK_DIR/adapters/thclaws/prp-implement/SKILL.md" 2>/dev/null | wc -l)
    [ "$count" -eq 6 ]
}

