#!/usr/bin/env bats
# QA verdict contract between `qa` (writes) and `done` Gate 4 (reads) — prp-framework#456.
# Runs the real fenced commands of prompts/qa.md and prompts/done.md against a stub gh
# whose comment store is a JSON file and whose -q filter runs under real jq.
#
# Requirements: bats-core, jq
# Run: bats tests/commands/qa-done-verdict.bats

load ../helpers/fence

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    WORK="$(mktemp -d)"
    mkdir -p "$WORK/bin" "$WORK/run"
    export STORE="$WORK/comments.json"
    printf '{"comments":[]}\n' > "$STORE"
    cat > "$WORK/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "issue comment")
    [ -n "${POST_FAIL:-}" ] && { echo "gh: post boom" >&2; exit 1; }
    f=""; while [ $# -gt 0 ]; do [ "$1" = "--body-file" ] && f="$2"; shift; done
    jq --rawfile b "$f" --arg a "${FAKE_ASSOC:-OWNER}" '.comments += [{authorAssociation: $a, body: $b}]' "$STORE" > "$STORE.new" || exit 1
    mv "$STORE.new" "$STORE"
    ;;
  "issue create")
    [ -n "${POST_FAIL:-}" ] && { echo "gh: create boom" >&2; exit 1; }
    echo "https://github.com/o/r/issues/8"
    ;;
  "issue view")
    # partial stdout before the failure: only the `|| VERDICT=ERROR` arm discards it
    [ -n "${VIEW_FAIL:-}" ] && { echo PASS; echo "gh: view boom" >&2; exit 1; }
    q=""; while [ $# -gt 0 ]; do [ "$1" = "-q" ] && q="$2"; shift; done
    [ -n "$q" ] || exit 1
    jq -r "$q" "$STORE"
    ;;
  *) exit 2 ;;
esac
EOF
    chmod +x "$WORK/bin/gh"
    export PATH="$WORK/bin:$PATH"
    cd "$WORK" || return 1
    extract "$ROOT/prompts/qa.md" '### 6.4 Post the Verdict' > qa.tmpl
    extract "$ROOT/prompts/qa.md" '### 6.5 Issue Creation' > create.sh
    extract "$ROOT/prompts/done.md" '### Gate 4: Vera QA' > done.sh
    [ -s qa.tmpl ] && [ -s create.sh ] && [ -s done.sh ]
}

teardown() {
    cd / || true
    rm -rf "$WORK"
}

# extract <file> <heading>: the fence with the {…} fill-ins replaced, except {verdict}
extract() {
    fence "$1" "$2" | sed -e "s|{RUN_DIR}|$WORK/run|g" -e 's|{ISSUE_NUMBER}|7|g' \
        -e 's|{REPO}|o/r|g' -e 's|{TOOL}|prp|g'
}

# post <verdict>: post it with the qa command
post() {
    sed "s|{verdict}|$1|g" qa.tmpl > qa.sh
    bash qa.sh
}

# comment <association> <body>: append a hand-written comment
comment() {
    jq --arg a "$1" --arg b "$2" '.comments += [{authorAssociation: $a, body: $b}]' "$STORE" > "$STORE.new"
    mv "$STORE.new" "$STORE"
}

# expect <verdict>: what the done command reads
expect() {
    run bash done.sh
    [ "$status" -eq 0 ]
    [ "$output" = "QA verdict: $1" ]
}

@test "V1: a pass posted by qa is read as PASS by done" {
    post 'QA PASSED'
    expect PASS
}

@test "V2: a pass with warnings posted by qa is read as PASS" {
    post 'QA PASSED (with warnings)'
    expect PASS
}

@test "V3: a failure posted by qa is read as FAIL" {
    post 'QA FAILED'
    expect FAIL
}

@test "V4: no QA comment is NONE" {
    expect NONE
}

