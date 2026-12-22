#!/usr/bin/env bash
# Bind-source guard for the review sandbox (prp-framework#377).
# Usage: source bind-guard.sh
#        _bind_guard_home              validate HOME; sets BG_HOME (logical) and BG_HOME_PHYS
#        _bind <--ro-bind|--bind> <src> <dst>   append one bind to the global bwrap_args
#        _audit_binds                  re-check every bind in bwrap_args before exec
#
# Invariant BIND-SRC-SAFE: every host source passed to bwrap as --ro-bind/--bind
#   (a) is physical and canonical (equals its own realpath -e, so it exists);
#   (b) is not /;
#   (c) is neither equal to nor an ancestor of the physical HOME or the logical HOME.
# The destination stays the logical path the consumer reads. _bind is the only writer of a bind;
# _audit_binds fails closed on any flag it does not know, so a bind added any other way is caught.

# HOME must be a non-empty absolute path and not /. Trailing slashes are stripped after that check;
# the physical HOME uses realpath -m (a missing HOME is allowed, e.g. on a CI runner).
_bind_guard_home() {
  local h="${HOME-}" p
  if [[ -z "$h" || "$h" != /* ]]; then
    echo "error: HOME must be a non-empty absolute path" >&2; return 1
  fi
  if [[ "$h" =~ ^/+$ ]]; then echo "error: HOME must not be /" >&2; return 1; fi
  while [[ "$h" == */ ]]; do h=${h%/}; done
  p=$(realpath -m -- "$h" && printf x) || { echo "error: cannot resolve HOME" >&2; return 1; }
  p=${p%x}; p=${p%$'\n'}
  if [[ "$p" == / ]]; then echo "error: HOME must not resolve to /" >&2; return 1; fi
  BG_HOME=$h BG_HOME_PHYS=$p
}

# _src <path>: print the physical path of an existing <path>, or fail with one error line when
# it is missing, contains a newline, is /, or is HOME or an ancestor of HOME.
_src() {
  local raw="$1" s h
  _bind_guard_home || return 1
  if [[ "$raw" == *$'\n'* ]]; then
    echo "error: bind source has a newline in its path; refusing" >&2; return 1
  fi
  # Sentinel keeps a trailing newline that $(...) would strip, so it is refused below.
  # On failure, report realpath's own reason (ENOENT, EACCES, ELOOP, ...), not a blanket "not found".
  s=$(realpath -e -- "$raw" 2>/dev/null && printf x) || {
    local err; err=$(realpath -e -- "$raw" 2>&1 >/dev/null) || true
    echo "error: cannot resolve bind source $raw: ${err##*: }" >&2; return 1
  }
  s=${s%x}; s=${s%$'\n'}
  if [[ "$s" == *$'\n'* ]]; then
    echo "error: bind source $raw resolves to a path with a newline; refusing" >&2; return 1
  fi
  if [[ "$s" == / ]]; then echo "error: refusing to bind / ($raw)" >&2; return 1; fi
  for h in "$BG_HOME" "$BG_HOME_PHYS"; do
    if [[ "$h/" == "$s/"* ]]; then
      echo "error: refusing to bind \$HOME or an ancestor: $s ($raw)" >&2; return 1
    fi
  done
  printf '%s' "$s"
}

_bind() {
  local flag="$1" src
  case "$flag" in --ro-bind|--bind) ;; *) echo "error: _bind: unsupported flag $flag" >&2; return 1 ;; esac
  [[ $# -eq 3 ]] || { echo "error: _bind needs <flag> <src> <dst>" >&2; return 1; }
  src=$(_src "$2") || return 1
  bwrap_args+=("$flag" "$src" "$3")
}

# Walk bwrap_args with an arity table; every bind source must already be _src of itself.
_audit_binds() {
  local i=0 n=${#bwrap_args[@]} a s r
  while (( i < n )); do
    a=${bwrap_args[i]}
    case "$a" in
      --ro-bind|--bind)
        (( i + 2 < n )) || { echo "error: bind audit: truncated $a" >&2; return 1; }
        s=${bwrap_args[i+1]}
        r=$(_src "$s") || return 1
        [[ "$r" == "$s" ]] || { echo "error: bind audit: source is not physical: $s" >&2; return 1; }
        i=$((i + 3)) ;;
      --setenv|--symlink) i=$((i + 3)) ;;
      --tmpfs|--dev|--proc) i=$((i + 2)) ;;
      --die-with-parent|--unshare-*|--clearenv) i=$((i + 1)) ;;
      *) echo "error: bind audit: unknown or forbidden bwrap flag $a" >&2; return 1 ;;
    esac
  done
  (( i == n )) || { echo "error: bind audit: truncated argument list" >&2; return 1; }
}
