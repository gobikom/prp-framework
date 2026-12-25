#!/usr/bin/env bats
# `review-agents --single`: one review command, with a single-session mode.
#
# Invariant: a --single run produces no multi-agent evidence (no per-pass L2
# comment, no multi-agent footer or marker, artifact only pr-<N>-review-{TOOL}.md);
# without --single the multi-agent path is unchanged.
#
# Run: bats tests/commands/review-single.bats

PROMPTS_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)/prompts"

load ../helpers/refute-match

RA="$PROMPTS_DIR/review-agents.md"
HEADING='## Single-session mode (--single)'

# from the section heading to the next "## " heading
section() { H="$HEADING" awk '$0 == ENVIRON["H"] {f = 1; print; next} f && /^## / {exit} f' "$RA"; }

# the sequential fallback subsection of Phase 2
fallback() { awk 'index($0, "### 2.4 Fallback: Sequential Passes") == 1 {f = 1; print; next} f && /^##/ {exit} f' "$RA"; }

line_of() { grep -nF -- "$1" "$RA" | head -1 | cut -d: -f1; }

@test "review-single T1: --single runs the sequential section and writes the single-session artifact" {
    local s branch phase2 fb head phase3
    s="$(section)"
    [ -n "$s" ] || { echo "no single-session section" >&2; return 1; }
    grep -qF '| `--single` | Run every selected pass in this session' "$RA"
    grep -qF 'Save the aggregated review to `.prp-output/reviews/pr-{NUMBER}-review-{TOOL}.md`' <<< "$s"
    grep -qF 'f=".prp-output/reviews/pr-{NUMBER}-review-{TOOL}.md"' <<< "$s"
    grep -qF 'one after another: spawn no agent' <<< "$s"
    branch="$(line_of '**When `--single` is set:** skip Phase 2')"
    phase2="$(line_of '## Phase 2: Spawn Parallel Agent Subprocesses')"
    fb="$(line_of '### 2.4 Fallback: Sequential Passes')"
    head="$(grep -nxF -- "$HEADING" "$RA" | cut -d: -f1)"
    phase3="$(line_of '## Phase 3: Result Collection')"
    [ "$branch" -lt "$phase2" ]
    [ "$fb" -lt "$head" ]
    [ "$head" -lt "$phase3" ]
}

@test "review-single T2: --single with --l2-comments is refused before any work and names both flags" {
    local row
    row="$(grep -F '| `--single` with `--l2-comments` | Refused before any work' "$RA" | head -1)"
    [ -n "$row" ] || { echo "no refusal row" >&2; return 1; }
    grep -qF '`--single cannot be combined with --l2-comments: a single-session review is not multi-agent evidence`' <<< "$row"
    # the refusal sits in the input handling, ahead of the first phase
    [ "$(line_of 'Refused before any work (nothing is read')" -lt "$(line_of '## Phase 0: Context Detection')" ]
}

@test "review-single T3: the single-session section carries no multi-agent footer, marker or artifact name" {
    local s
    s="$(section)"
    # non-vacuous: the section was extracted through to its closing line
    grep -qF 'This mode never satisfies a gate that asks for the three-pass review.' <<< "$s"
    refute_match -F -- 'Generated-by: prp-review-agents' <<< "$s"
    refute_match -F -- 'tool=prp-review-agents' <<< "$s"
    refute_match -F -- 'agents-review' <<< "$s"
    refute_match -F -- 'safe-merge-review' <<< "$s"
}

@test "review-single T4: without --single the multi-agent contract strings are unchanged" {
    grep -qxF 'Generated-by: prp-review-agents v<PRP_VERSION> run=<RUN_ID> pass=<pass name>[ tier=trivial]' "$RA"
    grep -qxF '<!-- safe-merge-review: verdict=(READY_TO_MERGE|NEEDS_FIXES|CRITICAL_ISSUES) critical=<int> important=<int> agents=<csv-of [a-z0-9-] tokens, no spaces> head=<40-hex-sha> -->' "$RA"
    grep -qF "printf '\\n<!-- safe-merge-review: verdict=%s critical=%s important=%s agents=%s head=%s -->\\n'" "$RA"
    grep -qF 'REVIEW_FILE=".prp-output/reviews/pr-{NUMBER}-agents-review.md"' "$RA"
    grep -qF 'Save aggregated review to `.prp-output/reviews/pr-{NUMBER}-agents-review.md` before posting to GitHub.' "$RA"
    grep -qF '{TOOL}:review-agents 163 --l2-comments' "$RA"
    grep -qF 'ls -t .prp-output/reviews/pr-${NUMBER}-agents-review.md' "$RA"
}

@test "review-single T5: with no Agent tool and no --single the sequential fallback keeps its notice" {
    local fb
    fb="$(fallback)"
    grep -qF '**If the Agent tool is NOT available**' <<< "$fb"
    grep -qxF 'Agent tool not available — falling back to single-session sequential review.' <<< "$fb"
    grep -qxF 'Running: {TOOL}:review-agents --single {NUMBER}' <<< "$fb"
    # --single refuses --l2-comments, so the fallback must not forward it
    grep -qF 'never pass `--l2-comments` to it' <<< "$fb"
}

@test "review-single T6: every generated review stub runs review-agents --single and carries no review body" {
    local root="${PROMPTS_DIR%/prompts}" f
    [ ! -e "$PROMPTS_DIR/review.md" ]
    for f in claude-code/prp-review.md codex/prp-review/SKILL.md opencode/review.md \
             gemini/review.toml thclaws/prp-review/SKILL.md; do
        grep -qF 'This is an alias for `prp-review-agents --single`.' "$root/adapters/$f" \
            || { echo "not an alias stub: $f" >&2; return 1; }
        refute_match -E -- '^## ' "$root/adapters/$f"
    done
}

# loop guard: a prompt that told the reader to run `review` would reach
# review-agents again through the alias, so every reference names --single itself
@test "review-single T6b: no prompt names the deprecated review command" {
    refute_match -E -- '\{TOOL\}:review([^-a-z]|$)' "$PROMPTS_DIR"/*.md
}

@test "review-single T6c: the minimal preset installs the alias together with its target" {
    local row
    row="$(grep -F 'MINIMAL_CMDS="' "${PROMPTS_DIR%/prompts}/scripts/install.sh" | head -1)"
    grep -qE '[" ]prp-review[" ]' <<< "$row"
    grep -qE '[" ]prp-review-agents[" ]' <<< "$row"
}

@test "review-single: run-all uses review-agents --single and names no separate review command" {
    local f="$PROMPTS_DIR/run-all.md"
    grep -qF '| true | `{TOOL}:review-agents --single` |' "$f"
    grep -qF '| `{TOOL}:review-agents --single` | `.prp-output/reviews/pr-{PR_NUMBER}-review-{TOOL}.md` |' "$f"
    refute_match -E -- '\{TOOL\}:review([^-]|$)' "$f"
}
