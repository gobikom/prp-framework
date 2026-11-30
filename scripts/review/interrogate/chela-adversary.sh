#!/usr/bin/env bash
# One interrogate adversary on a non-Claude model via chela (agent-devops#1456, PR-C2b).
# usage: chela-adversary.sh start --src <clone> --head <sha> --base <sha> --dir <d> --intent-file <f>
#                                 --model <m> --adapter <hook adapter> [--timeout 45m] -- <bwrap args>
#        chela-adversary.sh wait <d> [secs=540]   (prints DONE exit=<rc> or WAITING (<n>s))
# start runs chela inside the sandbox profile run.sh passes after --, with its own CHELA_HOME
# (<d>/home: config.json holds only the PreToolUse bash hook adapter -> guard-hook.py, fail_mode
# closed, no MCP servers; codex-auth is a link to the read-only bound dir, never read here) and its
# own clone <d>/wt. Findings and scratch live in <wt>/.interrogate (chela's file tools are bound to
# the worktree) and are copied out. The leftovers are tarred, the tar is verified, and only then is
# wt removed. <d>/done is always written last, so the orchestrator's wait ends.
set -uo pipefail
umask 077
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ "${1:-}" = wait ]; then
  d=${2:?dir}; max=${3:-540}; t=0
  while [ ! -e "$d/done" ] && [ "$t" -lt "$max" ]; do sleep 15; t=$((t + 15)); done
  if [ -e "$d/done" ]; then echo "DONE $(cat "$d/exit.txt" 2>/dev/null)"; else echo "WAITING (${t}s)"; fi
  exit 0
fi
[ "${1:-}" = start ] || { sed -n '3,5p' "$0" >&2; exit 2; }
shift
SRC="" HEAD="" BASE="" DIR="" INTENT="" MODEL="" ADAPTER="" TMO=45m
while [ $# -gt 0 ] && [ "$1" != -- ]; do
  case "$1" in
    --src) SRC=$2;; --head) HEAD=$2;; --base) BASE=$2;; --dir) DIR=$2;; --intent-file) INTENT=$2;;
    --model) MODEL=$2;; --adapter) ADAPTER=$2;; --timeout) TMO=$2;; *) sed -n '3,5p' "$0" >&2; exit 2;;
  esac
  shift 2
done
[ "${1:-}" = -- ] && shift
[ -d "$SRC" ] && [ -d "$DIR" ] && [ -f "$INTENT" ] && [ -n "$MODEL" ] && [[ $HEAD =~ ^[0-9a-f]{40}$ && $BASE =~ ^[0-9a-f]{40}$ ]] \
  || { sed -n '3,5p' "$0" >&2; exit 2; }
[ -x "$ADAPTER" ] || { echo "chela hook adapter missing: $ADAPTER" >&2; exit 2; }
AUTH=$(realpath -e -- "$HOME/.chela/codex-auth") || { echo "no ~/.chela/codex-auth" >&2; exit 2; }
finish() { echo "exit=${1:-1}" > "$DIR/exit.txt"; date -u +%Y-%m-%dT%H:%M:%SZ > "$DIR/done"; exit "${1:-1}"; }

CH=$DIR/home WT=$DIR/wt
mkdir -m 700 -- "$CH" && ln -s -- "$AUTH" "$CH/codex-auth" || finish 1
python3 -I -c 'import json, sys; json.dump({"hooks": {"PreToolUse": [{"tool": "bash", "command": sys.argv[1:3],
  "timeout_secs": 10, "fail_mode": "closed"}]}, "mcp_servers": {}}, open(sys.argv[3], "w"))' \
  "$ADAPTER" "$HERE/guard-hook.py" "$CH/config.json" || finish 1
{ git -c core.hooksPath=/dev/null clone -q --no-hardlinks --no-checkout -- "$SRC" "$WT" \
  && git -C "$WT" -c core.hooksPath=/dev/null checkout -q --detach "$HEAD" \
  && git -C "$WT" config core.hooksPath /dev/null && mkdir -p -m 700 "$WT/.interrogate/scratch"; } >/dev/null 2>&1 || finish 1
IW=$WT/.interrogate
{ printf 'You are one adversary (gpt-sol) in an interrogate of a code change. Break it, and prove each finding with a run: a failing test, a repro script, or command output that shows the wrong behaviour. Leave out anything you did not run. No findings is a valid result.\n\n'
  printf 'Scope: git diff %s..HEAD in %s (detached at %s). Keep every scratch file under %s. Do not commit or push. No gh, curl or wget. Prefix builds and tests with nice -n 19 and run each probe under timeout 600. Stop probing by 40 minutes.\n\n' "$BASE" "$WT" "$HEAD" "$IW/scratch"
  printf 'Write your findings to %s: for each, a title, the exact command, the output it printed, and the output the intent requires (or "no findings").\n\nIntent, from the commit messages:\n' "$IW/findings.md"
  cat -- "$INTENT"; } > "$DIR/prompt.txt" || finish 1

nice -n 19 timeout "$TMO" bwrap "$@" --setenv CHELA_HOME "$CH" --setenv TMPDIR "$IW/scratch" \
  --setenv PRP_INTERROGATE_SCRATCH "$DIR" --chdir "$WT" -- chela --prompt-file "$DIR/prompt.txt" \
  --model "$MODEL" --cwd "$WT" --policy allow-all \
  --tools bash,read_file,read_files,edit_file,write_file,glob_search,grep_search \
  --result "$DIR/result.json" --output-format text > "$DIR/stdout.log" 2> "$DIR/stderr.log" < /dev/null
rc=$?
if [ -f "$IW/findings.md" ] && [ ! -L "$IW/findings.md" ]; then cp -- "$IW/findings.md" "$DIR/findings.md"; fi
find "$IW/scratch" -name CACHEDIR.TAG -printf '%h\0' 2>/dev/null | xargs -0 -r rm -rf --
git -C "$WT" -c core.hooksPath=/dev/null -c core.fsmonitor=false ls-files -o -z 2>/dev/null | tar -C "$WT" --null -T - -czf "$DIR/wt-leftover.tgz" 2>/dev/null
if tar -tzf "$DIR/wt-leftover.tgz" >/dev/null 2>&1; then rm -rf -- "$WT"; else echo "backup tar unreadable; kept $WT" >> "$DIR/cleanup.log"; fi
finish "$rc"
