#!/usr/bin/env bats
# Unit tests for scripts/review/harness-hops.sh (prp-framework#337, #343): one test per
# boundary case B1-B12 of the plan. B13 (sibling invisible) is e2e in sandbox.bats.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
HOPS="${PRP_TEST_HOPS:-$REPO_ROOT/scripts/review/harness-hops.sh}"

setup() {
  TEST_TMPDIR="$(mktemp -d)"
  HOST="$(cd "$TEST_TMPDIR" && pwd -P)/host"
  PKGROOT="$HOST/prefix/lib/node_modules"
  PKG="$PKGROOT/fake/bin"
  mkdir -p "$PKG" "$HOST/pathbin" "$HOST/stage/X/bin"
  printf '#!/usr/bin/env bash\necho ok\n' > "$PKG/claude.sh"
  chmod +x "$PKG/claude.sh"
}
teardown() { rm -rf -- "$TEST_TMPDIR" 2>/dev/null || true; }

# _walk <bin_path> <bin_dir> <pkg_root> [dest...]: prints rc and HOP_SYMLINKS, one per line.
_walk() {
  local bp="$1" bd="$2" pr="$3"; shift 3
  run bash -c 'source "$1"; shift; walk_harness_hops claude "$@"; rc=$?; printf "%s\n" "${HOP_SYMLINKS[@]}"; exit $rc' _ "$HOPS" "$bp" "$bd" "$pr" -- "$@"
}

@test "HOPS-B1: single relative hop in bin_dir, no recreated links" {
  ln -s ../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "HOPS-B2: goko two-hop layout recreates exactly the middle hop (CDPATH set)" {
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s ../../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/stage/X/bin/claude"
  CDPATH=/tmp _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ "$output" = "$PKG/claude.sh
$HOST/stage/X/bin/claude" ]
}

@test "HOPS-B2: spaces in the staged path" {
  mkdir -p "$HOST/stage sp/bin"
  ln -s "$HOST/stage sp/bin/claude" "$HOST/pathbin/claude"
  ln -s "../../prefix/lib/node_modules/fake/bin/claude.sh" "$HOST/stage sp/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ "$output" = "$PKG/claude.sh
$HOST/stage sp/bin/claude" ]
}

@test "HOPS-B3: three hops, mixed absolute and relative, two recreated pairs" {
  mkdir -p "$HOST/alt"
  ln -s "$HOST/alt/claude" "$HOST/pathbin/claude"
  ln -s ../stage/X/bin/claude "$HOST/alt/claude"
  ln -s "$PKG/claude.sh" "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ "$output" = "$HOST/stage/X/bin/claude
$HOST/alt/claude
$PKG/claude.sh
$HOST/stage/X/bin/claude" ]
}

@test "HOPS-B4: .. after a symlinked directory in a covered hop is refused" {
  # lexically $PKGROOT/sl/../../linkdir is $HOST/prefix/linkdir; physically it is $HOST/linkdir.
  mkdir -p "$HOST/linkdir/bin" "$HOST/real/deep" "$HOST/prefix/linkdir/bin"
  : > "$HOST/linkdir/bin/claude"
  ln -s "$HOST/real/deep" "$PKGROOT/sl"
  ln -s "$PKGROOT/sl/../../linkdir/bin/claude" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: claude"*"resolves differently inside the sandbox"* ]]
}

@test "HOPS-B4: target starting with pkg_root, .. then a symlinked directory, is refused" {
  cp "$PKG/claude.sh" "$PKG/claude"
  ln -s "$PKGROOT/fake" "$HOST/prefix/linkdir"
  ln -s "$PKGROOT/../../linkdir/bin/claude" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves differently inside the sandbox"* ]]
}

@test "HOPS-B4: stage/current/../v1 variant from bin_dir is refused" {
  # lexically stage/current/../v1 is stage/v1; physically it is stage/sub/v1.
  mkdir -p "$HOST/stage/v1/bin" "$HOST/stage/sub/deep" "$HOST/stage/sub/v1/bin"
  ln -s sub/deep "$HOST/stage/current"
  : > "$HOST/stage/v1/bin/claude.real"
  : > "$HOST/stage/sub/v1/bin/claude.real"
  ln -s "../stage/current/../v1/bin/claude.real" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves differently inside the sandbox"* ]]
}

@test "HOPS-B5: covered hop through a symlinked directory is refused" {
  mkdir -p "$HOST/stage/v1/bin"
  ln -s v1 "$HOST/stage/current"
  ln -s "$HOST/stage/current/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$HOST/stage/v1/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves differently inside the sandbox"* ]]
}

