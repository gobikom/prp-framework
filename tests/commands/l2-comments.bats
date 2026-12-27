#!/usr/bin/env bats
# Behaviour tests for prp-review-agents --l2-comments (prp-framework#142).
#
# The posting is two bash fences in the claude-code adapter (Step A starts the run and saves its
# values; Step C checks all three bodies, then posts). These tests extract both, stub `gh`, and run
# them as separate shells — as an agent does — with the bodies written in between (Step B).
#
# Run: bats tests/commands/l2-comments.bats

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
load ../helpers/refute-match
source "$ROOT/tests/helpers/fence.bash"
# L2_ADAPTER (prp-framework#151): which of the 7 EXPECTED_FILES this run exercises.
# tests/commands/l2-adapters-matrix.bats sets it to each of the 6 non-claude-code
# files in turn, via a nested bats run, so the whole suite below — not just the
# claude-code-specific checks review-rounds.bats used to carry — runs against
# every adapter. Defaults to claude-code for a plain, unparametrised run.
ADAPTER="$ROOT/${L2_ADAPTER:-adapters/claude-code/prp-review-agents.md}"
HEAD_SHA="0123456789abcdef0123456789abcdef01234567"

step() { # step <A|C> -> the bash fence after "**Step <X>", {NUMBER} filled in
  fence "$ADAPTER" "**Step $1"
}

