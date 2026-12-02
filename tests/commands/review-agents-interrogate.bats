#!/usr/bin/env bats
# Phase 2.0c (advisory interrogate, agent-devops#1456 PR-D): structure over the prompt and its 6 adapters,
# plus an executable harness that runs the 2.0c-pre and 2.0c-post fences from prompts/review-agents.md.
bats_require_minimum_version 1.5.0
ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
source "$ROOT/tests/helpers/fence.bash"

EXPECTED_FILES="adapters/antigravity/prp-review-agents.md
adapters/claude-code/prp-review-agents.md
adapters/codex/prp-review-agents/SKILL.md
adapters/gemini/review-agents.toml
adapters/opencode/review-agents.md
adapters/thclaws/prp-review-agents/SKILL.md
prompts/review-agents.md"

# section FILE START END: the lines from the first line starting with START up to (not including) END
section() { prompt_text "$ROOT/$1" | awk -v s="$2" -v e="$3" 'index($0, s) == 1 {f=1} f && index($0, e) == 1 && !index($0, s) {exit} f'; }

@test 'the 2.0c section is in exactly the prompt and the 6 adapters' {
  got=$(cd "$ROOT" && grep -rlF '### 2.0c Advisory Interrogate' prompts adapters | sort)
  [ "$got" = "$EXPECTED_FILES" ] || { echo "got: $got" >&2; return 1; }
}

@test '2.0c sits after the round file is written and before 2.0a, in every file' {
  for f in $EXPECTED_FILES; do
    t=$(prompt_text "$ROOT/$f")
    w=$(grep -nF '> "$D/pr-{NUMBER}-round"' <<<"$t" | head -1 | cut -d: -f1)
    c=$(grep -nF '### 2.0c Advisory Interrogate' <<<"$t" | cut -d: -f1)
    a=$(grep -nF '### 2.0a Review Mode Decision' <<<"$t" | cut -d: -f1)
    [ -n "$w" ] && [ -n "$c" ] && [ -n "$a" ] && [ "$w" -lt "$c" ] && [ "$c" -lt "$a" ] || { echo "$f: $w $c $a" >&2; return 1; }
  done
}

@test '2.0c gates on round 1, never writes the round files, and has exactly one FATAL' {
  for f in $EXPECTED_FILES; do
    s=$(section "$f" '### 2.0c Advisory Interrogate' '### 2.0a')
    grep -qF '[ "$ROUND" = 1 ]' <<<"$s" || { echo "$f: no round gate" >&2; return 1; }
    ! grep -E '>>? *"[^"]*(reviewed-head|-round)"|(^|[^a-z])(rm|mv) .*(reviewed-head|-round)' <<<"$s" || { echo "$f: writes a round file" >&2; return 1; }
    code=$(awk '/^```bash$/ {b=1; next} /^```$/ {b=0} b' <<<"$s")
    [ "$(grep -c 'FATAL' <<<"$code")" = 1 ] || { echo "$f: FATAL count" >&2; return 1; }
    grep -F 'FATAL' <<<"$code" | grep -qF 'FATAL: interrogate changed round files — no agents started'
    grep -qF 'run_in_background: true' <<<"$s"; grep -qF '"{INTERROGATE_PRE}"' <<<"$s"
    grep -qF 'INTERROGATE: void — runner ended without a result (rc=<n>)' <<<"$s"
    grep -qF '[--interrogate|--no-interrogate]' <<<"$(prompt_text "$ROOT/$f")"
  done
}

@test 'no git add mentions interrogate and Step C only stamps r1_end' {
  for f in $EXPECTED_FILES; do
    t=$(prompt_text "$ROOT/$f")
    ! grep -E 'git add (-|"|\$|\.)' <<<"$t" | grep -qi interrogate || { echo "$f: git add" >&2; return 1; }
    c=$(section "$f" '**Step C' '### Post to GitHub' | grep -i interrogate)
    [ "$(grep -c . <<<"$c")" = 1 ] && grep -qE '^\[ "\$\(cat \.prp-output/reviews/pr-\{NUMBER\}-round 2>/dev/null\)" = 1 \] && T=.*timing\.sh" stamp .* r1_end >/dev/null 2>&1 \|\| true$' <<<"$c" \
      || { echo "$f: Step C: $c" >&2; return 1; }
    grep -qE '^\[ "\$\(cat \.prp-output/reviews/pr-7-round 2>/dev/null\)" = 1 \] && T=.*timing\.sh" stamp .* r1_agents_start >/dev/null 2>&1 \|\| true$' <<<"$(fence "$ROOT/$f" '### 2.2.0 Pass Budget')"
  done
}

