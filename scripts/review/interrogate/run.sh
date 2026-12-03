#!/usr/bin/env bash
# Interrogate runner (agent-devops#1456, PR-C2b): claude -p and the chela adversary in a bwrap sandbox.
# usage: run.sh --pr <N> --repo <dir> --base <sha> --head <sha> --out <new dir> [--reviewers "opus high, sonnet high"]
#               [--chela-model chatgpt-codex/gpt-6.2-sol|none] [--session-model sonnet] [--timeout 90m] [--brief-file <path>]
# Prints exactly one final line, INTERROGATE: skipped — <why> | void — <why> | done — verdict=<v> report=<path>,
# and exits 0 (2 on bad arguments). ADVISORY output: never paste it into a PR comment (ops#144).
#
# Invariant: the child (claude, its adversaries, everything they start) sees only: read-only /usr, the
# named /etc files, R (the private clone), the claude/bats package roots, this script dir, the per-run
# access-token-only credential copy (claude only), $OUT/settings.json and $OUT/chela; read-write
# S=$OUT/scratch, $OUT/guard and $OUT/cargo-target, a private /tmp and $HOME. chela gets the same base
# profile without S, $OUT/chela, settings.json or the credential copy ($OUT/guard/cred is an empty tmpfs
# there), plus its
# package root, the codex-auth dir and the hook adapter read-only and $OUT/chela-work read-write. The env
# is the --setenv whitelist (chela also gets CHELA_HOME and its own TMPDIR/SCRATCH). A failing
# precondition voids (claude missing: skipped; chela missing: gpt-sol skipped) before the child starts.
# $OUT is canonicalised once; $OUT/guard is created here and guard.log is a fresh 0600 file, one link.
# Host steps: inside a dir a sandbox can write, the host writes only before that sandbox starts, reads
# only after every sandbox exited and only a path checked -f and ! -L, and restores permissions (chmod u+)
# and deletes (rm -rf; rm -f for a credential copy the scan matched) only after every sandbox exited. Every other host write after a start goes to $OUT or the runner-owned
# $OUT/chela (chela's outputs arrive as capped bytes on a pipe, chela-adversary.sh). The scratch
# commit (P7) runs inside the sandbox, so repo config in S/wt never executes on the host; it runs after the
# credential copy is removed, in its own profile without network, so planted repo config reads nothing. The brief
# (--brief-file, default brief.md here) is read capped at 64 KiB and never executed: it becomes the head
# of claude's prompt; missing, empty, holding a NUL or over the cap is skipped before any sandbox starts,
# never truncated.
# Residuals (accepted): r1 runner-row code (bash/node/python3/bats/cargo/npm) is not inspected, only
# sandboxed; r2 Write/Edit paths are not guarded (S, $OUT/guard incl. guard.log, and $OUT/cargo-target
# are writable; settings.json is read-only); r3 removed: every unreadable payload denies (C1); r4
# repo-config execution is neutralised by the env and local config, and host git never runs on a
# sandbox-written repo; r5 guard false positives; r6 the network is open (the model API needs it): code
# inside can send what it reads. r6' (agent-devops#1463): the only claude credential inside is a per-run,
# access-token-only copy (no refresh token, no mcpOAuth; voids if it expires before TMO + 300 s), readable
# in claude's profile only, at $HOME/.claude/.credentials.json and under claude's read-write $GD bind
# ($GD/cred); chela's and P7's profiles have no path to $GD/cred. It is removed, and checked gone, once
# claude and chela have both exited (a leftover voids the run); a whole copy found elsewhere under $OUT is
# deleted and voids the run. Still open: claude and its in-process tools (Read, Grep, Glob, Write, Edit) can
# read that access token while claude runs, for at most its remaining lifetime (about 8 h); Bash tools and the
# guard hook cannot (r7b). So a copy an in-process tool republishes into the shared $GD while claude runs is reachable by chela; a partial or re-encoded copy is not detected; and a
# SIGKILL of this script skips cleanup. r6b: chela still gets the codex-auth dir (agent-devops#1477). A torn guard.log line
# voids the run (fail closed). The guard log is
# forgeable from inside: a consistency check.
# r8 (agent-devops#1467, PR-B2a): claude gets no credential file at all: the access token is handed over once, on a
# pipe (fd 9, CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR), drained by claude at start, so no path, fd or env value
# inside yields it later; $GD/cred is an empty tmpfs in claude's profile too. $HOME is read-only for Bash tools
# (tool-ns.sh; PRP_INTERROGATE_TOOL_RW lists the writable dirs) and the login-shell start-up files are an empty file
# in claude's profile, so a tool cannot plant code claude's shell reads. Accepted residual: /tmp is not private.
# r7b (agent-devops#1467): Bash tool commands and the guard hook run under tool-ns.sh in their own PID namespace
# with $HOME/.claude and the credential dir hidden, so they cannot open /proc/<claude>/*. In-process tools
# (Read, Grep, Glob, Write, Edit) are not namespaced and stream.jsonl stays claude's stdout, so the verdict is
# still advisory only. Nothing at run time proves claude honours CLAUDE_CODE_SHELL_PREFIX beyond the probe of
# tool-ns.sh itself and the R24/R25 contract rows. A SIGKILL of tool-ns.sh itself still ends the command with
# 137 to claude (non-blocking for a hook); a kill of anything inside maps to 2.
# Runner-row veto: นุด may veto the runner rows; the fallback deletes them from the guard table
# (G27-G29 deny) and keeps this sandbox.
# Test-only env (inert unless =1): PRP_INTERROGATE_RUN_TEST_{TOUCH_AUTHOR (R14), PLANT_GUARD (C2b-M2b),
# FAIL_AFTER_LAUNCH (V2-2), SLOW_CLEANUP (V2-1), LAUNCH_GAP (V2-6), FAIL_CREDDIR, FAIL_CREDSUM (R22)};
# PRP_INTERROGATE_P7_TIMEOUT (s, default 300; V2-5).
set -uo pipefail
umask 077
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REVIEWERS="opus high, sonnet high"; CHELA_MODEL="chatgpt-codex/gpt-6.2-sol"; SESSION_MODEL=sonnet; TMO=90m; BRIEF_FILE=$HERE/brief.md
PR="" REPO="" BASE="" HEAD="" OUT=""
usage() { sed -n '3,4p' "$0" >&2; exit 2; }
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --pr) PR=$2;; --repo) REPO=$2;; --base) BASE=$2;; --head) HEAD=$2;; --out) OUT=$2;;
    --reviewers) REVIEWERS=$2;; --chela-model) CHELA_MODEL=$2;; --session-model) SESSION_MODEL=$2;;
    --timeout) TMO=$2;; --brief-file) BRIEF_FILE=$2;; *) usage;;
  esac
  shift 2