setup() {
  WORK="$(mktemp -d)"
  cd "$WORK"
  git init -q . && git commit -q --allow-empty -m w   # the reviewed tree is a repo: the tracked-.prp guard (B28-B30) runs `git ls-files` at cwd
  git init -q prp && git -C prp commit -q --allow-empty -m init && git -C prp tag v9.9.9
  mkdir -p prp/scripts && cp -r "$ROOT/scripts/review" prp/scripts/   # what Phase 2.0 and Step C run from the installed framework
  ln -s "$WORK/prp" .prp
  mkdir -p .prp-output/reviews bin
  # gh stub: `pr view` prints $FAKE_HEAD (or fails with GH_FAIL=1); `pr comment` logs the body file, prints a URL
  cat > bin/gh <<'EOF'
#!/usr/bin/env bash
set -o pipefail
if [ "$1 $2" = "pr view" ]; then
  [ -n "${GH_FAIL:-}" ] && exit 1
  shift 2; j=""; while [ $# -gt 0 ]; do [ "$1" = "--json" ] && j="$2"; shift; done
  [ "$j" = "additions,deletions" ] && { [ -n "${TOTAL_FAIL:-}" ] && { echo "gh: size boom" >&2; exit 1; }; printf '%s\n' "${FAKE_TOTAL:-0}"; exit 0; }
  printf '%s\n' "$FAKE_HEAD"; exit 0
fi
if [ "$1 $2" = "api user" ]; then   # the trusted-login lookup (Phase 2.0, unchanged-head author check)
  [ -n "${USER_API_FAIL:-}" ] && { echo "gh: auth boom" >&2; exit 1; }
  printf '{"login":"%s"}\n' "${FAKE_LOGIN:-bot}" | jq -r '.login'
  exit 0
fi
if [ "$1" = "api" ] && [ "$2" = "repos/{owner}/{repo}/pulls/7/commits" ]; then   # Step C run-id arm (b): the PR's commit SHAs
  [ -n "${FAKE_COMMITS_FAIL:-}" ] && exit 1
  printf '%s\n' "${FAKE_COMMITS:-$FAKE_HEAD}"
  exit 0
fi
if [ "$1" = "api" ]; then   # the round-cap read (Phase 2.0): last lines of the PR comments
  [ -n "${API_FAIL:-}" ] && exit 1
  # apply the REAL --jq filter from the prompt to comment JSON, as `gh api --paginate --jq` does per page
  filter=""; while [ $# -gt 0 ]; do [ "$1" = "--jq" ] && filter="$2"; shift; done
  [ -n "$filter" ] || exit 1
  if [ -n "${FULLS_FAIL:-}" ]; then case "$filter" in *'Review-mode: full'*) exit 1;; esac; fi
  if [ -n "${FAKE_LISTING:-}" ]; then
    cat -- "$FAKE_LISTING"
    exit $?
  fi
  if [ -n "${FAKE_COMMENTS_JSON:-}" ]; then jq -r "$filter" "$FAKE_COMMENTS_JSON" || exit 1; exit 0; fi
  # FAKE_COMMENTS = one footer line per comment; wrap each as a multi-line body with a trailing newline
  # user.login matches the "api user" mock's default login ("bot", or $FAKE_LOGIN) so these
  # fixture comments count as trusted by default (prp-framework#228's round-cap/mode-decision
  # author filter); a test exercising the untrusted-author path sets FAKE_COMMENTS_JSON instead.
  if [ -n "${FAKE_COMMENTS:-}" ]; then jq -R -s --arg login "${FAKE_LOGIN:-bot}" 'split("\n")[:-1] | map({user: {login: $login}, body: ("Reviewed head: x\n\n### Could not verify\nNothing.\n\n" + . + "\n")})' "$FAKE_COMMENTS" | jq -r "$filter"; exit $?; fi
  # no fixture set: serve the bodies posted so far this test, as the trusted login. A real PR
  # returns the just-posted comments on the next listing too — this is what makes a run-id
  # check placed inside the posting loop refuse pass 2 (the W1 pin on check-before-loop, M5).
  if [ -s "$WORK/posted.jsonl" ]; then jq -s . "$WORK/posted.jsonl" | jq -r "$filter"; exit $?; fi
  exit 0
fi
if [ "$1 $2" = "pr comment" ]; then
  f=""; while [ $# -gt 0 ]; do [ "$1" = "--body-file" ] && f="$2"; shift; done
  [ -n "${FAIL_POST:-}" ] && grep -q "Passes run: $FAIL_POST" "$f" && exit 1
  jq -Rs --arg login "${FAKE_LOGIN:-bot}" '{user: {login: $login}, body: .}' "$f" >> "$WORK/posted.jsonl"
  echo "$f" >> "$WORK_LOG"; echo "https://github.com/o/r/pull/7#issuecomment-$(wc -l < "$WORK_LOG")"; exit 0
fi
exit 2
EOF
  chmod +x bin/gh
  # pr-risk-tier stub (agent-devops#1259): prints $FAKE_TIER (default standard); TIER_FAIL=1 prints
  # "trivial" but exits 1; a set PR_RISK_TIER_GH makes it print standard (callers must scrub it).
  cat > bin/pr-risk-tier <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$WORK/tier.calls"
[ -n "${TIER_STDERR:-}" ] && echo "$TIER_STDERR" >&2   # D-NO-FOLLOW rows (#373): proves the .err redirect ran
[ -n "${PR_RISK_TIER_GH:-}" ] && { echo standard; exit 0; }
[ -n "${TIER_FAIL:-}" ] && { echo trivial; exit 1; }
echo "${FAKE_TIER:-standard}"
EOF
  chmod +x bin/pr-risk-tier
  export PATH="$WORK/bin:$PATH" WORK_LOG="$WORK/posted.log" FAKE_HEAD="$HEAD_SHA" WORK
  : > "$WORK_LOG"
  printf '%s\n' "$HEAD_SHA" > .prp-output/reviews/pr-7-reviewed-head   # what Phase 2.0 saves
  printf 'standard\n' > .prp-output/reviews/pr-7-tier                    # what 2.0b saves (default)
  printf 'full\n\n' > .prp-output/reviews/pr-7-mode                      # what 2.0a saves (default)
  step A > stepA.sh; step C > stepC.sh
  [ -s stepA.sh ] && [ -s stepC.sh ]
}

teardown() { rm -rf "$WORK"; }

# Step B: write a well-formed body for one pass from the saved run values
body() {
  local pass="$1" sfx="" modeline; . .prp-output/reviews/pr-7-l2-run.env   # the test reads its own fixture file
  [ "${TIER:-}" = trivial ] && sfx=" tier=trivial"
  if [ "${MODE:-full}" = delta ]; then modeline="Review-mode: delta $BASE_SHA..$REVIEWED_HEAD_SHA"; else modeline="Review-mode: full"; fi
  printf 'Reviewed head: %s\nPasses run: %s\n%s\n\n### Critical Issues (0 found)\nNone.\n\n### Important Issues (0 found)\nNone.\n\n### Suggestions (0 found)\nNone.\n\n### Could not verify\nNothing.\n\nGenerated-by: prp-review-agents v%s run=%s pass=%s%s\n' \
    "$REVIEWED_HEAD_SHA" "$pass" "$modeline" "$PRP_VERSION" "$RUN_ID" "$pass" "$sfx" > ".prp-output/reviews/pr-7-l2-$pass.md"
}

start() { run env -u REVIEWED_HEAD_SHA -u L2_COMMENTS bash stepA.sh; }   # a fresh shell: nothing inherited
write_all() { for p in code-reviewer security-reviewer silent-failure-hunter; do body "$p"; done; }
post() { run bash stepC.sh; }

@test "every fence this file extracts is non-empty for \$ADAPTER (guard against a vacuous pass on a wrong or empty path)" {
  # setup() already requires stepA.sh/stepC.sh non-empty; this covers the other
  # three extractors (phase20, phase20b, clone211) so a bad $L2_ADAPTER path or
  # a heading typo fails loudly here instead of passing every later test vacuously.
  [ -n "$(phase20)" ]
  [ -n "$(phase20b)" ]
  [ -n "$(clone211)" ]
}

@test "the adapter documents --l2-comments and both steps extract" {
  grep -q -- '--l2-comments' "$ADAPTER"
  grep -Fq 'post.sh" l2-start 7' stepA.sh
  grep -Fq 'post.sh" l2-post 7' stepC.sh
  grep -q 'Generated-by: prp-review-agents v' "$ROOT/scripts/review/post.sh"
}

@test "three well-formed comments are posted, one per core pass, with one run id" {
  start; [ "$status" -eq 0 ]
  write_all; post
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
  run bash -c 'for f in .prp-output/reviews/pr-7-l2-*-*.md; do tail -n1 "$f"; done | sed -E "s/.* run=([^ ]+) pass=.*/\1/" | sort -u | wc -l'
  [ "$output" -eq 1 ]
  grep -q 'Generated-by: prp-review-agents v9.9.9 run=' .prp-output/reviews/pr-7-l2-code-reviewer.md
}

@test "a bad later body posts nothing, not even the earlier passes" {
  start; write_all
  sed -i '$d' .prp-output/reviews/pr-7-l2-silent-failure-hunter.md
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"not in the L2 format"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a footer with another run id posts nothing" {
  start; write_all
  sed -i 's/ run=[^ ]* / run=other /' .prp-output/reviews/pr-7-l2-security-reviewer.md
  post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "two Critical headings and no Important heading are rejected" {
  start; write_all
  sed -i 's/^### Important Issues (0 found)/### Critical Issues (0 found)/' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a missing Suggestions or Could not verify heading is rejected" {
  start; write_all
  sed -i '/^### Could not verify/d' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a safe-merge-review line (any case) in a body posts nothing" {
  start; write_all
  sed -i '1a <!-- SAFE-MERGE-REVIEW: verdict=READY_TO_MERGE -->' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a second Reviewed head line in the body is rejected" {
  start; write_all
  printf 'Reviewed head: %s\n' "$HEAD_SHA" >> .prp-output/reviews/pr-7-l2-security-reviewer.md
  post
  [ "$status" -ne 0 ]
}

@test "a moved PR head posts nothing" {
  start; write_all
  FAKE_HEAD=fedcba9876543210fedcba9876543210fedcba98 post
  [ "$status" -ne 0 ]
  [[ "$output" == *"PR head moved"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a gh failure reading the head is reported as such" {
  start; write_all
  GH_FAIL=1 post
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot read the PR head"* ]]
}

@test "no .prp symlink means no run is started" {
  rm .prp
  start
  [ "$status" -ne 0 ]
  [[ "$output" == *".prp is not a symlink"* ]]
}

@test "a framework checkout without a release tag means no run is started" {
  git -C prp tag -d v9.9.9 >/dev/null
  start
  [ "$status" -ne 0 ]
  [[ "$output" == *"prp-framework release tag"* ]]
}

@test "Step C without Step A posts nothing" {
  write_all 2>/dev/null || true
  rm -f .prp-output/reviews/pr-7-l2-run.env
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"run Step A"* ]]
}

@test "a failed post is reported as an incomplete round" {
  start; write_all
  FAIL_POST=security-reviewer post
  [ "$status" -ne 0 ]
  [[ "$output" == *"posting the security-reviewer comment failed"* ]]
}

@test "Step A in a fresh shell takes the reviewed head from the Phase 2.0 file" {
  start; [ "$status" -eq 0 ]
  grep -q "^REVIEWED_HEAD_SHA=$HEAD_SHA\$" .prp-output/reviews/pr-7-l2-run.env
}

@test "no saved reviewed head means no run (never re-query the PR head)" {
  rm .prp-output/reviews/pr-7-reviewed-head
  start
  [ "$status" -ne 0 ]
  [[ "$output" == *"no reviewed head saved by Phase 2.0"* ]]
}

@test "Step C cannot be replayed: a second run posts nothing" {
  start; write_all; post
  [ "$status" -eq 0 ]
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"run Step A"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
}

@test "a run file from another review (other head) posts nothing" {
  start; write_all
  printf '%s\n' fedcba9876543210fedcba9876543210fedcba98 > .prp-output/reviews/pr-7-reviewed-head
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"not from this review"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "the run file is parsed, never executed" {
  start; write_all
  printf 'touch %s/pwned\n' "$WORK" >> .prp-output/reviews/pr-7-l2-run.env
  post
  [ "$status" -ne 0 ]
  [ ! -e "$WORK/pwned" ]
}

@test "Step A clears an earlier run's bodies" {
  start; write_all
  start
  [ ! -e .prp-output/reviews/pr-7-l2-code-reviewer.md ]
}

phase20() { fence "$ADAPTER" "### 2.0 Capture the Reviewed Head"; }

@test "Phase 2.0 comes before the agents start (2.1.1)" {
  a=$(grep -n '^### 2.0 Capture the Reviewed Head' "$ADAPTER" | cut -d: -f1)
  b=$(grep -n '^### 2.1.1 ' "$ADAPTER" | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}

repo_here() { git init -q . && git commit -q --allow-empty -m pr; FAKE_HEAD=$(git rev-parse HEAD); export FAKE_HEAD; }

@test "Phase 2.0 saves the PR head when it is the local HEAD the agents read" {
  phase20 > p20.sh; repo_here
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
}

@test "Phase 2.0 refuses a PR head that is not the local HEAD (no agents, no head file)" {
  phase20 > p20.sh; repo_here
  FAKE_HEAD=fedcba9876543210fedcba9876543210fedcba98 run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not the local HEAD"* ]]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "Phase 2.0 ignores a REVIEWED_HEAD_SHA inherited from the environment" {
  phase20 > p20.sh; repo_here
  run env REVIEWED_HEAD_SHA=fedcba9876543210fedcba9876543210fedcba98 bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
}

@test "Phase 2.0 replaces an earlier round's head file (reused context, Phase 1 skipped)" {
  phase20 > p20.sh; repo_here
  printf '%s\n' fedcba9876543210fedcba9876543210fedcba98 > .prp-output/reviews/pr-7-reviewed-head
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
}

# footers of <n> distinct review runs, three comments each (the last line of each comment)
runs() { local i p; for ((i = 1; i <= $1; i++)); do for p in code-reviewer security-reviewer silent-failure-hunter; do
  printf 'Generated-by: prp-review-agents v9.9.9 run=20261021T%06dZ-%08x pass=%s\n' "$i" "$i" "$p"; done; done; }

@test "Phase 2.0 allows round 2 (one run on the PR) and saves the head" {
  phase20 > p20.sh; repo_here; runs 1 > c.txt
  FAKE_COMMENTS="$PWD/c.txt" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
}

@test "A3 R3: Phase 2.0 writes the round number: 1 with no earlier run, 2 after one" {
  phase20 > p20.sh; repo_here; : > c.txt
  FAKE_COMMENTS="$PWD/c.txt" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-round)" = 1 ]
  runs 1 > c.txt
  FAKE_COMMENTS="$PWD/c.txt" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-round)" = 2 ]
}

@test "Phase 2.0 refuses round 3 before writing the head or dispatching agents" {
  phase20 > p20.sh; repo_here; runs 2 > c.txt
  FAKE_COMMENTS="$PWD/c.txt" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
  [[ "$output" == *"round cap — no agents started"* ]]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "Phase 2.0 runs the real jq filter over paginated comment JSON" {
  phase20 > p20.sh; repo_here
  # two pages (gh --paginate applies --jq per page): a multi-line body, a plain comment and a CRLF-free footer
  # A distinct run on each page reaches the fixed cap.
  # tagged with the default trusted login ("bot") so Phase 2.0's TRUSTED_LOGIN filter
  # (FOOTERS, same as CLEAN_ROWS) keeps these rows instead of silently dropping them
  { runs 1 | jq -R -s 'split("\n")[:-1] | map({user: {login: "bot"}, body: ("review text\nmore\n" + . + "\n")})'
    runs 2 | tail -n +4 | jq -R -s 'split("\n")[:-1] | map({user: {login: "bot"}, body: ("other\n" + . + "\n")}) + [{user: {login: "bot"}, body: "LGTM"}]'; } > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
}

@test "Phase 2.0 allows round 2 with a repeated run across pages and ordinary comments" {
  phase20 > p20.sh; repo_here
  # Both pages list the same run ID, which counts once.
  # tagged with the default trusted login ("bot"), same reason as the test above
  { runs 1 | jq -R -s 'split("\n")[:-1] | map({user: {login: "bot"}, body: ("text\n" + . + "\n")}) + [{user: {login: "bot"}, body: "LGTM"}, {user: {login: "bot"}, body: "a\nb\nc"}]'
    runs 1 | jq -R -s 'split("\n")[:-1] | map({user: {login: "bot"}, body: ("text\n" + . + "\n")})'; } > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
}

@test "Phase 2.0 refuses on a comment with a null body" {
  phase20 > p20.sh; repo_here
  # tagged with the default trusted login so the TRUSTED_LOGIN filter passes it through
  # to the null-body handling this test actually exercises, instead of dropping it first
  printf '[{"user": {"login": "bot"}, "body": null}]\n' > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "Phase 2.0 refuses when the PR comments cannot be read" {
  phase20 > p20.sh; repo_here
  API_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot read the PR comments"* ]]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "Phase 2.0 counts a review footer with no well-formed run id as zero (round-guard v6: content never refuses)" {
  phase20 > p20.sh; repo_here
  printf 'Generated-by: prp-review-agents v1 run=oops pass=x\n' > c.txt
  FAKE_COMMENTS="$PWD/c.txt" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
}

@test "Phase 2.0 still refuses round 3 when a malformed footer sits among two runs" {
  phase20 > p20.sh; repo_here
  { runs 2; printf 'Generated-by: prp-review-agents v1 run=oops pass=x\n'; } > c.txt
  FAKE_COMMENTS="$PWD/c.txt" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
  [[ "$output" == *"round cap — no agents started"* ]]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "Phase 2.0 refuses when .prp is not a symlink to the framework" {
  phase20 > p20.sh; repo_here; rm .prp; mkdir .prp
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"round cap not checkable"* ]]
}

@test "Phase 2.0 fails before any agent when the head cannot be captured" {
  phase20 > p20.sh; repo_here
  GH_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot read the PR head (gh failed) — no agents started"* ]]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

# ---- unchanged-head author trust + run completeness (prp-framework#228 R1 findings) ----

clean_row() { # clean_row <login> <run> <pass> <head> [mode]  -> one well-formed 0C/0I comment object as JSON
  local login="$1" run="$2" pass="$3" head="$4" mode="${5:-Review-mode: full}"
  jq -n --arg login "$login" --arg body "Reviewed head: $head
Passes run: $pass
$mode

### Critical Issues (0 found)
None.

### Important Issues (0 found)
None.

Generated-by: prp-review-agents v9.9.9 run=$run pass=$pass
" '{user: {login: $login}, body: $body}'
}

clean_run_json() { # clean_run_json <login> <run> <head> <n_passes 1-3> -> JSON array, written by caller
  local login="$1" run="$2" head="$3" n="$4" passes=(code-reviewer security-reviewer silent-failure-hunter)
  { for ((i = 0; i < n; i++)); do clean_row "$login" "$run" "${passes[$i]}" "$head"; done; } | jq -s '.'
}

dirty_run_json() { # dirty_run_json <login> <run> <head> -> 3 passes, the first reporting 1 Important
  local login="$1" run="$2" head="$3"
  clean_run_json "$login" "$run" "$head" 3 | jq '.[0].body |= sub("### Important Issues \\(0 found\\)"; "### Important Issues (1 found)")'
}

OTHER_HEAD=1111111111111111111111111111111111111111

rounds_json() { jq -s 'add' "$@"; }   # rounds_json a.json b.json ... -> one comment array, in post order

expect_runs()    { [ "$status" -eq 0 ]; [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]; }
expect_refused() { [ "$status" -ne 0 ]; [[ "$output" == *"UNCHANGED-HEAD: refused"* ]]; [ ! -e .prp-output/reviews/pr-7-reviewed-head ]; }

# ---- B1–B14 boundary tests (prp-framework#234 + #235: one valid clean FULL round at head) ----

mixed_head_run_json() { # mixed_head_run_json <login> <run> <head> -> 3 clean passes, the second naming $OTHER_HEAD
  clean_run_json "$1" "$2" "$3" 3 | jq --arg o "$OTHER_HEAD" '.[1].body |= sub("^Reviewed head: [0-9a-f]+"; "Reviewed head: " + $o)'
}

trivial_run_json() { # trivial_run_json <login> <run> <head> [n_passes] -> clean passes, each footer ending tier=trivial
  clean_run_json "$1" "$2" "$3" "${4:-1}" | jq '.[].body |= sub("(?<p>pass=[a-z-]+)\n$"; "\(.p) tier=trivial\n")'
}

short_pass_run_json() { # short_pass_run_json <login> <run> <head> -> 3 passes with short names code/security/sfh
  local login="$1" run="$2" head="$3"
  local short_passes=(code security sfh)
  local full_passes=(code-reviewer security-reviewer silent-failure-hunter)
  { for ((i = 0; i < 3; i++)); do
      jq -n --arg login "$login" --arg body "Reviewed head: $head
Passes run: ${short_passes[$i]}
Review-mode: full

### Critical Issues (0 found)
None.

### Important Issues (0 found)
None.

Generated-by: prp-review-agents v9.9.9 run=$run pass=${short_passes[$i]}
" '{user: {login: $login}, body: $body}'
    done; } | jq -s '.'
}

trailing_mode_run_json() { # trailing_mode_run_json <login> <run> <head> -> 3 passes, line 3 has trailing prose (daa0abac shape)
  local login="$1" run="$2" head="$3"
  local passes=(code-reviewer security-reviewer silent-failure-hunter)
  { for ((i = 0; i < 3; i++)); do
      jq -n --arg login "$login" --arg body "Reviewed head: $head
Passes run: ${passes[$i]}
Review-mode: full (round 6 of 6, cap reached)

### Critical Issues (0 found)
None.

### Important Issues (0 found)
None.

Generated-by: prp-review-agents v9.9.9 run=$run pass=${passes[$i]}
" '{user: {login: $login}, body: $body}'
    done; } | jq -s '.'
}

mixed_mode_run_json() { # mixed_mode_run_json <login> <run> <head> -> 3 passes, first is full, second is delta
  local login="$1" run="$2" head="$3"
  clean_run_json "$login" "$run" "$head" 3 | jq --arg h "$head" '.[1].body |= sub("Review-mode: full"; "Review-mode: delta 0000000000000000000000000000000000000000.." + $h)'
}

duplicate_mode_run_json() { # duplicate_mode_run_json <login> <run> <head> -> 3 passes, first body has two Review-mode lines
  local login="$1" run="$2" head="$3"
  clean_run_json "$login" "$run" "$head" 3 | jq '.[0].body |= sub("### Critical Issues"; "Review-mode: full\n### Critical Issues")'
}

delta_wrong_head_run_json() { # delta_wrong_head_run_json <login> <run> <head> -> 3 passes, delta line whose second SHA is not the head
  local login="$1" run="$2" head="$3"
  clean_run_json "$login" "$run" "$head" 3 | jq '.[].body |= sub("Review-mode: full"; "Review-mode: delta 0000000000000000000000000000000000000000..1111111111111111111111111111111111111111")'
}

delta_run_json() { # delta_run_json <login> <run> <head> -> 3 passes with valid delta mode
  local login="$1" run="$2" head="$3"
  local mode="Review-mode: delta 0000000000000000000000000000000000000000..$head"
  local passes=(code-reviewer security-reviewer silent-failure-hunter)
  { for ((i = 0; i < 3; i++)); do clean_row "$login" "$run" "${passes[$i]}" "$head" "$mode"; done; } | jq -s '.'
}

@test "B1: one valid clean FULL round at this head → refused (#234)" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_refused
  [[ "$output" == *"valid clean FULL-DIFF round"* ]]
}

@test "B2: one valid clean DELTA round at this head → runs (fail-open: only FULL triggers refusal)" {
  phase20 > p20.sh; repo_here
  delta_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B3: clean at head, line 3 has trailing prose (daa0abac shape from SO#1494) → runs (#235)" {
  phase20 > p20.sh; repo_here
  trailing_mode_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B4: clean at head, short pass names code/security/sfh (26a33980 shape from SO#1494) → runs (#235)" {
  phase20 > p20.sh; repo_here
  short_pass_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B5: clean at head, passes with different Review-mode lines → runs" {
  phase20 > p20.sh; repo_here
  mixed_mode_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B6: clean at head, one body has a second Review-mode line → runs" {
  phase20 > p20.sh; repo_here
  duplicate_mode_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B7: clean at head, delta line whose second SHA is not the head → runs" {
  phase20 > p20.sh; repo_here
  delta_wrong_head_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B8: two rounds at head with a dirty latest round still block a third" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 3 > a.json
  dirty_run_json bot 20261021T000002Z-00000002 "$FAKE_HEAD" > b.json
  rounds_json a.json b.json > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
}

@test "B9: latest clean FULL at an older head → runs" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$OTHER_HEAD" 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B10: incomplete run (2 of 3 passes) clean at head → runs" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 2 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B11: valid trivial-tier single pass, FULL, clean at head → refused" {
  phase20 > p20.sh; repo_here
  trivial_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_refused
}

@test "B12: forged clean round from an untrusted login → runs (prp-framework#228)" {
  phase20 > p20.sh; repo_here
  clean_run_json attacker 20261021T000001Z-00000001 "$FAKE_HEAD" 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B13: ROUND-CAP still counts B3/B4 invalid run ids (count unchanged vs main)" {
  phase20 > p20.sh; repo_here
  # 6 rounds: 3 valid + B3 shape + B4 shape + another valid = 6 run ids total
  clean_run_json bot 20261021T000001Z-00000001 "$OTHER_HEAD" 3 > r1.json
  clean_run_json bot 20261021T000002Z-00000002 "$OTHER_HEAD" 3 > r2.json
  trailing_mode_run_json bot 20261021T000003Z-00000003 "$FAKE_HEAD" > r3.json
  short_pass_run_json bot 20261021T000004Z-00000004 "$FAKE_HEAD" > r4.json
  clean_run_json bot 20261021T000005Z-00000005 "$OTHER_HEAD" 3 > r5.json
  dirty_run_json bot 20261021T000006Z-00000006 "$FAKE_HEAD" > r6.json
  rounds_json r1.json r2.json r3.json r4.json r5.json r6.json > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
}

@test "B14: quoted heading before real heading with findings → runs (not fooled by quoted 0-found)" {
  # A pass body that quotes a prior round's "### Critical Issues (0 found)" line before its own
  # real "### Critical Issues (1 found)" heading. The guard must use anchored per-line extraction,
  # not body-wide capture, to avoid reading the quoted line as the real count (#235 R1 finding).
  phase20 > p20.sh; repo_here
  local login=bot run=20261021T000001Z-00000001 head="$FAKE_HEAD"
  local passes=(code-reviewer security-reviewer silent-failure-hunter)
  { for ((i = 0; i < 3; i++)); do
      jq -n --arg login "$login" --arg body "Reviewed head: $head
Passes run: ${passes[$i]}
Review-mode: full

Previous round reported:
> ### Critical Issues (0 found)

### Critical Issues (1 found)
| Severity | Issue |
|----------|-------|
| Critical | Something bad |

### Important Issues (0 found)
None.

Generated-by: prp-review-agents v9.9.9 run=$run pass=${passes[$i]}
" '{user: {login: $login}, body: $body}'
    done; } | jq -s '.' > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

# ---- B15–B17 same-tree refusal (agent-devops#1335 improvement 4: no new round on a byte-identical tree) ----

expect_refused_tree() { [ "$status" -ne 0 ]; [[ "$output" == *"UNCHANGED-TREE: refused"* ]]; [ ! -e .prp-output/reviews/pr-7-reviewed-head ]; }

@test "B15: latest clean FULL round at an older head with the SAME tree (empty re-queue commit) → refused" {
  phase20 > p20.sh; repo_here
  CLEAN_HEAD="$FAKE_HEAD"
  git commit -q --allow-empty -m requeue; FAKE_HEAD=$(git rev-parse HEAD); export FAKE_HEAD   # new head, same tree
  [ "$(git rev-parse "$CLEAN_HEAD^{tree}")" = "$(git rev-parse "$FAKE_HEAD^{tree}")" ]
  clean_run_json bot 20261021T000001Z-00000001 "$CLEAN_HEAD" 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_refused_tree
  [[ "$output" == *"$CLEAN_HEAD"* ]]
}

@test "B16: latest clean FULL round at an older head whose tree DIFFERS → runs" {
  phase20 > p20.sh; repo_here
  CLEAN_HEAD="$FAKE_HEAD"
  echo change > f.txt; git add f.txt; git commit -q -m change; FAKE_HEAD=$(git rev-parse HEAD); export FAKE_HEAD
  clean_run_json bot 20261021T000001Z-00000001 "$CLEAN_HEAD" 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B17: same tree and a dirty latest round hits the cap, not the unchanged-tree rule" {
  phase20 > p20.sh; repo_here
  CLEAN_HEAD="$FAKE_HEAD"
  git commit -q --allow-empty -m requeue; FAKE_HEAD=$(git rev-parse HEAD); export FAKE_HEAD
  clean_run_json bot 20261021T000001Z-00000001 "$CLEAN_HEAD" 3 > a.json
  dirty_run_json bot 20261021T000002Z-00000002 "$CLEAN_HEAD" > b.json
  rounds_json a.json b.json > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
}

# ---- additional guard tests (kept from #228/#233, adapted to one-clean-round rule) ----

@test "Phase 2.0 fails closed at the cap check when the trusted-login lookup fails" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 3 > c.json
  FAKE_LOGIN=bot USER_API_FAIL=1 FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"round cap not checkable"* ]]
}

@test "Phase 2.0 orders rounds by run ID before deciding which refusal applies" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 3 > a.json
  clean_run_json bot 20261021T000002Z-00000002 "$FAKE_HEAD" 3 > b.json
  dirty_run_json bot 20261021T000003Z-00000003 "$FAKE_HEAD" > d.json
  rounds_json d.json a.json b.json > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
}

@test "Phase 2.0 runs when the latest round's passes name different heads" {
  phase20 > p20.sh; repo_here
  mixed_head_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "Phase 2.0 runs when a trivial-tier round has more than its one pass (not a complete trivial round)" {
  phase20 > p20.sh; repo_here
  trivial_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 2 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

# ---- P2 batch (#237, #229 b, #225 M2): Phase 2.0 diagnostics and cleanup; every refusal outcome is unchanged ----

@test "B18: clean-at-head round with a repeated Critical heading is not clean (999 path) → runs (#237)" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 3 \
    | jq '.[0].body |= sub("### Critical Issues \\(0 found\\)"; "### Critical Issues (0 found)\n### Critical Issues (0 found)")' > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "B19: clean-at-head round with no Important heading is not clean (999 path) → runs (#237)" {
  phase20 > p20.sh; repo_here
  clean_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" 3 \
    | jq '.[0].body |= sub("### Important Issues \\(0 found\\)\nNone.\n"; "")' > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
}

@test "P2-9: a round that is not clean names its reason on stderr only; stdout and the outcome are unchanged (#237)" {
  phase20 > p20.sh; repo_here
  dirty_run_json bot 20261021T000001Z-00000001 "$FAKE_HEAD" > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" env -u REVIEWED_HEAD_SHA bash p20.sh > out.txt 2> err.txt
  [ "$(cat .prp-output/reviews/pr-7-reviewed-head)" = "$FAKE_HEAD" ]
  grep -qxF "REVIEWED_HEAD_SHA=$FAKE_HEAD ROUND=2" out.txt
  grep -qF 'note: round 20261021T000001Z-00000001 not clean: pass code-reviewer reports Critical=0 Important=1' err.txt
  refute_match 'note:' out.txt
}

@test "P2-2a: Phase 2.0 warns on stderr when its own gh login is unreadable, and still fails closed at the cap (#229 b)" {
  phase20 > p20.sh; repo_here
  USER_API_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"WARNING: cannot read our own gh login — unchanged-head check skipped (fail-open)"* ]]
  [[ "$output" == *"round cap not checkable"* ]]
  [[ "$output" == *"(fail-open): gh: auth boom"* ]]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "P2-2c: Phase 2.0 names a failed tree lookup on stderr and still runs the review; a plain tree difference stays silent (fail-open arm)" {
  phase20 > p20.sh; repo_here
  CLEAN_HEAD="$FAKE_HEAD"
  echo change > f.txt; git add f.txt; git commit -q -m change; FAKE_HEAD=$(git rev-parse HEAD); export FAKE_HEAD
  clean_run_json bot 20261021T000001Z-00000001 "$CLEAN_HEAD" 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
  [[ "$output" != *"WARNING: cannot read the tree"* ]]
  clean_run_json bot 20261021T000001Z-00000001 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 3 > c.json
  FAKE_LOGIN=bot FAKE_COMMENTS_JSON="$PWD/c.json" run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
  [[ "$output" == *"WARNING: cannot read the tree of $FAKE_HEAD or of aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (git rev-parse failed) — unchanged-tree check skipped, the review runs"* ]]
}

@test "P2-12a: Phase 2.0 removes an earlier round's invariants file, so the Round Check never compares it (#225 M2)" {
  phase20 > p20.sh; repo_here
  printf 'head %s\nfamily-x\n' "$FAKE_HEAD" > .prp-output/reviews/pr-7-round-invariants
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  expect_runs
  [ ! -e .prp-output/reviews/pr-7-round-invariants ]
}

# 2.1.1 makes the clone through review-clone.sh (#252, PR-B): a private per-run root under
# $XDG_CACHE_HOME/prp-review-<uid>, never a git worktree of the author repo. Point the cache
# at the test dir so no test touches the real one.
clonedir() { printf '%s\n' "$output" | sed -n 's/^REVIEW_CLONE=//p' | tail -n1; }

@test "2.1.1 registers no worktree and leaves unrelated worktrees with missing directories registered" {
  phase20 > p20.sh; clone211 > c211.sh; repo_here
  run env -u REVIEWED_HEAD_SHA bash p20.sh; [ "$status" -eq 0 ]
  git worktree add -q --detach "$PWD/other" HEAD && mv other other.moved   # e.g. on an unmounted disk
  before=$(git worktree list --porcelain)
  mkdir -p s; run env XDG_CACHE_HOME="$PWD/s" bash c211.sh; [ "$status" -eq 0 ]
  [ "$(git worktree list --porcelain)" = "$before" ]
  git worktree list --porcelain | grep -q "^worktree $PWD/other\$"
  [[ "$(clonedir)" == "$PWD/s/prp-review-$(id -u)/run."*/clone ]]
}

@test "2.1.1 clones differ between repos for the same PR number" {
  clone211 > c211.sh
  mkdir -p a b s
  for r in a b; do (cd $r && git init -q . && git commit -q --allow-empty -m $r && ln -s "$WORK/prp" .prp && mkdir -p .prp-output/reviews && git rev-parse HEAD > .prp-output/reviews/pr-7-reviewed-head); done
  run bash -c "cd a && XDG_CACHE_HOME='$PWD/s' bash ../c211.sh"; [ "$status" -eq 0 ]; ca=$(clonedir)
  run bash -c "cd b && XDG_CACHE_HOME='$PWD/s' bash ../c211.sh"; [ "$status" -eq 0 ]; cb=$(clonedir)
  [ -n "$ca" ] && [ -n "$cb" ] && [ "$ca" != "$cb" ]
  [ "$(git -C "$ca" rev-parse HEAD)" = "$(git -C a rev-parse HEAD)" ]
  [ "$(git -C "$cb" rev-parse HEAD)" = "$(git -C b rev-parse HEAD)" ]
}

clone211() { fence "$ADAPTER" "### 2.1.1 "; }

@test "2.1.1 clones the agents' tree at the saved head even when HEAD moved after Phase 2.0" {
  phase20 > p20.sh; clone211 > c211.sh; repo_here
  run env -u REVIEWED_HEAD_SHA bash p20.sh; [ "$status" -eq 0 ]
  saved=$FAKE_HEAD
  git commit -q --allow-empty -m moved            # the shared checkout moves on
  mkdir -p s; run env XDG_CACHE_HOME="$PWD/s" bash c211.sh
  [ "$status" -eq 0 ]
  [ "$(git -C "$(clonedir)" rev-parse HEAD)" = "$saved" ]
  [[ "$output" == *"REVIEW_CLONE_ID="* ]]
}

@test "2.1.1 runs again in a later round with a fresh clone, never the earlier one" {
  phase20 > p20.sh; clone211 > c211.sh; repo_here
  run env -u REVIEWED_HEAD_SHA bash p20.sh; [ "$status" -eq 0 ]
  mkdir -p s
  run env XDG_CACHE_HOME="$PWD/s" bash c211.sh; [ "$status" -eq 0 ]; first=$(clonedir)
  touch "$first/stale"                              # the earlier round was never cleaned up
  run env XDG_CACHE_HOME="$PWD/s" bash c211.sh; [ "$status" -eq 0 ]; second=$(clonedir)
  [ -n "$second" ] && [ "$second" != "$first" ]
  [ ! -e "$second/stale" ]
  [ "$(git -C "$second" rev-parse HEAD)" = "$FAKE_HEAD" ]
}

@test "2.1.1 starts no clone without a head saved by Phase 2.0" {
  clone211 > c211.sh; repo_here; rm -f .prp-output/reviews/pr-7-reviewed-head
  mkdir -p s; run env XDG_CACHE_HOME="$PWD/s" bash c211.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"no reviewed head saved by Phase 2.0"* ]]
  [ -z "$(ls s)" ]
}

@test "--l2-comments implies no artifact commit (documented flag mapping)" {
  grep -q -- '`--l2-comments` → `L2_COMMENTS=1` and `NO_COMMIT=1`' "$ADAPTER"
}

# ---- risk tier (agent-devops#1259) ---------------------------------------------------------------
phase20b() { fence "$ADAPTER" "### 2.0b Risk Tier"; }
trivial_run() { printf 'trivial\n' > .prp-output/reviews/pr-7-tier; export FAKE_TIER=trivial; start; }

@test "2.0b saves trivial only when pr-risk-tier prints trivial at the reviewed head" {
  phase20b > p20b.sh; rm -f .prp-output/reviews/pr-7-tier
  FAKE_TIER=trivial run bash p20b.sh
  [ "$status" -eq 0 ]; [ "$(cat .prp-output/reviews/pr-7-tier)" = trivial ]
  grep -qx -- "--head $HEAD_SHA 7" "$WORK/tier.calls"
}

@test "2.0b saves standard on standard, an error, a missing tool, or an inherited PR_RISK_TIER_GH" {
  phase20b > p20b.sh
  FAKE_TIER=standard run bash p20b.sh; [ "$(cat .prp-output/reviews/pr-7-tier)" = standard ]
  TIER_FAIL=1 run bash p20b.sh; [ "$(cat .prp-output/reviews/pr-7-tier)" = standard ]
  FAKE_TIER=trivial PR_RISK_TIER_GH=/evil/gh run bash p20b.sh; [ "$(cat .prp-output/reviews/pr-7-tier)" = trivial ]   # scrubbed: the stub saw no override
  rm bin/pr-risk-tier   # and no real one either: a PATH with only the stubs and the system dirs
  FAKE_TIER=trivial PATH="$WORK/bin:/usr/bin:/bin" run bash p20b.sh; [ "$status" -eq 0 ]; [ "$(cat .prp-output/reviews/pr-7-tier)" = standard ]
}

@test "2.0b comes after Phase 2.0 and before the agents start (2.1.1)" {
  a=$(grep -n '^### 2.0 Capture' "$ADAPTER" | cut -d: -f1); b=$(grep -n '^### 2.0b Risk Tier' "$ADAPTER" | cut -d: -f1)
  c=$(grep -n '^### 2.1.1 ' "$ADAPTER" | cut -d: -f1)
  [ -n "$b" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]
}

@test "Step A records the tier; no saved tier means no run" {
  trivial_run; [ "$status" -eq 0 ]; grep -qx 'TIER=trivial' .prp-output/reviews/pr-7-l2-run.env
  rm .prp-output/reviews/pr-7-tier; start
  [ "$status" -ne 0 ]; [[ "$output" == *"no tier saved by 2.0b"* ]]
}

@test "a trivial run posts exactly one code-reviewer comment with tier=trivial" {
  trivial_run; body code-reviewer; post
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 1 ]
  [ "$(tail -n1 .prp-output/reviews/pr-7-l2-code-reviewer.md | sed -E 's/.* (pass=.*)/\1/')" = "pass=code-reviewer tier=trivial" ]
}