# --- executable harness (prompts/review-agents.md only; adapters are covered by the greps above) ---
setup_repo() {
  W=$BATS_TEST_TMPDIR/w; FW=$BATS_TEST_TMPDIR/fw; BIN=$BATS_TEST_TMPDIR/bin; LOG=$BATS_TEST_TMPDIR/calls
  mkdir -p "$W" "$FW/scripts/review/interrogate" "$BIN"
  git -C "$W" init -q; git -C "$W" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
  BASE=$(git -C "$W" rev-parse HEAD); git -C "$W" -c user.name=t -c user.email=t@t commit -q --allow-empty -m head
  HEAD=$(git -C "$W" rev-parse HEAD); ln -s "$FW" "$W/.prp"
  mkdir -p "$W/.prp-output/reviews"; echo "$HEAD" > "$W/.prp-output/reviews/pr-7-reviewed-head"; echo 1 > "$W/.prp-output/reviews/pr-7-round"
  printf '#!/bin/sh\necho "select $*" >> %s\n[ -n "$SEL_ERR" ] && printf "%%s\\n" "$SEL_ERR" >&2\necho "${SEL_OUT:-FIRE changed code}"; exit "${SEL_RC:-0}"\n' "$LOG" > "$FW/scripts/review/interrogate/select.sh"
  printf '#!/bin/sh\necho "timing $*" >> %s\n[ -n "$TIMING_FAIL" ] && exit 2\nexit 0\n' "$LOG" > "$FW/scripts/review/interrogate/timing.sh"
  printf '#!/bin/sh\necho "gh $*" >> %s\n[ -n "$GH_FAIL" ] && exit 1\n[ -n "$GH_SLEEP" ] && sleep "$GH_SLEEP"\necho %s\n' "$LOG" "$BASE" > "$BIN/gh"; chmod +x "$BIN/gh"
}
pre() { fence "$ROOT/prompts/review-agents.md" '#### 2.0c-pre' | sed "s/{INTERROGATE_FLAG}/${FLAG:-}/g" > "$BATS_TEST_TMPDIR/pre.sh"
  run --separate-stderr env PATH="$BIN:$PATH" bash -c 'cd "$1" && bash "$2"' _ "$W" "$BATS_TEST_TMPDIR/pre.sh"; }
post() { fence "$ROOT/prompts/review-agents.md" '#### 2.0c-post' | sed "s/{INTERROGATE_PRE}/$1/g" > "$BATS_TEST_TMPDIR/post.sh"
  run --separate-stderr bash -c 'cd "$1" && bash "$2"' _ "$W" "$BATS_TEST_TMPDIR/post.sh"; }
pre_value() { sed -n 's/^INTERROGATE_PRE=//p' <<<"$output"; }

@test 'B6 a FIRE prints the hash and a launch under PRP_DIR; unchanged files pass post' {
  setup_repo; pre; [ "$status" -eq 0 ]
  PV=$(pre_value); [[ $PV =~ ^[0-9a-f]{64}\ [0-9a-f]{64}$ ]]
  L=$(sed -n 's/^INTERROGATE_LAUNCH=//p' <<<"$output"); [[ $L == "bash $(readlink -f "$FW")/scripts/review/interrogate/run.sh --pr 7 "* ]]
  [[ $L == *"--repo $W --base $BASE --head $HEAD --out "*/prp-interrogate/run-pr7-* ]]
  grep -q "^timing stamp $(git -C "$W" rev-parse --absolute-git-dir)/prp-interrogate/pr-7/timing.json r1_start$" "$LOG"
  post "$PV"; [ "$status" -eq 0 ]; [ "$output" = 'round files unchanged' ]
}

@test 'B5 a round file changed between pre and post is the one FATAL' {
  setup_repo; pre; PV=$(pre_value); echo 2 > "$W/.prp-output/reviews/pr-7-round"
  post "$PV"; [ "$status" -eq 1 ]; [ "$stderr" = 'FATAL: interrogate changed round files — no agents started' ]
  echo 1 > "$W/.prp-output/reviews/pr-7-round"; rm "$W/.prp-output/reviews/pr-7-reviewed-head"; post "$PV"; [ "$status" -eq 1 ]
}