done
MODELS=$(printf '%s' "$REVIEWERS" | tr ',' '\n' | awk 'NF {print $1}' | paste -sd, -)
[[ $PR =~ ^[1-9][0-9]*$ && $BASE =~ ^[0-9a-f]{40}$ && $HEAD =~ ^[0-9a-f]{40}$ && -d $REPO && -n $OUT
   && $TMO =~ ^0*[1-9][0-9]{0,5}[smh]?$ && $MODELS =~ ^[A-Za-z0-9][A-Za-z0-9._-]*(,[A-Za-z0-9][A-Za-z0-9._-]*)*$
   && $SESSION_MODEL =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && $CHELA_MODEL =~ ^[A-Za-z0-9][A-Za-z0-9./_-]*$ ]] || usage
for f in timing.json stream.jsonl guard scratch settings.json chela chela-work probe.log cred-derive.log p7.log; do if [ -e "$OUT/$f" ] || [ -L "$OUT/$f" ]; then usage; fi; done
REPO=$(cd "$REPO" && pwd) || usage

# One exit funnel: every path (a signal, an unexpected exit, any final) reaps what this script started,
# then cleans up, then prints the one INTERROGATE line. A second entry returns at once.
FINAL_DONE=0 ARMED=0 KPID="" CPID="" CLONE_ID="" S="" PENDING="" CRED_LEFT=0 CRED_SUM="" CRED_SZ=""
alive() { local p; for p in $KPID $CPID; do kill -0 -- "-$p" 2>/dev/null || kill -0 "$p" 2>/dev/null && return 0; done; return 1; }
reap() {  # TERM, up to 10 s, then KILL, to claude's and chela's process groups (both start under setsid;
  # a group may not exist yet if the child has not reached setsid, so the PID is signalled too)
  local t=0 sig p
  for sig in TERM KILL; do
    for p in $KPID $CPID; do kill -"$sig" -- "-$p" 2>/dev/null; kill -"$sig" "$p" 2>/dev/null; done
    while [ "$sig" = TERM ] && [ "$t" -lt 10 ] && alive; do sleep 1; t=$((t + 1)); done
  done
  wait 2>/dev/null; return 0
}
# Launch window: from the fork to the PID record a signal only sets PENDING; once the PID is recorded the
# real trap is re-armed and a pending signal runs the funnel, so reap always knows what to kill.
window_open() { trap 'PENDING=1' INT TERM HUP; }
window_close() { trap 'exit_once "void — interrupted"' INT TERM HUP; [ -z "$PENDING" ] || exit_once "void — interrupted"; }
drop_cred() {  # remove the per-run credential copy and check it is gone; a leftover sets CRED_LEFT (returns 1)
  # Same-uid code inside may have chmod-ed the dir or its parent, so permissions are restored first (never through
  # a symlink): with $OUT/guard at mode 000, -e on the copy is false while the copy stays. Errors are not
  # discarded: they go to stderr (paths only, never file contents).
  local err
  if [ -d "$OUT/guard" ] && [ ! -L "$OUT/guard" ]; then
    err=$(chmod u+rwx -- "$OUT/guard" 2>&1) || echo "interrogate: drop_cred: chmod guard dir: $err" >&2
  fi
  if [ -e "$OUT/guard/cred" ] || [ -L "$OUT/guard/cred" ]; then
    if [ ! -L "$OUT/guard/cred" ]; then
      err=$(chmod -R u+rwx -- "$OUT/guard/cred" 2>&1) || echo "interrogate: drop_cred: chmod credential dir: $err" >&2
    fi
    err=$(rm -rf -- "$OUT/guard/cred" 2>&1) || echo "interrogate: drop_cred: rm credential dir: $err" >&2
  fi
  if [ -e "$OUT/guard/cred" ] || [ -L "$OUT/guard/cred" ] || { [ -e "$OUT/guard" ] && ! ls -A -- "$OUT/guard" >/dev/null 2>&1; }; then
    CRED_LEFT=1; echo "interrogate: credential copy not removed: $OUT/guard/cred" >&2; return 1
  fi
  # A whole copy moved or copied elsewhere under the out dir (scratch included) is found by size, then by a hash
  # of its CONTENT read on stdin: no file name ever reaches the comparison, so a name holding a backslash or a
  # newline cannot hide a match. Every match is deleted and checked gone, and the run still voids. A candidate
  # that stays unreadable after one chmod u+r, or a find that fails, counts as a leftover. Every sandbox has
  # exited, so nothing can swap a path between the hash and the rm; find -type f never follows a symlink.
  # Paths are printed %q-escaped, never contents. Partial or re-encoded copies of the token are residual r6'.
  [ -n "$CRED_SUM" ] || return 0
  local f h hit=0 st=""
  # find prints absolute paths ($OUT is canonical), so the trailing status record can never be a path.
  while IFS= read -r -d '' f; do
    case $f in find-rc=*) st=$f; continue;; esac
    if ! h=$(sha256sum < "$f" 2>/dev/null); then
      chmod u+r -- "$f" 2>/dev/null
      h=$(sha256sum < "$f" 2>/dev/null) || { hit=1; printf 'interrogate: drop_cred: unreadable candidate: %q\n' "$f" >&2; continue; }
    fi
    [ "${h%% *}" = "$CRED_SUM" ] || continue
    hit=1; rm -f -- "$f" 2>/dev/null
    if [ -e "$f" ] || [ -L "$f" ]; then printf 'interrogate: credential copy not removed: %q\n' "$f" >&2
    else printf 'interrogate: drop_cred: credential copy deleted: %q\n' "$f" >&2; fi
  done < <(find "$OUT" -xdev -type f -size "${CRED_SZ}c" -print0 2>/dev/null; printf 'find-rc=%s\0' "$?")
  # A status other than 0, or none at all, means the scan did not finish.
  [ "$st" = "find-rc=0" ] || hit=1
  [ "$hit" = 0 ] && return 0
  CRED_LEFT=1; echo "interrogate: credential copy found outside the credential dir (or scan incomplete)" >&2; return 1
}
cleanup() {  # armed once the guard dir exists; only rm -rf, after reap
  [ "$ARMED" = 1 ] || return 0
  [ "${PRP_INTERROGATE_RUN_TEST_SLOW_CLEANUP:-}" = 1 ] && { : > "$OUT/cleanup.started"; sleep 3; }
  # The per-run credential never outlives the run (agent-devops#1463); a leftover voids it (exit_once).
  drop_cred
  rm -rf -- "$OUT/cargo-target" "$OUT/chela-work"
  [ -d "$S" ] && find "$S" -name CACHEDIR.TAG -printf '%h\0' 2>/dev/null | xargs -0 -r rm -rf --
  [ -z "$CLONE_ID" ] || (cd "$REPO" && bash "$HERE/../review-clone.sh" remove "$PR" "$CLONE_ID") >/dev/null 2>&1 \
    || echo "interrogate: review-clone remove failed (id=$CLONE_ID)" >&2
  [ "${PRP_INTERROGATE_RUN_TEST_SLOW_CLEANUP:-}" = 1 ] && : > "$OUT/cleanup.done"; return 0
}
exit_once() {  # a forked child that has not exec'd yet inherits the traps: it must exit quietly
  [ "$BASHPID" = "$$" ] || { trap - EXIT; exit 1; }
  [ "$FINAL_DONE" = 1 ] && return 0
  FINAL_DONE=1; trap '' INT TERM HUP
  reap; cleanup
  local msg=$1; [ "$CRED_LEFT" = 1 ] && msg="void — credential copy not removed"
  printf 'INTERROGATE: %s\n' "$msg"; trap - EXIT; exit 0
}
final() { exit_once "$1"; }
trap 'exit_once "void — unexpected exit"' EXIT
trap 'exit_once "void — interrupted"' INT TERM HUP
# claude splits CLAUDE_CODE_SHELL_PREFIX at " -", so a tool-ns.sh path holding a space would make every hook exit
# 127 (non-blocking). Only plain path characters are allowed; checked before anything starts.
[[ $HERE =~ ^/[A-Za-z0-9._/-]+$ ]] || final "void — unsafe install path"
{ [ -f "$BRIEF_FILE" ] && [ -r "$BRIEF_FILE" ] && [ -s "$BRIEF_FILE" ]; } || final "skipped — brief missing"
BRIEF_BYTES=$(LC_ALL=C wc -c < "$BRIEF_FILE") || final "skipped — brief missing"
[ "$BRIEF_BYTES" -le 65536 ] || final "skipped — brief too large"
[ "$(LC_ALL=C tr -d '\000' < "$BRIEF_FILE" | wc -c)" = "$BRIEF_BYTES" ] || final "skipped — brief not text (NUL byte)"
BRIEF=$(head -c 65536 -- "$BRIEF_FILE") || final "skipped — brief missing"
command -v claude >/dev/null 2>&1 || final "skipped — claude CLI not found"
mkdir -p -- "$OUT" && OUT=$(realpath -e -- "$OUT") || final "void — out dir not usable"
git -C "$OUT" rev-parse --is-inside-work-tree >/dev/null 2>&1 && final "void — out dir inside a git work tree"
command -v bwrap >/dev/null 2>&1 || final "void — bwrap unavailable"
command -v timeout >/dev/null 2>&1 || final "void — timeout missing"
LIBS=(--symlink usr/bin /bin --symlink usr/lib /lib); [ -d /usr/lib64 ] && LIBS+=(--symlink usr/lib64 /lib64)
NPROC=$(( $(ps -L -u "$(id -u)" --no-headers | wc -l) + 600 ))
ULIM=(/usr/bin/bash -c 'ulimit -u "$1" || exit 1; shift; exec "$@"' -- "$NPROC")
timeout -k 5 30 bwrap --ro-bind /usr /usr "${LIBS[@]}" --dev /dev --proc /proc -- "${ULIM[@]}" /usr/bin/true >/dev/null 2>&1 \
  || final "void — bwrap probe failed"
