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
#
# Invariant BIND-SRC-SAFE (#377): every host source bound into the sandbox is physical (its own
# realpath -e), not /, and neither HOME nor an ancestor of HOME (physical or logical); the
# in-sandbox PATH and the hop walk use the same physical bin dir the bind mounts. Every bind goes
# through _bind (bind-guard.sh); _audit_binds re-checks the whole argv before exec.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/bind-guard.sh"

HARNESS="" BUNDLE="" AUTH_FILE="" PROBE=false TIMEOUT=300 NICE=10
DEFAULT_NPROC=256
ULIMIT_NPROC=""
EXTRA_RO_BINDS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --harness)      HARNESS="$2"; shift 2 ;; --bundle) BUNDLE="$2"; shift 2 ;;
    --auth-file)    AUTH_FILE="$2"; shift 2 ;; --probe) PROBE=true; shift ;;
    --timeout)      TIMEOUT="$2"; shift 2 ;; --nice) NICE="$2"; shift 2 ;;
    --ulimit-nproc) ULIMIT_NPROC="$2"; shift 2 ;;
    --extra-ro-bind) # src:dst — dst checked after the HOME guard below
      EXTRA_RO_BINDS+=("${2%%:*}" "${2#*:}"); shift 2 ;;
    --) shift; break ;;
    *) echo "error: unknown flag $1" >&2; exit 1 ;;
  esac
done

