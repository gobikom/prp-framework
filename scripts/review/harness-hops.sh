#!/usr/bin/env bash
# Symlink-hop walk for a staged harness install inside the review sandbox (prp-framework#337).
# Usage: source harness-hops.sh
#        walk_harness_hops <cmd> <bin_path> <bin_dir> <pkg_root> -- <dest>...
# Sets the global array HOP_SYMLINKS=( <target> <location> ... ): single --symlink entries to
# recreate for hops the sandbox does not already expose. <dest>... are in-sandbox mount
# destinations a recreated hop must not collide with (equal, under, or above).
# Returns 1 with one "error: <cmd> ..." line on stderr when the chain cannot resolve inside
# the sandbox exactly as it does on the host.
#
# Invariant (hop walk only): every hop after the first is lexically normalised (realpath -m -s), so
# ".." is resolved before any containment test. A hop is "covered" only when _hop_under(hop, c)
# holds for some c in the covered set; a ".." or a name-prefix sibling never skips the
# symlinked-dir guard. No case glob or == prefix test decides containment. The first-hop values
# (bin_path, bin_dir, pkg_root) and every CLI path input are the caller's, out of scope (#377).
# Invariant: every symlink the kernel follows inside the sandbox resolves to the same physical
# file as on the host. A hop under an existing mount keeps its original target and must have
# lexical == physical resolution (the kernel resolves ".." physically, after following a
# symlinked directory); any other hop is recreated pointing at its canonical physical target.

# Strip trailing slashes; the root "/" stays "/".
_hop_norm() {
  local p="$1"
  while [[ "$p" == */ && "$p" != / ]]; do p=${p%/}; done
  printf '%s' "$p"
}

# True when $1 == $2 or $1 is under $2. Boundary-aware (/a/bc is not under /a/b); both
# arguments are normalised first; a relative argument is never "under" anything.
_hop_under() {
  local a b
  a=$(_hop_norm "$1"); b=$(_hop_norm "$2")
  [[ "$a" == /* && "$b" == /* ]] || return 1
  [[ "$b" == / ]] && return 0
  [[ "$a" == "$b" || "$a" == "$b"/* ]]
}

# Map a lexical path through the sandbox's own top-level symlinks (mirrors _common_mounts).
# Containment goes through _hop_under, never a glob (/binx is not under /bin).
_hop_view() {
  if _hop_under "$1" /bin || _hop_under "$1" /lib; then echo "/usr$1"
  elif _hop_under "$1" /lib64 && [[ -d /usr/lib64 ]]; then echo "/usr$1"
  else echo "$1"; fi
}

walk_harness_hops() {
  local cmd="$1" bin_path="$2" bin_dir="$3" pkg_root="$4"
  shift 4
  [[ "${1:-}" == "--" ]] && shift
  local dests=("$@")
  HOP_SYMLINKS=()
  local covered=(/usr "$pkg_root" "$bin_dir")
  local loc="$bin_path" n=0 target dir next lex lv pdir phys pn c d hit
  while [[ -L "$loc" ]]; do
    if (( ++n > 40 )); then
      echo "error: $cmd symlink chain too long" >&2; return 1
    fi
    # Sentinel keeps trailing newlines that $(...) would strip; a newline in a target cannot be
    # followed identically by the walk and the kernel, so refuse it.
    target=$(readlink -- "$loc" && printf x) || { echo "error: $cmd cannot read symlink $loc" >&2; return 1; }
    target=${target%x}; target=${target%$'\n'}
    if [[ "$target" == *$'\n'* ]]; then
      echo "error: $cmd symlink hop $loc has a newline in its target; refusing" >&2; return 1
    fi
    dir=${loc%/*}
    if [[ "$target" == /* ]]; then next=$target; else next=$dir/$target; fi
    lex=$(realpath -m -s -- "$next") || { echo "error: $cmd cannot resolve $next" >&2; return 1; }
    lex=$(_hop_view "$lex")
    pdir=$(CDPATH='' cd -P -- "$(dirname -- "$next")" 2>/dev/null && pwd -P && printf x) \
      || { echo "error: $cmd cannot resolve $(dirname -- "$next")" >&2; return 1; }
    pdir=${pdir%x}; pdir=${pdir%$'\n'}
    if [[ "$pdir" == *$'\n'* ]]; then
      echo "error: $cmd symlink hop $loc resolves through a directory with a newline in its name; refusing" >&2; return 1
    fi
    phys="$pdir/$(basename -- "$next")"
    [[ "$pdir" == / ]] && phys="/$(basename -- "$next")"
    # A target ending in . or .. leaves phys un-normalised; pdir is physical, so a lexical pass is exact.
    pn=$(realpath -m -s -- "$phys") || { echo "error: $cmd cannot resolve $phys" >&2; return 1; }
    phys=$pn
    lv=$(_hop_view "$loc")
    hit=false
    for c in "${covered[@]}"; do _hop_under "$lv" "$c" && { hit=true; break; }; done
    if $hit; then
      if [[ "$lex" != "$phys" ]]; then
        echo "error: $cmd symlink hop $loc targets $target, which resolves differently inside the sandbox (symlinked directory or .. in path); not mounted" >&2
        return 1
      fi
    else
      for d in "${dests[@]}"; do
        if _hop_under "$loc" "$d" || _hop_under "$d" "$loc"; then
          echo "error: $cmd symlink hop $loc lies under a read-only or special mount ($d)" >&2
          return 1
        fi
      done
      HOP_SYMLINKS+=( "$phys" "$loc" )
    fi
    loc="$phys"
  done
  lv=$(_hop_view "$loc")
  hit=false
  for c in "${covered[@]}"; do _hop_under "$lv" "$c" && { hit=true; break; }; done
  if ! $hit; then
    echo "error: $cmd resolves outside the mounted package ($loc)" >&2
    return 1
  fi
  return 0
}
