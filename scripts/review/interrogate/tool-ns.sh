#!/usr/bin/bash
# Tool PID namespace for interrogate (agent-devops#1467, r7). run.sh sets CLAUDE_CODE_SHELL_PREFIX to this file
# inside the claude sandbox, so every Bash tool command (subagents' included) runs as `tool-ns.sh '<command>'`.
# Contract (claude 2.1.334, probe P3 of plan interrogate-cred-pidns-20261202-1900): claude passes exactly ONE
# argument, the whole command line; anything else is refused with exit 2.
# The command gets its own PID namespace and /proc, so it cannot see or open /proc/<claude>/*; $HOME/.claude
# (the per-run credential's bind target) and the per-run credential dir beside the guard log are empty tmpfs.
set -u
[ "$#" = 1 ] || { echo "tool-ns: expected 1 arg, got $#" >&2; exit 2; }
L=${PRP_INTERROGATE_GUARD_LOG:-}
[[ $L == /*/* ]] || { echo "tool-ns: PRP_INTERROGATE_GUARD_LOG not absolute" >&2; exit 2; }
exec /usr/bin/bwrap --unshare-pid --die-with-parent --dev-bind / / --proc /proc \
  --tmpfs "$HOME/.claude" --tmpfs "${L%/*}/cred" -- /usr/bin/bash -c "$1"
