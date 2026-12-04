#!/usr/bin/env bats
# prp-framework#310: the review scripts run on GNU and BSD/macOS userlands under bash 3.2+.
# The BSD tests put shims first on PATH that refuse the GNU-only forms (stat -c, mv -T,
# mv --version, realpath), so they prove the BSD branch on Linux CI as well as on macOS.
bats_require_minimum_version 1.5.0
R="$BATS_TEST_DIRNAME/../../scripts/review"
CLONE="$R/review-clone.sh"
SELECT="$R/interrogate/select.sh"

setup() {
  SHIMS="$BATS_TEST_TMPDIR/bsd-bin"; mkdir "$SHIMS"
  real_mv=$(command -v mv)
  command -v python3 >/dev/null || { echo "python3 is required by the BSD stat shim" >&2; return 1; }
  # BSD stat: no -c; `stat -f %Op -- <path>` prints the whole st_mode in octal (file type included).
  cat > "$SHIMS/stat" <<'EOF'
#!/usr/bin/env bash
[ "$1" = -f ] && [ "$2" = %Op ] && [ "$3" = -- ] || { echo "stat: illegal option -- c" >&2; exit 1; }
exec python3 -c 'import os,sys; print(format(os.stat(sys.argv[1]).st_mode, "o"))' "$4"
EOF
  # BSD mv: no --version, no -T.
  printf '#!/usr/bin/env bash\nfor a in "$@"; do case $a in --version|-T) echo "mv: illegal option" >&2; exit 64;; --) break;; esac; done\nexec %q "$@"\n' "$real_mv" > "$SHIMS/mv"
  # No realpath at all (older macOS): the script must not need it.
  printf '#!/usr/bin/env bash\necho "realpath: not installed" >&2\nexit 127\n' > "$SHIMS/realpath"
  chmod +x "$SHIMS"/*
  export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
  mkdir "$XDG_CACHE_HOME" "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo"
  git init -q
  printf 'one\n' > tracked.txt; git add tracked.txt
  git -c user.name=Test -c user.email=test@example.invalid commit -qm initial
  head=$(git rev-parse HEAD)
}
bsd() { PATH="$SHIMS:$PATH" bash "$CLONE" "$@"; }

@test "P1: no bash-4-only syntax in review-clone.sh or select.sh (macOS /bin/bash is 3.2)" {
  run grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(,,?|\^\^?)\}|(declare|local|typeset) +-[a-zA-Z]*A|\bmapfile\b|\breadarray\b|\|&|&>>' "$CLONE" "$SELECT"
  [ "$status" -eq 1 ]
}

@test "P2: GNU-only stat -c / mv -T appear only in the guarded helpers; realpath not at all" {
  run grep -nE 'stat -c|mv -T|realpath' "$CLONE"
  [ "$status" -eq 0 ]
  # every hit is a comment or one of the two probe-guarded helper definitions
  ! printf '%s\n' "$output" | grep -vE '^[0-9]+:(#|if stat -c %a / >/dev/null 2>&1; then mode_of|if mv --version >/dev/null 2>&1; then mv_t)' || return 1
}

@test "P3: review-clone create/verify/remove works with BSD stat and mv and no realpath" {
  run bsd create 7 "$head"
  [ "$status" -eq 0 ]
  clone=$(printf '%s\n' "$output" | sed -n 's/^REVIEW_CLONE=//p')
  id=$(printf '%s\n' "$output" | sed -n 's/^REVIEW_CLONE_ID=//p')
  [ -n "$id" ]
  [ -d "$clone" ]
  [ "$(git -C "$clone" rev-parse HEAD)" = "$head" ]
  base=$(CDPATH='' cd -P -- "$XDG_CACHE_HOME" && pwd -P)/prp-review-$(id -u)
  [ "$clone" = "$base/run.$id/clone" ]           # canonical path, as realpath -e gave
  [ "$(python3 -c 'import os,sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$base")" = 700 ]
  [ "$(bsd verify 7 "$id" "$head")" = "REVIEW_CLONE=$clone" ]
  [ "$(bsd remove 7 "$id")" = 'review clone: removed' ]
  [ ! -e "$base/run.$id" ]
  [ ! -e "$base/dead.$id" ]
}

@test "P4: BSD mv path refuses to rename over an existing tombstone (no mv -T)" {
  run bsd create 7 "$head"
  [ "$status" -eq 0 ]
  id=$(printf '%s\n' "$output" | sed -n 's/^REVIEW_CLONE_ID=//p')
  base=$(CDPATH='' cd -P -- "$XDG_CACHE_HOME" && pwd -P)/prp-review-$(id -u)
  mkdir "$base/dead.$id"
  run bsd remove 7 "$id"
  [ "$status" -ne 0 ]
  [ -d "$base/run.$id/clone" ]                   # untouched: not moved into the existing dead.*
  [ -z "$(ls -A "$base/dead.$id")" ]
}

@test "P5: BSD stat path still refuses a base that is not mode 0700" {
  mkdir -m 755 "$XDG_CACHE_HOME/prp-review-$(id -u)"
  run bsd create 7 "$head"
  [ "$status" -ne 0 ]
  [[ "$output" == *'mode 0700'* ]]   # create's own refusal (review-clone.sh create), not verify/remove's
}

@test "P5b: BSD stat path refuses a 0700 base that carries the sticky bit (1700), as GNU %a does" {
  mkdir -m 700 "$XDG_CACHE_HOME/prp-review-$(id -u)"
  chmod 1700 "$XDG_CACHE_HOME/prp-review-$(id -u)"
  run bsd create 7 "$head"
  [ "$status" -ne 0 ]
  [[ "$output" == *'mode 0700'* ]]   # create's own refusal (review-clone.sh create), not verify/remove's
}

@test "P4b: BSD mv_t itself refuses an existing dst (dir, file, dangling symlink) and renames to a free one" {
  helper=$(awk '/^if mv --version/{f=1} f{print} f&&/fi$/{exit}' "$CLONE")
  [ -n "$helper" ]
  mkdir src dir; : > file; ln -s "$BATS_TEST_TMPDIR/nowhere" dangling
  for dst in dir file dangling; do
    run env PATH="$SHIMS:$PATH" bash -c "$helper"'; mv_t src "$1"' _ "$dst"
    [ "$status" -ne 0 ]
    [ -d src ]
    [ ! -e dir/src ]
  done
  run env PATH="$SHIMS:$PATH" bash -c "$helper"'; mv_t src free'
  [ "$status" -eq 0 ]
  [ ! -e src ]
  [ -d free ]
}

@test "P3b: a symlinked XDG_CACHE_HOME resolves to the canonical base, and verify/remove still work" {
  ln -s "$XDG_CACHE_HOME" "$BATS_TEST_TMPDIR/cache-link"
  run env XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache-link" PATH="$SHIMS:$PATH" bash "$CLONE" create 7 "$head"
  [ "$status" -eq 0 ]
  clone=$(printf '%s\n' "$output" | sed -n 's/^REVIEW_CLONE=//p')
  id=$(printf '%s\n' "$output" | sed -n 's/^REVIEW_CLONE_ID=//p')
  real=$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$XDG_CACHE_HOME")
  [ "$clone" = "$real/prp-review-$(id -u)/run.$id/clone" ]
  [[ "$clone" != *cache-link* ]]
  run env XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache-link" PATH="$SHIMS:$PATH" bash "$CLONE" verify 7 "$id" "$head"
  [ "$status" -eq 0 ]
  run env XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache-link" PATH="$SHIMS:$PATH" bash "$CLONE" remove 7 "$id"
  [ "$status" -eq 0 ]
  [ ! -e "$real/prp-review-$(id -u)/run.$id" ]
}

@test "P6: select.sh path hits are case-insensitive under the host /bin/bash (3.2 on macOS)" {
  B=/bin/bash; [ -x "$B" ] || B="$(command -v bash)"
  base=$(git rev-parse HEAD)
  mkdir modules; printf 'const x = 1\n' > modules/Validation.js   # uppercase V: only a lowercased path matches "valid"
  git add -A; git -c user.name=Test -c user.email=test@example.invalid commit -qm change
  run "$B" "$SELECT" --repo "$PWD" --base "$base" --head "$(git rev-parse HEAD)"
  [ "$status" -eq 0 ]
  [[ "$output" == *'FIRE path:valid'* ]]
}

@test "P7: run.sh exit_once's own-pid expression works without BASHPID (bash 3.2), in a subshell too" {
  line=$(grep -E '^  local me=' "$R/interrogate/run.sh")
  [ "$(printf '%s\n' "$line" | wc -l)" -eq 1 ]
  B=/bin/bash; [ -x "$B" ] || B="$(command -v bash)"
  { echo 'unset BASHPID'; echo 'f() {'; echo "$line"; echo 'printf "%s\n" "$me"; }'
    echo 'f > top.pid; [ "$(cat top.pid)" = "$$" ] || { echo "top: $(cat top.pid) != $$"; exit 1; }'
    echo '( f > sub.pid ); s=$(cat sub.pid); [ -n "$s" ] && [ "$s" != "$$" ] || { echo "subshell got $s"; exit 1; }'
    echo 'echo ok'; } > p7.sh
  run "$B" p7.sh
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
}

@test "P8: chela-adversary over_cap: missing and small are under; big, a directory, an unreadable or huge size are over" {
  fn=$(awk '/^over_cap\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$R/interrogate/chela-adversary.sh")
  [ -n "$fn" ]
  B=/bin/bash; [ -x "$B" ] || B="$(command -v bash)"
  printf 'abc' > small; head -c 2048 /dev/zero > big; printf 'x' > locked; chmod 000 locked
  run "$B" -c "$fn"'
    ! over_cap missing 10 || { echo missing; exit 1; }
    ! over_cap small 10 || { echo small; exit 1; }
    over_cap big 1024 || { echo big; exit 1; }
    if [ "$(id -u)" != 0 ]; then over_cap locked 10 || { echo locked; exit 1; }; fi
    mkdir adir; over_cap adir 10 || { echo dir; exit 1; }
    wc() { echo " 99999999999999999999"; }; over_cap small 10 || { echo huge; exit 1; }
    echo ok'
  chmod 600 locked
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
}