_bind_guard_home || exit 1
# dst: absolute, strictly under <logical HOME>/.claude/, no ".", ".." or empty component.
for ((i=1; i<${#EXTRA_RO_BINDS[@]}; i+=2)); do
  d=${EXTRA_RO_BINDS[i]}
  if [[ "$d" != "$BG_HOME/.claude/"?* || "$d/" == *//* || "$d/" == */./* || "$d/" == */../* ]]; then
    echo "error: --extra-ro-bind dst must be under \$HOME/.claude/ with no ., .. or empty component: $d" >&2; exit 1
  fi
done

[[ -z "$BUNDLE" || ! -d "$BUNDLE" ]] && { echo "error: --bundle must be an existing directory" >&2; exit 1; }
[[ $# -eq 0 ]] && { echo "error: no command given after --" >&2; exit 1; }
command -v bwrap >/dev/null 2>&1 || { echo "error: bwrap not found" >&2; exit 1; }

ULIMIT_NPROC="${ULIMIT_NPROC:-$DEFAULT_NPROC}"
[[ "$ULIMIT_NPROC" =~ ^[1-9][0-9]*$ ]] || { echo "error: invalid ULIMIT_NPROC: $ULIMIT_NPROC" >&2; exit 1; }
bwrap_args=()

_common_mounts() {
  bwrap_args+=(--die-with-parent)
  _bind --ro-bind /usr /usr || exit 1
  bwrap_args+=(--symlink /usr/bin /bin --symlink /usr/lib /lib)
  [[ -d /usr/lib64 ]] && bwrap_args+=(--symlink /usr/lib64 /lib64)
  bwrap_args+=(--dev /dev --proc /proc --tmpfs /tmp --tmpfs "$HOME")
}

if $PROBE; then
  bwrap_args+=(--unshare-all --clearenv --setenv PATH "/usr/bin:/usr/local/bin")
  _common_mounts
  _bind --bind "$BUNDLE" /work || exit 1
else
  [[ -z "$HARNESS" ]] && { echo "error: --harness required for review passes" >&2; exit 1; }

  bwrap_args+=(--unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try
    --clearenv --setenv PATH "/usr/bin:/usr/local/bin" --setenv HOME "$HOME")
  _common_mounts
  # /etc: only what the harness needs (DNS, TLS, NSS)
  # (src is physical, e.g. /etc/resolv.conf -> /run/systemd/resolve/stub-resolv.conf; dst stays logical)
  for p in /etc/resolv.conf /etc/nsswitch.conf /etc/hosts /etc/ssl; do
    if [[ -e "$p" ]]; then _bind --ro-bind "$p" "$p" || exit 1; fi
  done
  if [[ -d /run/systemd/resolve ]]; then _bind --ro-bind /run/systemd/resolve /run/systemd/resolve || exit 1; fi
  _bind --ro-bind "$BUNDLE" /bundle || exit 1

  source "$(dirname "${BASH_SOURCE[0]}")/resolve-pkg-root.sh"
  source "$(dirname "${BASH_SOURCE[0]}")/harness-hops.sh"

  _mount_harness() {
    local cmd="$1"
    local bin_path resolved bin_dir pkg_root auth_dst
    bin_path="$(command -v "$cmd" 2>/dev/null)" || { echo "error: $cmd not found" >&2; exit 1; }
    [[ -x "$bin_path" ]] || { echo "error: $cmd not executable: $bin_path" >&2; exit 1; }
    # (d) PATH and the hop walk use the physical bin dir, the same one the bind mounts.
    bin_dir=$(_src "$(dirname -- "$bin_path")") || exit 1
    bin_path="$bin_dir/$(basename -- "$bin_path")"
    resolved="$(readlink -f "$bin_path")"
    pkg_root="$(resolve_pkg_root "$(dirname "$resolved")")" \
      || { echo "error: cannot resolve package root from $(dirname "$resolved")" >&2; exit 1; }
    _bind --ro-bind "$pkg_root" "$pkg_root" || exit 1
    # Also bind the symlink's directory if different, so PATH entry works
    if ! _hop_under "$bin_dir" "$pkg_root"; then _bind --ro-bind "$bin_dir" "$bin_dir" || exit 1; fi
    bwrap_args+=(--setenv PATH "$bin_dir:/usr/bin:/usr/local/bin")
    local dests=(/bundle /etc /run/systemd/resolve /proc /dev)
    if [[ -n "$AUTH_FILE" ]]; then
      # Physical src, logical dst (the path the harness reads, even through a symlinked ~/.claude).
      [[ "$AUTH_FILE" == /* ]] || AUTH_FILE="$PWD/$AUTH_FILE"
      auth_dst=$(realpath -m -s -- "$AUTH_FILE") || { echo "error: cannot normalise $AUTH_FILE" >&2; exit 1; }
      if [[ -f "$AUTH_FILE" ]]; then
        _bind --ro-bind "$AUTH_FILE" "$auth_dst" || exit 1
      elif [[ -e "$AUTH_FILE" ]]; then
        echo "warning: auth file is not a regular file: $AUTH_FILE — pass runs without it" >&2
      else
        echo "warning: auth file not found: $AUTH_FILE — pass runs without it" >&2
      fi
      dests+=("$auth_dst")
    fi
    local i; for ((i=0; i<${#EXTRA_RO_BINDS[@]}; i+=2)); do
      _bind --ro-bind "${EXTRA_RO_BINDS[$i]}" "${EXTRA_RO_BINDS[$((i+1))]}" || exit 1
    done
    for ((i=1; i<${#EXTRA_RO_BINDS[@]}; i+=2)); do dests+=("${EXTRA_RO_BINDS[$i]}"); done
    walk_harness_hops "$cmd" "$bin_path" "$bin_dir" "$pkg_root" -- "${dests[@]}" || exit 1
    for ((i=0; i<${#HOP_SYMLINKS[@]}; i+=2)); do
      bwrap_args+=(--symlink "${HOP_SYMLINKS[$i]}" "${HOP_SYMLINKS[$((i+1))]}")
    done
  }

  case "$HARNESS" in
    claude-code) _mount_harness claude ;;
    codex) _mount_harness codex ;;
    chela) echo "error: chela adapter not approved yet (waiting for chela#747)" >&2; exit 2 ;;
    *) echo "error: unknown harness: $HARNESS" >&2; exit 1 ;;
  esac
fi

_audit_binds || exit 1
exec nice -n "$NICE" timeout "$TIMEOUT" \
  bwrap "${bwrap_args[@]}" -- \
  bash -c 'ulimit -u "$1" || { echo "error: ulimit -u $1 failed" >&2; exit 1; }; shift; exec "$@"' -- "$ULIMIT_NPROC" "$@"
