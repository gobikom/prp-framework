#!/usr/bin/env bash
# Shared test run for prp-review-agents (agent-devops#1325): the command the three core passes
# would each run is run once per round, in the review clone, before they start.
#
# Invariant: a shared test result is never hidden and never stands for another commit. The command
# starts only in a review clone whose HEAD is the given head; a failing, unfinished or impossible
# run is shown as such; a command that changes tracked files or HEAD leaves the clone back at that
# head. A saving, not a gate. The command is run as arguments, never through a shell.
#
# usage: shared-tests.sh <clone> <head40> -- <command> [args...]
#   <clone> is the REVIEW_CLONE printed by review-clone.sh (<root>/clone); all output of the
#   command goes to <root>/shared-tests.log, so Clone cleanup removes it.
#   Prints one line:
#     SHARED-TESTS head=<sha> exit=<n>[ unfinished][ restored=yes] cmd=<...> summary=<...> log=<path>
#   The limit is ${PRP_SHARED_TESTS_SECS:-540} seconds, enforced by pass-budget.sh.
# exit 0 = the line was printed (whatever the command's own status); 1 = the command could not be
# run on that head (not a review clone, wrong head, no `timeout`) or the clone could not be
# restored; 2 = usage error / bad value.
set -euo pipefail

DEFAULT_SECS=540
MAX_SECS=14400
FIELD_MAX=200

usage() { echo "error: $*" >&2; exit 2; }
die() { echo "error: $*" >&2; exit 1; }

# clean <text> -> one printable field. Printable ASCII only, so no control character, line
# separator or look-alike letter is left, and the two words that would make a pass body
# unpostable (a timebox mention: pass-budget.sh check-body; the marker name: post.sh) are
# then found by a plain match. Such a field is replaced, never edited around.
clean() {
  local v letters lower
  v=$(printf '%s' "$1" | LC_ALL=C tr '\t\r\n' '   ' | LC_ALL=C tr -cd ' -~' | LC_ALL=C tr -d '`"|') || return 1
  lower=$(printf '%s' "$v" | LC_ALL=C tr 'A-Z' 'a-z') || return 1
  letters=$(printf '%s' "$lower" | LC_ALL=C tr -cd 'a-z') || return 1
  if [[ $letters == *timebox* || $lower == *safe-merge-review* ]]; then v='(omitted)'; fi
  printf '%s' "${v:0:$FIELD_MAX}"
}

[[ $# -ge 4 ]] || usage 'expected: <clone> <head40> -- <command> [args...]'
clone=$1 head=$2
[[ $clone == /* ]] || usage 'the clone path must be absolute'
[[ $head =~ ^[0-9a-f]{40}$ ]] || usage 'the head must be 40 lowercase hex characters'
[[ $3 == -- ]] || usage 'expected -- before the command'
shift 3
[[ -n $1 ]] || usage 'the command is empty'
secs=${PRP_SHARED_TESTS_SECS-$DEFAULT_SECS}
[[ $secs =~ ^[0-9]{1,5}$ ]] && (( 10#$secs >= 1 && 10#$secs <= MAX_SECS )) \
  || usage "PRP_SHARED_TESTS_SECS must be 1..$MAX_SECS"

command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1 \
  || die 'no timeout command (timeout/gtimeout) — the command was not run'
here=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || die 'cannot resolve the script directory'
[[ -f $here/pass-budget.sh ]] || die 'pass-budget.sh is missing beside this script — the command was not run'

# A caller's Git environment must not redirect the checks or the restore to another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
g() { git -C "$clone" -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"; }
# The restore below is a hard reset: only a review clone (marker beside it, own .git) may be
# given, never an author worktree, whose HEAD is the reviewed head too.
root=${clone%/*}
[[ ${clone##*/} == clone && -d $clone/.git && ! -L $clone && -f $root/.prp-review-root ]] \
  || die "$clone is not a review clone — the command was not run"
now=$(g rev-parse --verify HEAD) || die 'cannot read the clone HEAD — the command was not run'
[[ $now == "$head" ]] || die "the clone HEAD is $now, not $head — the command was not run"

tmp=$(mktemp) || die 'cannot create a temporary file — the command was not run'
rm -f -- "$tmp"
log=$root/shared-tests.log
rm -f -- "$log" && : > "$log" || die "cannot write $log — the command was not run"
quoted=$(printf '%q ' "$@")
cd -- "$clone" || die 'cannot enter the clone — the command was not run'
epoch=$(( $(date +%s) + 10#$secs ))
rc=0
bash "$here/pass-budget.sh" run "$epoch" -- "$@" </dev/null >"$log" 2>&1 || rc=$?

unfinished=''
if (( rc == 124 )); then
  unfinished=' unfinished'
  # pass-budget.sh words its cut in a way no pass body may repeat, and passes read this log.
  LC_ALL=C sed '/^PASS-TIMEBOXED: /d' "$log" > "$log.tmp" && mv -f -- "$log.tmp" "$log" \
    || die "cannot rewrite $log (the command did not finish)"
fi

# Restore before the line is printed: 3.0 refuses a clone with a moved HEAD or changed files.
at_head() {
  local h
  h=$(g rev-parse --verify HEAD) && [[ $h == "$head" ]] \
    && g diff --quiet HEAD -- && g diff --quiet --cached "$head" --
}
restored=''
if ! at_head; then
  g reset --quiet --hard "$head" >&2 && at_head \
    || die "could not restore the clone to $head after the command (its exit status was $rc$unfinished)"
  restored=' restored=yes'
fi

last=$(LC_ALL=C tr '\t\r' '  ' < "$log" | LC_ALL=C tr -cd '\n -~' | LC_ALL=C awk 'NF { l = $0 } END { print l }') \
  || die "cannot read $log (the command exit status was $rc$unfinished)"
cmd=$(clean "${quoted% }") && summary=$(clean "$last") \
  || die "cannot clean the result (the command exit status was $rc$unfinished)"
printf 'SHARED-TESTS head=%s exit=%s%s%s cmd=%s summary=%s log=%s\n' \
  "$head" "$rc" "$unfinished" "$restored" "$cmd" "$summary" "$log"
