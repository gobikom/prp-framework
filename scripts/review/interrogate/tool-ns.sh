#!/usr/bin/bash
# Tool PID namespace for interrogate (agent-devops#1467, r7). run.sh sets CLAUDE_CODE_SHELL_PREFIX to this file
# inside the claude sandbox, so every Bash tool command (subagents' included) runs as `tool-ns.sh '<command>'`.
# Contract (measured on claude 2.1.334; the R24 stub row replays it): claude passes exactly ONE argument, the
# whole command line; anything else is refused with exit 2.
# The command gets its own PID namespace and /proc, so it cannot see or open /proc/<claude>/*; $HOME/.claude
# (the per-run credential's bind target) and the per-run credential dir beside the guard log are empty tmpfs.
# r8 (agent-devops#1467): $HOME is read-only here (the .claude and cred tmpfs hides are mounted AFTER the ro-bind and the RW rebinds, which would cover them), so a command cannot plant a file that claude or claude's login
# shell reads later. PRP_INTERROGATE_TOOL_RW (colon list of absolute, existing dirs: scratch, guard dir,
# cargo-target) is rebound writable; any other entry shape exits 2. /tmp stays writable (accepted residual).
set -u
[ "$#" = 1 ] || { echo "tool-ns: expected 1 arg, got $#" >&2; exit 2; }
L=${PRP_INTERROGATE_GUARD_LOG:-}
[[ $L == /*/* ]] || { echo "tool-ns: PRP_INTERROGATE_GUARD_LOG not absolute" >&2; exit 2; }
[ -n "${HOME:-}" ] || { echo "tool-ns: HOME unset" >&2; exit 2; }
RW=()
if [ -n "${PRP_INTERROGATE_TOOL_RW:-}" ]; then
  [[ $PRP_INTERROGATE_TOOL_RW != *$'\n'* ]] || { echo "tool-ns: bad TOOL_RW" >&2; exit 2; }
  IFS=: read -ra E <<<"$PRP_INTERROGATE_TOOL_RW"
  for d in "${E[@]}"; do
    [[ $d == /* && -d $d ]] || { echo "tool-ns: bad TOOL_RW entry" >&2; exit 2; }
    RW+=(--bind "$d" "$d")
  done
fi
# claude runs its hooks (the B8 guard included) through this prefix too, and blocks on a hook only when it
# exits 2. So every failure here exits 2: a namespace that cannot be set up (no S on fd 3: the command never
# started), a wrapper that dies (no status after S), and a command that ends with 126-255 (cannot run, not
# found, killed by a signal). Statuses 0-125 pass through unchanged.
# bwrap is exec'd from the command substitution, so its parent is this script and --die-with-parent ends the
# namespace (and the command in it) when this script dies. Processes the command leaves in the background end
# with the namespace too.
{ R=$(exec /usr/bin/bwrap --unshare-pid --die-with-parent --dev-bind / / --proc /proc \
    --ro-bind "$HOME" "$HOME" ${RW[@]+"${RW[@]}"} --tmpfs "$HOME/.claude" --tmpfs "${L%/*}/cred" -- /usr/bin/bash -c 'printf S >&3; /usr/bin/bash -c "$1" 3>&-; printf ":%s" "$?" >&3' \
    tool-ns "$1" 3>&1 1>&4 4>&-); } 4>&1
case $R in
  S:*) ;;
  *) echo "tool-ns: namespace setup failed" >&2; exit 2;;
esac
[[ $R =~ ^S:([0-9]{1,3})$ ]] || { echo "tool-ns: command status missing" >&2; exit 2; }
rc=${BASH_REMATCH[1]}
[ "$rc" -le 125 ] || { echo "tool-ns: status $rc mapped to 2" >&2; exit 2; }
exit "$rc"