@test "HOPS-B6: .. crossing no symlink is accepted" {
  ln -s ../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/pathbin/claude"
  mkdir -p "$HOST/x/y"
  # bin_dir one level deeper so ../../ stays inside HOST
  mkdir -p "$HOST/x/y/bin"
  ln -s ../../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/x/y/bin/claude"
  _walk "$HOST/x/y/bin/claude" "$HOST/x/y/bin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "HOPS-B7: uncovered hop location equal to or under a dest is refused" {
  mkdir -p "$HOST/special/bin"
  ln -s "$HOST/special/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$HOST/special/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" "$HOST/special"
  [ "$status" -eq 1 ]
  [[ "$output" == *"under a read-only or special mount ($HOST/special)"* ]]
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" "$HOST/special/bin/claude"
  [ "$status" -eq 1 ]
  [[ "$output" == *"under a read-only or special mount"* ]]
}

@test "HOPS-B7: a dest under the hop location (reverse direction) is refused" {
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" "$HOST/stage/X/bin/claude/inner"
  [ "$status" -eq 1 ]
  [[ "$output" == *"under a read-only or special mount"* ]]
}

@test "HOPS-B8: a dest above the hop location is refused" {
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" "$HOST/stage"
  [ "$status" -eq 1 ]
  [[ "$output" == *"under a read-only or special mount"* ]]
}

@test "HOPS-B9: chain longer than 40 hops" {
  mkdir -p "$HOST/chain"
  : > "$HOST/chain/l42"
  local i
  for i in $(seq 41 -1 0); do ln -s "l$((i+1))" "$HOST/chain/l$i"; done
  ln -sf "$PKG/claude.sh" "$HOST/chain/l42"
  _walk "$HOST/chain/l0" "$HOST/chain" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"symlink chain too long"* ]]
}

@test "HOPS-B10: uncovered hop whose target parent does not exist" {
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s ../nowhere/claude "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: claude cannot resolve $HOST/stage/X/bin/../nowhere"* ]]
}

@test "HOPS-B11: bin_dir reached via a symlinked directory, relative first hop" {
  mkdir -p "$HOST/a/b/bin" "$HOST/a/b/lib/node_modules/fake/bin" "$HOST/lib/node_modules/fake/bin"
  ln -s a/b/bin "$HOST/linkbin"
  : > "$HOST/lib/node_modules/fake/bin/claude.sh"
  : > "$HOST/a/b/lib/node_modules/fake/bin/claude.sh"
  ln -s ../lib/node_modules/fake/bin/claude.sh "$HOST/a/b/bin/claude"
  _walk "$HOST/linkbin/claude" "$HOST/linkbin" "$HOST/a/b/lib/node_modules" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves differently inside the sandbox"* ]]
}