CRED=${PRP_INTERROGATE_CREDENTIALS:-$HOME/.claude/.credentials.json}
[ -f "$CRED" ] || final "void — credentials file missing"

GD=$OUT/guard; LOG=$GD/guard.log; S=$OUT/scratch
[ "${PRP_INTERROGATE_RUN_TEST_PLANT_GUARD:-}" = 1 ] && ln -s /tmp/x "$GD"
{ mkdir -m 700 -- "$GD" && [ -d "$GD" ] && [ ! -L "$GD" ] && : > "$LOG" && chmod 600 -- "$LOG" \
  && [ -f "$LOG" ] && [ ! -L "$LOG" ] && [ "$(stat -c %h -- "$LOG")" = 1 ]; } 2>/dev/null \
  || final "void — guard log not prepared"

ARMED=1
# B1-B3 (agent-devops#1463, r6): a per-run copy of the credential with only the access token. The refresh token,
# its expiry and any mcpOAuth block never enter a sandbox. It prints nothing (values never reach output).
case $TMO in *h) TMO_S=$(( 10#${TMO%h} * 3600 ));; *m) TMO_S=$(( 10#${TMO%m} * 60 ));; *s) TMO_S=$(( 10#${TMO%s} ));;
  *) TMO_S=$(( 10#$TMO ));; esac
[ "${PRP_INTERROGATE_RUN_TEST_FAIL_CREDDIR:-}" = 1 ] && : > "$GD/cred"  # test-only: mkdir below then fails
mkdir -m 700 -- "$GD/cred" 2>/dev/null || final "void — credentials not usable (credential dir not created)"
# Its stderr (cred-derive.log) carries a reason word or an exception type name only, never a value.
python3 -I - "$CRED" "$GD/cred/.credentials.json" "$TMO_S" >/dev/null 2>"$OUT/cred-derive.log" <<'PY'
import json, math, os, sys, time
KEEP = ("accessToken", "expiresAt", "scopes", "subscriptionType", "subscriptionTypeSource", "rateLimitTier",
        "accountUuid", "organizationUuid")
def bad(why):
    sys.stderr.write(why + "\n")
    sys.exit(3)
try:
    with open(sys.argv[1], "rb") as f:
        o = json.loads(f.read(1 << 20))["claudeAiOauth"]
    if not isinstance(o, dict) or not isinstance(o.get("accessToken"), str) or not o["accessToken"]:
        bad("no access token")
    exp = o.get("expiresAt")
    if not isinstance(exp, (int, float)) or isinstance(exp, bool) or not math.isfinite(exp):
        bad("expiresAt not a finite number")
    if not exp / 1000 > time.time() + int(sys.argv[3]) + 300:
        sys.exit(4)
    d = {"claudeAiOauth": {k: o[k] for k in KEEP if k in o}}
    fd = os.open(sys.argv[2], os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(d, f)
except SystemExit:
    raise
except BaseException as e:
    bad(type(e).__name__)
PY
CRC=$?
case $CRC in 0) ;; 4) final "void — credentials expire before the run ends";;
  *) WHY=$(head -n 1 -- "$OUT/cred-derive.log" 2>/dev/null | tr -cd 'A-Za-z0-9 _.-' | cut -c1-80)
     final "void — credentials not usable (${WHY:-exit status $CRC})";; esac
# Size and hash of the copy, for drop_cred's scan (internal only, never printed).
CRED_SZ=$(stat -c %s -- "$GD/cred/.credentials.json" 2>/dev/null) && [[ $CRED_SZ =~ ^[1-9][0-9]*$ ]] \
  && CRED_SUM=$(sha256sum < "$GD/cred/.credentials.json" 2>/dev/null) && CRED_SUM=${CRED_SUM%% *} \
  && [[ $CRED_SUM =~ ^[0-9a-f]{64}$ ]] && [ "${PRP_INTERROGATE_RUN_TEST_FAIL_CREDSUM:-}" != 1 ] \
  || { CRED_SUM=""; final "void — credentials not usable (credential copy not fingerprinted)"; }
# r8: the access token for claude's one-shot pipe, held in a shell variable (never exported, never in argv).
TOK=$(python3 -I -c 'import json,sys; sys.stdout.write(json.load(open(sys.argv[1]))["claudeAiOauth"]["accessToken"])' \
  "$GD/cred/.credentials.json" 2>/dev/null); [ "${PRP_INTERROGATE_RUN_TEST_FAIL_TOKENPIPE:-}" = 1 ] && TOK=""
[ -n "$TOK" ] || final "void — credentials not usable (token pipe not prepared)"
bash "$HERE/timing.sh" stamp "$OUT/timing.json" interrogate_start >/dev/null 2>&1
CO=$(cd "$REPO" && bash "$HERE/../review-clone.sh" create "$PR" "$HEAD" 2>"$OUT/clone.log") || final "void — clone failed"
R=$(sed -n 's/^REVIEW_CLONE=//p' <<<"$CO"); CLONE_ID=$(sed -n 's/^REVIEW_CLONE_ID=//p' <<<"$CO")
{ [ -d "$R" ] && git -C "$R" config core.hooksPath /dev/null && git -C "$R" config core.fsmonitor false \
  && mkdir -m 700 -- "$S" "$S/tmp" "$OUT/cargo-target" \
  && git -c core.hooksPath=/dev/null clone -q --no-hardlinks --no-checkout -- "$R" "$S/wt" \
  && git -C "$S/wt" -c core.hooksPath=/dev/null checkout -q --detach "$HEAD" \
  && git -C "$S/wt" config core.hooksPath /dev/null && git -C "$S/wt" config core.fsmonitor false; } >/dev/null 2>&1 \
  || final "void — scratch worktree not prepared"

# PROF: the profile shared by claude and chela; SB (claude), CSB (chela) and P7B (scratch commit) extend it separately
source "$HERE/../resolve-pkg-root.sh"
PROF=(--die-with-parent --new-session --unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try --clearenv
    --ro-bind /usr /usr "${LIBS[@]}" --dev /dev --proc /proc --size 268435456 --tmpfs /tmp --size 268435456 --tmpfs "$HOME")
for p in /etc/resolv.conf /etc/nsswitch.conf /etc/hosts /etc/ssl /etc/passwd /etc/group /run/systemd/resolve; do
  [ -e "$p" ] && PROF+=(--ro-bind "$p" "$p")
done
mount_tool() {  # mount_tool CMD ARRAY: bind CMD's package root (and its bin dir if outside) read-only; sets TOOL_BIN
  local bin res root; local -n into=$2
  bin=$(command -v "$1") && res=$(readlink -f -- "$bin") && root=$(resolve_pkg_root "${res%/*}") || return 1
  TOOL_BIN=${bin%/*}; into+=(--ro-bind "$root" "$root")
  [[ $TOOL_BIN == "$root"* ]] || into+=(--ro-bind "$TOOL_BIN" "$TOOL_BIN")
}
PROF+=(--ro-bind "$R" "$R" --ro-bind "$HERE" "$HERE"
     --bind "$GD" "$GD" --bind "$OUT/cargo-target" "$OUT/cargo-target"
     --setenv HOME "$HOME" --setenv LANG C.UTF-8 --setenv TMPDIR "$S/tmp" --setenv USER "${USER:-$(id -un)}"
     --setenv CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS 0 --setenv GIT_OPTIONAL_LOCKS 0 --setenv GIT_TERMINAL_PROMPT 0
     --setenv GIT_CONFIG_GLOBAL /dev/null --setenv GIT_CONFIG_NOSYSTEM 1 --setenv GIT_PAGER cat --setenv PAGER cat
     --setenv CARGO_TARGET_DIR "$OUT/cargo-target" --setenv CARGO_BUILD_JOBS 2
     --setenv PRP_INTERROGATE_ALLOWED_MODELS "$MODELS" --setenv PRP_INTERROGATE_GUARD_LOG "$LOG"
     --setenv PRP_INTERROGATE_SCRATCH "$S" --setenv PRP_INTERROGATE_ROOT "$R")
# B1/F1 (agent-devops#1463): only claude's profile gets the per-run credential; chela's profile hides the
# credential dir under its read-write $GD bind, so neither chela nor its commands can read the copy.
SB=("${PROF[@]}" --tmpfs "$GD/cred" --setenv CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR 9
    --setenv PRP_INTERROGATE_TOOL_RW "$S:$GD:$OUT/cargo-target")
: > "$OUT/empty" || final "void — profile stand-in not prepared"
for f in .bash_profile .bash_login .profile .bashrc .bash_logout; do SB+=(--ro-bind "$OUT/empty" "$HOME/$f"); done
# $HOME/.claude must exist and hold a file in this sandbox: tool-ns.sh mounts its hiding tmpfs there after the read-only
# HOME bind (a mountpoint cannot be made under a read-only bind), and the probe needs something to prove hidden.
SB+=(--ro-bind "$OUT/empty" "$HOME/.claude/.tn-probe")
CSB=("${PROF[@]}" --tmpfs "$GD/cred")
mount_tool claude SB || final "void — claude package root not resolvable"
PATHV=$TOOL_BIN; if mount_tool bats SB; then PATHV+=:$TOOL_BIN; fi

# "|| exit 2": a guard that cannot start or dies (python3 missing 127, start failure 1, killed 137) still
# blocks; claude treats any hook status but 2 as non-blocking (R1 #319). The path is shell-quoted.
python3 -I -c 'import json, shlex, sys; json.dump({"hooks": {"PreToolUse": [{"matcher": "*", "hooks": [{"type":
  "command", "command": "python3 -I " + shlex.quote(sys.argv[1]) + " || exit 2", "timeout": 30}]}]}}, open(sys.argv[2], "w"))' \
  "$HERE/guard-hook.py" "$OUT/settings.json" || final "void — settings not written"
SB+=(--bind "$S" "$S" --ro-bind "$OUT/settings.json" "$OUT/settings.json")
# r7b: every tool command, the guard hook included, runs through tool-ns.sh (one argv, claude 2.1.334). The
# probe runs it once inside this sandbox before claude starts: its PID namespace must differ from this
# sandbox's (which already has its own, so pid 1 = bwrap alone proves nothing), and both hidden dirs be empty.
SB+=(--setenv CLAUDE_CODE_SHELL_PREFIX "$HERE/tool-ns.sh")
TNP='o=${PRP_INTERROGATE_OUTER_PIDNS:-}; i=$(readlink /proc/self/ns/pid)
test -n "$o" && test -n "$i" && test "$o" != "$i" || { echo "probe: pid namespace not fresh"; exit 1; }
test "$(cat /proc/1/comm)" = bwrap || { echo "probe: pid 1 is not bwrap"; exit 1; }
h=$(ls -A "$HOME/.claude" 2>/dev/null) && test -z "$h" || { echo "probe: $HOME/.claude not empty or unreadable"; exit 1; }
c=$(ls -A "${PRP_INTERROGATE_GUARD_LOG%/*}/cred" 2>/dev/null) && test -z "$c" || { echo "probe: credential dir not empty or unreadable"; exit 1; }
( : > "$HOME/.tns-w" ) 2>/dev/null && { echo "probe: HOME writable in tool namespace"; exit 1; }
exit 0'
timeout -k 5 30 bwrap "${SB[@]}" -- /usr/bin/bash -c 'PRP_INTERROGATE_OUTER_PIDNS=$(readlink /proc/self/ns/pid) "$1" "$2"; r=$?
test ! -e "$HOME/.tns-w" || { echo "probe: HOME write leaked"; exit 1; }; exit $r' \
  _ "$HERE/tool-ns.sh" "$TNP" >"$OUT/probe.log" 2>&1 \
  || final "void — tool namespace probe failed ($(head -c 200 -- "$OUT/probe.log" 2>/dev/null | tr -c '[:print:]' ' '))"

GPT="none"; CH_ARGS=()
# the wait script lives in S (the guard runs bash only for scratch files); written before claude starts
printf '#!/usr/bin/env bash\n# wait for gpt-sol: prints DONE <exit.txt> or WAITING (<n>s) within max seconds\nmax=${1:-100} t=0\nwhile [ ! -e %q ] && [ "$t" -lt "$max" ]; do sleep 5; t=$((t + 5)); done\nif [ -e %q ]; then echo "DONE $(cat %q 2>/dev/null)"; else echo "WAITING (${t}s)"; fi\n' \
  "$OUT/chela/done" "$OUT/chela/done" "$OUT/chela/exit.txt" > "$S/.chela-wait.sh" || final "void — wait script not written"
if [ "$CHELA_MODEL" != none ]; then
  CH_ARGS=(--expect-chela "$OUT/chela")
  mkdir -m 700 -- "$OUT/chela" "$OUT/chela-work" || final "void — chela dir not prepared"
  SB+=(--ro-bind "$OUT/chela" "$OUT/chela")
  AUTH=$(realpath -e -- "$HOME/.chela/codex-auth" 2>/dev/null) || AUTH=""
  ADAPTER=${CHELA_HOOK_ADAPTER:-$HOME/ops/scripts/chela-hook-adapter.sh}
  if mount_tool chela CSB; then CSB+=(--setenv PATH "$TOOL_BIN:/usr/bin"); else GPT="skipped — chela CLI not found"; fi
  [ -n "$AUTH" ] || GPT="skipped — codex-auth missing"
  [ -x "$ADAPTER" ] || GPT="skipped — chela hook adapter missing"
  if [ "$GPT" = none ]; then
    CSB+=(--ro-bind "$AUTH" "$AUTH" --bind "$OUT/chela-work" "$OUT/chela-work" --ro-bind "$ADAPTER" "$ADAPTER")
    git -C "$R" log --format=%B "$BASE..$HEAD" > "$OUT/chela-intent.txt" 2>/dev/null
    window_open
    setsid bash "$HERE/chela-adversary.sh" start --src "$R" --head "$HEAD" --base "$BASE" --work "$OUT/chela-work" \
      --dir "$OUT/chela" --leftover "$OUT/chela-leftover.tgz" --intent-file "$OUT/chela-intent.txt" \
      --model "$CHELA_MODEL" --adapter "$ADAPTER" --ulimit-nproc "$NPROC" -- "${CSB[@]}" > "$OUT/chela-launcher.log" 2>&1 &
    CPID=$!; GPT="started"; window_close
    [ "${PRP_INTERROGATE_RUN_TEST_FAIL_AFTER_LAUNCH:-}" = 1 ] && { for _ in $(seq 150); do [ -s "$OUT/chela/stdout.log" ] && break
      sleep 0.2; done; final "void — test failure after launch"; }
  fi
fi
SB+=(--setenv PATH "$PATHV:/usr/bin" --chdir "$S/wt")

INTENT=$(git -C "$R" log --format=%B "$BASE..$HEAD" 2>/dev/null)
PROMPT="$BRIEF

Interrogate the change $BASE..$HEAD in the git worktree $S/wt (detached at $HEAD; the clone $R is read-only).
Reviewers: $REVIEWERS. Fan out one adversary per entry with the Agent tool, passing that model and effort.
$([ -n "$CPID" ] && echo "A gpt-sol adversary runs outside this session: wait with 'bash $S/.chela-wait.sh' (it returns within 100 s); re-run it until it prints DONE, then verify $OUT/chela/findings.md like the others.")
Re-run every finding's command and keep only those that reproduce. Write the report to $S/interrogate-report.md, headed: ADVISORY — not a review pass; do not paste into PR comments (ops#144).
Intent, from the commit messages:
$INTENT"
listing() { find "$REPO" -path "$REPO/.git" -prune -o -printf '%P\t%s\t%T@\n' 2>/dev/null | sort | sha256sum; }
BEFORE=$(listing)
# in the background, so a signal runs the trap at once instead of after claude returns
window_open
setsid nice -n 19 timeout "$TMO" bwrap "${SB[@]}" -- "${ULIM[@]}" claude -p "$PROMPT" --model "$SESSION_MODEL" \
  --tools Agent,Task,Bash,Read,Grep,Glob,Write,Edit --setting-sources "" --strict-mcp-config \
  --settings "$OUT/settings.json" --add-dir "$S" --permission-mode bypassPermissions \
  --output-format stream-json --verbose > "$OUT/stream.jsonl" 2> "$OUT/stderr.log" < /dev/null 9< <(printf %s "$TOK") &
[ "${PRP_INTERROGATE_RUN_TEST_LAUNCH_GAP:-}" = 1 ] && { : > "$OUT/launch.gap"; sleep 2; }
KPID=$!; window_close; TOK=""
wait "$KPID"; rc=$?; KPID=""
echo "exit=$rc" > "$OUT/exit.txt"
if [ -n "$CPID" ]; then
  wait "$CPID"; CPID=""
  # exit=N only when exit.txt held a number: the billing line below reads "exit=*" as a finished chela run
  GX=$(sed -n 's/^exit=//p' "$OUT/chela/exit.txt" 2>/dev/null | head -n 1)
  if [[ $GX =~ ^[0-9]+$ ]]; then GPT="exit=$GX"; else GPT="exit status missing"; fi
fi

# drop_cred (agent-devops#1463): the credential lives only as long as claude's own sandbox. It is removed (and
# checked gone) here, once claude and chela have both exited, before P7 runs anything a tool may have
# planted in S/wt (a git clean filter, V2-5).
drop_cred || final "void — credential copy not removed"
[ "${PRP_INTERROGATE_RUN_TEST_TOUCH_AUTHOR:-}" = 1 ] && touch "$REPO/.interrogate-touch"
[ "$(listing)" = "$BEFORE" ] || final "void — author worktree changed"
# P7: commit the scratch work inside the sandbox (repo config written from inside never runs on the host)
P7T=${PRP_INTERROGATE_P7_TIMEOUT:-300}; [[ $P7T =~ ^[0-9]+$ ]] || P7T=300
# P7 gets its own profile: no credential bind (it is already removed), the credential dir hidden, no network,
# so a planted filter has nothing to read and nowhere to send it. bwrap recreates the --tmpfs mountpoint, an empty
# $OUT/guard/cred, on the host for P7's lifetime; cleanup removes it.
P7B=("${PROF[@]}" --tmpfs "$GD/cred" --bind "$S" "$S" --unshare-net
     --setenv PATH /usr/bin --chdir "$S/wt")
SHA=$(timeout -k 10 "$P7T" bwrap "${P7B[@]}" -- "${ULIM[@]}" /usr/bin/bash -c 'test -d .git && ! test -L .git && git -c core.hooksPath=/dev/null \
  -c core.fsmonitor=false -c commit.gpgsign=false -c user.name=interrogate -c user.email=interrogate@localhost \
  add -A && git -c core.hooksPath=/dev/null -c commit.gpgsign=false -c user.name=interrogate \
  -c user.email=interrogate@localhost commit -q --allow-empty -m "interrogate: scratch work" && git rev-parse HEAD' 2>"$OUT/p7.log")
[[ $SHA =~ ^[0-9a-f]{40}$ ]] || final "void — scratch commit failed (see p7.log)"
for f in "$LOG:guard.log" "$S/interrogate-report.md:interrogate-report.md"; do  # regular files only
  if [ -f "${f%:*}" ] && [ ! -L "${f%:*}" ]; then cp -- "${f%:*}" "$OUT/${f##*:}" || final "void — copy-out failed (${f##*:})"; fi
done
python3 -I -c 'import json, sys; json.dump({"scratch_commit": sys.argv[1], "gpt_sol": sys.argv[2],
  "claude_exit": int(sys.argv[3])}, open(sys.argv[4], "w"))' "$SHA" "gpt-sol: $GPT" "$rc" "$OUT/evidence.json"
python3 -I "$HERE/validate.py" "$OUT" --expect-models "$MODELS" "${CH_ARGS[@]}" > "$OUT/validate.log" 2>&1
VERDICT=$(python3 -I -c 'import json, sys; v = json.load(open(sys.argv[1])); print(v["verdict"] + "\t" +
  "; ".join(v["reasons"]).replace("\n", " ")[:400])' "$OUT/validity.json" 2>/dev/null) || VERDICT=$'void\tvalidity.json unreadable'
COST=$(python3 -I -c 'import json, sys; c = json.load(open(sys.argv[1])).get("cost_usd_claude")
print("%.4f" % c if type(c) in (int, float) and c >= 0 else "")' "$OUT/validity.json" 2>/dev/null)
[ -n "$COST" ] && bash "$HERE/timing.sh" set "$OUT/timing.json" cost_usd_claude "$COST" >/dev/null 2>&1
bash "$HERE/timing.sh" set "$OUT/timing.json" gpt_sol_billing "$([[ $GPT == exit=* ]] && echo subscription || echo unknown)" >/dev/null 2>&1
bash "$HERE/timing.sh" stamp "$OUT/timing.json" interrogate_end >/dev/null 2>&1
[ "${VERDICT%%$'\t'*}" = void ] && final "void — ${VERDICT#*$'\t'}"
final "done — verdict=${VERDICT%%$'\t'*} report=$OUT/interrogate-report.md"
