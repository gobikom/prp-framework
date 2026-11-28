#!/usr/bin/env bats
ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
load ../helpers/fence.bash
ADAPTER="$ROOT/adapters/claude-code/prp-review-agents.md"

setup() {
  cd "$BATS_TEST_TMPDIR"
  export D=.prp-output/reviews PASSES='code-reviewer security-reviewer silent-failure-hunter'
  export REVIEWED_HEAD_SHA=0123456789abcdef0123456789abcdef01234567
  export OTHER_SHA=abcdef0123456789abcdef0123456789abcdef01
  export GH_CALLS="$PWD/calls" PATH="$PWD/bin:$PATH"
  mkdir -p "$D" bin
  fence "$ADAPTER" '**Step C' > stepC.sh
  sed -n '/^# mark-ready: begin$/,/^# mark-ready: end$/p' stepC.sh > tail.sh
  sed -n '/^  # mark-ready counts: begin$/,/^  # mark-ready counts: end$/p' stepC.sh > counts.sh
  for p in $PASSES; do counts "$p" 0 0; done
  export VIEW="$(printf 'OPEN\ttrue\t%s' "$REVIEWED_HEAD_SHA")"
  : > "$GH_CALLS"
  cat > bin/gh <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALLS"
case "$1 $2" in
  'pr view')
    if [[ " $* " == *' --json headRefOid '* ]]; then
      echo "$REVIEWED_HEAD_SHA"
    elif [[ -n ${VIEW_RC:-} ]]; then
      printf '%s\n' "$VIEW_ERR" 'not the first line' >&2; exit "$VIEW_RC"
    elif [[ ${VIEW_FIXTURE:-0} == 1 ]]; then
      jq -nr --arg head "$REVIEWED_HEAD_SHA" '{state:"OPEN",isDraft:true,headRefOid:$head} | '"$7"
    else
      printf '%s\n' "$VIEW"
    fi ;;
  'pr ready')
    if [[ -n ${READY_RC:-} ]]; then printf '%s\n' "$READY_ERR" 'not the first line' >&2; exit "$READY_RC"; fi ;;
  'api user') echo bot ;;
  'api repos/{owner}/{repo}/pulls/7/commits') echo "$REVIEWED_HEAD_SHA" ;;
  'api repos/{owner}/{repo}/issues/7/comments') ;;
  'pr comment')
    if [[ ${FAIL_POST:-0} == 1 && "$*" == *-security-reviewer.md ]]; then exit 1; fi
    echo 'https://github.com/o/r/pull/7#issuecomment-1' ;;
  *) exit 99 ;;
esac
STUB
  chmod +x bin/gh
}

counts() { printf '### Critical Issues (%s found)\n### Important Issues (%s found)\n' "$2" "$3" > "$D/pr-7-l2-$1.md"; }
check_tail() {
  [ -s tail.sh ] && [ -s counts.sh ] || return 1
  run bash -euo pipefail -c '
    UNREADABLE_COUNTS=""; NONZERO_COUNTS=0; CBRC=0
    for PASS in $PASSES; do
      F="$D/pr-7-l2-$PASS.md"
      source counts.sh
    done
    source tail.sh
  '
  [ "$status" -eq 0 ] || return 1
  [ "$(grep -c '^MARK-READY:' <<< "$output")" -eq 1 ] || return 1
  grep -Fxq "MARK-READY: $1" <<< "$output"
}
no_ready() { ! grep -q '^pr ready ' "$GH_CALLS"; }
no_calls() { [ ! -s "$GH_CALLS" ]; }

@test 'K1: clean draft at reviewed head becomes ready without another lookup' {
  check_tail "done $REVIEWED_HEAD_SHA"
  [ "$(cut -d' ' -f1,2 "$GH_CALLS")" = $'pr view\npr ready' ]
}

@test 'K2: findings in any pass skip before any lookup' {
  counts security-reviewer 0 1
  check_tail 'skipped not-clean'; no_calls
  counts security-reviewer 1 0
  check_tail 'skipped not-clean'; no_calls
}

@test 'K2b: missing, duplicate or malformed counts fail closed' {
  local p=security-reviewer f="$D/pr-7-l2-security-reviewer.md"
  printf '### Important Issues (0 found)\n' > "$f"
  check_tail "skipped counts-unreadable $p"; no_calls
  counts "$p" 0 0; printf '### Critical Issues (0 found)\n' >> "$f"
  check_tail "skipped counts-unreadable $p"; no_calls
  counts "$p" bad 0
  check_tail "skipped counts-unreadable $p"; no_calls
}