@test "HOPS-B12: plain file, no hops" {
  cp "$PKG/claude.sh" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "HOPS: final file outside the mounted package is refused" {
  mkdir -p "$HOST/elsewhere"
  : > "$HOST/elsewhere/claude"
  ln -s "$HOST/elsewhere/claude" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves outside the mounted package"* ]]
}

@test "HOPS-B14: a hop under a name-prefix sibling of a covered dir is not covered (recreated)" {
  local sib="$PKGROOT/fake/bin2"; mkdir -p "$sib"
  ln -s "$sib/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$sib/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKG" /bundle
  [ "$status" -eq 0 ]
  [ "$output" = "$PKG/claude.sh
$sib/claude" ]
}

@test "HOPS-B16: a hop target ending in .. is normalised before containment (leaf escapes the package)" {
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKGROOT/.." "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: claude resolves outside the mounted package ($HOST/prefix/lib)"* ]]
  [[ "$output" != *"/.."* ]]
}

@test "HOPS-B4n: .. with no symlinked directory escaping the package is refused" {
  mkdir -p "$HOST/prefix/elsewhere"
  ln -s "$PKG/../../../../elsewhere/claude" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves outside the mounted package"* ]]
}

@test "HOPS-B18: a hop target with a trailing newline is refused (walk must not diverge from the kernel)" {
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh"$'\n' "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: claude symlink hop $HOST/stage/X/bin/claude has a newline in its target; refusing"* ]]
}

@test "HOPS-B18d: a hop resolving through a directory whose name ends in a newline is refused" {
  mkdir -p "$HOST/stage/nl"$'\n'
  ln -s "$HOST/stage/nl"$'\n' "$HOST/stage/lnk"
  ln -s "$HOST/stage/lnk/claude" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves through a directory with a newline in its name; refusing"* ]]
}

@test "HOPS-B15: recreated hop targets the physical path, not the lexical one" {
  ln -s "$PKG" "$HOST/pk"
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s "$HOST/pk/claude.sh" "$HOST/stage/X/bin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ "$output" = "$PKG/claude.sh
$HOST/stage/X/bin/claude" ]
}

@test "HOPS-B15p: _hop_under table (equal, child, name-prefix sibling, trailing slash, root, relative, empty)" {
  local a b want n=0
  while IFS='|' read -r a b want; do
    [[ "$want" == [01] ]] || { echo "bad row: $a|$b|$want"; return 1; }
    n=$((n+1))
    run bash -c 'source "$1"; _hop_under "$2" "$3"' _ "$HOPS" "$a" "$b" </dev/null
    if [ "$want" = 1 ]; then [ "$status" -eq 0 ] || { echo "want under: $a $b"; return 1; }
    else [ "$status" -ne 0 ] || { echo "want not under: $a $b"; return 1; }; fi
  done <<'T'
/a/b|/a/b|1
/a/b/c|/a/b|1
/a/bc|/a/b|0
/a/b|/a/bc|0
/a/b/|/a/b|1
/a/b|/a/b/|1
/a/b//|/a/b/|1
/a/b|/|1
/|/|1
/|/a|0
a/b|/a|0
/a/b|a|0
|/a|0
/a||0
T
  [ "$n" -eq 14 ]
}

@test "HOPS-B20: _hop_view is boundary-aware (/bin, /bin/x, /binx, /lib, /libx, /lib64/x)" {
  local p want n=0 l64=/lib64/x
  [[ -d /usr/lib64 ]] && l64=/usr/lib64/x
  while IFS='|' read -r p want; do
    n=$((n+1))
    [ "$want" = "(l64)" ] && want="$l64"
    run bash -c 'source "$1"; _hop_view "$2"' _ "$HOPS" "$p" </dev/null
    [ "$status" -eq 0 ] && [ "$output" = "$want" ] || { echo "view $p: got '$output' want '$want'"; return 1; }
  done <<'T'
/bin|/usr/bin
/bin/x|/usr/bin/x
/binx|/binx
/binx/y|/binx/y
/lib|/usr/lib
/lib/x|/usr/lib/x
/libx|/libx
/lib64/x|(l64)
/usr/bin/x|/usr/bin/x
/opt/bin/x|/opt/bin/x
T
  [ "$n" -eq 10 ]
}

@test "HOPS-B20w: a hop location under /bin counts as covered by /usr (merged-usr hosts)" {
  [ -L /bin ] || skip "/bin is not a symlink on this host"
  [ -x /usr/bin/true ] || skip "no /usr/bin/true"
  _walk /bin/true "$HOST/pathbin" "$PKGROOT"
  [ "$status" -eq 0 ]
}

@test "HOPS-B17: a naive-prefix _hop_under mutant fails B14, B15p and B20" {
  local m="$TEST_TMPDIR/mut"; mkdir -p "$m"
  cp "$REPO_ROOT/scripts/review/harness-hops.sh" "$m/harness-hops.sh"
  python3 - "$m/harness-hops.sh" <<'P'
import re,sys
p=sys.argv[1]; s=open(p).read()
s2=re.sub(r'(?s)_hop_under\(\) \{.*?\n\}\n', '_hop_under() { [[ "$1" == "$2"* ]]; }\n', s, count=1)
assert s2!=s; open(p,'w').write(s2)
P
  run env PRP_TEST_HOPS="$m/harness-hops.sh" bats -f 'HOPS-B15p|HOPS-B20: |HOPS-B14' "$REPO_ROOT/tests/scripts/harness-hops.bats"
  [ "$status" -eq 1 ]
  [[ "$output" == *"want not under: /a/bc /a/b"* ]]
  [[ "$output" == *"view /binx: got '/usr/binx' want '/binx'"* ]]
  # B14 must fail on its OWN assertion (the recreated-hop list), not on setup or the status line.
  local b14_symptom='`[ "$output" = "$PKG/claude.sh'
  [[ "$output" == *"not ok"*"HOPS-B14: a hop under a name-prefix sibling"*"$b14_symptom"* ]]
}

# --- #380: I-a (the directory before each .. of a kept target exists in the sandbox) ---
# _walk_unmerged <override> <bin_path> <bin_dir> <pkg_root> [dest...]: _walk with a function
# override evaluated after sourcing (B22 only); _walk itself is unchanged.
_walk_unmerged() {
  local ov="$1" bp="$2" bd="$3" pr="$4"; shift 4
  run bash -c 'source "$1"; eval "$2"; shift 2; walk_harness_hops claude "$@"' _ "$HOPS" "$ov" "$bp" "$bd" "$pr" -- "$@"
}

@test "HOPS-B21: covered hop whose .. passes through an unmounted directory is refused (was a late 127)" {
  mkdir -p "$HOST/outside/real"
  ln -s "$HOST/outside/real/../../prefix/lib/node_modules/fake/bin/claude.sh" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$output" = "error: claude symlink hop $HOST/pathbin/claude targets $HOST/outside/real/../../prefix/lib/node_modules/fake/bin/claude.sh, whose path passes through $HOST/outside/real, which is not mounted in the sandbox" ]
}

@test "HOPS-B21a: covered relative hop whose .. stays under bin_dir and pkg_root is accepted" {
  mkdir -p "$PKGROOT/fake/sub"
  ln -s ../prefix/lib/node_modules/fake/sub/../bin/claude.sh "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "HOPS-B21b: a .. prefix that is an ancestor of a dest is accepted; without the dest it is refused" {
  mkdir -p "$HOST/anc/child"
  ln -s "$HOST/anc/../prefix/lib/node_modules/fake/bin/claude.sh" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle "$HOST/anc/child"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"passes through $HOST/anc, which is not mounted in the sandbox"* ]]
}