@test "V5: a failed verdict post exits non-zero, says so on stderr and keeps the body" {
    sed 's|{verdict}|QA PASSED|g' qa.tmpl > qa.sh
    POST_FAIL=1 run bash -c 'bash qa.sh 2>err.txt'
    [ "$status" -ne 0 ]
    grep -qF "ERROR: QA verdict NOT posted to issue #7 — body kept at $WORK/run/qa-comment.md" err.txt
    grep -qF "gh issue comment 7 --body-file $WORK/run/qa-comment.md" err.txt
    [ "$(head -1 run/qa-comment.md)" = "## QA Verdict: QA PASSED" ]
    expect NONE
}

@test "V5: a failed issue creation exits non-zero, says so on stderr and keeps the body" {
    POST_FAIL=1 run bash -c 'bash create.sh 2>err.txt'
    [ "$status" -ne 0 ]
    grep -qF "ERROR: QA issue NOT created — body kept at $WORK/run/qa-issue.md" err.txt
    grep -qF "Retry: gh issue create" err.txt
    [ -s run/qa-issue.md ]
}

@test "V6: a failure after a pass is FAIL" {
    post 'QA PASSED'
    post 'QA FAILED'
    expect FAIL
}

@test "V6: a pass after a failure is PASS" {
    post 'QA FAILED'
    post 'QA PASSED'
    expect PASS
}

@test "V7: prose and non-first lines that only mention a pass are NONE" {
    comment OWNER 'The last run said QA PASSED, checking again.'
    comment OWNER '**Verdict: QA PASS 13/13**'
    comment OWNER $'Status update\n## QA Verdict: QA PASSED'
    comment OWNER '## QA Verdict: QA PASSED on staging only'
    comment OWNER ''
    run bash done.sh
    [ "$status" -eq 0 ]
    # the heading with trailing words is a QA heading with no canonical verdict
    [ "$output" = "QA verdict: UNCLEAR" ]
    jq 'del(.comments[3])' "$STORE" > "$STORE.new"
    mv "$STORE.new" "$STORE"
    expect NONE
}

@test "V8: a hand-written QA heading after a canonical pass is UNCLEAR" {
    post 'QA PASSED'
    comment OWNER '## QA re-test (Vera): PASSED'
    expect UNCLEAR
}

@test "V8: QA FAIL text after a canonical pass is UNCLEAR" {
    post 'QA PASSED'
    comment OWNER 'Ran it again on UAT: qa failed on the login page.'
    expect UNCLEAR
}

@test "V9: a canonical pass by an outsider is ignored" {
    FAKE_ASSOC=NONE post 'QA PASSED'
    expect NONE
    post 'QA FAILED'
    FAKE_ASSOC=CONTRIBUTOR post 'QA PASSED'
    expect FAIL
}

@test "V9: a member or collaborator pass counts, with trailing CR on the first line" {
    comment MEMBER $'## QA Verdict: QA PASSED\r\n\r\nbody\r'
    expect PASS
    post 'QA FAILED'
    comment COLLABORATOR $'## QA Verdict: QA PASSED (with warnings)  \nbody'
    expect PASS
}

@test "V10: a failed comment read is ERROR, not NONE" {
    VIEW_FAIL=1 run bash -c 'bash done.sh 2>err.txt'
    [ "$status" -eq 0 ]
    [ "$output" = "QA verdict: ERROR" ]
}

@test "qa and done carry the canonical verdict line in all five adapters" {
    local f n=0
    for f in claude-code/prp-qa.md codex/prp-qa/SKILL.md gemini/qa.toml opencode/qa.md thclaws/prp-qa/SKILL.md \
             claude-code/prp-done.md codex/prp-done/SKILL.md gemini/done.toml opencode/done.md thclaws/prp-done/SKILL.md; do
        grep -qF '## QA Verdict: QA PASSED (with warnings)' "$ROOT/adapters/$f" || { echo "missing in adapters/$f" >&2; return 1; }
        n=$((n + 1))
    done
    [ "$n" -eq 10 ]
}