@test "a trivial run whose classifier now says standard posts nothing" {
  trivial_run; body code-reviewer
  FAKE_TIER=standard post
  [ "$status" -ne 0 ]; [[ "$output" == *"no longer says trivial"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a trivial run with the classifier failing or missing posts nothing" {
  trivial_run; body code-reviewer
  TIER_FAIL=1 post; [ "$status" -ne 0 ]; [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  rm bin/pr-risk-tier
  PATH="$WORK/bin:/usr/bin:/bin" post; [ "$status" -ne 0 ]; [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a tier=trivial footer in a standard run is rejected" {
  start; write_all
  sed -i '$ s/$/ tier=trivial/' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]; [[ "$output" == *"footer"* ]]; [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a trivial run's footer without tier=trivial is rejected" {
  trivial_run; body code-reviewer
  sed -i '$ s/ tier=trivial$//' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]; [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "a run file whose TIER is edited to something else posts nothing" {
  start; write_all
  sed -i 's/^TIER=standard$/TIER=lite/' .prp-output/reviews/pr-7-l2-run.env
  post
  [ "$status" -ne 0 ]; [[ "$output" == *"not a valid run file"* ]]
}

# --- pass timebox (prp-framework#151 AC2, SO#1508): a timeboxed body is void, Step C posts nothing ---

timeboxed() { # timeboxed <pass> [link]: rewrite one body so its Could not verify says the pass was timeboxed
  local f=".prp-output/reviews/pr-7-l2-$1.md" link="${2:-}"
  { sed -n '1,/^### Could not verify$/p' "$f"; printf 'Pass timeboxed: 1 probe(s) not completed: bats\n'; [ -n "$link" ] && printf 'Follow-up: %s\n' "$link"
    printf '\n'; tail -n1 "$f"; } > t.md && mv t.md "$f"
}

@test "a timeboxed body posts nothing and leaves the run file for the re-run" {
  start; write_all; timeboxed security-reviewer
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"timeboxed pass, void: round incomplete; the Re-run allowance is used only in 3.0"* ]]
  [[ "$output" == *"pass timeboxed: the pass is void"* ]]
  [ ! -s "$WORK_LOG" ]
  [ -f .prp-output/reviews/pr-7-l2-run.env ]
}

@test "two void passes are both named in one FATAL, and the run file is kept" {
  start; write_all; timeboxed security-reviewer; timeboxed silent-failure-hunter
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"bad pass(es): security-reviewer silent-failure-hunter"* ]]
  [ ! -s "$WORK_LOG" ]
  [ -f .prp-output/reviews/pr-7-l2-run.env ]
}

@test "a check-body error (exit 2) is not reported as a void pass to re-run" {
  start; write_all
  f=".prp-output/reviews/pr-7-l2-code-reviewer.md"
  { sed -n '1,/^### Could not verify$/p' "$f"; printf 'bad \xff byte\n\n'; tail -n1 "$f"; } > t.md && mv t.md "$f"
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"check-body error, fix the body or the environment, do not re-run blindly"* ]]
  [[ "$output" != *"timeboxed pass, void"* ]]
  [ ! -s "$WORK_LOG" ]
}