@test "HOPS-B21c: a .. prefix under or equal to a dest is accepted; without the dest it is refused" {
  mkdir -p "$HOST/dd/sub"
  ln -s "$HOST/dd/sub/../../prefix/lib/node_modules/fake/bin/claude.sh" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle "$HOST/dd"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [[ "$output" == *"passes through $HOST/dd/sub, which is not mounted in the sandbox"* ]]
}

@test "HOPS-B21d: several .. components with // and /. — the first unmounted prefix is named" {
  mkdir -p "$HOST/outside/real"
  ln -s "$PKGROOT/fake/./..//..//../../outside/real/./../../prefix/lib/node_modules/fake/bin/claude.sh" "$HOST/pathbin/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"whose path passes through $HOST/outside/real, which is not mounted in the sandbox" ]]
}

@test "HOPS-B21h: a .. prefix that is an ancestor of a recreated hop location is accepted" {
  # pathbin/claude -> stage/X/bin/claude (uncovered, recreated) -> $PKG/claude (covered), whose
  # target passes through stage/X/.. : bwrap creates stage/X as the recreated link's parent.
  ln -s "$HOST/stage/X/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude" "$HOST/stage/X/bin/claude"
  ln -s "$HOST/stage/X/../../prefix/lib/node_modules/fake/bin/claude.sh" "$PKG/claude"
  _walk "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 0 ]
  [ "$output" = "$PKG/claude
$HOST/stage/X/bin/claude" ]
}

@test "HOPS-B22: covered-hop mismatch on an unmerged /usr names the cause and both paths; merged keeps the old text" {
  mkdir -p "$HOST/stage/v1/bin"
  ln -s v1 "$HOST/stage/current"
  ln -s "$HOST/stage/current/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$HOST/stage/v1/bin/claude"
  _walk_unmerged '_hop_usr_unmerged() { echo /bin; }' "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [ "$output" = "error: claude symlink hop $HOST/pathbin/claude targets $HOST/stage/current/bin/claude: the sandbox sees $HOST/stage/current/bin/claude but the host file is $HOST/stage/v1/bin/claude (host /bin is not merged into /usr); not mounted" ]
  _walk_unmerged '_hop_usr_unmerged() { return 1; }' "$HOST/pathbin/claude" "$HOST/pathbin" "$PKGROOT" /bundle
  [ "$status" -eq 1 ]
  [ "$output" = "error: claude symlink hop $HOST/pathbin/claude targets $HOST/stage/current/bin/claude, which resolves differently inside the sandbox (symlinked directory or .. in path); not mounted" ]
}

@test "HOPS-B22u: _hop_usr_unmerged table against a fake root (dir, merged link, foreign link, unmapped)" {
  local r="$HOST/root"; mkdir -p "$r/bin" "$r/usr/lib" "$r/other"
  ln -s usr/lib "$r/lib"
  run bash -c 'source "$1"; _hop_usr_unmerged /bin/x "$2"' _ "$HOPS" "$r"
  [ "$status" -eq 0 ]
  [ "$output" = /bin ]
  run bash -c 'source "$1"; _hop_usr_unmerged /lib/x "$2"' _ "$HOPS" "$r"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  rm -- "$r/lib"; ln -s other "$r/lib"
  run bash -c 'source "$1"; _hop_usr_unmerged /lib/x/y "$2"' _ "$HOPS" "$r"
  [ "$status" -eq 0 ]
  [ "$output" = /lib ]
  # /lib64 is mapped (and so can be unmerged) only when the host has /usr/lib64.
  run bash -c 'source "$1"; _hop_usr_unmerged /lib64/x "$2"' _ "$HOPS" "$r"
  if [ -d /usr/lib64 ]; then [ "$status" -eq 0 ]; [ "$output" = /lib64 ]
  else [ "$status" -eq 1 ]; [ -z "$output" ]; fi
  local p
  for p in /opt/x /binx/y /usr/bin/x; do
    run bash -c 'source "$1"; _hop_usr_unmerged "$2" "$3"' _ "$HOPS" "$p" "$r"
    [ "$status" -eq 1 ] || { echo "want 1 for $p"; return 1; }
  done
  # The real host: merged /bin (CI runners) is not reported.
  if [ -L /bin ] && [ "$(readlink -f /bin)" = /usr/bin ]; then
    run bash -c 'source "$1"; _hop_usr_unmerged /bin/x' _ "$HOPS"
    [ "$status" -eq 1 ]
  fi
}

@test "HOPS-B21m: a mutant without the I-a check accepts B21 (B21 is load-bearing)" {
  local m="$TEST_TMPDIR/mut"; mkdir -p "$m"
  cp "$REPO_ROOT/scripts/review/harness-hops.sh" "$m/harness-hops.sh"
  python3 - "$m/harness-hops.sh" <<'P'
import re,sys
p=sys.argv[1]; s=open(p).read()
s2=re.sub(r'(?s)_hop_mounted\(\) \{.*?\n\}\n', '_hop_mounted() { return 0; }\n', s, count=1)
assert s2!=s; open(p,'w').write(s2)
P
  run env PRP_TEST_HOPS="$m/harness-hops.sh" bats -f 'HOPS-B21: ' "$REPO_ROOT/tests/scripts/harness-hops.bats"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not ok 1 HOPS-B21: covered hop whose .. passes through an unmounted directory"* ]]
  [[ "$output" == *'[ "$status" -eq 1 ]'* ]]
}
