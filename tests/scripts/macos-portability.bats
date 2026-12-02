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
  # BSD stat: no -c; `stat -f %Lp -- <path>` prints the permission bits in octal.
  cat > "$SHIMS/stat" <<'EOF'
#!/usr/bin/env bash
[ "$1" = -f ] && [ "$2" = %Lp ] && [ "$3" = -- ] || { echo "stat: illegal option -- c" >&2; exit 1; }
exec python3 -c 'import os,sys; print(format(os.stat(sys.argv[1]).st_mode & 0o7777, "o"))' "$4"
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
  [ -n "$id" ] && [ -d "$clone" ]
  [ "$(git -C "$clone" rev-parse HEAD)" = "$head" ]
  base=$(CDPATH='' cd -P -- "$XDG_CACHE_HOME" && pwd -P)/prp-review-$(id -u)
  [ "$clone" = "$base/run.$id/clone" ]           # canonical path, as realpath -e gave
  [ "$(python3 -c 'import os,sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$base")" = 700 ]
  [ "$(bsd verify 7 "$id" "$head")" = "REVIEW_CLONE=$clone" ]
  [ "$(bsd remove 7 "$id")" = 'review clone: removed' ]
  [ ! -e "$base/run.$id" ] && [ ! -e "$base/dead.$id" ]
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
  [[ "$output" == *'mode 0700'* || "$output" == *'not an owned private directory'* ]]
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