@test "a timebox mention in any markup posts nothing without a link" {
  start; write_all
  f=".prp-output/reviews/pr-7-l2-security-reviewer.md"
  { sed -n '1,/^### Could not verify$/p' "$f"; printf '## **Pass** time-boxed\n\n'; tail -n1 "$f"; } > t.md && mv t.md "$f"
  post
  [ "$status" -ne 0 ]
  [ ! -s "$WORK_LOG" ]
}

@test "a timeboxed body with a follow-up issue link still posts nothing" {
  start; write_all; timeboxed security-reviewer https://github.com/o/r/issues/12
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"timeboxed pass, void: round incomplete; the Re-run allowance is used only in 3.0"* ]]
  [ ! -s "$WORK_LOG" ]
}

@test "Step C posts nothing when the installed framework scripts cannot be found" {
  start; write_all; rm -rf prp/scripts
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot find the installed prp-framework scripts"* ]]
  [ ! -s "$WORK_LOG" ]
}

# The next two tests moved here from tests/commands/review-rounds.bats
# (prp-framework#151): both used to hardcode $ADAPTER to claude-code, so the
# behaviour they pin — the pass-deadline-mint FATAL guard actually aborting,
# and the round-cap guard running before the reviewed head is saved — was
# never exercised against the other 6 files. Moving them here, under the
# parametrised $ADAPTER, closes that gap the same way the rest of this file
# does: tests/commands/l2-adapters-matrix.bats runs this whole suite once per
# EXPECTED_FILES entry.

@test "the pass-deadline-mint FATAL guard actually aborts closed: script failure and a broken .prp symlink (round-6 Important)" {
  guard="$BATS_TEST_TMPDIR/guard.sh"
  fence "$ADAPTER" "### 2.2.0 Pass Budget" | sed 's|{PRP_DIR}|$(readlink -f .prp)|g' > "$guard"   # {PRP_DIR} is what 2.1.1 printed (#252 PR-B)
  [ -s "$guard" ]
  grep -qE -- 'FATAL: cannot mint the pass deadline' "$guard"
  grep -qE -- 'echo "PASS_DEADLINE=\$PASS_DEADLINE"' "$guard"

  work="$BATS_TEST_TMPDIR/work"
  mkdir -p "$work"
  git init -q "$work" && git -C "$work" commit -q --allow-empty -m w   # the reviewed tree is a repo; .prp inside it stays untracked, so the tracked-guard (B28) lets the mint proceed

  # Failure mode 1: pass-budget.sh itself exits non-zero (forced bad budget).
  ln -s "$ROOT" "$work/.prp"
  run bash -c "cd \"$work\" && PRP_PASS_BUDGET_SECS=abc bash \"$guard\""
  rm -f "$work/.prp"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FATAL: cannot mint the pass deadline — no agents started"* ]]

  # Failure mode 2: .prp is a broken symlink (script path under it doesn't exist).
  ln -s "$BATS_TEST_TMPDIR/does-not-exist" "$work/.prp"
  run bash -c "cd \"$work\" && bash \"$guard\""
  rm -f "$work/.prp"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FATAL: cannot mint the pass deadline — no agents started"* ]]

  # Success path: still mints the deadline AND now prints it (the regression
  # this test closes — a prior fix silently dropped the echo).
  ln -s "$ROOT" "$work/.prp"
  run bash -c "cd \"$work\" && bash \"$guard\""
  rm -f "$work/.prp"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS_DEADLINE="* ]]
  [[ "$output" =~ PASS_DEADLINE=[0-9]+ ]]
}

@test "the round-cap guard runs in Phase 2.0 before the reviewed head is saved" {
  # Plain line numbers, not a fence extraction — verified this does not need
  # fence()/tomllib decoding: unlike a multi-line bash fence, a single-line
  # grep match on gemini's raw .toml is byte-identical to the decoded prompt
  # text for both patterns below (the TOML escaping only affects embedded
  # backslash-newline continuations, not the matched substrings themselves).
  # both now live in scripts/review/prepare.sh, which the 2.0 fence calls before 2.0a, 2.0b and the agents
  local script="$ROOT/scripts/review/prepare.sh"
  g=$(grep -n 'round-guard.sh" --cap 2' "$script" | head -1 | cut -d: -f1)
  h=$(grep -n "> \"\$D/pr-\$PR-reviewed-head\"" "$script" | head -1 | cut -d: -f1)
  [ -n "$g" ] && [ -n "$h" ] && [ "$g" -lt "$h" ]
  a=$(grep -nF 'prepare.sh" head {NUMBER}' "$ADAPTER" | cut -d: -f1)
  b=$(grep -nF 'prepare.sh" mode {NUMBER}' "$ADAPTER" | cut -d: -f1)
  c=$(grep -nF 'prepare.sh" tier {NUMBER}' "$ADAPTER" | cut -d: -f1)
  d=$(grep -n '^### 2.1.1 ' "$ADAPTER" | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ -n "$d" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ]
}

# --- 2.0a Review Mode Decision (review-diet plan PR-3 v1.3) ---

phase20a() { fence "$ADAPTER" "### 2.0a Review Mode Decision"; }

# One fake PR comment whose body is "Reviewed head: <head>\nReview-mode: <mode-line>\n...".
# mode-line is "full" (so it is also a valid LAST_FULL candidate for G2) or omitted ("" -> a
# plain line that is neither full nor delta, so G2 never picks it as LAST_FULL).
fake_mode_comment() {
  local head="$1" modeline="${2:-full}"
  # user.login must match the "api user" mock's default login ("bot", or $FAKE_LOGIN when the
  # caller set it) — 2.0a's own TRUSTED_LOGIN filter (prp-framework#228) now excludes any comment
  # whose author doesn't match, same as Phase 2.0's CLEAN_ROWS check.
  # Line 2 is "Passes run: ..." (the real posted-body shape) so 2.0a's split("\n")[2] reader
  # for Review-mode exercises the same index as production comments.
  jq -n --arg b "Reviewed head: $head
Passes run: code-reviewer
Review-mode: $modeline

### Could not verify
Nothing.
" --arg login "${FAKE_LOGIN:-bot}" '[{user: {login: $login}, body: $b}]' > "$WORK/comments.json"
  export FAKE_COMMENTS_JSON="$WORK/comments.json"
}

run_20a() { # run 2.0a in $WORK with REVIEWED_HEAD_SHA already saved to pr-7-reviewed-head
  phase20a > p20a.sh
  run env -u REVIEWED_HEAD_SHA bash p20a.sh
}

@test "a well-formed delta line is accepted (G1 ancestor + G2 under 40%)" {
  repo_here
  SHA0="$FAKE_HEAD"
  printf 'line1\n' > f.txt; git add f.txt; git commit -q -m c1; printf 'line1\nline2\n' >> f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = delta ]
  [ "$(sed -n 2p .prp-output/reviews/pr-7-mode)" = "$SHA0" ]
}

@test "a rebase (base not an ancestor) is forced to full" {
  git init -q .
  git commit -q --allow-empty -m c0; SHA0=$(git rev-parse HEAD)
  git checkout -q --orphan newroot
  git commit -q --allow-empty -m c1; SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
  [ -z "$(sed -n 2p .prp-output/reviews/pr-7-mode)" ]
}

@test "a 40% overflow (cumulative delta too large) is forced to full" {
  repo_here
  SHA0="$FAKE_HEAD"
  seq 1 50 > f.txt; git add f.txt; git commit -q -m c1
  seq 51 100 > f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  # SHA0..SHA1 adds f.txt with 50 lines = 50 changed; 50 > 40% of FAKE_TOTAL=100 (40) -> overflow
  FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
  [ -z "$(sed -n 2p .prp-output/reviews/pr-7-mode)" ]
}

@test "2.0a forces full when pr-risk-tier is missing from PATH, even when G1/G2 would allow delta (gate-tier-forces-full)" {
  repo_here
  SHA0="$FAKE_HEAD"
  printf 'line1\n' > f.txt; git add f.txt; git commit -q -m c1; printf 'line1\nline2\n' >> f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  rm -f bin/pr-risk-tier
  phase20a > p20a.sh
  FAKE_TOTAL=100 PATH="$WORK/bin:/usr/bin:/bin" run env -u REVIEWED_HEAD_SHA bash p20a.sh
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
}

@test "2.0a forces full when pr-risk-tier is installed but the --rounds call errors, even when G1/G2 would allow delta (gate-tier-forces-full)" {
  repo_here
  SHA0="$FAKE_HEAD"
  printf 'line1\n' > f.txt; git add f.txt; git commit -q -m c1; printf 'line1\nline2\n' >> f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  TIER_FAIL=1 FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
  grep -q -- '--rounds 7' "$WORK/tier.calls"
}

git_numstat_fails() { # replace git with a shim that fails `git diff --numstat` and forwards everything else
  local real; real=$(command -v git)
  printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = --numstat ] && { echo "fatal: numstat shim" >&2; exit 128; }; done\nexec %q "$@"\n' "$real" > bin/git
  chmod +x bin/git
}

@test "P2-1: 2.0a forces full when git diff --numstat fails; a working numstat still gives delta (#229 a)" {
  repo_here
  SHA0="$FAKE_HEAD"
  printf 'line1\n' > f.txt; git add f.txt; git commit -q -m c1; printf 'line1\nline2\n' >> f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = delta ]
  [[ "$output" != *"WARNING"* ]]
  git_numstat_fails
  FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
  [ -z "$(sed -n 2p .prp-output/reviews/pr-7-mode)" ]
  [[ "$output" == *"WARNING: git diff --numstat $SHA0..$SHA1 failed: fatal: numstat shim — Review-mode stays full"* ]]
}

@test "P2-2b: 2.0a warns on stderr when its own gh login is unreadable, and the mode stays full (#229 b)" {
  repo_here
  SHA0="$FAKE_HEAD"
  printf 'line1\n' > f.txt; git add f.txt; git commit -q -m c1; printf 'line1\nline2\n' >> f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  USER_API_FAIL=1 FAKE_TOTAL=100 run_20a
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
  [[ "$output" == *"WARNING: cannot read our own gh login — review-mode delta check skipped (fail-open to full): gh: auth boom"* ]]
}

# ---- P2 round 1: every 2.0a arm that lands on full because a TOOL failed names itself on stderr; a legitimate "no" stays silent ----

g2_setup() { # two commits, a prior full round at SHA0, saved head SHA1; delta would be allowed when nothing fails
  repo_here
  SHA0="$FAKE_HEAD"
  printf 'line1\n' > f.txt; git add f.txt; git commit -q -m c1; printf 'line1\nline2\n' >> f.txt; git commit -aq -m c2
  SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
}

git_mergebase_fails() { # git shim: `git merge-base` exits 128 (a tool failure, not "not an ancestor"); the rest is forwarded
  local real; real=$(command -v git)
  printf '#!/usr/bin/env bash\n[ "$1" = merge-base ] && { echo "fatal: merge-base shim" >&2; exit 128; }\nexec %q "$@"\n' "$real" > bin/git
  chmod +x bin/git
}

expect_full() { [ "$status" -eq 0 ]; [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]; [ -z "$(sed -n 2p .prp-output/reviews/pr-7-mode)" ]; }