@test 'B1 round 2 is not run: no hash, no selector' {
  setup_repo; echo 2 > "$W/.prp-output/reviews/pr-7-round"; pre
  [ "$status" -eq 0 ]; [ "$output" = 'INTERROGATE: not run — round 2 (pre-R1 only)' ]; ! grep -qE '^(select|timing)' "$LOG"
}

@test 'B4 and B11 a gh failure or conflicting flags skip with one line and exit 0' {
  setup_repo; GH_FAIL=1 pre; [ "$status" -eq 0 ]; [ "$output" = 'INTERROGATE: skipped — cannot compute base' ]
  FLAG=conflict pre; [ "$status" -eq 0 ]; [ "$output" = 'INTERROGATE: skipped — conflicting flags' ]; ! grep -q '^select' "$LOG"
}

@test 'B2 the selector exit codes map to one INTERROGATE line each, the flag passed through' {
  setup_repo
  FLAG=--no-interrogate SEL_OUT='SKIP forced-off' SEL_RC=1 pre; [ "$status" -eq 0 ]; [ "${lines[-1]}" = 'INTERROGATE: not run — SKIP forced-off' ]
  grep -q -- '--no-interrogate$' "$LOG"
  SEL_RC=2 pre; [ "${lines[-1]}" = 'INTERROGATE: skipped — selector error' ]
  SEL_RC=3 pre; [ "${lines[-1]}" = 'INTERROGATE: skipped — diff over the selector cap' ]
  SEL_RC=9 pre; [ "${lines[-1]}" = 'INTERROGATE: skipped — selector rc 9' ]; [ "$status" -eq 0 ]
}

# --- agent-devops#1471: terminal-only Interrogate line, timing note, round-1 stamps, bounded network, selector reason ---

@test 'T1 the Interrogate line is terminal-only in every file' {
  for f in $EXPECTED_FILES; do
    rc=$(section "$f" '### Round Check' '```bash')
    grep -qF 'terminal only' <<<"$rc" || { echo "$f: Round Check lacks terminal only" >&2; return 1; }
    grep -qF 'never into the `.prp-output/reviews/` artifact' <<<"$rc" || { echo "$f: Interrogate bullet lacks the never-into-artifact sentence" >&2; return 1; }
    grep -qF 'never a file under `.prp-output/`' <<<"$(section "$f" '### 2.0c Advisory Interrogate' '### 2.0a')" || { echo "$f: invariant" >&2; return 1; }
  done
}

@test 'T2 a failed timing stamp on the LAUNCH path prints INTERROGATE_TIMING; a good one does not' {
  setup_repo; TIMING_FAIL=1 pre; [ "$status" -eq 0 ]
  grep -q '^INTERROGATE_LAUNCH=' <<<"$output"; [ "${lines[-1]}" = 'INTERROGATE_TIMING=not recorded' ]
  pre; [ "$(grep -c 'INTERROGATE_TIMING' <<<"$output")" = 0 ]
  for f in $EXPECTED_FILES; do
    grep -qF 'append ` (timing not recorded)`' <<<"$(section "$f" '#### 2.0c-run' '#### 2.0c-post')" || { echo "$f: run prose" >&2; return 1; }
  done
}

# run an extracted stamp line: $1 = round file content ('' removes it), $2 = the line, $3 = the key it must contain
run_stamp() {
  rm -rf "$BATS_TEST_TMPDIR/w" "$BATS_TEST_TMPDIR/fw" "$BATS_TEST_TMPDIR/bin"; setup_repo; local line; line=$(sed "s#{PRP_DIR}#$FW#g; s#\$PRP_DIR#$FW#g" <<<"$2")
  grep -q "$3" <<<"$line" || return 1
  if [ -z "$1" ]; then rm "$W/.prp-output/reviews/pr-7-round"; else echo "$1" > "$W/.prp-output/reviews/pr-7-round"; fi
  : > "$LOG"; run bash -c 'cd "$1" && eval "$2"' _ "$W" "$line"
}

