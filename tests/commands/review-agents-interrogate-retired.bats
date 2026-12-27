#!/usr/bin/env bats
# agent-devops#1467 PR2: Phase 2.0c is retired. Review is static-only. In the prompt and its 5 adapters,
# 2.0c is one constant fence that prints a fixed disabled line. It takes no placeholder, so no flag text
# (raw or normalized) reaches shell source, and it names no scripts/review/interrogate/ path.
# Executable checks run each file's 2.0c fence under /bin/bash in a scratch dir. PATH holds only logging
# shims, and .prp points at a scratch framework whose interrogate file names are harmless logging stubs, so a
# shimmed command or a script reached through .prp or {PRP_DIR} lands in the log. Independently of PATH, the
# fence runs under xtrace and the trace must hold exactly the one echo, so any other command (an absolute path,
# a builtin, eval, a subshell) fails the run too. Nothing here runs a real interrogate script, a sandbox, a
# model or a tool.
bats_require_minimum_version 1.5.0
ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
load ../helpers/refute-match
source "$ROOT/tests/helpers/fence.bash"

EXPECTED_FILES="adapters/claude-code/prp-review-agents.md
adapters/codex/prp-review-agents/SKILL.md
adapters/gemini/review-agents.toml
adapters/opencode/review-agents.md
adapters/thclaws/prp-review-agents/SKILL.md
prompts/review-agents.md"
HEADING='### 2.0c Interrogate (retired, agent-devops#1467)'
NOTICE='INTERROGATE: disabled — review is static-only (agent-devops#1467)'

# section FILE: the 2.0c section text, from its heading up to (not including) 2.0a
section() {
  local text
  text=$(prompt_text "$ROOT/$1") || return 1
  awk -v s="$HEADING" 'index($0, s) == 1 {f=1} f && index($0, "### 2.0a") == 1 {exit} f' <<< "$text"
}

# Argument cases: none, each legacy flag, both, and hostile text that would act if it were ever interpolated.
args_case() { case "$1" in
  0) printf '7' ;; 1) printf '7 --interrogate' ;; 2) printf '7 --no-interrogate' ;;
  3) printf '7 --interrogate --no-interrogate' ;; 4) printf '7 --interrogate;touch %s/inj' "$S" ;;
  5) printf '7 $(touch %s/inj) `touch %s/inj`' "$S" "$S" ;; 6) printf '7 --interrogate\ntouch %s/inj' "$S" ;;
esac; }
NCASES=7