@test "G2-W1: pr-risk-tier missing names itself and stays full; a gate-tier answer of 2 is a silent full (control)" {
  g2_setup
  rm -f bin/pr-risk-tier
  phase20a > p20a.sh
  FAKE_TOTAL=100 PATH="$WORK/bin:/usr/bin:/bin" run env -u REVIEWED_HEAD_SHA bash p20a.sh
  expect_full
  [[ "$output" == *"WARNING: pr-risk-tier is not installed — gate tier unknown, Review-mode stays full"* ]]
  printf '#!/usr/bin/env bash\necho 2\n' > bin/pr-risk-tier; chmod +x bin/pr-risk-tier
  FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" != *"WARNING"* ]]
}

@test "G2-W2: pr-risk-tier --rounds failing names itself with its first error line and stays full" {
  g2_setup
  printf '#!/usr/bin/env bash\necho "tier boom" >&2\nexit 3\n' > bin/pr-risk-tier; chmod +x bin/pr-risk-tier
  FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" == *"WARNING: pr-risk-tier --rounds failed: tier boom — gate tier unknown, Review-mode stays full"* ]]
}

@test "G2-W3: a failed PR-comments listing names itself and stays full" {
  g2_setup
  API_FAIL=1 FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" == *"WARNING: cannot read the PR comments (gh api failed) — Review-mode stays full"* ]]
}

@test "G2-W4: a failed last-full listing names itself and stays full" {
  g2_setup
  FULLS_FAIL=1 FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" == *"WARNING: cannot read the PR comments for the last full round (gh api failed) — Review-mode stays full"* ]]
}

@test "G2-W5: git merge-base failing (exit 128) names itself and stays full; a plain not-an-ancestor stays silent (control)" {
  g2_setup
  git_mergebase_fails
  FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" == *"WARNING: git merge-base --is-ancestor failed (exit 128) for $SHA0 — Review-mode stays full"* ]]
  rm -f bin/git
  fake_mode_comment "$SHA1" full   # PREV equals the head: the legitimate "no" before any ancestor test
  FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" != *"WARNING"* ]]
}

@test "G2-W6: a failed PR size lookup and a non-numeric size name themselves and stay full" {
  g2_setup
  TOTAL_FAIL=1 FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" == *"WARNING: cannot read the PR size (gh pr view failed: gh: size boom) — Review-mode stays full"* ]]
  FAKE_TOTAL=abc run_20a
  expect_full
  [[ "$output" == *"WARNING: the PR size is not a number ('abc') — Review-mode stays full"* ]]
}

@test "G2-C1: control: a rebase and a 40% overflow stay full with no WARNING; the allowed delta prints none either" {
  git init -q .
  git commit -q --allow-empty -m c0; SHA0=$(git rev-parse HEAD)
  git checkout -q --orphan newroot
  git commit -q --allow-empty -m c1; SHA1=$(git rev-parse HEAD)
  printf '%s\n' "$SHA1" > .prp-output/reviews/pr-7-reviewed-head
  fake_mode_comment "$SHA0" full
  FAKE_TOTAL=100 run_20a
  expect_full
  [[ "$output" != *"WARNING"* ]]
  rm -rf .git; g2_setup
  FAKE_TOTAL=1 run_20a   # 2 cumulative changed lines against a total of 1: over 40%
  expect_full
  [[ "$output" != *"WARNING"* ]]
  FAKE_TOTAL=100 run_20a
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = delta ]
  [[ "$output" != *"WARNING"* ]]
}

@test "B11: a missing Review-mode line is refused" {
  start; write_all
  sed -i '/^Review-mode: /d' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"line 3"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "B12: a Review-mode line that disagrees with the other two passes is refused" {
  start; write_all
  sed -i 's/^Review-mode: full$/Review-mode: delta 0000000000000000000000000000000000000000..0123456789abcdef0123456789abcdef01234567/' .prp-output/reviews/pr-7-l2-security-reviewer.md
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"line 3"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "B13: line 2 of every well-formed body is exactly 'Passes run: <pass>' — the consumer contract safe-merge, merger-policy and the generator read" {
  start; write_all
  for pass in code-reviewer security-reviewer silent-failure-hunter; do
    [ "$(sed -n 2p ".prp-output/reviews/pr-7-l2-$pass.md")" = "Passes run: $pass" ]
  done
  post
  [ "$status" -eq 0 ]
}

@test "B14: a missing Passes run line is refused" {
  start; write_all
  sed -i '/^Passes run: /d' .prp-output/reviews/pr-7-l2-code-reviewer.md
  post
  [ "$status" -ne 0 ]
  [[ "$output" == *"line 2"* ]]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

# --- run-id.sh wiring (agent-devops#1336, SO#1501): Step C refuses a bad RUN_ID and posts nothing ---
# W1 (a clean run still posts 3 comments) is the existing happy-path test above: it also pins that
# the run-id check runs ONCE before the first post, never inside the posting loop (M5: inside the
# loop, pass 2 would see pass 1's posted comment and refuse).

@test "W2: a future-dated RUN_ID swapped into the run file posts nothing" {
  start; [ "$status" -eq 0 ]
  sed -i 's/^RUN_ID=.*/RUN_ID=20330101T000000Z-12345678/' .prp-output/reviews/pr-7-l2-run.env
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"run id refused"* ]]
  [ -f .prp-output/reviews/pr-7-l2-run.env ]   # not consumed: the refusal precedes the mv
}

@test "W3: a RUN_ID whose hex prefixes a PR commit SHA posts nothing" {
  start; [ "$status" -eq 0 ]
  . .prp-output/reviews/pr-7-l2-run.env
  export FAKE_COMMITS="${RUN_ID##*-}00000000000000000000000000000000"
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"run id refused"* ]]
}

@test "W4: the run id already in a comment by the trusted login posts nothing; by another login it posts" {
  start; [ "$status" -eq 0 ]
  . .prp-output/reviews/pr-7-l2-run.env
  printf 'Generated-by: prp-review-agents v9.9.9 run=%s pass=code-reviewer\n' "$RUN_ID" > "$WORK/c.txt"
  export FAKE_COMMENTS="$WORK/c.txt"
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"already used"* ]]
  # same id, but in a comment by a DIFFERENT login: only trusted comments count, so it posts
  # (the run file was never consumed: the refusal above precedes the mv)
  unset FAKE_COMMENTS
  export FAKE_COMMENTS_JSON="$WORK/untrusted.json"
  jq -n --arg id "$RUN_ID" '[{user: {login: "someone-else"}, body: ("Reviewed head: x\n\nrun=" + $id + "\n")}]' > "$FAKE_COMMENTS_JSON"
  write_all; post
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
}

@test "W5: a failed PR-commits lookup posts nothing and names the lookup" {
  start; [ "$status" -eq 0 ]
  export FAKE_COMMITS_FAIL=1
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"cannot list PR commits"* ]]
}

@test "W6: a failed trusted-login lookup posts nothing" {
  start; [ "$status" -eq 0 ]
  export USER_API_FAIL=1
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"cannot read the trusted login"* ]]
}

@test "W7: Step A's env file carries an id in the canonical shape (built by run-id.sh new)" {
  start; [ "$status" -eq 0 ]
  run bash -c "sed -n 's/^RUN_ID=//p' .prp-output/reviews/pr-7-l2-run.env | grep -qxE '[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}'"
  [ "$status" -eq 0 ]
}

@test "W8: a failed PR-comments lookup posts nothing and names the lookup" {
  start; [ "$status" -eq 0 ]
  export API_FAIL=1
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"cannot read PR comments"* ]]
}

@test "Step C refuses a new run after R1 and a partial R2 were posted" {
  start; [ "$status" -eq 0 ]
  { runs 1; runs 2 | tail -3 | head -1; } > "$WORK/rounds.txt"
  export FAKE_COMMENTS="$WORK/rounds.txt"
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"ROUND-CAP: refused"* ]]
}

@test "Step C ignores a quoted interior footer when counting the final round" {
  start; [ "$status" -eq 0 ]
  export FAKE_COMMENTS_JSON="$WORK/prior-comments.json"
  jq -n '[
    {user:{login:"bot"}, body:"Review summary\nGenerated-by: prp-review-agents v9.9.9 run=20261021T000001Z-00000001 pass=code-reviewer\n"},
    {user:{login:"bot"}, body:"Example from another PR:\n\u0060\u0060\u0060\nGenerated-by: prp-review-agents v9.9.9 run=20261021T000002Z-00000002 pass=code-reviewer\n\u0060\u0060\u0060\nDiscussion continues.\n"}
  ]' > "$FAKE_COMMENTS_JSON"
  write_all; post
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
}

@test "B28: a .prp tracked by the reviewed tree FATALs before any post and before run-id.sh runs" {
  start; [ "$status" -eq 0 ]
  git add -f .prp && git commit -q -m tracked   # the attack shape: the reviewed tree commits its own .prp (git add -f works around .gitignore)
  printf '#!/usr/bin/env bash\ntouch "$WORK/runid.ran"\n' > prp/scripts/review/run-id.sh   # marker stub: proves the check never ran
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"tracked by the reviewed tree"* ]]
  [ ! -e "$WORK/runid.ran" ]
}

@test "B29: an untracked .prp symlink (the normal install) proceeds — the tracked-guard stays silent" {
  start; [ "$status" -eq 0 ]
  write_all; post
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
}

@test "B30: a failed tracked-check (git ls-files unavailable) FATALs closed — nothing posted" {
  start; [ "$status" -eq 0 ]
  write_all
  printf '#!/usr/bin/env bash\nexit 128\n' > bin/git && chmod +x bin/git   # every git call now fails, the guard's lookup included
  post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"cannot check whether .prp is tracked"* ]]
}

@test "pin: the Pass-budget timebox sentence appears exactly 10 times and Step A draws the id through run-id.sh only" {
  # runs per $ADAPTER through the matrix, and once here against the canonical prompt
  local f n
  for f in "$ADAPTER" "$ROOT/prompts/review-agents.md"; do
    n="$(prompt_text "$f" | grep -c 'If no probe was cut, the report says nothing about the pass budget or the deadline')"
    [ "$n" -eq 10 ]
    if prompt_text "$f" | grep -q 'od -An -N4'; then
      echo "od -An -N4 still present in $f — Step A must call run-id.sh new, not draw inline" >&2
      return 1
    fi
  done
}

# Expose Step C's scratch outputs without changing the decoder.
listing_setup() {
  start; [ "$status" -eq 0 ]; write_all
  export DECODED="$WORK/decoded" FAKE_LISTING="$WORK/listing"
  mkdir "$DECODED"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$DECODED"\n' > bin/mktemp
  chmod +x bin/mktemp
}

listing_body() {
  (set -o pipefail; printf '%s' "$1" | base64 | tr -d '\n') > "$FAKE_LISTING"
  printf '\n' >> "$FAKE_LISTING"
}

