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
# Harness symlink chains: every hop outside /usr, bin_dir and pkg_root is recreated with
# --symlink (entry only, never a directory bind) — #337.
#
# Probe child: --unshare-all (no network at all); no auth file; clearenv; writable /work.
set -euo pipefail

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
    --extra-ro-bind) # src:dst — dst must be under $HOME/.claude/
      local_src="${2%%:*}"; local_dst="${2#*:}"
      [[ "$local_dst" == "$HOME/.claude/"* ]] || { echo "error: --extra-ro-bind dst must be under \$HOME/.claude/" >&2; exit 1; }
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
    resolved="$(readlink -f "$bin_path")"
    bin_dir="$(dirname "$bin_path")"
    pkg_root="$(resolve_pkg_root "$(dirname "$resolved")")" \
      || { echo "error: cannot resolve package root from $(dirname "$resolved")" >&2; exit 1; }
    bwrap_args+=(--ro-bind "$pkg_root" "$pkg_root")
    # Also bind the symlink's directory if different, so PATH entry works
    [[ "$bin_dir" != "$pkg_root"* ]] && bwrap_args+=(--ro-bind "$bin_dir" "$bin_dir")
    # Recreate intermediate symlink hops that no existing mount covers (#337): a staged
    # install (bin/claude -> stage/X/bin/claude -> ../lib/.../claude.exe) otherwise dangles.
    # Only the symlink entry is created; the hop's directory is never bound (Invariant 4).
    local hop="$bin_path" target hop_dir n=0 phys_bin_dir
    phys_bin_dir="$(cd "$bin_dir" && pwd -P)" \
      || { echo "error: cannot resolve $bin_dir" >&2; exit 1; }
    local next next_dir
    while [[ -L "$hop" ]]; do
      (( ++n <= 40 )) || { echo "error: $cmd symlink chain too long" >&2; exit 1; }
      target="$(readlink "$hop")" || { echo "error: cannot read symlink $hop" >&2; exit 1; }
      hop_dir="$(cd -P "$(dirname "$hop")" && pwd -P)" || { echo "error: cannot resolve $(dirname "$hop")" >&2; exit 1; }
      hop="$hop_dir/$(basename "$hop")"
      if [[ "$target" == /* ]]; then next="$target"; else next="$hop_dir/$target"; fi
      # A link's target is resolved by the kernel inside the sandbox too. If it walks through a
      # symlinked directory (or a .. past one) that no existing mount covers, the sandbox cannot
      # resolve it: refuse instead of leaving a silently dangling hop (Invariant: fail closed).
      case "$next" in
        /usr/*|/bin/*|/lib/*|/lib64/*|"$bin_dir"/*|"$phys_bin_dir"/*|"$pkg_root"/*) ;;
        *)
          next_dir="$(cd -P "$(dirname "$next")" && pwd -P)" \
            || { echo "error: cannot resolve $(dirname "$next")" >&2; exit 1; }
          [[ "$(realpath -m -s "$(dirname "$next")")" == "$next_dir" ]] \
            || { echo "error: $cmd symlink hop $hop targets $next through a symlinked directory; not recreated in the sandbox" >&2; exit 1; } ;;
      esac
      case "$hop" in
        /usr/*|"$bin_dir"/*|"$phys_bin_dir"/*|"$pkg_root"/*) ;;  # already visible via an existing mount
        /etc/*|/bundle|/bundle/*|/run/systemd/resolve|/run/systemd/resolve/*)
          echo "error: $cmd symlink hop $hop lies under a read-only mount" >&2; exit 1 ;;
        *) bwrap_args+=(--symlink "$target" "$hop") ;;
      esac
      hop="$next"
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