@test 'T3 r1_agents_start and r1_end are stamped only in round 1' {
  f="$ROOT/prompts/review-agents.md"
  L1=$(fence "$f" '### 2.2.0 Pass Budget' | head -1)
  L2=$(prompt_text "$f" | awk 'index($0,"**Step C")==1{f=1} f&&/^```bash$/{b=1;next} b&&/^```$/{exit} b' | sed 's/{NUMBER}/7/g' | tail -1)
  for pair in "L1:r1_agents_start" "L2:r1_end"; do
    v=${pair%%:*}; key=${pair##*:}; line=${!v}
    run_stamp 1 "$line" "$key"; [ "$status" -eq 0 ]; grep -q "timing stamp .* $key$" "$LOG"
    run_stamp 2 "$line" "$key"; [ "$status" -eq 0 ]; [ "$(grep -c '^timing' "$LOG")" = 0 ]
    run_stamp '' "$line" "$key"; [ "$status" -eq 0 ]; [ "$(grep -c '^timing' "$LOG")" = 0 ]
  done
}

@test 'T4 a hanging gh is cut at the bound; a bad bound falls back to 60 and still launches' {
  setup_repo; RT=$(command -v timeout)
  printf '#!/bin/sh\necho "timeout $*" >> %s\nexec %s "$@"\n' "$LOG" "$RT" > "$BIN/timeout"; chmod +x "$BIN/timeout"
  SECONDS=0; PRP_INTERROGATE_NET_SECS=1 GH_SLEEP=5 pre
  [ "$status" -eq 0 ]; [ "${lines[-1]}" = 'INTERROGATE: skipped — cannot compute base' ]; [ "$SECONDS" -lt 4 ]
  grep -q '^timeout -k 5 1 gh ' "$LOG"
  # every bad bound must reach timeout as 60 (timeout 0 would mean no limit at all)
  for bad in abc 0 99999 ' 5' '5 '; do
    : > "$LOG"; PRP_INTERROGATE_NET_SECS="$bad" pre; [ "$status" -eq 0 ]
    grep -q '^INTERROGATE_LAUNCH=' <<<"$output" || { echo "bound '$bad': no launch" >&2; return 1; }
    grep -q '^timeout -k 5 60 gh ' "$LOG" || { echo "bound '$bad' did not fall back to 60" >&2; return 1; }
  done
}

@test 'T5 no timeout binary skips with one line and never calls gh; the fetch is wrapped' {
  setup_repo; NB=$BATS_TEST_TMPDIR/nobin; mkdir -p "$NB"
  for c in bash git cat sha256sum awk paste readlink mkdir date head tr cut rm mktemp printf sed dirname env; do
    p=$(command -v $c) && ln -s "$p" "$NB/$c"; done
  ln -s "$BIN/gh" "$NB/gh"
  fence "$ROOT/prompts/review-agents.md" '#### 2.0c-pre' | sed 's/{INTERROGATE_FLAG}//g' > "$BATS_TEST_TMPDIR/pre.sh"
  run --separate-stderr env PATH="$NB" "$NB/bash" -c 'cd "$1" && bash "$2"' _ "$W" "$BATS_TEST_TMPDIR/pre.sh"
  [ "$status" -eq 0 ]; [ "${lines[-1]}" = 'INTERROGATE: skipped — no timeout command' ]
  n=$(grep -c '^gh ' "$LOG" 2>/dev/null || true); [ "${n:-0}" = 0 ]
  grep -qF '"$TO" -k 5 "$NS" git fetch' "$BATS_TEST_TMPDIR/pre.sh"
}

@test 'T6 a selector error carries its stderr reason; empty stderr and rc 0/1 stay unchanged' {
  setup_repo
  SEL_RC=2 SEL_ERR='error: bad base' pre; [ "${lines[-1]}" = 'INTERROGATE: skipped — selector error: error: bad base' ]
  SEL_RC=2 pre; [ "${lines[-1]}" = 'INTERROGATE: skipped — selector error' ]
  SEL_RC=1 SEL_OUT='SKIP x' SEL_ERR=noise pre; [ "${lines[-1]}" = 'INTERROGATE: not run — SKIP x' ]
  SEL_RC=0 SEL_ERR=noise pre; ! grep -q noise <<<"$output"
}

@test 'T7 the selector reason is printable, one line and at most 200 chars' {
  setup_repo
  SEL_RC=3 SEL_ERR=$'\e[31mred\e[0m'"$(printf 'x%.0s' {1..300})" pre
  last=${lines[-1]}; pfx='INTERROGATE: skipped — diff over the selector cap: '
  [[ $last == "$pfx"* ]]; [ "$(grep -c $'\e' <<<"$output")" = 0 ]; r=${last#"$pfx"}; [ "${#r}" -le 200 ]; [ "${#r}" -gt 0 ]
}