# substituted FILE ARGS: the file's prompt text with every placeholder the generator and runtime fill
# replaced (the args placeholder of each adapter per adapters.yml, {ARGS}, {PRP_DIR}), then the 2.0c fence
# extracted through the shared fence() (which fills {NUMBER}).
substituted() {
  local t="$BATS_TEST_TMPDIR/sub.md" src="$1"
  case "$src" in /*) ;; *) src="$ROOT/$src" ;; esac
  A="$2" P="$FW" python3 -I -c '
import os, sys
t = sys.stdin.read()
for k in ("$ARGUMENTS", "{{args}}", "{ARGS}"):
    t = t.replace(k, os.environ["A"])
sys.stdout.write(t.replace("{PRP_DIR}", os.environ["P"]))' < <(prompt_text "$src") > "$t"
  fence "$t" "$HEADING"
}

setup() {
  S=$BATS_TEST_TMPDIR/s; FW=$BATS_TEST_TMPDIR/fw; SH=$BATS_TEST_TMPDIR/shims; LOG=$S/log
  mkdir -p "$S/w" "$FW/scripts/review/interrogate" "$SH"
  for n in run.sh select.sh timing.sh chela-adversary.sh tool-ns.sh validate.py guard-hook.py; do   # scratch stubs
    printf '#!/bin/sh\nprintf "%%s\\n" "stub:$0 $*" >> "%s"\n' "$LOG" > "$FW/scripts/review/interrogate/$n"
    chmod +x "$FW/scripts/review/interrogate/$n"
  done
  for n in bash sh dash zsh ksh busybox gh git timeout gtimeout python3 perl node ruby curl readlink mkdir date \
           cat env xargs nohup setsid sudo claude chela codex; do   # logging shims
    printf '#!/bin/sh\nprintf "%%s\\n" "shim:%s $*" >> "%s"\n' "$n" "$LOG" > "$SH/$n"; chmod +x "$SH/$n"
  done
  ln -s "$FW" "$S/w/.prp"
}

# run_fence: run SRC (the fence text) under the absolute interpreter, PATH = shims only, xtrace to $S/trace
run_fence() { [ -x /bin/bash ]; printf '%s\n' "$SRC" > "$S/fence.sh"; rm -f "$S/trace"
  run --separate-stderr env -i HOME="$S" PATH="$SH" /bin/bash -c \
    'cd "$1" && { exec 9>"$3"; BASH_XTRACEFD=9; PS4="+ "; set -x; . "$2"; set +x; }' _ "$S/w" "$S/fence.sh" "$S/trace"; }
# assert_trace_only_echo: the fence executed exactly one command, the pinned echo (PATH-independent)
assert_trace_only_echo() { local want got
  want=$(printf '+ . %s\n++ echo %s\n+ set +x' "$S/fence.sh" "'$NOTICE'")
  got=$(cat "$S/trace" 2>/dev/null) || { echo "no trace" >&2; return 1; }
  [ "$got" = "$want" ] || { echo "fence ran more than the echo: $got" >&2; return 1; }; }
assert_not_reached() { [ ! -e "$LOG" ] || { echo "runner/tool reached: $(cat "$LOG")" >&2; return 1; }
  [ ! -e "$S/inj" ] || { echo "argument text was executed" >&2; return 1; }; }

@test 'S1 no prompt or adapter names an interrogate script, launch, timing or advisory report' {
  local out
  for f in $EXPECTED_FILES; do
    t=$(prompt_text "$ROOT/$f")
    for bad in 'scripts/review/interrogate/' 'prp-interrogate' 'INTERROGATE_LAUNCH' 'INTERROGATE_PRE' \
               'INTERROGATE_TIMING' 'select.sh' 'timing.sh' 'run.sh' 'Interrogate (advisory' 'r1_agents_start' 'r1_end'; do
      refute_match -F -- "$bad" <<< "$t" || { echo "$f still has: $bad" >&2; return 1; }
    done
    out=$(section "$f")
    refute_match -F 'run_in_background' <<< "$out" || { echo "$f: 2.0c backgrounds something" >&2; return 1; }
  done
}

@test 'S2 the retired 2.0c heading is in exactly the 6 files, once, after the round-file write and before 2.0a' {
  got=$(cd "$ROOT" && grep -rlF "$HEADING" prompts adapters | sort)
  [ "$got" = "$EXPECTED_FILES" ] || { echo "got: $got" >&2; return 1; }
  refute_match -rF '### 2.0c Advisory Interrogate' "$ROOT/prompts" "$ROOT/adapters" || { echo "old heading is back" >&2; return 1; }
  for f in $EXPECTED_FILES; do
    t=$(prompt_text "$ROOT/$f")
    [ "$(grep -cF "$HEADING" <<<"$t")" = 1 ]
    # the round-file write is in scripts/review/prepare.sh, run by the 2.0 fence's call
    grep -qF '> "$D/pr-$PR-round"' "$ROOT/scripts/review/prepare.sh"
    w=$(grep -nF 'bash "$PRP_DIR/scripts/review/prepare.sh" head ' <<<"$t" | head -1 | cut -d: -f1)
    c=$(grep -nF "$HEADING" <<<"$t" | cut -d: -f1); a=$(grep -nF '### 2.0a Review Mode Decision' <<<"$t" | cut -d: -f1)
    [ -n "$w" ] && [ "$w" -lt "$c" ] && [ "$c" -lt "$a" ] || { echo "$f: $w $c $a" >&2; return 1; }
    grep -qF '[--interrogate|--no-interrogate]' <<<"$t"   # still accepted by the grammar
    grep -qF '`--interrogate` and `--no-interrogate` are accepted for compatibility and ignored' <<<"$t"
  done
}

@test 'S3 no flag placeholder anywhere, and the 2.0c fence is one constant line with no placeholder' {
  for f in $EXPECTED_FILES; do
    t=$(prompt_text "$ROOT/$f")
    refute_match -F 'INTERROGATE_FLAG' <<< "$t" || { echo "$f: INTERROGATE_FLAG remains" >&2; return 1; }
    src=$(prompt_text "$ROOT/$f" | awk -v s="$HEADING" 'index($0, s) == 1 {f=1} f && /^```bash$/ {b=1; next} b && /^```$/ {exit} b')
    [ "$src" = "echo \"$NOTICE\"" ] || { echo "$f fence: $src" >&2; return 1; }
    [ "$(grep -c '^```bash$' <<<"$(section "$f")")" = 1 ] || { echo "$f: 2.0c has more than one fence" >&2; return 1; }
  done
}

@test 'X1a after real placeholder substitution the 2.0c fence is byte-identical for every argument case' {
  for f in $EXPECTED_FILES; do
    ref=$(substituted "$f" "$(args_case 0)")
    for i in $(seq 1 $((NCASES - 1))); do
      [ "$(substituted "$f" "$(args_case "$i")")" = "$ref" ] || { echo "$f: case $i changed the fence" >&2; return 1; }
    done
    [ "$ref" = "echo \"$NOTICE\"" ]
  done
}

@test 'X1b every file x argument case: pinned one-line notice, empty stderr, exit 0, nothing reached' {
  for f in $EXPECTED_FILES; do
    for i in $(seq 0 $((NCASES - 1))); do
      SRC=$(substituted "$f" "$(args_case "$i")"); run_fence
      [ "$status" -eq 0 ] && [ -z "$stderr" ] || { echo "$f case $i: rc=$status err=$stderr" >&2; return 1; }
      [ "$output" = "$NOTICE" ] || { echo "$f case $i: out=$output" >&2; return 1; }
      [ "$(printf '%s\n' "$output" | wc -l)" -eq 1 ]
      assert_not_reached || { echo "$f case $i" >&2; return 1; }
      assert_trace_only_echo || { echo "$f case $i" >&2; return 1; }
    done
  done
}

# The harness must not be vacuous: a launch reaches the scratch stubs and is caught by the log check above.
@test 'M1 a bare-bash launch appended to the fence reaches the bash shim and fails the not-reached check' {
  SRC="$(substituted prompts/review-agents.md "$(args_case 1)")"$'\n''bash .prp/scripts/review/interrogate/run.sh --pr 7'
  run_fence; grep -qF 'shim:bash .prp/scripts/review/interrogate/run.sh --pr 7' "$LOG"
  run ! assert_not_reached; [[ "$output" == *'runner/tool reached: shim:bash'* ]]
}

@test 'M2 an absolute-interpreter launch appended to the fence reaches the run.sh stub and fails the not-reached check' {
  SRC="$(substituted prompts/review-agents.md "$(args_case 1)")"$'\n''/bin/bash .prp/scripts/review/interrogate/run.sh --pr 7'
  run_fence; grep -qF 'stub:.prp/scripts/review/interrogate/run.sh --pr 7' "$LOG"
  run ! assert_not_reached; [[ "$output" == *'runner/tool reached: stub:'*'run.sh --pr 7'* ]]
}

@test 'M3 a marker-only launch line fails the output pin (structural evidence only; reaches nothing)' {
  SRC="$(substituted prompts/review-agents.md "$(args_case 1)")"$'\n''echo "INTERROGATE_LAUNCH=x"'
  run_fence; [ "$status" -eq 0 ]; [[ "$output" == *'INTERROGATE_LAUNCH=x'* ]]; [ "$output" != "$NOTICE" ]; [ ! -e "$LOG" ]
  run ! assert_trace_only_echo
}

# Per file, a launch placed inside the real 2.0c fence (not appended to the harness) through an absolute,
# unshimmed path escapes the log, and is caught by the trace check. /usr/bin/true stands in for the launch.
@test 'M4 an absolute-path command inside the 2.0c fence of each file escapes the log but fails the trace check' {
  [ -x /usr/bin/true ]
  for f in $EXPECTED_FILES; do
    m="$BATS_TEST_TMPDIR/mut.md"
    prompt_text "$ROOT/$f" | N="echo \"$NOTICE\"" python3 -I -c '
import os, sys
t = sys.stdin.read(); n = os.environ["N"]
assert t.count(n + "\n") == 1
sys.stdout.write(t.replace(n + "\n", n + "\n/usr/bin/true --pr 7\n"))' > "$m"
    SRC=$(substituted "$m" "$(args_case 1)"); [ "$(printf '%s\n' "$SRC" | wc -l)" -eq 2 ]
    run_fence; [ "$status" -eq 0 ] && [ "$output" = "$NOTICE" ] || { echo "$f: rc=$status out=$output" >&2; return 1; }
    assert_not_reached || { echo "$f: unexpectedly logged" >&2; return 1; }
    run ! assert_trace_only_echo
    [[ "$output" == *'/usr/bin/true --pr 7'* ]] || { echo "$f: trace did not catch it: $output" >&2; return 1; }
    rm -f "$LOG"
  done
}
