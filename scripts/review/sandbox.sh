#!/usr/bin/env bash
# Per-pass bwrap sandbox for the review protocol (prp-framework#160).
#
# Invariant 4: a pass process sees only the sanitized bundle and its harness runtime.
#
# Residual (review pass): network is OPEN — model API, internet, and host loopback are
# reachable. Loopback services are token-gated (401 without auth). No token (I4a + I4b).
# Deny-pattern syntax: Read(~/...) for HOME-relative; Read(//...) for absolute; Read(/x)
# is relative to the project root, NOT absolute (measured: psak 2026-10-18).
#
# Probe child: --unshare-all (no network at all); no auth file; clearenv; writable /work.
set -euo pipefail

HARNESS="" BUNDLE="" AUTH_FILE="" PROBE=false TIMEOUT=300 NICE=10
DEFAULT_NPROC=256
ULIMIT_NPROC=""
EXTRA_RO_BINDS=()
# _hop_abs / _hop_under: path inputs (HOME, --extra-ro-bind dst, --auth-file) pass _hop_abs once,
# here at parse time; containment decisions call _hop_under.
source "$(dirname "${BASH_SOURCE[0]}")/harness-hops.sh"

HOME_ABS=$(_hop_abs "HOME" "${HOME-}") || exit 1
CLAUDE_HOME="${HOME_ABS%/}/.claude"   # HOME=/ gives /.claude, allowed and tested

# Every value-taking flag needs a value: an error: line, not bash's unbound-variable abort.
_need_val() { [[ $2 -ge 2 ]] || { echo "error: $1 needs a value" >&2; exit 1; }; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --harness)      _need_val "$1" $#; HARNESS="$2"; shift 2 ;;
    --bundle)       _need_val "$1" $#; BUNDLE="$2"; shift 2 ;;
    --auth-file)    _need_val "$1" $#; AUTH_FILE=$(_hop_abs "--auth-file" "$2") || exit 1; shift 2 ;;
    --probe) PROBE=true; shift ;;
    --timeout)      _need_val "$1" $#; TIMEOUT="$2"; shift 2 ;;
    --nice)         _need_val "$1" $#; NICE="$2"; shift 2 ;;
    --ulimit-nproc) _need_val "$1" $#; ULIMIT_NPROC="$2"; shift 2 ;;
    --extra-ro-bind) # src:dst — dst must be under $HOME/.claude/
      _need_val "$1" $#
      local_src="${2%%:*}"
      # Non-canonical dst (//, /./, /../, trailing /. or /..) is refused: bwrap would resolve it
      # elsewhere than the string check sees (#337).
      local_dst=$(_hop_abs "--extra-ro-bind dst" "${2#*:}") || exit 1
      { _hop_under "$local_dst" "$CLAUDE_HOME" && [[ "$local_dst" != "$CLAUDE_HOME" ]]; } \
        || { echo "error: --extra-ro-bind dst must be under \$HOME/.claude/" >&2; exit 1; }
      EXTRA_RO_BINDS+=("$local_src" "$local_dst"); shift 2 ;;
    --) shift; break ;;
    *) echo "error: unknown flag $1" >&2; exit 1 ;;
  esac
done