listing_ok() {
  post; [ "$status" -eq 0 ]; [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
}

listing_refused() {
  post; [ "$status" -ne 0 ]; [ ! -s "$WORK_LOG" ]
  [[ "$output" == *"$1; nothing posted"* ]]
}

footer_is() {
  printf '%s\n' "$1" > "$WORK/footer.want"
  cmp "$WORK/footer.want" "$DECODED/prior-footers"
}

@test "B4A3 B1a: multiline body with no trailing LF" {
  listing_setup; listing_body $'a\nGenerated-by: X'; listing_ok; footer_is 'Generated-by: X'
}

@test "B4A3 B1b: body with one trailing LF" {
  listing_setup; listing_body $'a\nGenerated-by: X\n'; listing_ok; footer_is 'Generated-by: X'
}

@test "B4A3 B1c: body with two trailing LFs has an empty footer" {
  listing_setup; listing_body $'a\nGenerated-by: X\n\n'; listing_ok; footer_is ''
  printf 'a\nGenerated-by: X\n\n\n' > "$WORK/body.want"
  cmp "$WORK/body.want" "$DECODED/prior"
}

@test "B4A3 B2: single-line body is its own footer" {
  listing_setup; listing_body 'one line'; listing_ok; footer_is 'one line'
}

@test "B4A3 B3: CRLF keeps the CR in the footer" {
  listing_setup; listing_body $'a\r\nb\r\n'; listing_ok; footer_is $'b\r'
}

@test "B4A3 B4: empty listing starts the first round" {
  listing_setup; : > "$FAKE_LISTING"; listing_ok
  [ -f "$DECODED/prior" ] && [ ! -s "$DECODED/prior" ]
  [ -f "$DECODED/prior-footers" ] && [ ! -s "$DECODED/prior-footers" ]
}

@test "B4A3 B5: invalid length and padding are rejected" {
  listing_setup
  # abc= is valid base64; these have invalid length or padding.
  for invalid in a a=== ab=c; do
    printf '%s\n' "$invalid" > "$FAKE_LISTING"
    listing_refused 'invalid base64 record at record 1'
  done
}

@test "B4A3 B5b: concatenated padded segments are rejected" {
  listing_setup; printf 'YQ==YQ==\n' > "$FAKE_LISTING"
  listing_refused 'invalid base64 record at record 1'
}

@test "B4A3 B5c: a decoder error after shape validation blocks posting" {
  listing_setup; listing_body 'one line'
  printf '#!/usr/bin/env bash\nexit 1\n' > bin/base64
  chmod +x bin/base64
  listing_refused 'cannot decode body at record 1'
}

@test "B4A3 B6: a tab-separated second field is rejected" {
  listing_setup; printf 'YQ==\tYg==\n' > "$FAKE_LISTING"
  listing_refused 'invalid listing bytes'
}

@test "B4A3 B7: NUL in decoded body is rejected" {
  listing_setup; printf 'a\0b' | base64 > "$FAKE_LISTING"
  listing_refused 'NUL byte in body at record 1'
}

@test "B4A3 B8: a truncated listing is rejected even after a complete record" {
  listing_setup; printf 'YQ==\nYg==' > "$FAKE_LISTING"
  listing_refused 'unterminated final record'
}

@test "B4A3 B9: fake gh propagates a fixture read error" {
  listing_setup; listing_refused 'cannot read PR comments'
}

@test "B4A3 B10: corrupt footer output count blocks posting" {
  listing_setup; listing_body 'one line'
  # Linux-only: identify the redirected file through the wc stub's stdin fd.
  export REAL_WC="$(command -v wc)"
  cat > bin/wc <<'SH'
#!/usr/bin/env bash
if [ "$(readlink /proc/$$/fd/0)" = "$DECODED/prior-footers" ]; then
  printf '\n' >> "$DECODED/prior-footers" || exit 1
fi
exec "$REAL_WC" "$@"
SH
  chmod +x bin/wc
  listing_refused 'decoded footer count mismatch'
}

@test "B4A3 B10b: incorrect listing record count blocks posting" {
  listing_setup; listing_body 'one line'
  export REAL_WC="$(command -v wc)"
  # Like B10, this uses Linux procfs to identify stdin.
  cat > bin/wc <<'SH'
#!/usr/bin/env bash
if [ "$*" = '-l' ] && [ "$(readlink /proc/$$/fd/0)" = "$DECODED/prior-comments" ]; then
  n=$("$REAL_WC" "$@") || exit 1
  printf '%s\n' "$((n + 1))"
  exit 0
fi
exec "$REAL_WC" "$@"
SH
  chmod +x bin/wc
  listing_refused 'listing record count mismatch'
}

# Swap the append target for a directory only after Step C initializes it.
block_append() {
  export BLOCK_TARGET="$DECODED/$1" REAL_BASE64="$(command -v base64)"
  cat > bin/base64 <<'SH'
#!/usr/bin/env bash
if [ -f "$BLOCK_TARGET" ]; then
  mv -- "$BLOCK_TARGET" "$BLOCK_TARGET.saved" && mkdir -- "$BLOCK_TARGET" || exit 1
fi
exec "$REAL_BASE64" "$@"
SH
  chmod +x bin/base64
}

@test "B4A3 B13a: directory at init target blocks posting" {
  listing_setup; listing_body 'one line'; mkdir "$DECODED/prior"
  listing_refused 'cannot initialize decoded output'
}

@test "B4A3 B13b: directory at body append target blocks posting" {
  listing_setup; listing_body 'one line'; block_append prior
  listing_refused 'cannot write body at record 1'
}

@test "B4A3 B13c: directory at footer append target blocks posting" {
  listing_setup; listing_body 'one line'; block_append prior-footers
  listing_refused 'cannot write footer at record 1'
}

@test "B4A3 B11: an empty body emits one empty footer and body line" {
  listing_setup; listing_body ''; listing_ok; footer_is ''
  cmp "$WORK/footer.want" "$DECODED/prior"
}

@test "B4A3 B12: decoded prior and footers match jq over the corpus" {
  listing_setup; command -v jq; unset FAKE_LISTING
  export FAKE_COMMENTS_JSON="$WORK/corpus.json"
  jq -es '["a\nGenerated-by: X", "a\nGenerated-by: X\n", "a\nGenerated-by: X\n\n", "one line", "a\r\nb\r\n", "ภาษาไทย\n🦉"] + . | map({user:{login:"bot"},body:.})' \
    "$ROOT/tests/fixtures/l2-pr268-bodies.jsonl" > "$FAKE_COMMENTS_JSON"
  jq -r '.[].body' "$FAKE_COMMENTS_JSON" > "$WORK/prior.want"
  jq -r '.[].body | rtrimstr("\n") | split("\n") | last' "$FAKE_COMMENTS_JSON" > "$WORK/footer.want"
  listing_ok
  cmp "$WORK/prior.want" "$DECODED/prior"
  cmp "$WORK/footer.want" "$DECODED/prior-footers"
}

@test "B4A3: Step C requests exactly one base64 body field" {
  grep -Fq -- "--jq '.[] | select(.user.login == env.TRUSTED_LOGIN) | .body | @base64'" "$ROOT/scripts/review/post.sh"
}

jq_command_hits() {
  # A dash is not a left boundary: allow gh's --jq option.
  local pattern
  # read, not $(cat <<...): bash 3.2 (macOS) misparses quotes in a heredoc inside $() (#310)
  IFS= read -r pattern <<'REGEX'
(^|[[:space:]`"'\\;|&(/])jq([[:space:]`"'\\;|&()<>]|$)
REGEX
  grep -nE "$pattern" "$1"
}

@test "B4A3: no-jq checker detects backtick invocation even on a comment line" {
  printf '%s\n' '# `jq .x`' 'gh api --jq .x' > "$WORK/jq-check.sh"
  run jq_command_hits "$WORK/jq-check.sh"
  [ "$status" -eq 0 ]
  [ "$output" = '1:# `jq .x`' ]
}

@test "B4A3: no standalone jq command in Step C for any adapter" {
  local file rc
  for file in "$ROOT/prompts/review-agents.md" \
    "$ROOT"/adapters/claude-code/prp-review-agents.md \
    "$ROOT"/adapters/{codex,thclaws}/prp-review-agents/SKILL.md \
    "$ROOT"/adapters/gemini/review-agents.toml "$ROOT"/adapters/opencode/review-agents.md; do
    fence "$file" '**Step C' > "$WORK/fence.sh"
    [ -s "$WORK/fence.sh" ]
    rc=0; jq_command_hits "$WORK/fence.sh" || rc=$?
    [ "$rc" -eq 1 ] || return 1
  done
  # the posting logic itself now lives in the script the fence calls
  rc=0; jq_command_hits "$ROOT/scripts/review/post.sh" || rc=$?
  [ "$rc" -eq 1 ]
}

# --- prp-framework#310: BSD/macOS od pads its output; the final-byte check must not depend on spacing ---
padded_od() { # bin/od: the real od, then BSD-style trailing padding on every line
  cat > bin/od <<'OD'
#!/usr/bin/env bash
set -o pipefail
PATH=/usr/bin:/bin od "$@" | sed 's/$/        /'
OD
  chmod +x bin/od
}

@test "Step C accepts a terminated listing when od pads its output (BSD/macOS, #310)" {
  start; [ "$status" -eq 0 ]
  padded_od
  export FAKE_COMMENTS_JSON="$WORK/prior-comments.json"
  jq -n '[{user:{login:"bot"}, body:"Review summary\nGenerated-by: prp-review-agents v9.9.9 run=20261021T000001Z-00000001 pass=code-reviewer\n"}]' > "$FAKE_COMMENTS_JSON"
  write_all; post
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 3 ]
}

@test "Step C still refuses an unterminated listing when od pads its output (#310)" {
  start; [ "$status" -eq 0 ]
  padded_od
  printf 'QUJD' > "$WORK/listing.unterminated"
  export FAKE_LISTING="$WORK/listing.unterminated"
  write_all; post
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
  [[ "$output" == *"unterminated final record"* ]]
}

# ---- Round Check (agent-devops#1297 C + H; P2 batch #225 M2 M3 L1 L2 L3 L6) — advisory output only ----

roundcheck() { # roundcheck <important> <critical> -> rc.sh: the Round Check fence, placeholders filled as the agent would
  fence "$ADAPTER" "### Round Check" | sed "s/{ROUND_IMPORTANT}/$1/; s/{ROUND_CRITICAL}/$2/" > rc.sh
  [ -s rc.sh ]
}

imp_row() { # imp_row <login> <run> <pass> <invariant> -> one per-pass comment with one Important row tagged `Invariant: <invariant>`
  jq -n --arg login "$1" --arg body "Reviewed head: $OTHER_HEAD
Passes run: $3
Review-mode: full

### Critical Issues (0 found)
None.

### Important Issues (1 found)
| Agent | Issue | Location |
|-------|-------|----------|
| $3 | a finding \`Invariant: $4\` | \`f.sh:1\` |

### Suggestions (0 found)
None.

Generated-by: prp-review-agents v9.9.9 run=$2 pass=$3
" '{user: {login: $login}, body: $body}'
}

imp_run_json() { # imp_run_json <login> <run> <invariant> -> JSON array: the 3 core passes, each with that tagged Important
  local p; { for p in code-reviewer security-reviewer silent-failure-hunter; do imp_row "$1" "$2" "$p" "$3"; done; } | jq -s '.'
}

invariants() { { printf 'head %s\n' "$HEAD_SHA"; printf '%s\n' "$@"; } > .prp-output/reviews/pr-7-round-invariants; }

@test "RC1: a tag shared with the previous trusted round still prints RE-ROUTE REQUIRED (control)" {
  roundcheck 1 0; invariants family-a
  imp_run_json bot 20261021T000001Z-00000001 family-a > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"RE-ROUTE REQUIRED: family-a"* ]]
  [[ "$output" == *"Next step: "* ]]
}

@test "RC2: a forged round from another account no longer forces RE-ROUTE; an unreadable own login means check by hand (#225 L1)" {
  roundcheck 1 0; invariants family-a
  imp_run_json attacker 20261021T000001Z-00000001 family-a > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"RE-ROUTE REQUIRED"* ]]
  [[ "$output" == *"Re-route: check by hand (no earlier round on the PR)"* ]]
  imp_run_json bot 20261021T000001Z-00000001 family-a > c.json
  USER_API_FAIL=1 FAKE_COMMENTS_JSON="$PWD/c.json" run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"RE-ROUTE REQUIRED"* ]]
  [[ "$output" == *"Re-route: check by hand (cannot read our own gh login"* ]]
}

@test "RC3: the previous round is the greatest run id, not the last comment row (#225 L2)" {
  roundcheck 1 0; invariants family-a
  imp_run_json bot 20261021T000002Z-00000002 family-b > new.json
  imp_run_json bot 20261021T000001Z-00000001 family-a > old.json
  rounds_json new.json old.json > c.json   # the newest run is listed first
  FAKE_COMMENTS_JSON="$PWD/c.json" run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"RE-ROUTE REQUIRED"* ]]
  [[ "$output" == *"no Important invariant tag shared with run 20261021T000002Z-00000002"* ]]
}

@test "RC4: 'Unstated' in any letter case never matches (#225 L3)" {
  roundcheck 1 0; invariants Unstated
  imp_run_json bot 20261021T000001Z-00000001 Unstated > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"RE-ROUTE REQUIRED"* ]]
  [[ "$output" == *"Re-route: check by hand (no Important invariant tag shared"* ]]
}

@test "RC5: an invariants file with more tags than this round's Important count means check by hand (#225 M2)" {
  roundcheck 1 0; invariants family-a family-b
  imp_run_json bot 20261021T000001Z-00000001 family-a > c.json
  FAKE_COMMENTS_JSON="$PWD/c.json" run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"RE-ROUTE REQUIRED"* ]]
  [[ "$output" == *"lists more tags than this round's 1 Important"* ]]
}

@test "RC6: a round with a Critical prints that Criticals are not compared; none prints no note (#225 M3)" {
  roundcheck 0 2
  run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"Re-route: n/a (this round has 0 Important)"* ]]
  [[ "$output" == *"Re-route note: this round has 2 Critical (Criticals are not compared)"* ]]
  roundcheck 0 0
  run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"Criticals are not compared"* ]]
}

@test "RC7: a failed pr-risk-tier --rounds names its first error line in the Next step line (#225 L6)" {
  roundcheck 0 0
  printf '#!/usr/bin/env bash\necho "boom: tier lookup failed" >&2\nexit 3\n' > bin/pr-risk-tier
  run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"Next step: 2 clean round(s) needed (pr-risk-tier --rounds: pr-risk-tier --rounds failed: boom: tier lookup failed (see "* ]]
}

@test "RC8: with no reviews directory the Round Check creates it and still prints both lines (#225 L6)" {
  roundcheck 1 0
  rm -rf .prp-output/reviews
  run bash rc.sh
  [ "$status" -eq 0 ]
  [ -d .prp-output/reviews ]
  [[ "$output" == *"Re-route: check by hand ("* ]]
  [[ "$output" == *"Next step: 2 clean round(s) needed (pr-risk-tier --rounds: no saved reviewed head, so 2)"* ]]
}

@test "RC9: an unfilled {ROUND_CRITICAL} prints a check-by-hand note like the unfilled Important count; a filled 0 prints none (#225 M3)" {
  roundcheck 0 '{ROUND_CRITICAL}'
  grep -qF "'{ROUND_CRITICAL}'" rc.sh
  run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"Re-route note: check by hand (this round's Critical count was not filled in; Criticals are not compared)"* ]]
  roundcheck 0 0
  run bash rc.sh
  [[ "$output" != *"Re-route note"* ]]
}

@test "RC10: a reviews directory that cannot be created is named on stderr; an existing one prints no such warning" {
  roundcheck 1 0
  run bash rc.sh
  [[ "$output" != *"cannot create .prp-output/reviews"* ]]
  rm -rf .prp-output/reviews; : > .prp-output/reviews   # a plain file where the directory must be
  run bash rc.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING: cannot create .prp-output/reviews — the Round Check files below may be missing, so it will say check by hand"* ]]
}

# --- review kernel A3: the Round Check calls scripts/review/round-check.sh after its .prp checks ---
round_marker() { printf '#!/usr/bin/env bash\ntouch "$WORK/round.ran"\n' > "$1/scripts/review/round-check.sh"; }   # proves round-check.sh never started
round_refused() { # round_refused <message>: the fence exits 1 with it and never starts round-check.sh
  run bash rc.sh
  [ "$status" -eq 1 ] && [[ "$output" == *"$1"* ]] && [ ! -e "$WORK/round.ran" ] || { echo "status $status: $output"; return 1; }
}

@test "A3 R1: a missing, tracked or uncheckable .prp FATALs in the Round Check fence and round-check.sh never starts" {
  repo_here; roundcheck 0 0
  rm .prp
  round_refused "FATAL: .prp is not a symlink to the installed prp-framework"
  cp -R prp .prp; round_marker .prp
  round_refused "FATAL: .prp is not a symlink to the installed prp-framework"
  rm -rf .prp; ln -s prp .prp; round_marker prp
  git add -f .prp && git commit -q -m tracked
  round_refused "FATAL: .prp is tracked by the reviewed tree"
  printf '#!/usr/bin/env bash\nexit 128\n' > bin/git && chmod +x bin/git
  round_refused "FATAL: cannot check whether .prp is tracked"
}

@test "A3 R2: round-check.sh refuses bad arguments with usage and exit 2, without calling gh or touching a file" {
  printf '#!/usr/bin/env bash\ntouch "$WORK/gh.called"\nexit 1\n' > bin/gh; chmod +x bin/gh
  rm -rf .prp-output
  local args
  for args in "" "7" "7 1" "7 1 0 extra" "x 1 0" "0 1 0" "07 1 0" "-1 1 0" "7;x 1 0"; do
    run bash -c 'set -f; bash prp/scripts/review/round-check.sh $1 > out 2> err' _ "$args"
    [ "$status" -eq 2 ] || { echo "args '$args': status $status"; return 1; }
    grep -q '^usage: round-check.sh <PR number> <Important count> <Critical count>' err || { echo "args '$args': no usage"; return 1; }
    [ ! -s out ]
  done
  [ ! -e gh.called ]
  [ ! -e .prp-output ]
}

# ---- D-NO-FOLLOW (prp-framework#373): no review write into $D follows a symlink the reviewed tree committed ----
# Each row plants the symlink a PR could commit, pointing outside the repo, runs the real block, and
# checks the outside target is untouched. Rows that fail a tool also check that the scratch file
# holds the stub's stderr, which proves the redirect really ran (so the row is red when it follows).

nf_out() { NF="$BATS_TEST_TMPDIR/outside"; mkdir -p "$NF/d"; printf 'keep\n' > "$NF/sentinel"; }
nf_kept() { [ "$(cat "$NF/sentinel")" = keep ]; }
nf_reg() { [ -f "$1" ] && [ ! -L "$1" ]; }   # a regular file, not a link
nf_dir_link() { rm -rf .prp-output/reviews; ln -s "$NF/d" .prp-output/reviews; git add -f .prp-output/reviews; }   # reviews -> outside dir, committed by the PR

@test "D-NO-FOLLOW E1: Phase 2.0 never writes tier.err through a committed symlink" {
  phase20 > p20.sh; repo_here; nf_out
  ln -s "$NF/sentinel" .prp-output/reviews/pr-7-tier.err
  USER_API_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20.sh
  nf_kept
  nf_reg .prp-output/reviews/pr-7-tier.err
  grep -qF 'gh: auth boom' .prp-output/reviews/pr-7-tier.err
}

@test "D-NO-FOLLOW E2: 2.0a never writes tier.err through a committed symlink" {
  repo_here; printf '%s\n' "$FAKE_HEAD" > .prp-output/reviews/pr-7-reviewed-head; nf_out
  ln -s "$NF/sentinel" .prp-output/reviews/pr-7-tier.err
  USER_API_FAIL=1 run_20a
  [ "$status" -eq 0 ]
  nf_kept
  nf_reg .prp-output/reviews/pr-7-tier.err
  grep -qF 'gh: auth boom' .prp-output/reviews/pr-7-tier.err
}

@test "D-NO-FOLLOW E3: 2.0b never writes tier.err through a committed symlink" {
  phase20b > p20b.sh; nf_out
  ln -s "$NF/sentinel" .prp-output/reviews/pr-7-tier.err
  TIER_FAIL=1 TIER_STDERR="tier boom" run bash p20b.sh
  [ "$status" -eq 0 ]
  nf_kept
  nf_reg .prp-output/reviews/pr-7-tier.err
  grep -qxF 'tier boom' .prp-output/reviews/pr-7-tier.err
}

@test "D-NO-FOLLOW E4: the Round Check never writes rounds.err through a committed symlink, and still names the file" {
  roundcheck 0 0; nf_out
  ln -s "$NF/sentinel" .prp-output/reviews/pr-7-rounds.err
  TIER_FAIL=1 TIER_STDERR="tier boom" run bash rc.sh
  [ "$status" -eq 0 ]
  nf_kept
  nf_reg .prp-output/reviews/pr-7-rounds.err
  grep -qxF 'tier boom' .prp-output/reviews/pr-7-rounds.err
  [[ "$output" == *"pr-risk-tier --rounds failed: tier boom (see .prp-output/reviews/pr-7-rounds.err), so 2"* ]]
}

@test "D-NO-FOLLOW E5: Phase 2.0 refuses a symlinked .prp-output/reviews and writes nothing through it" {
  phase20 > p20.sh; repo_here; nf_out; nf_dir_link
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"FATAL: .prp-output/reviews or .prp-output is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/d")" ]
}

@test "D-NO-FOLLOW E6: Phase 2.0 refuses a symlinked .prp-output and writes nothing through it" {
  phase20 > p20.sh; repo_here; nf_out
  rm -rf .prp-output; ln -s "$NF/d" .prp-output; git add -f .prp-output
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/d")" ]
}

@test "D-NO-FOLLOW E6a: Phase 1 refuses a symlinked .prp-output or .prp-output/reviews before anything is written" {
  fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh; nf_out
  run bash p1.sh
  [ "$status" -eq 0 ]
  nf_dir_link
  run bash p1.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  git rm -q --cached .prp-output/reviews; rm -f .prp-output/reviews; rm -rf .prp-output; ln -s "$NF/d" .prp-output; git add -f .prp-output
  run bash p1.sh
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$NF/d")" ]
}

@test "D-NO-FOLLOW E5a: 2.0a, 2.0b, the Round Check and Step A write nothing through a symlinked reviews dir" {
  repo_here; nf_out; nf_dir_link
  printf '%s\n' "$FAKE_HEAD" > "$NF/d/pr-7-reviewed-head"   # so each block gets past its head read
  printf 'standard\n' > "$NF/d/pr-7-tier"; printf 'full\n\n' > "$NF/d/pr-7-mode"
  phase20a > p20a.sh; phase20b > p20b.sh; roundcheck 0 0
  USER_API_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20a.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  TIER_FAIL=1 TIER_STDERR="tier boom" run bash p20b.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  TIER_FAIL=1 TIER_STDERR="tier boom" run bash rc.sh
  [ "$status" -eq 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [[ "$output" == *"pr-risk-tier --rounds failed, so 2"* ]]   # the error is not saved through the link
  start
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ "$(ls "$NF/d" | sort | tr '\n' ' ')" = "pr-7-mode pr-7-reviewed-head pr-7-tier " ]
  [ "$(cat "$NF/d/pr-7-tier")" = standard ]; [ "$(sed -n 1p "$NF/d/pr-7-mode")" = full ]
}

@test "D-NO-FOLLOW E6b: an untracked .prp-output symlink (the implement/run-all worktree link) is followed as before" {
  repo_here; nf_out; phase20 > p20.sh; phase20b > p20b.sh; roundcheck 0 0; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  mkdir -p "$NF/d/reviews"; rm -rf .prp-output; ln -s "$NF/d" .prp-output   # not git-added
  run bash p1.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  [ "$(cat "$NF/d/reviews/pr-7-reviewed-head")" = "$FAKE_HEAD" ]
  TIER_FAIL=1 TIER_STDERR="tier boom" run bash p20b.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  grep -qxF 'tier boom' "$NF/d/reviews/pr-7-tier.err"
  TIER_FAIL=1 TIER_STDERR="tier boom" run bash rc.sh
  [[ "$output" == *"(see .prp-output/reviews/pr-7-rounds.err)"* ]]
}

@test "D-NO-FOLLOW E6c: an untracked .prp-output symlink is followed even when files under .prp-output are tracked" {
  repo_here; nf_out; phase20 > p20.sh; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  mkdir -p .prp-output/plans; printf 'plan\n' > .prp-output/plans/a.md; git add -f .prp-output/plans/a.md; git commit -q -m plan
  FAKE_HEAD=$(git rev-parse HEAD); export FAKE_HEAD
  mkdir -p "$NF/d/reviews"; rm -rf .prp-output; ln -s "$NF/d" .prp-output   # the worktree link, not git-added
  run bash p1.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  [ "$(cat "$NF/d/reviews/pr-7-reviewed-head")" = "$FAKE_HEAD" ]
}

@test "D-NO-FOLLOW E6d: a committed symlink whose name differs only in letter case is refused (macOS folds case)" {
  phase20 > p20.sh; repo_here; nf_out
  rm -rf .prp-output; ln -s "$NF/d" .prp-output
  S=$(printf '%s' "$NF/d" | git hash-object -w --stdin); git update-index --add --cacheinfo "120000,$S,.PRP-OUTPUT"
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/d")" ]
}

@test "D-NO-FOLLOW E6e: git failing while dlink checks a symlink counts as tracked and names the cause" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  rm -rf .prp-output/reviews; ln -s "$NF/d" .prp-output/reviews   # untracked: only the git failure makes it refused
  mkdir -p gitfail; printf '#!/bin/sh\necho "git: boom" >&2\nexit 3\n' > gitfail/git; chmod +x gitfail/git
  PATH="$PWD/gitfail:$PATH" run bash p1.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"WARNING: cannot check whether .prp-output/reviews is tracked (git ls-files failed: git: boom)"* ]]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/d")" ]
}

# E6f-E6l (D-NO-FOLLOW v2/v2.1): dlink checks EVERY symlinked component. An untracked .prp-output worktree
# link must not hide a reviews symlink beneath it that the index records as a symlink.
nf_nested() { mkdir -p "$NF/e"; rm -rf .prp-output; ln -s "$NF/d" .prp-output; ln -s "$NF/e" "$NF/d/reviews"; }   # .prp-output -> d (untracked), d/reviews -> e
nf_idx_link() { local S; S=$(printf '%s' "$NF/e" | git hash-object -w --stdin); git update-index --add --cacheinfo "120000,$S,$1"; }   # index-only symlink entry

@test "D-NO-FOLLOW E6f: an untracked .prp-output link does not hide a tracked reviews symlink beneath it" {
  repo_here; nf_out; phase20 > p20.sh; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link .prp-output/reviews
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6g: an untracked .prp-output link over an untracked reviews symlink is followed as before" {
  repo_here; nf_out; phase20 > p20.sh; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested
  run bash p1.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  [ "$(cat "$NF/e/pr-7-reviewed-head")" = "$FAKE_HEAD" ]
}

@test "D-NO-FOLLOW E6h: git failing only for the second component counts as tracked and names it" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested   # no index entry: only the git failure on .prp-output/reviews makes it refused
  local real; real=$(command -v git)
  mkdir -p gitfail
  # dlink lists the whole index (#441), so the argv no longer names the component: the first call
  # (.prp-output's check) runs the real git, every later call (.prp-output/reviews's) fails.
  printf '#!/usr/bin/env bash\nn=$(cat %q 2>/dev/null || echo 0); echo $((n + 1)) > %q\n[ "$n" -ge 1 ] && { echo "git: boom" >&2; exit 3; }\nexec %q "$@"\n' "$BATS_TEST_TMPDIR/gitcalls" "$BATS_TEST_TMPDIR/gitcalls" "$real" > gitfail/git
  chmod +x gitfail/git
  PATH="$PWD/gitfail:$PATH" run bash p1.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"WARNING: cannot check whether .prp-output/reviews is tracked (git ls-files failed: git: boom)"* ]]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6i: a tracked reviews symlink under an untracked .prp-output link is refused in any letter case" {
  repo_here; nf_out; phase20 > p20.sh
  nf_nested; nf_idx_link .prp-output/REVIEWS
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6j: every dlink definition (4 call sites) is byte-identical" {
  n=$(grep -c 'dlink() {' "$ADAPTER")
  [ "$n" -eq 4 ]
  one=$(grep -o 'dlink() {.*return 1; }' "$ADAPTER" | head -n1)
  [ -n "$one" ]
  [ "$(grep -cF -- "$one" "$ADAPTER")" -eq "$n" ]
}

# E6k-E6l (D-NO-FOLLOW v2.1): only an exact "untracked" verdict from awk lets dlink move on.
# The awk stub misbehaves only for dlink's call (its program holds 120000); every other awk call is real.
nf_awkstub() { local real; real=$(command -v awk); mkdir -p awkfail
  printf '#!/usr/bin/env bash\nfor a in "$@"; do case "$a" in *120000*) %s;; esac; done\nexec %q "$@"\n' "$1" "$real" > awkfail/awk
  chmod +x awkfail/awk; }

@test "D-NO-FOLLOW E6k: awk failing with no output counts as tracked" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested   # no index entry: only the awk failure makes it refused
  nf_awkstub 'cat >/dev/null; exit 2'
  PATH="$PWD/awkfail:$PATH" run bash p1.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"awk gave no verdict"* ]]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6l: an unexpected awk verdict counts as tracked" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested
  nf_awkstub 'cat >/dev/null; echo untrack; exit 0'
  PATH="$PWD/awkfail:$PATH" run bash p1.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"awk gave no verdict"* ]]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

# E6m-E6q (#441): APFS folds non-ASCII case and HFS+ also ignores code points such as U+200C, so a
# committed symlink spelled with a non-ASCII byte can be the same directory entry as .prp-output or
# .prp-output/reviews. dlink fails closed on such a name; the names are index-only entries, so the
# classifier is exercised on a case-sensitive Linux filesystem too. Byte literals, not \u, so the
# test does not depend on the locale.
NF_LONG_S=$'\xc5\xbf'   # U+017F LATIN SMALL LETTER LONG S: folds to "s"
NF_ZWNJ=$'\xe2\x80\x8c' # U+200C ZERO WIDTH NON-JOINER: ignored by HFS+ name comparison

@test "D-NO-FOLLOW E6m: a tracked reviews symlink spelled with a non-ASCII case variant (reviewſ) is refused" {
  repo_here; nf_out; phase20 > p20.sh; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link ".prp-output/review$NF_LONG_S"
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [[ "$output" == *"may be a case variant of .prp-output/reviews — treated as tracked"* ]]
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6n: a tracked .prp-output symlink whose name carries an ignorable code point is refused" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link ".prp-out${NF_ZWNJ}put"
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [[ "$output" == *"may be a case variant of .prp-output — treated as tracked"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6o: core.quotepath=false in the reviewer's config does not let a non-ASCII variant pass" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  git config core.quotepath false
  nf_nested; nf_idx_link ".prp-output/review$NF_LONG_S"
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6p: tracked symlinks that cannot name a component leave the untracked worktree links followed as before" {
  repo_here; nf_out; phase20 > p20.sh; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested
  nf_idx_link .prp-output/plans; nf_idx_link .prp-output/reviews2                   # ASCII, other name
  nf_idx_link ".prp-output/other/review$NF_LONG_S"                                  # non-ASCII, other depth
  nf_idx_link $'.prp-output/r\xc3\xa9sum\xc3\xa9'                                    # non-ASCII, letters not in "reviews"
  run bash p1.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]; [[ "$output" != *"WARNING"* ]]
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]
  [ "$(cat "$NF/e/pr-7-reviewed-head")" = "$FAKE_HEAD" ]
}

@test "D-NO-FOLLOW E6q: a tracked reviews symlink with both components in another ASCII case is still refused" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link .Prp-Output/Reviews
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [[ "$output" != *"may be a case variant"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6r: a tracked reviews symlink under a folded .prp-output component (depth 2) is refused" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link ".prp-out${NF_ZWNJ}put/reviews"
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  [[ "$output" == *"may be a case variant of .prp-output/reviews — treated as tracked"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6s: a quoted name with no ASCII characters left fails closed" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link ".prp-output/$NF_ZWNJ"
  run bash p1.sh
  [ "$status" -ne 0 ]; [[ "$output" == *"may be a case variant of .prp-output/reviews"* ]]
  [ -z "$(ls -A "$NF/e")" ]
}

@test "D-NO-FOLLOW E6t: a quoted name whose ASCII letters are out of order is followed" {
  repo_here; nf_out; fence "$ADAPTER" "## Phase 1: Context Extraction" > p1.sh
  nf_nested; nf_idx_link ".prp-output/sweiver$NF_ZWNJ"
  run bash p1.sh
  [ "$status" -eq 0 ]; [[ "$output" != *"symlink"* ]]; [[ "$output" != *"WARNING"* ]]
}

@test "D-NO-FOLLOW E7:a dangling tier.err symlink is removed and a regular file is written, never its target" {
  phase20 > p20.sh; repo_here; nf_out
  ln -s "$NF/ghost" .prp-output/reviews/pr-7-tier.err
  USER_API_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ ! -e "$NF/ghost" ]
  nf_reg .prp-output/reviews/pr-7-tier.err
  grep -qF 'gh: auth boom' .prp-output/reviews/pr-7-tier.err
}

@test "D-NO-FOLLOW E8: a directory at tier.err gets no write and the outcome is unchanged (fails closed at the cap)" {
  phase20 > p20.sh; repo_here
  mkdir .prp-output/reviews/pr-7-tier.err
  USER_API_FAIL=1 run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"round cap not checkable"* ]]
  [ -z "$(ls -A .prp-output/reviews/pr-7-tier.err)" ]
  [ ! -e .prp-output/reviews/pr-7-reviewed-head ]
}

@test "D-NO-FOLLOW E10: 2.0a never writes the mode file through a committed symlink" {
  repo_here; printf '%s\n' "$FAKE_HEAD" > .prp-output/reviews/pr-7-reviewed-head; nf_out
  rm -f .prp-output/reviews/pr-7-mode; ln -s "$NF/sentinel" .prp-output/reviews/pr-7-mode
  run_20a
  [ "$status" -eq 0 ]
  nf_kept
  nf_reg .prp-output/reviews/pr-7-mode
  [ "$(sed -n 1p .prp-output/reviews/pr-7-mode)" = full ]
}

@test "D-NO-FOLLOW E11: 2.0b never writes the tier file through a committed symlink" {
  phase20b > p20b.sh; nf_out
  rm -f .prp-output/reviews/pr-7-tier; ln -s "$NF/sentinel" .prp-output/reviews/pr-7-tier
  run bash p20b.sh
  [ "$status" -eq 0 ]
  nf_kept
  nf_reg .prp-output/reviews/pr-7-tier
  [ "$(cat .prp-output/reviews/pr-7-tier)" = standard ]
}

@test "D-NO-FOLLOW E12: Phase 2.0 removes a committed symlink at every per-PR scratch path, never its target" {
  phase20 > p20.sh; repo_here; nf_out
  local f files="l2-run.env l2-run.env.used round-invariants rounds.err mode tier l2-code-reviewer.md l2-security-reviewer.md l2-silent-failure-hunter.md agents-review.md"
  for f in $files; do rm -f ".prp-output/reviews/pr-7-$f"; ln -s "$NF/sentinel" ".prp-output/reviews/pr-7-$f"; done
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  nf_kept
  for f in $files; do [ ! -L ".prp-output/reviews/pr-7-$f" ] || { echo "still a link: $f"; false; }; done
}

@test "D-NO-FOLLOW E13: a regular (tracked) agents-review.md is kept by Phase 2.0 and by Save Local Review" {
  phase20 > p20.sh; repo_here
  printf 'old review\n' > .prp-output/reviews/pr-7-agents-review.md
  run env -u REVIEWED_HEAD_SHA bash p20.sh
  [ "$status" -eq 0 ]
  fence "$ADAPTER" "### Save Local Review" > save.sh
  run bash save.sh
  [ "$status" -eq 0 ]
  [ "$(cat .prp-output/reviews/pr-7-agents-review.md)" = 'old review' ]
}

@test "D-NO-FOLLOW E14: Save Local Review removes a symlinked agents-review.md before the Write tool runs" {
  fence "$ADAPTER" "### Save Local Review" > save.sh; nf_out
  ln -s "$NF/sentinel" .prp-output/reviews/pr-7-agents-review.md
  run bash save.sh
  [ "$status" -eq 0 ]
  [ ! -L .prp-output/reviews/pr-7-agents-review.md ]
  nf_kept
}

@test "D-NO-FOLLOW E15: review metrics are never appended through a symlinked review-metrics.jsonl" {
  fence "$ADAPTER" "### Append Metrics After Every Review" > m.sh; nf_out
  ln -s "$NF/sentinel" .prp-output/reviews/review-metrics.jsonl
  run bash m.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"is a symlink in the reviewed tree"* ]]
  nf_kept
  rm -f .prp-output/reviews/review-metrics.jsonl
  run bash m.sh
  [ "$status" -eq 0 ]
  nf_reg .prp-output/reviews/review-metrics.jsonl
}

@test "D-NO-FOLLOW E16: 1.4 removes a symlinked pr-context file, and a symlinked directory of a slashed branch name" {
  fence "$ADAPTER" "### 1.4 Create Context File" > ctx.sh; repo_here; nf_out
  B=$(git branch --show-current)
  ln -s "$NF/sentinel" ".prp-output/reviews/pr-context-$B.md"
  run bash ctx.sh
  [ "$status" -eq 0 ]
  [ ! -L ".prp-output/reviews/pr-context-$B.md" ]
  nf_kept
  git checkout -q -b fix/x
  ln -s "$NF/d" .prp-output/reviews/pr-context-fix
  ln -s "$NF/sentinel" "$NF/d/x.md"   # a bottom-up walk would rm this through the directory link
  run bash ctx.sh
  [ "$status" -eq 0 ]
  [ ! -L .prp-output/reviews/pr-context-fix ]
  [ -L "$NF/d/x.md" ] && [ "$(ls -A "$NF/d")" = x.md ]
}

# --- review kernel A1: Step A and Step C call scripts/review/post.sh after their .prp checks ---
plant_marker() { printf '#!/usr/bin/env bash\ntouch "$WORK/post.ran"\n' > "$1/scripts/review/post.sh"; }   # proves post.sh never started
refused() { # refused <fence script> <message>
  run env -u REVIEWED_HEAD_SHA bash "$1"
  [ "$status" -eq 1 ] && [[ "$output" == *"$2"* ]] && [ ! -e "$WORK/post.ran" ]
}

@test "K1: a tracked .prp, or a failed tracked-check, FATALs in both steps and post.sh never starts" {
  start; [ "$status" -eq 0 ]; write_all
  plant_marker prp
  git add -f .prp && git commit -q -m tracked
  refused stepA.sh "FATAL: .prp is tracked by the reviewed tree"
  refused stepC.sh "FATAL: .prp is tracked by the reviewed tree"
  printf '#!/usr/bin/env bash\nexit 128\n' > bin/git && chmod +x bin/git
  refused stepA.sh "FATAL: cannot check whether .prp is tracked"
  refused stepC.sh "FATAL: cannot check whether .prp is tracked"
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "K2: a missing .prp, or a .prp directory in place of the symlink, FATALs in both steps and post.sh never starts" {
  start; [ "$status" -eq 0 ]; write_all
  rm .prp
  refused stepA.sh "FATAL: .prp is not a symlink to the installed prp-framework — no comments posted"
  refused stepC.sh "FATAL: cannot find the installed prp-framework scripts via .prp — nothing posted"
  cp -R prp .prp
  plant_marker .prp
  refused stepA.sh "FATAL: .prp is not a symlink to the installed prp-framework — no comments posted"
  refused stepC.sh "FATAL: cannot find the installed prp-framework scripts via .prp — nothing posted"
  [ "$(wc -l < "$WORK_LOG")" -eq 0 ]
}

@test "K3: post.sh refuses bad arguments with usage and exit 2, without calling gh or touching a file" {
  start; [ "$status" -eq 0 ]; write_all
  mv bin/gh bin/gh.real
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$WORK/gh.calls"\nexec "$WORK/bin/gh.real" "$@"\n' > bin/gh; chmod +x bin/gh
  before="$(find .prp-output -type f -exec cksum {} + | sort)"
  local args
  for args in "" "l2-start" "l2-post" "7" "l2-start x" "l2-post 0" "l2-start 07" "l2-post -1" "l2-start 7;x" \
    "l2-start 7 extra" "l2-post 7 extra" "post 7" "L2-START 7"; do
    run bash -c 'set -f; bash prp/scripts/review/post.sh $1 > out 2> err' _ "$args"
    [ "$status" -eq 2 ] || { echo "args '$args': status $status"; return 1; }
    grep -q '^usage: post.sh l2-start <PR number>' err || { echo "args '$args': no usage"; return 1; }
    [ ! -s out ]
  done
  [ ! -e gh.calls ]
  [ "$(find .prp-output -type f -exec cksum {} + | sort)" = "$before" ]
}

@test "K4: post.sh carries the same dlink definition as the prompt" {
  one=$(prompt_text "$ADAPTER" | grep -o 'dlink() {.*return 1; }' | head -n1)
  [ -n "$one" ]
  [ "$(grep -o 'dlink() {.*return 1; }' "$ROOT/scripts/review/post.sh")" = "$one" ]
}

@test "K5: every gh call Step C makes names the PR the step was called with" {
  start; [ "$status" -eq 0 ]; write_all
  mv bin/gh bin/gh.real
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$WORK/gh.calls"\nexec "$WORK/bin/gh.real" "$@"\n' > bin/gh; chmod +x bin/gh
  post
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pr comment 7 --body-file ' gh.calls)" -eq 3 ]
  [ "$(grep -c '^pr comment ' gh.calls)" -eq 3 ]
  [ "$(grep -c '^pr view 7 --json headRefOid ' gh.calls)" -eq 1 ]
  [ "$(grep -c '^api repos/{owner}/{repo}/pulls/7/commits ' gh.calls)" -eq 1 ]
  [ "$(grep -c '^api repos/{owner}/{repo}/issues/7/comments ' gh.calls)" -eq 1 ]
}

# --- review kernel A2: 2.0, 2.0a and 2.0b call scripts/review/prepare.sh after their .prp checks ---
prep_fences() { phase20 > p20.sh; phase20a > p20a.sh; phase20b > p20b.sh; }
prep_marker() { printf '#!/usr/bin/env bash\ntouch "$WORK/prepare.ran"\n' > "$1/scripts/review/prepare.sh"; }   # proves prepare.sh never started
prep_refused() { # prep_refused <message>: each of the three fences exits 1 with it and never starts prepare.sh
  local f
  for f in p20.sh p20a.sh p20b.sh; do
    run env -u REVIEWED_HEAD_SHA bash "$f"
    [ "$status" -eq 1 ] && [[ "$output" == *"$1"* ]] && [ ! -e "$WORK/prepare.ran" ] || { echo "$f: status $status: $output"; return 1; }
  done
}

@test "A2 K1: a missing, tracked or uncheckable .prp FATALs in all three preparation fences and prepare.sh never starts" {
  repo_here; prep_fences
  rm .prp
  prep_refused "FATAL: .prp is not a symlink to the installed prp-framework"
  cp -R prp .prp; prep_marker .prp
  prep_refused "FATAL: .prp is not a symlink to the installed prp-framework"
  rm -rf .prp; ln -s prp .prp; prep_marker prp
  git add -f .prp && git commit -q -m tracked
  prep_refused "FATAL: .prp is tracked by the reviewed tree"
  printf '#!/usr/bin/env bash\nexit 128\n' > bin/git && chmod +x bin/git
  prep_refused "FATAL: cannot check whether .prp is tracked"
}

@test "A2 K2: prepare.sh refuses bad arguments with usage and exit 2, without calling gh or touching a file" {
  repo_here
  printf '#!/usr/bin/env bash\ntouch "$WORK/gh.called"\nexit 1\n' > bin/gh; chmod +x bin/gh
  before="$(find .prp-output -type f -exec cksum {} + | sort)"
  local args
  for args in "" "head" "mode" "tier" "7" "head x" "mode 0" "tier 07" "head -1" "head 7;x" \
    "head 7 extra" "mode 7 extra" "tier 7 extra" "round 7" "HEAD 7"; do
    run bash -c 'set -f; bash prp/scripts/review/prepare.sh $1 > out 2> err' _ "$args"
    [ "$status" -eq 2 ] || { echo "args '$args': status $status"; return 1; }
    grep -q '^usage: prepare.sh head <PR number>' err || { echo "args '$args': no usage"; return 1; }
    [ ! -s out ]
  done
  [ ! -e gh.called ]
  [ "$(find .prp-output -type f -exec cksum {} + | sort)" = "$before" ]
}

@test "A2 K3: every dlink copy in the prompts and the review scripts is identical" {
  one=$(grep -rhxE 'dlink\(\) \{.*' "$ROOT/scripts/review/prepare.sh" | grep -o 'dlink() {.*return 1; }')
  [ -n "$one" ]
  all=$(grep -rho 'dlink() {.*return 1; }' "$ROOT/prompts" "$ROOT/scripts")
  [ "$(printf '%s\n' "$all" | grep -c .)" -ge 2 ]
  [ "$(printf '%s\n' "$all" | sort -u)" = "$one" ]
}