prepare_step_c() {
  git init -q .
  git init -q prp
  git -C prp -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m fixture
  git -C prp tag v9.9.9
  mkdir -p prp/scripts; cp -r "$ROOT/scripts/review" prp/scripts/
  ln -s "$PWD/prp" .prp
  printf '%s\n' "$REVIEWED_HEAD_SHA" > "$D/pr-7-reviewed-head"
  printf 'standard\n' > "$D/pr-7-tier"; printf 'full\n\n' > "$D/pr-7-mode"
  fence "$ADAPTER" '**Step A' > stepA.sh
  run bash stepA.sh; [ "$status" -eq 0 ]
  local id p
  id=$(sed -n 's/^RUN_ID=//p' "$D/pr-7-l2-run.env"); [ -n "$id" ]
  for p in $PASSES; do
    printf 'Reviewed head: %s\nPasses run: %s\nReview-mode: full\n\n### Critical Issues (0 found)\n\n### Important Issues (0 found)\n\n### Suggestions (0 found)\n\n### Could not verify\nNone.\n\nGenerated-by: prp-review-agents v9.9.9 run=%s pass=%s\n' \
      "$REVIEWED_HEAD_SHA" "$p" "$id" "$p" > "$D/pr-7-l2-$p.md"
  done
}

@test 'K1 integration: Step C posts all comments before looking up and marking ready' {
  prepare_step_c
  VIEW_FIXTURE=1 run bash stepC.sh
  [ "$status" -eq 0 ]
  grep -Fxq "MARK-READY: done $REVIEWED_HEAD_SHA" <<< "$output"
  [ "$(grep '^pr ' "$GH_CALLS" | cut -d' ' -f1,2)" = $'pr view\npr comment\npr comment\npr comment\npr view\npr ready' ]
  [ "$(grep '^pr comment ' "$GH_CALLS" | cut -d' ' -f5)" = "$D/pr-7-l2-code-reviewer.md"$'\n'"$D/pr-7-l2-security-reviewer.md"$'\n'"$D/pr-7-l2-silent-failure-hunter.md" ]
}

@test 'K3: a failure posting pass two prevents the ready tail' {
  prepare_step_c
  FAIL_POST=1 run bash stepC.sh
  [ "$status" -eq 1 ]; [[ "$output" == *'posting the security-reviewer comment failed'* ]]
  [[ "$output" != *'MARK-READY:'* ]]; no_ready
  [ "$(grep -c '^pr comment ' "$GH_CALLS")" -eq 2 ]
}

@test 'K4–K7: live draft state, head and lookup must qualify' {
  VIEW=$(printf 'OPEN\tfalse\t%s' "$REVIEWED_HEAD_SHA") check_tail 'skipped already-ready'; no_ready
  for s in CLOSED MERGED; do
    VIEW=$(printf '%s\ttrue\t%s' "$s" "$REVIEWED_HEAD_SHA") check_tail "skipped state=$s"; no_ready
  done
  VIEW=$(printf 'OPEN\ttrue\t%s' "$OTHER_SHA") check_tail "skipped head-moved $REVIEWED_HEAD_SHA -> $OTHER_SHA"; no_ready
  VIEW_RC=7 VIEW_ERR='fixture lookup error' check_tail 'skipped lookup-failed (exit 7)'; no_ready
  VIEW=broken check_tail 'skipped lookup-malformed'; no_ready
  VIEW="$VIEW"$'\n\n' check_tail 'skipped lookup-malformed'; no_ready
}

@test 'K8: ready error is bounded, state is unknown, no post-check and exit zero' {
  local first
  first=$(printf 'x%.0s' {1..240})
  READY_RC=8 READY_ERR="${first}overflow" check_tail "failed (exit 8): $first; draft state unknown"
  [[ "$output" == *'WARNING:'*'--json state,isDraft,headRefOid'*"open draft at reviewed head $REVIEWED_HEAD_SHA"*'mark it ready before L2 verify'* ]]
  [[ "$output" != *'overflow'* && "$output" != *'not the first line'* ]]
  [ "$(cut -d' ' -f1,2 "$GH_CALLS")" = $'pr view\npr ready' ]
}

@test 'K9: missing or invalid reviewed head makes no calls' {
  REVIEWED_HEAD_SHA='' check_tail 'skipped reviewed-head-unknown'; no_calls
  REVIEWED_HEAD_SHA='invalid' check_tail 'skipped reviewed-head-unknown'; no_calls
}

@test 'K10: check-body rejects a symlink and an oversized body before posting or ready' {
  prepare_step_c
  local f="$D/pr-7-l2-security-reviewer.md"
  mv "$f" "$f.real"
  ln -s "${f##*/}.real" "$f"
  run bash stepC.sh
  [ "$status" -eq 1 ]; [[ "$output" == *'FATAL:'*'check-body needs a readable regular file'* ]]
  [[ "$output" != *'MARK-READY:'* ]]; ! grep -qE '^pr (comment|ready) ' "$GH_CALLS"
  mv -T "$f.real" "$f"
  { head -n 3 "$f"; printf '\n%65536s\n' ''; tail -n +4 "$f"; } > "$f.large"
  mv -T "$f.large" "$f"
  run bash stepC.sh
  [ "$status" -eq 1 ]; [[ "$output" == *'FATAL:'*'over the 65536-byte cap'* ]]
  [[ "$output" != *'MARK-READY:'* ]]; ! grep -qE '^pr (comment|ready) ' "$GH_CALLS"
}