[[ -z "$BUNDLE" || ! -d "$BUNDLE" ]] && { echo "error: --bundle must be an existing directory" >&2; exit 1; }
[[ $# -eq 0 ]] && { echo "error: no command given after --" >&2; exit 1; }
command -v bwrap >/dev/null 2>&1 || { echo "error: bwrap not found" >&2; exit 1; }

BUNDLE="$(cd "$BUNDLE" && pwd)" || { echo "error: cannot resolve bundle path" >&2; exit 1; }
ULIMIT_NPROC="${ULIMIT_NPROC:-$DEFAULT_NPROC}"
[[ "$ULIMIT_NPROC" =~ ^[1-9][0-9]*$ ]] || { echo "error: invalid ULIMIT_NPROC: $ULIMIT_NPROC" >&2; exit 1; }
bwrap_args=()

_common_mounts() {
  bwrap_args+=(--die-with-parent --ro-bind /usr /usr --symlink /usr/bin /bin --symlink /usr/lib /lib)
  [[ -d /usr/lib64 ]] && bwrap_args+=(--symlink /usr/lib64 /lib64)
  bwrap_args+=(--dev /dev --proc /proc --tmpfs /tmp --tmpfs "$HOME")
}

if $PROBE; then
  bwrap_args+=(--unshare-all --clearenv --setenv PATH "/usr/bin:/usr/local/bin")
  _common_mounts
  bwrap_args+=(--bind "$BUNDLE" /work)
else
  [[ -z "$HARNESS" ]] && { echo "error: --harness required for review passes" >&2; exit 1; }

  bwrap_args+=(--unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try
    --clearenv --setenv PATH "/usr/bin:/usr/local/bin" --setenv HOME "$HOME")
  _common_mounts
  # /etc: only what the harness needs (DNS, TLS, NSS)
  for p in /etc/resolv.conf /etc/nsswitch.conf /etc/hosts /etc/ssl; do
    [[ -e "$p" ]] && bwrap_args+=(--ro-bind "$p" "$p")
  done
  [[ -d /run/systemd/resolve ]] && bwrap_args+=(--ro-bind /run/systemd/resolve /run/systemd/resolve)
  bwrap_args+=(--ro-bind "$BUNDLE" /bundle)

  source "$(dirname "${BASH_SOURCE[0]}")/resolve-pkg-root.sh"

  _mount_harness() {
    local cmd="$1"
    local bin_path resolved bin_dir pkg_root
    bin_path="$(command -v "$cmd" 2>/dev/null)" || { echo "error: $cmd not found" >&2; exit 1; }
    [[ -x "$bin_path" ]] || { echo "error: $cmd not executable: $bin_path" >&2; exit 1; }
    resolved="$(readlink -f "$bin_path")" \
      || { echo "error: cannot resolve $bin_path" >&2; exit 1; }
    bin_dir="$(dirname "$bin_path")"
    pkg_root="$(resolve_pkg_root "$(dirname "$resolved")")" \
      || { echo "error: cannot resolve package root from $(dirname "$resolved")" >&2; exit 1; }
    bwrap_args+=(--ro-bind "$pkg_root" "$pkg_root")
    # Also bind the symlink's directory if different, so PATH entry works
    # Boundary-aware (_hop_under): a bare "$pkg_root"* glob would treat a name-prefix
    # sibling (pkg/bin2 vs pkg/bin) as covered and leave it unmounted.
    _hop_under "$bin_dir" "$pkg_root" || bwrap_args+=(--ro-bind "$bin_dir" "$bin_dir")
    local dests=(/bundle /etc /run/systemd/resolve /proc /dev)
    [[ -n "$AUTH_FILE" && -f "$AUTH_FILE" ]] && dests+=("$AUTH_FILE")
    local j; for ((j=1; j<${#EXTRA_RO_BINDS[@]}; j+=2)); do dests+=("${EXTRA_RO_BINDS[$j]}"); done
    walk_harness_hops "$cmd" "$bin_path" "$bin_dir" "$pkg_root" -- "${dests[@]}" || exit 1
    for ((j=0; j<${#HOP_SYMLINKS[@]}; j+=2)); do
      bwrap_args+=(--symlink "${HOP_SYMLINKS[$j]}" "${HOP_SYMLINKS[$((j+1))]}")
    done
    bwrap_args+=(--setenv PATH "$bin_dir:/usr/bin:/usr/local/bin")
    if [[ -n "$AUTH_FILE" ]] && [[ -f "$AUTH_FILE" ]]; then
      bwrap_args+=(--ro-bind "$AUTH_FILE" "$AUTH_FILE")
    fi
    local i; for ((i=0; i<${#EXTRA_RO_BINDS[@]}; i+=2)); do
      bwrap_args+=(--ro-bind "${EXTRA_RO_BINDS[$i]}" "${EXTRA_RO_BINDS[$((i+1))]}")
    done
  }

  case "$HARNESS" in
    claude-code) _mount_harness claude ;;
    codex) _mount_harness codex ;;
    chela) echo "error: chela adapter not approved yet (waiting for chela#747)" >&2; exit 2 ;;
    *) echo "error: unknown harness: $HARNESS" >&2; exit 1 ;;
  esac
fi

exec nice -n "$NICE" timeout "$TIMEOUT" \
  bwrap "${bwrap_args[@]}" -- \
  bash -c 'ulimit -u "$1" || { echo "error: ulimit -u $1 failed" >&2; exit 1; }; shift; exec "$@"' -- "$ULIMIT_NPROC" "$@"
