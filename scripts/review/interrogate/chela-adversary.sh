#!/usr/bin/env bash
# RETIRED (agent-devops#1467, operator Option B 2026-12-04): review is static-only. The next line prints one fixed
# line, then exits 3; nothing below it is reached on a normal invocation, and no flag, env var or config changes that.
# Everything after the next line is dead code kept only until the stacked deletion PR: the old header and body below
# describe behaviour (sandbox, PID namespace, exit 0/2, reports) that no longer exists.
echo "INTERROGATE: void — chela-adversary retired, review is static-only (agent-devops#1467)"; exit 3
# One interrogate adversary on a non-Claude model via chela (agent-devops#1456, PR-C2b).
# usage: chela-adversary.sh start --src <clone> --head <sha> --base <sha> --work <work dir> --dir <out dir>
#          --leftover <tgz> --intent-file <f> --model <m> --adapter <hook adapter> --ulimit-nproc <n> [--timeout 45m] -- <bwrap args>
# Setup goes into --work before chela starts: its own CHELA_HOME (config.json holds only the PreToolUse
# bash hook adapter -> python3 -I guard-hook.py, fail_mode closed, no MCP servers; codex-auth is a link to the
# read-only bound dir, never read here), its own clone wt, the prompt. chela then runs in the bwrap
# profile run.sh passes after -- (the work dir is its only rw dir of its own). After it exits, result.json,
# findings.md and the leftover tar of wt are read by more bwrap runs in the same profile and reach the
# host only as capped bytes on a pipe, written to fresh files in the runner-owned --dir and --leftover:
# result.json and findings.md at 1 MiB, the leftover tgz at 16 MiB (over: dropped and logged); chela's
# stdout/stderr logs at 1 MiB each (over: cut to 1 MiB and logged; the rest is drained, never SIGPIPE). Every
# sandbox run goes through the ulimit -u wrapper and a timeout.
# The host never opens a path in the work dir after chela started; run.sh removes it with rm -rf.
# --dir/exit.txt and --dir/done are written last on every path once --dir is known.
set -uo pipefail
umask 077
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DIR=""
finish() {
  if [ -d "$DIR" ]; then echo "exit=${1:-1}" > "$DIR/exit.txt"; date -u +%Y-%m-%dT%H:%M:%SZ > "$DIR/done"; fi
  exit "${1:-1}"
}
usage() { sed -n '3,4p' "$0" >&2; finish 2; }
[ "${1:-}" = start ] || usage
shift
SRC="" HEAD="" BASE="" WORK="" LEFT="" INTENT="" MODEL="" ADAPTER="" TMO=45m NPROC=""
while [ $# -gt 1 ] && [ "$1" != -- ]; do
  case "$1" in
    --src) SRC=$2;; --head) HEAD=$2;; --base) BASE=$2;; --work) WORK=$2;; --dir) DIR=$2;; --leftover) LEFT=$2;;
    --intent-file) INTENT=$2;; --model) MODEL=$2;; --adapter) ADAPTER=$2;; --timeout) TMO=$2;; --ulimit-nproc) NPROC=$2;; *) usage;;
  esac
  shift 2
done
[ "${1:-}" = -- ] && shift
[ -d "$SRC" ] && [ -d "$WORK" ] && [ -d "$DIR" ] && [ -n "$LEFT" ] && [ -f "$INTENT" ] && [ -n "$MODEL" ] \
  && [[ $HEAD =~ ^[0-9a-f]{40}$ && $BASE =~ ^[0-9a-f]{40}$ && $NPROC =~ ^[1-9][0-9]*$ ]] || usage
[ -x "$ADAPTER" ] || { echo "chela hook adapter missing: $ADAPTER" >&2; finish 2; }
AUTH=$(realpath -e -- "$HOME/.chela/codex-auth") || { echo "no ~/.chela/codex-auth" >&2; finish 2; }
BW=("$@") UL=(/usr/bin/bash -c 'ulimit -u "$1" || exit 1; shift; exec "$@"' -- "$NPROC")
CH=$WORK/home WT=$WORK/wt
mkdir -m 700 -- "$CH" && ln -s -- "$AUTH" "$CH/codex-auth" || finish 1
python3 -I -c 'import json, sys; json.dump({"hooks": {"PreToolUse": [{"tool": "bash", "command": [sys.argv[1], "/usr/bin/python3", "-I", sys.argv[2]],
  "timeout_secs": 10, "fail_mode": "closed"}]}, "mcp_servers": {}}, open(sys.argv[3], "w"))' \
  "$ADAPTER" "$HERE/guard-hook.py" "$CH/config.json" || finish 1
{ git -c core.hooksPath=/dev/null clone -q --no-hardlinks --no-checkout -- "$SRC" "$WT" \
  && git -C "$WT" -c core.hooksPath=/dev/null checkout -q --detach "$HEAD" \
  && git -C "$WT" config core.hooksPath /dev/null && mkdir -p -m 700 "$WT/.interrogate/scratch"; } >/dev/null 2>&1 || finish 1
IW=$WT/.interrogate
{ printf 'You are one adversary (gpt-sol) in an interrogate of a code change. Break it, and prove each finding with a run: a failing test, a repro script, or command output that shows the wrong behaviour. Leave out anything you did not run. No findings is a valid result.\n\n'
  printf 'Scope: git diff %s..HEAD in %s (detached at %s). Keep every scratch file under %s. Do not commit or push. No gh, curl or wget. Prefix builds and tests with nice -n 19 and run each probe under timeout 600. Stop probing by 40 minutes.\n\n' "$BASE" "$WT" "$HEAD" "$IW/scratch"
  printf 'Write your findings to %s: for each, a title, the exact command, the output it printed, and the output the intent requires (or "no findings").\n\nIntent, from the commit messages:\n' "$IW/findings.md"
  cat -- "$INTENT"; } > "$WORK/prompt.txt" || finish 1

# --foreground keeps timeout and bwrap in this process group, so run.sh's group kill reaches them
LCAP=1048576; cap() { python3 -I -c 'import os, sys  # up to n bytes to the file, then drain; on a file error keep draining, exit 1
n, f, bad = int(sys.argv[2]), None, 0
try: f = os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
except OSError: bad = 1
while b := os.read(0, 65536):
    if f is not None and n > 0:
        try: n -= os.write(f, b[:n])
        except OSError: f, bad = None, 1
sys.exit(bad)' "$1" "$((LCAP + 1))"; }
{ nice -n 19 timeout --foreground "$TMO" bwrap "${BW[@]}" --setenv CHELA_HOME "$CH" --setenv TMPDIR "$IW/scratch" \
  --setenv PRP_INTERROGATE_SCRATCH "$WORK" --chdir "$WT" -- "${UL[@]}" chela --prompt-file "$WORK/prompt.txt" \
  --model "$MODEL" --cwd "$WT" --policy allow-all \
  --tools bash,read_file,read_files,edit_file,write_file,glob_search,grep_search \
  --result "$WORK/result.json" --output-format text < /dev/null 2>&1 >&3 3>&- | cap "$DIR/stderr.log"; ps=("${PIPESTATUS[@]}")
  [ "${ps[1]}" = 0 ] || echo "stderr.log cap failed (rc=${ps[1]})" >> "$DIR/cleanup.log"; exit "${ps[0]}"; } \
  3>&1 | cap "$DIR/stdout.log"  # stderr -> its own capped pipe, stdout -> fd 3; bash waits for every element
ps=("${PIPESTATUS[@]}"); rc=${ps[0]}
[ "${ps[1]}" = 0 ] || echo "stdout.log cap failed (rc=${ps[1]})" >> "$DIR/cleanup.log"
for f in stdout stderr; do  # --dir is runner-owned: only the host writes there
  if [ "$(stat -c %s -- "$DIR/$f.log" 2>/dev/null || echo 0)" -gt "$LCAP" ]; then
    if truncate -s "$LCAP" -- "$DIR/$f.log"; then echo "$f.log capped at 1 MiB"; else echo "$f.log cap truncate FAILED"; fi >> "$DIR/cleanup.log"; fi
done
inside() { timeout --foreground 300 bwrap "${BW[@]}" --chdir "$WORK" -- "${UL[@]}" /usr/bin/bash -c "$1"; }
inside 'timeout 30 head -c 1048576 -- result.json' > "$DIR/result.json" || rm -f -- "$DIR/result.json"
inside 'timeout 30 head -c 1048576 -- wt/.interrogate/findings.md' > "$DIR/findings.md" || rm -f -- "$DIR/findings.md"
CAP=16777216  # an over-cap archive is dropped (a cut gzip is unusable), never kept truncated
inside 'set -o pipefail; cd wt && git -c core.hooksPath=/dev/null -c core.fsmonitor=false ls-files -o --exclude-standard -z \
  | tar --null -T - -czf -' | head -c "$((CAP + 1))" > "$LEFT"; rcs=("${PIPESTATUS[@]}")
if [ "$(stat -c %s -- "$LEFT" 2>/dev/null || echo 0)" -gt "$CAP" ]; then
  : > "$LEFT"; echo "leftover over $CAP bytes: dropped" | tee -a "$DIR/cleanup.log" >&2
elif [ "${rcs[0]}" != 0 ]; then echo "leftover tar failed rc=${rcs[0]}" | tee -a "$DIR/cleanup.log" >&2; fi
finish "$rc"
