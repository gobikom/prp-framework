#!/usr/bin/env bats
# scripts/gen-ai-context.sh must not scan agent runtime sandboxes (.sandbox-*) inside the repo (#133).

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

setup() {
  TEST_TMPDIR="$(mktemp -d)"
  cd "$TEST_TMPDIR" || exit 1
  git init -q .
  mkdir -p .prp src .sandbox-home .sandbox-tmp .sandbox-custom
  cp -r "$REPO_ROOT/templates" .prp/templates
  echo '{}' > package.json
  echo 'x=1' > src/a.py
  echo 'import sqlite3' > .sandbox-home/x.py
  echo 'app.getHostCapabilities()' > .sandbox-home/y.js
  echo 'import sqlite3' > .sandbox-custom/z.py
  echo 'app.get("/leak")' > .sandbox-custom/q.js
}

teardown() {
  chmod -R u+rwX "$TEST_TMPDIR" 2>/dev/null || true
  rm -rf "$TEST_TMPDIR"
}

@test "--init does not leak sandbox dirs into stack, endpoints or context map" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  [ -f PROJECT.md ]
  grep -q 'Node.js' PROJECT.md
  run grep -iE 'sqlite|getHostCapabilities|/leak|\.sandbox' PROJECT.md
  [ "$status" -eq 1 ]
}

@test "S-NESTED-MAP: code only under a nested .sandbox-* does not put the dir in the Context Map" {
  mkdir -p foo/.sandbox-home
  echo 'x=1' > foo/.sandbox-home/x.py
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  run grep -q 'foo/' PROJECT.md
  [ "$status" -eq 1 ]
}

@test "S-NESTED-CHECK: nested .sandbox-* does not make --check report the dir as missing" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  mkdir -p foo/.sandbox-home
  echo 'x=1' > foo/.sandbox-home/x.py
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  absent -qF "Directory 'foo/' not in Context Map" <<< "$output"
}

@test "S-REAL-NESTED: real code one level down still appears in the Context Map" {
  mkdir -p foo
  echo 'x=1' > foo/real.py
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  grep -qF '`foo/`' PROJECT.md
}

@test "S-STACK-POISONED: substring Stack line is reported outdated" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  sed -i '/AUTO-GEN:BEGIN/,/AUTO-GEN:END/s/^- \*\*Stack:\*\* .*/- **Stack:** Node.js, SQLite/' PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'Stack may be outdated' <<< "$output"
}

@test "S-STACK-EXACT: clean init reports Stack is up-to-date" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'Stack is up-to-date' <<< "$output"
}

@test "S-TOP-CHECK: top-level .sandbox-* dirs never produce a check warning" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  absent -qi 'sandbox' <<< "$output"
}

@test "S-NESTED-JAVA: sandbox under src/main/java never becomes an Entry point, real one does" {
  mkdir -p src/main/java/.sandbox-home/junk src/main/java/app
  echo 'class Application {}' > src/main/java/.sandbox-home/junk/Application.java
  echo 'class Application {}' > src/main/java/app/Application.java
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  grep -qF 'src/main/java/app/Application.java' PROJECT.md
  run grep -qF '.sandbox-home/junk' PROJECT.md
  [ "$status" -eq 1 ]
}

@test "S-DUP-BLOCK: a duplicate AUTO-GEN block does not satisfy the Stack check" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  sed -i '/<!-- AUTO-GEN:BEGIN/,/<!-- AUTO-GEN:END -->/{s/^- \*\*Stack:\*\* .*/- **Stack:** Stale-Stack/}' PROJECT.md
  cat >> PROJECT.md <<'EOF'
<!-- AUTO-GEN:BEGIN — duplicate -->
- **Stack:** Node.js
<!-- AUTO-GEN:END -->
EOF
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'Stack may be outdated' <<< "$output"
  grep -q 'extra AUTO-GEN block' <<< "$output"
}

@test "S-MARKER-IN-BODY: marker text quoted in the body does not open the block" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  sed -i '/<!-- AUTO-GEN:BEGIN/,/<!-- AUTO-GEN:END -->/{s/^- \*\*Stack:\*\* .*/- **Stack:** Real-Stack/}' PROJECT.md
  sed -i '/<!-- AUTO-GEN:BEGIN/i Docs: the AUTO-GEN:BEGIN marker opens the managed block.' PROJECT.md
  sed -i '/<!-- AUTO-GEN:BEGIN/i - **Stack:** Node.js' PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'Stack may be outdated' <<< "$output"
}

@test "S-UNREADABLE: an unreadable dir warns and never reports up-to-date" {
  if [ "$(id -u)" = "0" ]; then skip "running as root — chmod 000 is still readable"; fi
  mkdir -p foo
  echo 'x=1' > foo/real.py
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  chmod 000 foo
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q "could not scan 'foo/'" <<< "$output"
  absent -q 'PROJECT.md is up-to-date' <<< "$output"
}

@test "S-J1-CONTROL: readable src/main/java lists the entry and warns nothing" {
  mkdir -p src/main/java/app
  echo 'class Application {}' > src/main/java/app/Application.java
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  grep -qF 'src/main/java/app/Application.java' PROJECT.md
  absent -q "could not scan 'src/main/java/'" <<< "$output"
}

@test "S-J3-FAIL-VISIBLE: an unreadable src/main/java warns on stderr" {
  if [ "$(id -u)" = "0" ]; then skip "running as root — chmod 000 is still readable"; fi
  mkdir -p src/main/java/locked
  echo 'class Application {}' > src/main/java/locked/Application.java
  chmod 000 src/main/java/locked
  # Stream pin (bats `run` merges them, which is what hid the bug): the warn
  # is log_warn output and must be on stderr only.
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init >stdout.log 2>stderr.log
  grep -q "could not scan 'src/main/java/'" stderr.log
  absent -q "could not scan 'src/main/java/'" stdout.log
}

@test "S-J4-FAIL-VISIBLE-ELSEWHERE: a scan that errors after printing a match discards it and still warns" {
  # A1 (psak, 2026-11-05): the old J4 relied on readdir visiting the unreadable
  # sibling before -print -quit quit at the match — order luck (CI red
  # 41880242912 at e5d51d2). A find shim makes the arm deterministic: the java
  # scan prints its match, errors on stderr, exits 1. The script must warn,
  # read the scan as no entry (Main.java never listed), and not abort --init.
  # Trigger is the literal first arg src/main/java — the only call shaped that
  # way; the map scans (for dir in */) pass ./top-level names. The shim dir is a
  # dotdir so no scan or entry arm sees it.
  REAL_FIND=$(command -v find)
  mkdir -p .shim-bin src/main/java
  cat > .shim-bin/find <<SH
#!/usr/bin/env bash
if [ "\$1" = "src/main/java" ]; then
  printf '%s\n' 'src/main/java/app/Main.java'
  printf 'find: %s: Permission denied\n' "'src/main/java/locked'" >&2
  exit 1
fi
exec "$REAL_FIND" "\$@"
SH
  chmod +x .shim-bin/find
  export PATH="$PWD/.shim-bin:$PATH"
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  grep -q "could not scan 'src/main/java/'" <<< "$output"
  absent -q 'Main\.java' PROJECT.md
}

@test "S1-STREAMS: check-path could-not-scan warnings go to stderr, not stdout" {
  # A2 (psak, 2026-11-05): the --check dir loop's find failure warning must be
  # fail-visible on stderr only — stdout carries the human summary, so a buried
  # warning must never look like a clean check. Same shim trick as J4, but the
  # trigger is the check-path scan's first arg `foo`, and streams are asserted
  # directly (bats `run` merges them, which is what hid the bug).
  mkdir -p foo
  echo 'x=1' > foo/real.py
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  REAL_FIND=$(command -v find)
  mkdir -p .shim-bin
  cat > .shim-bin/find <<SH
#!/usr/bin/env bash
if [ "\$1" = "./foo" ]; then
  printf 'find: %s: Permission denied\n' "'foo/locked'" >&2
  exit 1
fi
exec "$REAL_FIND" "\$@"
SH
  chmod +x .shim-bin/find
  export PATH="$PWD/.shim-bin:$PATH"
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -ne 0 ]
  grep -q "could not scan 'foo/'" stderr.log
  absent -q "could not scan 'foo/'" stdout.log
}

@test "S2-UNTERMINATED: BEGIN without END reads as stale, never up-to-date" {
  # A2 (psak, 2026-11-05): a BEGIN whose END line was deleted must never let
  # body prose below the dangling block satisfy the Stack check — do_update
  # refuses this file (it would lose content), so do_check must say stale.
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  sed -i '/<!-- AUTO-GEN:BEGIN/,/<!-- AUTO-GEN:END -->/{s/^- \*\*Stack:\*\* .*/- **Stack:** Rotten-Stack/}' PROJECT.md
  sed -i '/<!-- AUTO-GEN:END -->/d' PROJECT.md
  printf '%s\n' '- **Stack:** Node.js' >> PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'AUTO-GEN:BEGIN found but AUTO-GEN:END missing' <<< "$output"
  absent -q 'Stack is up-to-date' <<< "$output"
}

@test "S3-FILES-ONLY: a repo with no top-level dirs never scans a phantom glob" {
  # A2 (psak, 2026-11-05): with no non-hidden dirs, `for dir in */` stays
  # unexpanded as the literal `*/`; the dir guard must skip it instead of
  # running find on it — otherwise a files-only repo is permanently STALE.
  rm -rf src .sandbox-home .sandbox-tmp .sandbox-custom
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  absent -qF "could not scan '*/'" <<< "$output"
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  absent -qF "could not scan '*/'" <<< "$output"
}

# ─── Invariant M (r4 of #245, re-route of #249): one marker predicate ───
# Every M case builds PROJECT.md by hand so only the marker shape varies.

m_body() { # prints a marker-bearing prelude: all five sections, a col-1 BEGIN,
  # and NO real END — M cases append their own body lines
  cat <<'PRE'
# Proj

## What & Why
x

## Problem
x

## Requirements
x

## Key Decisions
x

## Constraints
x

<!-- AUTO-GEN:BEGIN — Do not edit manually. Run: gen-ai-context.sh --update -->
PRE
}

@test "M0: only autogen_span/autogen_begin_count match AUTO-GEN" {
  # Structural tripwire on the three line tools: a raw AUTO-GEN match in any
  # grep/sed/awk command outside the two helpers turns this red. It does NOT
  # pin case/[[ ]]/perl/rg or indirected matchers — the invariant itself is
  # the plan's; this test only guards its grep/sed/awk surface.
  local script="$REPO_ROOT/scripts/gen-ai-context.sh"
  local s1 e1 s2 e2 s3 e3
  s3=$(grep -n '^autogen_inner_marker() {' "$script" | cut -d: -f1)
  e3=$(awk -v s="$s3" 'NR>s && /^}/{print NR; exit}' "$script")
  s1=$(grep -n '^autogen_span() {' "$script" | cut -d: -f1)
  e1=$(awk -v s="$s1" 'NR>s && /^}/{print NR; exit}' "$script")
  s2=$(grep -n '^autogen_begin_count() {' "$script" | cut -d: -f1)
  e2=$(awk -v s="$s2" 'NR>s && /^}/{print NR; exit}' "$script")
  [ -n "$s1" ] && [ -n "$e1" ] && [ -n "$s2" ] && [ -n "$e2" ] && [ -n "$s3" ] && [ -n "$e3" ]
  local bad=0 ln
  while IFS= read -r ln; do
    [ -n "$ln" ] || continue
    if ! { [ "$ln" -ge "$s1" ] && [ "$ln" -le "$e1" ]; } && ! { [ "$ln" -ge "$s2" ] && [ "$ln" -le "$e2" ]; } && ! { [ "$ln" -ge "$s3" ] && [ "$ln" -le "$e3" ]; }; then
      echo "raw AUTO-GEN match outside the helpers at line $ln"
      bad=1
    fi
  done < <(grep -nE '(grep|sed|awk)[^#]*AUTO-GEN' "$script" | cut -d: -f1)
  [ "$bad" -eq 0 ]
}

@test "M1-REPLAY: prose AUTO-GEN:END mention cannot defeat the update guard (C-1)" {
  { m_body
    printf '%s\n' 'The block used to end at AUTO-GEN:END (quoted in prose).'
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do printf 'body line %d\n' "$i"; done
  } > PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'refusing to update' <<< "$output"
  absent -q 'Updated AUTO-GEN sections' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
}

@test "M1-CONTROL: the same file with a real END updates and keeps the body" {
  { m_body
    printf '%s\n' '<!-- AUTO-GEN:END -->'
    printf '%s\n' 'The block used to end at AUTO-GEN:END (quoted in prose).'
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do printf 'body line %d\n' "$i"; done
  } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'Updated AUTO-GEN sections' <<< "$output"
  grep -q 'body line 14' PROJECT.md
  grep -qF 'AUTO-GEN:END (quoted in prose)' PROJECT.md
}

@test "M2: the prose-mention file fails --check with END missing, never up-to-date (I-1)" {
  { m_body
    printf '%s\n' 'The block used to end at AUTO-GEN:END (quoted in prose).'
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do printf 'body line %d\n' "$i"; done
  } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'END missing' <<< "$output"
  absent -q 'up-to-date' <<< "$output"
}

@test "M3: END mid-line in prose refuses update and reports stale" {
  { m_body
    printf '%s\n' 'see <!-- AUTO-GEN:END --> above, in prose'
    printf '%s\n' 'body line'
  } > PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'STALE' <<< "$output"
}

@test "M4: END before BEGIN fails closed" {
  { printf '%s\n' '# Proj' '' '<!-- AUTO-GEN:END -->'
    m_body
    printf '%s\n' 'body line'
  } > PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'STALE' <<< "$output"
}

@test "M5: END with trailing spaces fails closed" {
  # The generator always writes the exact line '<!-- AUTO-GEN:END -->', so a
  # spaced variant is damage, not a marker — refuse rather than guess.
  { m_body
    printf '%s\n' '<!-- AUTO-GEN:END --> '
    printf '%s\n' 'body line'
  } > PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  cmp PROJECT.md PROJECT.md.copy
}

@test "M6: indented BEGIN is no BEGIN — rc 1 paths" {
  { printf '%s\n' '# Proj' '' '  <!-- AUTO-GEN:BEGIN — indented -->'
    printf '%s\n' 'body line'
  } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'No AUTO-GEN markers' <<< "$output"
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'markers missing' <<< "$output"
}

@test "M7: prose AUTO-GEN:BEGIN mention is no marker — rc 1 paths" {
  { printf '%s\n' '# Proj' '' 'Docs mention AUTO-GEN:BEGIN in a sentence.'
    printf '%s\n' 'body line'
  } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'No AUTO-GEN markers' <<< "$output"
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'markers missing' <<< "$output"
}

@test "M8: two real blocks — update keeps the second, check reports stale" {
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  cat >> PROJECT.md <<'EOF'
<!-- AUTO-GEN:BEGIN — duplicate -->
- **Stack:** Whatever
<!-- AUTO-GEN:END -->
EOF
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'extra AUTO-GEN block' <<< "$output"
  grep -qF '<!-- AUTO-GEN:BEGIN — duplicate -->' PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'extra AUTO-GEN block' <<< "$output"
}

# ─── I-1 (fix of #250 R1): rc 3 cannot-read — an unreadable PROJECT.md is never the rc-1 "no markers" branch (root skips: chmod 000 stays readable) ───

init_ok() { run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init; [ "$status" -eq 0 ]; }

@test "M-UNREADABLE: unreadable PROJECT.md is rc 3 — all three modes exit 1, none claims markers or freshness; readable marker-less control still rc 1" {
  if [ "$(id -u)" = "0" ]; then skip "running as root — chmod 000 stays readable, rc 3 not reachable via chmod"; fi
  init_ok
  chmod 000 PROJECT.md
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update >u.out 2>u.err && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  grep -q 'cannot read' u.err
  absent -q 'Skipping update' u.out
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >c.out 2>c.err && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  grep -q 'cannot read' c.err
  absent -q 'up-to-date' c.out
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check --quiet >q.out 2>q.err && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  [ ! -s q.out ]
  grep -q 'cannot read' q.err
  chmod 644 PROJECT.md
  { printf '%s\n' '# Proj' ''; printf '%s\n' 'body line'; } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'No AUTO-GEN markers' <<< "$output"
}

@test "M-CRLF: an END with a trailing carriage return is no END — update refuses (rc 2), check reports it" {
  { m_body
    printf '<!-- AUTO-GEN:END -->\r\n'
    printf '%s\n' 'body line'
  } > PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'refusing to update' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'END missing' <<< "$output"
}

@test "M-EMPTY-NUL: an EMPTY file is the rc-1 issue path; any NUL-bearing file refuses rc 3 (option C: the whole-file probe supersedes the old marker-less-NUL rc-1 decision)" {
  : > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'No AUTO-GEN markers' <<< "$output"
  : > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'markers missing' <<< "$output"
  printf 'x' > PROJECT.md; head -c 1 /dev/zero >> PROJECT.md; printf 'y\n' >> PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'Skipping update' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
}

@test "M-NUL-MARKERFUL: a NUL-bearing PROJECT.md WITH markers is rc 3 cannot-read — never the rc-1 marker-less branch (R2 High, Invariant M)" {
  # grep matches the BEGIN but the file is binary (NUL byte) → rc 0 with empty
  # captured stdout. Before the fix that hit the rc-1 arm: --update skipped green,
  # --check claimed up-to-date. Both must now refuse with 'cannot read'.
  { m_body
    printf '%s\n' '<!-- AUTO-GEN:END -->'
    printf '%s\n' 'body line'
  } > PROJECT.md
  head -c 1 /dev/zero >> PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'Skipping update' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'up-to-date' <<< "$output"
}

@test "M-NUL-44K-END: a 44KB marker-ful file with a trailing NUL refuses rc 3 in both modes (psak's reproduced boundary shape; option C probe is buffer-independent)" {
  { m_body
    printf '%s\n' '<!-- AUTO-GEN:END -->'
    yes 'filler line padding PROJECT.md past the grep read buffer boundary test' | head -n 683
  } > PROJECT.md
  head -c 1 /dev/zero >> PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'Skipping update' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'up-to-date' <<< "$output"
}

@test "M-NUL-1M: a 1MB marker-ful file refuses rc 3 with NUL at EOF or as the first byte (far past grep's read buffer — the R3 High shape the old output-shape arm never caught)" {
  { m_body
    printf '%s\n' '<!-- AUTO-GEN:END -->'
    yes 'filler line padding PROJECT.md past the grep read buffer boundary test' | head -n 15884
  } > PROJECT.md
  head -c 1 /dev/zero >> PROJECT.md
  cp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'up-to-date' <<< "$output"
  # NUL BEFORE the BEGIN line — the probe covers the whole file, not the tail only
  { head -c 1 /dev/zero; cat PROJECT.md.copy; } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  absent -q 'Skipping update' <<< "$output"
}

@test "M-NO-NUL-1M: a 1MB clean marker-ful file updates and checks normally — the probe never false-positives at scale" {
  { m_body
    printf '%s\n' '<!-- AUTO-GEN:END -->'
    yes 'filler line padding PROJECT.md past the grep read buffer boundary test' | head -n 15884
    printf '%s\n' 'tail body line'
  } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -q 'tail body line' PROJECT.md
  [ "$(grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md)" = 1 ]
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'up-to-date' <<< "$output"
}

@test "M-BEGIN1: BEGIN at line 1 updates, converges to a stable shape, never loses the tail" {
  { printf '%s\n' '<!-- AUTO-GEN:BEGIN — Do not edit manually. Run: gen-ai-context.sh --update -->'
    printf '%s\n' '- **Stack:** Old'
    printf '%s\n' '<!-- AUTO-GEN:END -->'
    printf '%s\n' 'body line'
  } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  # before="" still echoes one blank line: BEGIN converges to line 2 and stays
  [ "$(sed -n 2p PROJECT.md)" = '<!-- AUTO-GEN:BEGIN — Do not edit manually. Run: gen-ai-context.sh --update -->' ]
  grep -q 'body line' PROJECT.md
  cp PROJECT.md P2
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  cmp P2 PROJECT.md
}

@test "R-BACKUP-PRESENT: a backup-pattern entry in the first block warns and goes stale" {
  init_ok
  sed -i '/<!-- AUTO-GEN:END -->/i | Legacy | `old/` |' PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q "matches backup-dir skip pattern" <<< "$output"
}

@test "R-BACKUP-SECOND-BLOCK: a backup entry in a later block never warns (scan reads the first block)" {
  init_ok
  cat >> PROJECT.md <<'EOF'
<!-- AUTO-GEN:BEGIN — duplicate -->
| Legacy | `old/` |
<!-- AUTO-GEN:END -->
EOF
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -ne 0 ]
  grep -q 'extra AUTO-GEN block' <<< "$output"
  absent -q 'matches backup-dir skip pattern' <<< "$output"
}

@test "R-BACKUP-PROSE: a backup-style path in body prose never warns" {
  init_ok
  printf '%s\n' 'see `old/` for legacy notes' >> PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  absent -q 'matches backup-dir skip pattern' <<< "$output"
}

@test "W-CONTRACT: --update refreshes Stack inside the span, keeps prelude and tail byte-identical, second run is a no-op" {
  init_ok
  printf '%s\n' 'Trailer line below the block.' >> PROJECT.md
  sed -i '/<!-- AUTO-GEN:BEGIN/,/<!-- AUTO-GEN:END -->/{s/^- \*\*Stack:\*\* .*/- **Stack:** Stale-Stack/}' PROJECT.md
  B=$(grep -n '^<!-- AUTO-GEN:BEGIN' PROJECT.md | head -1 | cut -d: -f1)
  E=$(grep -nxF '<!-- AUTO-GEN:END -->' PROJECT.md | head -1 | cut -d: -f1)
  sed -n "1,$((B - 1))p" PROJECT.md > pre.expected
  sed -n "$((E + 1)),\$p" PROJECT.md > tail.expected
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  B2=$(grep -n '^<!-- AUTO-GEN:BEGIN' PROJECT.md | head -1 | cut -d: -f1)
  E2=$(grep -nxF '<!-- AUTO-GEN:END -->' PROJECT.md | head -1 | cut -d: -f1)
  sed -n "${B2},${E2}p" PROJECT.md | grep -qF -- '- **Stack:** Node.js'
  cmp <(sed -n "1,$((B2 - 1))p" PROJECT.md) pre.expected
  cmp <(sed -n "$((E2 + 1)),\$p" PROJECT.md) tail.expected
  cp PROJECT.md P2
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  cmp P2 PROJECT.md
}

@test "W-INIT-SCAN-WARN: init-path map-scan failure warns on stderr only" {
  if [ "$(id -u)" = "0" ]; then skip "running as root — chmod 000 stays readable"; fi
  mkdir -p locked
  echo 'x=1' > locked/a.py
  chmod 000 locked
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init >stdout.log 2>stderr.log
  [ -f PROJECT.md ]
  grep -q "could not scan 'locked/'" stderr.log
  absent -q "could not scan 'locked/'" stdout.log
}

# ─── Invariant W (r4 of #245): every warning reaches stderr ───

@test "W1: missing-section warning is on stderr, not stdout" {
  init_ok
  sed -i '/^## Key Decisions$/d' PROJECT.md
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'Key Decisions section MISSING' stderr.log
  absent -q 'Key Decisions section MISSING' stdout.log
}

@test "W2: --quiet emits no warning on either stream" {
  init_ok
  sed -i '/^## Key Decisions$/d' PROJECT.md
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ ! -s stderr.log ]
  absent -q 'section MISSING' stdout.log
}

# ─── #248 / #247: scan errors are never "not found"; scanned values are data ───

# A grep shim: exits 2 (as on an unreadable subtree) when any argument equals
# $SHIM_PATTERN, otherwise runs the real grep. Deterministic, so it also runs as root.
grep_shim() {
  local real_grep
  real_grep=$(command -v grep)
  mkdir -p .shim-bin
  cat > .shim-bin/grep <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = "\${SHIM_PATTERN:-}" ]; then echo "grep: ./locked: Permission denied" >&2; exit 2; fi
done
exec "$real_grep" "\$@"
SH
  chmod +x .shim-bin/grep
  export PATH="$PWD/.shim-bin:$PATH"
}

@test "G-STACK-SCAN-FAIL: a stack grep that errors warns (even under --quiet) but never changes the --check verdict (one arm per site)" {
  init_ok
  # baseline: no failing scan
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'Stack is up-to-date' <<< "$output"
  [ -z "$(grep 'STALE' <<< "$output" || true)" ]
  [ -z "$(grep 'could not scan for' <<< "$output" || true)" ]
  grep_shim
  local site label pattern
  for site in 'FastAPI|from fastapi' 'Flask|from flask' 'Django|from django' \
              'ChromaDB|chromadb\|from chromadb' 'SQLite|sqlite3\|aiosqlite'; do
    label=${site%%|*}
    pattern=${site#*|}
    SHIM_PATTERN="$pattern" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
    # verdict is the baseline's: exit 0, not STALE
    [ "$rc" -eq 0 ] || { echo "site $label: rc=$rc" >&2; return 1; }
    grep -q "could not scan for $label" stderr.log || { echo "site $label: no warning" >&2; return 1; }
    grep -q 'Permission denied' stderr.log || { echo "site $label: grep message dropped" >&2; return 1; }
    [ -z "$(grep 'STALE' stdout.log || true)" ] || { echo "site $label: STALE" >&2; return 1; }
    # no contradictory up-to-date line when a scan failed
    [ -z "$(grep 'Stack is up-to-date' stdout.log stderr.log || true)" ] || { echo "site $label: up-to-date" >&2; return 1; }
    grep -q 'Stack not compared' stderr.log || { echo "site $label: no not-compared note" >&2; return 1; }
    # --quiet does not suppress the scan warning
    SHIM_PATTERN="$pattern" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || { echo "site $label quiet: rc=$rc" >&2; return 1; }
    grep -q "could not scan for $label" stderr.log || { echo "site $label quiet: no warning" >&2; return 1; }
    grep -q 'Stack not compared' stderr.log || { echo "site $label quiet: no not-compared note" >&2; return 1; }
  done
}

# C-matrix (#248 re-plan 2): a failed stack scan skips the Stack comparison (warning,
# never STALE); with no scan failure --check is origin/main's exact comparison.
flask_init() {
  echo 'from flask import Flask' > src/app.py
  init_ok
  grep -qxF -- '- **Stack:** Node.js, Flask' PROJECT.md
}

@test "C1: stored Flask, Flask scan fails: rc 0, no STALE, Stack not compared, warning names Flask (also --quiet)" {
  flask_init
  grep_shim
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ -z "$(grep 'STALE\|may be outdated' stdout.log stderr.log || true)" ]
  grep -q 'Stack not compared' stderr.log
  grep -q 'could not scan for Flask' stderr.log
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not scan for Flask' stderr.log
}

@test "C2: stored Unknown (repo with no stack), a scan fails: rc 0, no STALE" {
  rm package.json
  init_ok
  grep -qxF -- '- **Stack:** Unknown' PROJECT.md
  grep_shim
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ -z "$(grep 'STALE\|may be outdated' stdout.log stderr.log || true)" ]
  grep -q 'Stack not compared' stderr.log
  grep -q 'could not scan for Flask' stderr.log
}

@test "C3: Flask-only repo (no package.json), Flask scan fails: rc 0, no STALE" {
  rm package.json
  echo 'from flask import Flask' > src/app.py
  init_ok
  grep -qxF -- '- **Stack:** Flask' PROJECT.md
  grep_shim
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ -z "$(grep 'STALE\|may be outdated' stdout.log stderr.log || true)" ]
  grep -q 'Stack not compared' stderr.log
}

@test "C4: stored Flask + Node.js, Node.js removed, Flask scan fails: rc 0, no STALE (accepted trade-off), failure visible" {
  flask_init
  rm package.json
  grep_shim
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ -z "$(grep 'STALE\|may be outdated' stdout.log stderr.log || true)" ]
  grep -q 'Stack not compared' stderr.log
  grep -q 'could not scan for Flask' stderr.log
}

@test "C5: matching stack, no scan failure: up-to-date, rc 0" {
  flask_init
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'Stack is up-to-date' <<< "$output"
}

@test "C6: stored Node.js only, Django added, no scan failure: STALE, rc 1" {
  init_ok
  echo 'from django import x' > src/d.py
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q 'Stack may be outdated' <<< "$output"
}

@test "C7: matching stack with a read-only TMPDIR gives the same verdict as C5 (no temp file in --check)" {
  flask_init
  mkdir ro-tmp
  chmod 555 ro-tmp
  if [ -w ro-tmp ]; then skip "TMPDIR is writable (running as root)"; fi
  TMPDIR="$PWD/ro-tmp" run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  grep -q 'Stack is up-to-date' <<< "$output"
}

@test "C7-UPDATE: --update with a read-only TMPDIR: same rc and outcome as origin/main (temp file is beside PROJECT.md)" {
  flask_init
  mkdir ro-tmp
  chmod 555 ro-tmp
  if [ -w ro-tmp ]; then skip "TMPDIR is writable (running as root)"; fi
  TMPDIR="$PWD/ro-tmp" run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  grep -qxF -- '- **Stack:** Node.js, Flask' PROJECT.md
  [ "$(grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md)" -eq 1 ]
  [ "$(grep -c '^<!-- AUTO-GEN:END -->$' PROJECT.md)" -eq 1 ]
}

@test "C7-INIT: --init with a read-only TMPDIR: same rc and outcome as origin/main, including a route scan" {
  echo 'from flask import Flask' > src/app.py
  echo 'app.get("/ping", h)' > src/r.js
  mkdir ro-tmp
  chmod 555 ro-tmp
  if [ -w ro-tmp ]; then skip "TMPDIR is writable (running as root)"; fi
  TMPDIR="$PWD/ro-tmp" run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  [ -f PROJECT.md ]
  grep -qxF -- '- **Stack:** Node.js, Flask' PROJECT.md
  grep -qF 'app.get("/ping"' PROJECT.md
  [ "$(grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md)" -eq 1 ]
}

@test "B-INERT-ROUTES: a route-scan error line with escape text prints inert at the FastAPI and Express sites" {
  init_ok
  local real_grep site label pattern
  real_grep=$(command -v grep)
  mkdir -p .shim-bin
  cat > .shim-bin/grep <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = "\${SHIM_PATTERN:-}" ]; then printf 'grep: ./\\\\033[2J\\033[31mX: Permission denied\n' >&2; exit 2; fi
done
exec "$real_grep" "\$@"
SH
  chmod +x .shim-bin/grep
  export PATH="$PWD/.shim-bin:$PATH"
  for site in 'Express|app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' \
              'FastAPI|@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)'; do
    label=${site%%|*}
    pattern=${site#*|}
    rm -f PROJECT.md
    SHIM_PATTERN="$pattern" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || { echo "site $label: rc=$rc" >&2; return 1; }
    grep -q "could not scan for $label routes" stderr.log || { echo "site $label: no warning" >&2; return 1; }
    # the literal backslash text survives verbatim ...
    grep -qF '\033[2J' stderr.log || { echo "site $label: literal lost" >&2; return 1; }
    # ... and the ESC bytes from the error line are stripped (the script's own colour codes remain)
    [ -z "$(grep -F "$(printf '\033[2J')" stderr.log || true)" ] || { echo "site $label: ESC[2J on stderr" >&2; return 1; }
    [ -z "$(grep -F "$(printf '\033[31m')" stderr.log || true)" ] || { echo "site $label: ESC[31m on stderr" >&2; return 1; }
  done
}

@test "B-INERT: a grep error line carrying escape text prints inert (no ESC from the path, control bytes stripped)" {
  init_ok
  local real_grep
  real_grep=$(command -v grep)
  mkdir -p .shim-bin
  cat > .shim-bin/grep <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = "from flask" ]; then printf 'grep: ./\\\\033[2J\\033[31mX: Permission denied\n' >&2; exit 2; fi
done
exec "$real_grep" "\$@"
SH
  chmod +x .shim-bin/grep
  export PATH="$PWD/.shim-bin:$PATH"
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not scan for Flask' stderr.log
  # the literal backslash text survives verbatim; the real ESC byte is stripped
  grep -qF '\033[2J' stderr.log
  [ -z "$(grep -F "$(printf '\033[2J')" stderr.log || true)" ]
  [ -z "$(grep -F "$(printf '\033[31m')" stderr.log || true)" ]
}

@test "G-STACK-SCAN-FAIL-UPDATE: --update keeps the existing Stack line, exits 0, warns unconditionally" {
  init_ok
  sed -i '/<!-- AUTO-GEN:BEGIN/,/<!-- AUTO-GEN:END -->/{s/^- \*\*Stack:\*\* .*/- **Stack:** Custom-Stack, Flask/}' PROJECT.md
  grep_shim
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -qxF -- '- **Stack:** Custom-Stack, Flask' PROJECT.md
  [ "$(grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md)" -eq 1 ]
  [ "$(grep -c '^<!-- AUTO-GEN:END -->$' PROJECT.md)" -eq 1 ]
  grep -q 'could not scan for Flask' stderr.log
  [ -z "$(grep 'could not scan for Flask' stdout.log || true)" ]
  # under --quiet the warning still reaches stderr and the line is still kept
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not scan for Flask' stderr.log
  grep -qxF -- '- **Stack:** Custom-Stack, Flask' PROJECT.md
}

@test "G-STACK-SCAN-FAIL-INIT: --init with a failed scan exits 0, writes the detected Stack and markers, warns" {
  grep_shim
  SHIM_PATTERN='from flask' bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ -f PROJECT.md ]
  grep -q '^- \*\*Stack:\*\* Node\.js' PROJECT.md
  [ -z "$(grep 'auto-detected' PROJECT.md || true)" ]
  [ "$(grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md)" -eq 1 ]
  [ "$(grep -c '^<!-- AUTO-GEN:END -->$' PROJECT.md)" -eq 1 ]
  grep -q 'could not scan for Flask' stderr.log
}

@test "E-ROUTES-FAIL: a route scan that errors warns (even under --quiet) instead of reading as no routes (Express and FastAPI)" {
  grep_shim
  local site label pattern
  for site in 'Express|app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)' \
              'FastAPI|@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)'; do
    label=${site%%|*}
    pattern=${site#*|}
    rm -f PROJECT.md
    SHIM_PATTERN="$pattern" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init >stdout.log 2>stderr.log && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || { echo "site $label: rc=$rc" >&2; return 1; }
    [ -f PROJECT.md ] || { echo "site $label: no PROJECT.md" >&2; return 1; }
    grep -q "could not scan for $label routes" stderr.log || { echo "site $label: no warning" >&2; return 1; }
    grep -q 'Permission denied' stderr.log || { echo "site $label: grep message dropped" >&2; return 1; }
    rm -f PROJECT.md
    SHIM_PATTERN="$pattern" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || { echo "site $label quiet: rc=$rc" >&2; return 1; }
    grep -q "could not scan for $label routes" stderr.log || { echo "site $label quiet: no warning" >&2; return 1; }
  done
}

@test "E-ROUTES-BIG: more route lines than a pipe buffer keep the first 20, no warning" {
  mkdir -p api
  for i in $(seq 1 3000); do printf 'app.get("/route-%s-padding-padding-padding", handler)\n' "$i"; done > api/routes.js
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  [ -z "$(grep 'could not scan' <<< "$output" || true)" ]
  [ "$(grep -c 'app.get("/route-' PROJECT.md)" -eq 20 ]
}

@test "E-NPM-INJECT: an npm script key or value cannot add a marker, heading, fence or line break" {
  printf '%s\n' '{"scripts":{"x":"a\n<!-- AUTO-GEN:END -->\n## Injected\r","y\nz":"b","t\tu\u001b":"c\td\u001be","n":42,"p":"q r s","b`c":"k","v​w‮x﻿y":"m​n‮o﻿p"}}' > package.json
  init_ok
  [ -z "$(grep '^## Injected' PROJECT.md || true)" ]
  [ "$(grep -c '^<!-- AUTO-GEN:END -->$' PROJECT.md)" -eq 1 ]
  grep -qF -- '- `npm run x` → a <!-- AUTO-GEN:END --> ## Injected' PROJECT.md
  grep -qF -- '- `npm run y z` → b' PROJECT.md
  # tab and ESC become spaces, in key and value
  grep -qF -- '- `npm run t u ` → c d e' PROJECT.md
  # a non-string value is rendered on one line
  grep -qF -- '- `npm run n` → 42' PROJECT.md
  # U+2028/U+2029 become spaces
  grep -qF -- '- `npm run p` → q r s' PROJECT.md
  # a backtick in a key cannot close the code span
  grep -qF -- "- \`npm run b'c\` → k" PROJECT.md
  [ -z "$(grep -P '\x1b' PROJECT.md || true)" ]
  # U+200B, U+202E, U+FEFF (Cf) in key and value each become a space; none remain
  grep -qF -- '- `npm run v w x y` → m n o p' PROJECT.md
  [ -z "$(grep -F -e "$(printf '\xe2\x80\x8b')" -e "$(printf '\xe2\x80\xae')" -e "$(printf '\xef\xbb\xbf')" PROJECT.md || true)" ]
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 0 ]
  [ "$(grep -c '^<!-- AUTO-GEN:END -->$' PROJECT.md)" -eq 1 ]
}

@test "E-NPM-BADJSON: an unreadable package.json warns on the scripts read" {
  echo '{' > package.json
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init >stdout.log 2>stderr.log
  [ -f PROJECT.md ]
  grep -q 'could not read package.json scripts' stderr.log
  # the warning is unconditional: --quiet does not hide it
  rm -f PROJECT.md
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init --quiet >stdout.log 2>stderr.log
  [ -f PROJECT.md ]
  grep -q 'could not read package.json scripts' stderr.log
}

@test "E-MAP-LITERAL: a dir name with a regex dot is not satisfied by another path" {
  init_ok
  grep -qF '`src/`' PROJECT.md
  mkdir -p 'sr.'
  echo 'x=1' > 'sr./a.py'
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -qF "Directory 'sr./' not in Context Map" <<< "$output"
}

@test "E-MAP-BRACKET: a dir name that is an invalid regex is found in the map" {
  mkdir -p 'a[b'
  echo 'x=1' > 'a[b/a.py'
  init_ok
  grep -qF '`a[b/`' PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  absent -qF "Directory 'a[b/' not in Context Map" <<< "$output"
}
# ─── #367: one chokepoint per defect family (I-SINK / I-READ / I-SAME) ───

GEN() { bash "$REPO_ROOT/scripts/gen-ai-context.sh" "$@"; }
FX="$BATS_TEST_DIRNAME/fixtures/gen-ai-context"
ENDLINE='<!-- AUTO-GEN:END -->'

# count lines that are exactly the marker / start with BEGIN at column 1
n_end() { grep -c '^<!-- AUTO-GEN:END -->$' PROJECT.md || true; }
n_begin() { grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md || true; }
# stderr with the script's own colour sequences removed has no ESC and no BEL
no_raw_ctl() { # FILE
  local clean
  clean=$(sed $'s/\033\\[[0-9;]*m//g' "$1")
  [[ "$clean" != *$'\033'* ]] && [[ "$clean" != *$'\a'* ]]
}
# `! grep` in the middle of a test never fails it (errexit ignores a negated command); absent() does
absent() { local rc=0; grep "$@" || rc=$?; [ "$rc" -eq 1 ]; }  # rc 2 (missing file/bad pattern) is a failure, not "absent"
skip_root() { if [ "$(id -u)" = "0" ]; then skip "running as root — chmod 000 is still readable"; fi; }

@test "X-ABS1: absent() fails on a grep error (rc 2) and passes only on no match (rc 1) (#400)" {
  local rc
  printf 'abc\n' > f
  absent -q zzz f
  rc=0; absent -q abc f || rc=$?; [ "$rc" -ne 0 ]
  rc=0; absent -q x "$BATS_TEST_TMPDIR/nonexistent" 2>/dev/null || rc=$?; [ "$rc" -ne 0 ]
  rc=0; absent -qE '(' f 2>/dev/null || rc=$?; [ "$rc" -ne 0 ]
}

@test "X-B1: dir name with LF + END marker is one Context Map row; END/BEGIN count 1" {
  mkdir -p $'d\n<!-- AUTO-GEN:END -->'
  echo 'x=1' > $'d\n<!-- AUTO-GEN:END -->/a.py'
  run GEN --init
  [ "$status" -eq 0 ]
  [ "$(n_end)" -eq 1 ]
  [ "$(n_begin)" -eq 1 ]
  [ "$(grep -c '^| d <!-- AUTO-GEN:END --> | ' PROJECT.md)" -eq 1 ]
}

@test "X-B2: ESC/BEL dir name never reaches stderr raw; --quiet is silent about it" {
  GEN --init >/dev/null 2>&1
  mkdir -p $'tt\033]0;owned\a\033[2Jx'
  echo 'x=1' > $'tt\033]0;owned\a\033[2Jx/a.py'
  GEN --check >stdout.log 2>stderr.log || true
  grep -q 'not in Context Map' stderr.log
  no_raw_ctl stderr.log
  no_raw_ctl stdout.log
  GEN --check --quiet >stdout.log 2>stderr.log || true
  absent -q 'not in Context Map' stderr.log
  no_raw_ctl stderr.log
}

@test "X-B2b: dir name with LF keeps each warning on one stderr line" {
  GEN --init >/dev/null 2>&1
  mkdir -p $'nn\nsecond line'
  echo 'x=1' > $'nn\nsecond line/a.py'
  GEN --check >stdout.log 2>stderr.log || true
  [ "$(grep -c "not in Context Map" stderr.log)" -eq 1 ]
  grep -q "^  .*Directory 'nn second line/' not in Context Map" stderr.log
}

@test "X-B3: executable bin/ name with LF + END marker: CLI Commands and Entry points stay one line each" {
  mkdir -p bin
  printf '#!/bin/sh\n' > $'bin/b\n<!-- AUTO-GEN:END -->'
  chmod +x $'bin/b\n<!-- AUTO-GEN:END -->'
  run GEN --init
  [ "$status" -eq 0 ]
  [ "$(n_end)" -eq 1 ]
  [ "$(grep -c '^- `b <!-- AUTO-GEN:END -->`$' PROJECT.md)" -eq 1 ]
  [ "$(grep -c '^- \*\*Entry points:\*\* ' PROJECT.md)" -eq 1 ]
}

@test "X-B4: cmd/, src/bin/ and */__main__.py names cannot forge a heading" {
  mkdir -p $'cmd/c\n## Forged' $'src/bin' $'p\n## F'
  echo 'package main' > $'cmd/c\n## Forged/main.go'
  echo 'fn main(){}' > $'src/bin/r\n## F.rs'
  : > $'p\n## F/__main__.py'
  run GEN --init
  [ "$status" -eq 0 ]
  absent -qE '^## (Forged|F)' PROJECT.md
  [ "$(n_end)" -eq 1 ]
}

@test "X-B6: ESC in a route content line is stripped" {
  printf '@app.get("/x\033]0;t\007")\n' > r.py
  run GEN --init
  [ "$status" -eq 0 ]
  grep -q '^r.py:1:@app.get("/x' PROJECT.md
  absent -q $'\033' PROJECT.md
  absent -q $'\a' PROJECT.md
}

@test "X-B7: package.json main / scripts.start / engines.node with LF+END+ESC stay one line" {
  local bs='\' v
  v="x\\n<!-- AUTO-GEN:END -->\\n## Forged${bs}u001b]0;t${bs}u0007"
  printf '{"main":"%s","scripts":{"start":"%s"},"engines":{"node":"%s"}}\n' "$v" "$v" "$v" > package.json
  run GEN --init
  [ "$status" -eq 0 ]
  [ "$(n_end)" -eq 1 ]
  absent -q '^## Forged' PROJECT.md
  absent -q $'\033' PROJECT.md
  absent -q $'\a' PROJECT.md
  [ "$(grep -c '^- \*\*Stack:\*\* ' PROJECT.md)" -eq 1 ]
  [ "$(grep -c '^- \*\*Entry points:\*\* ' PROJECT.md)" -eq 1 ]
}

@test "X-B8: pyproject [project.scripts] key with ESC is stripped" {
  printf '[project.scripts]\nfo\033o = "a:b"\n' > pyproject.toml
  run GEN --init
  [ "$status" -eq 0 ]
  grep -q 'pyproject.toml → fo o' PROJECT.md
  absent -q $'\033' PROJECT.md
}

@test "X-B16 G-GOLDEN: valid input is byte-identical to the origin/main goldens (init, update, check, check --quiet)" {
  if ! grep --version 2>/dev/null | head -1 | grep -q 'GNU grep'; then
    [ -z "${CI:-}" ] || { echo "CI runner has no GNU grep: the I-SAME goldens cannot run" >&2; return 1; }
    skip "goldens were generated with GNU grep"
  fi
  local work="$TEST_TMPDIR/gold" out="$TEST_TMPDIR/goldout"
  mkdir -p "$work" "$out"
  LC_ALL=C bash "$FX/make-goldens.sh" "$REPO_ROOT/scripts/gen-ai-context.sh" "$out" "$REPO_ROOT/templates" "$work"
  local f bad=0
  for f in "$FX"/golden-*; do
    cmp -s "$f" "$out/$(basename "$f")" || { echo "DIFF $(basename "$f")" >&2; diff "$f" "$out/$(basename "$f")" >&2 || true; bad=1; }
  done
  [ "$bad" -eq 0 ]
}

@test "X-B17: dir named with literal backslash text is shown literally, no ESC" {
  GEN --init >/dev/null 2>&1
  mkdir -p 'a\033[2Jb'
  echo 'x=1' > 'a\033[2Jb/a.py'
  GEN --check >stdout.log 2>stderr.log || true
  grep -qF 'a\033[2Jb/' stderr.log
  no_raw_ctl stderr.log
}

@test "X-B18: C1 and line/paragraph separators in a value become a space" {
  local v
  v=$'x\xc2\x85y\xc2\x9bz\xe2\x80\xa8p\xe2\x80\xa9q'
  mkdir -p "$v"
  echo 'x=1' > "$v/a.py"
  run GEN --init
  [ "$status" -eq 0 ]
  grep -qF '| x y z p q |' PROJECT.md
}

@test "X-B18b: bidi/zero-width/BOM/tag characters become a space" {
  local v
  v=$'a\xe2\x80\xaeb\xe2\x80\x8bc\xef\xbb\xbfd\xe2\x81\xa6e\xc2\xadf\xf3\xa0\x80\x81g\xf3\xa0\x80\xa1h'
  [ "$(source <(sed -n '/^_mb_strip()/,/^}/p;/^_utf8_clean()/,/^}/p;/^one_line()/,/^}/p' "$REPO_ROOT/scripts/gen-ai-context.sh"); one_line "$v")" = "a b c d e f g h" ]
}

@test "X-B18c: Thai names are byte-identical" {
  mkdir -p 'ไทย'
  echo 'x=1' > 'ไทย/a.py'
  run GEN --init
  [ "$status" -eq 0 ]
  grep -qF '| ไทย | `ไทย/` |' PROJECT.md
}

@test "X-B19: route content keeps TAB and a trailing CR" {
  printf '@app.get("/a\tb")\r\n' > t.py
  run GEN --init
  [ "$status" -eq 0 ]
  grep -qP '^t.py:1:@app.get\("/a\tb"\)\r$' PROJECT.md
}

@test "X-B20: --check right after --update does not report LF/ESC dirs missing" {
  mkdir -p $'e\n<!-- AUTO-GEN:END -->' $'f\033]0;x\a'
  echo 'x=1' > $'e\n<!-- AUTO-GEN:END -->/a.py'
  echo 'x=1' > $'f\033]0;x\a/a.py'
  GEN --init >/dev/null 2>&1
  run GEN --check
  [ "$status" -eq 0 ]
  absent -q 'not in Context Map' <<< "$output"
}

@test "X-B21: project dir name with LF gives one-line title text on --init" {
  local d="$TEST_TMPDIR/proj"$'\n''## Forged'
  mkdir -p "$d/.prp"
  cp -r "$REPO_ROOT/templates" "$d/.prp/templates"
  ( cd "$d" && git init -q . && GEN --init >/dev/null 2>&1 )
  absent -q '^## Forged' "$d/PROJECT.md"
  grep -q 'proj ## Forged' "$d/PROJECT.md"
}

@test "X-L3b: no echo -e, and colour variables only as log_c's first argument or in the log helpers" {
  local script="$REPO_ROOT/scripts/gen-ai-context.sh"
  absent -nE '^[^#]*echo -e' "$script"
  [ -r "$script" ]
  local stray
  stray=$(grep -nE '\$\{?(RED|GREEN|YELLOW|NC)\}?' "$script" \
    | grep -vE '^[0-9]+:\s*(log_c\(\)|log_ok\(\)|log_warn\(\)|log_warn_always\(\)|log_err\(\)|log_fatal\(\))' \
    | grep -vE 'log_c "\$(RED|GREEN|YELLOW)" ' || true)
  [ -z "$stray" ] || { echo "$stray" >&2; return 1; }
}

@test "X-B35a: route file name that is an AUTO-GEN BEGIN marker cannot reach column 1" {
  printf '@app.get("/x")\n' > $'<!-- AUTO-GEN:BEGIN x.py'
  run GEN --init
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  run GEN --check
  [ "$status" -eq 0 ]
  absent -q 'extra AUTO-GEN' <<< "$output"
  [ "$(n_begin)" -eq 1 ]
  [ "$(n_end)" -eq 1 ]
}

@test "X-B35b: directory named like an AUTO-GEN END marker cannot reach column 1" {
  mkdir -p '<!-- AUTO-GEN:END -->'
  echo 'x=1' > '<!-- AUTO-GEN:END -->/a.py'
  run GEN --init
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  run GEN --check
  [ "$status" -eq 0 ]
  [ "$(n_begin)" -eq 1 ]
  [ "$(n_end)" -eq 1 ]
}

# Every byte-level assertion below runs under LC_ALL=C and reads `od` output, never a grep
# under the caller's locale (a UTF-8 locale would make a byte-range grep vacuous).
obytes() { LC_ALL=C od -An -v -tx1 -w1 "$1" | LC_ALL=C tr -d ' '; }  # one hex byte per line

@test "X-B36: lone 8-bit C1 bytes never reach PROJECT.md or the terminal" {
  export LC_ALL=C
  mkdir -p $'c\233]52;c;x\235'
  echo 'x=1' > $'c\233]52;c;x\235/a.py'
  run GEN --init
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  GEN --check >stdout.log 2>stderr.log
  [ -s PROJECT.md ]
  [ "$(n_begin)" -eq 1 ]
  local f
  for f in PROJECT.md stdout.log stderr.log; do
    # a raw 0x9B/0x9D byte is invalid UTF-8 (strict iconv refuses it); a C1 CHARACTER is c2 80-9f
    iconv -f UTF-8 -t UTF-8 "$f" > /dev/null
    absent -qaP '\xc2[\x80-\x9f]' "$f"
  done
  [ -s PROJECT.md ] && grep -qF '`c' PROJECT.md
}

@test "X-B37: a Thai-named file is preserved byte-identically" {
  mkdir -p src
  printf '@app.get("/t")\n' > 'src/ทดสอบ.py'
  run GEN --init
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  run GEN --check
  [ "$status" -eq 0 ]
  grep -qF 'ทดสอบ.py' PROJECT.md
  [ "$(n_begin)" -eq 1 ]
}

@test "X-B38: a failing iconv stops the script with the self-test error and leaves PROJECT.md untouched" {
  GEN --init >/dev/null 2>&1
  cp PROJECT.md before.md
  mkdir -p shim
  printf '#!/bin/sh\nexit 3\n' > shim/iconv
  chmod +x shim/iconv
  echo 'x=1' > newdir.py
  PATH="$PWD/shim:$PATH" run GEN --update
  [ "$status" -eq 1 ]
  [[ "$output" == *"sanitizer self-test failed"* ]]
  cmp -s PROJECT.md before.md
}

# ─── #367: sanitising sinks (I-SAN) and the final validator (I-VAL) ───

# fc_shim NAME: a shim for the tool NAME that fails (rc 2) only when its STDIN contains FAILHERE
# (input-selected, never by call count) and otherwise passes the bytes through to the real tool.
fc_shim() {
  local real
  real=$(command -v "$1")
  mkdir -p "$BATS_TEST_TMPDIR/shim"
  cat > "$BATS_TEST_TMPDIR/shim/$1" <<SH
#!/bin/sh
t=\$(mktemp "$BATS_TEST_TMPDIR/shim/in.XXXXXX") || exit 3
cat > "\$t"
if grep -q FAILHERE "\$t"; then rm -f "\$t"; exit 2; fi
"$real" "\$@" < "\$t"; rc=\$?
rm -f "\$t"
exit \$rc
SH
  chmod +x "$BATS_TEST_TMPDIR/shim/$1"
}

# fc_new: a fresh repo with a valid PROJECT.md; prints its path
fc_new() {
  local d
  d=$(mktemp -d "$BATS_TEST_TMPDIR/fc.XXXXXX")
  ( cd "$d" && git init -q . && mkdir -p .prp src && cp -r "$REPO_ROOT/templates" .prp/templates \
      && echo 'x=1' > src/a.py && GEN --init >/dev/null 2>&1 )
  printf '%s' "$d"
}

# fc_fixture GEN: add input that only generator GEN reads, with FAILHERE in the data
fc_fixture() {
  case "$1" in
    stack)  echo '{"engines":{"node":"FAILHERE"}}' > package.json ;;
    entry)  mkdir -p cmd/FAILHERE; echo 'package main' > cmd/FAILHERE/main.go ;;
    map)    mkdir -p FAILHERE; echo 'x=1' > FAILHERE/a.py ;;
    routes) echo '@app.get("/x")' > FAILHERE.py ;;
    npm)    echo '{"scripts":{"FAILHERE":"x"}}' > package.json ;;
  esac
}

@test "X-B38b: iconv that fails at runtime on one input, per generator: rc 1, PROJECT.md byte-identical, no temp file, error names the generator" {
  export LC_ALL=C
  fc_shim iconv
  local g d name
  for g in stack:Stack entry:"Entry points" map:"Context Map" routes:Exports npm:Exports; do
    name=${g#*:}; g=${g%%:*}
    d=$(fc_new); cd "$d"
    cp PROJECT.md before.md
    fc_fixture "$g"
    PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --update
    echo "# $g: status=$status output=$output" >&2
    [ "$status" -eq 1 ]
    [[ "$output" == *"sanitizer failed while generating $name"* ]]
    cmp -s PROJECT.md before.md
    [ -z "$(ls PROJECT.md.tmp.* 2>/dev/null)" ]
  done
}

@test "X-B39: tr that fails at runtime on one input, per generator: same outcome as an iconv failure" {
  export LC_ALL=C
  fc_shim tr
  local g d name
  for g in stack:Stack entry:"Entry points" map:"Context Map" routes:Exports npm:Exports; do
    name=${g#*:}; g=${g%%:*}
    d=$(fc_new); cd "$d"
    cp PROJECT.md before.md
    fc_fixture "$g"
    PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --update
    echo "# $g: status=$status output=$output" >&2
    [ "$status" -eq 1 ]
    [[ "$output" == *"sanitizer failed while generating $name"* ]]
    cmp -s PROJECT.md before.md
    [ -z "$(ls PROJECT.md.tmp.* 2>/dev/null)" ]
  done
}

@test "X-B39b: the --check path refuses when a sink fails (no empty pattern reaches grep)" {
  export LC_ALL=C
  fc_shim iconv
  local d
  d=$(fc_new); cd "$d"
  echo '{"engines":{"node":"FAILHERE"}}' > package.json
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"sanitizer failed"* ]]
  mkdir -p FAILHERE; echo 'x=1' > FAILHERE/a.py; rm package.json
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"sanitizer failed"* ]]
}

@test "X-B40: each validator arm (a)-(e) refuses: rc 1, the check is named, PROJECT.md byte-identical, no temp file" {
  export LC_ALL=C
  local arm
  GEN --init >/dev/null 2>&1
  cp PROJECT.md before.md
  for arm in a b c d e; do
    GEN_AI_CONTEXT_TEST=1 GEN_AI_CONTEXT_TEST_CORRUPT=$arm run GEN --update
    echo "# arm $arm: status=$status output=$output" >&2
    [ "$status" -eq 1 ]
    [[ "$output" == *"failed check ($arm)"* ]]
    cmp -s PROJECT.md before.md
    [ -z "$(ls PROJECT.md.tmp.* 2>/dev/null)" ]
  done
}

@test "X-B40b: the test hook is inert without GEN_AI_CONTEXT_TEST=1, and an unknown arm does nothing" {
  export LC_ALL=C
  GEN --init >/dev/null 2>&1
  GEN_AI_CONTEXT_TEST_CORRUPT=a run GEN --update
  [ "$status" -eq 0 ]
  GEN_AI_CONTEXT_TEST=1 GEN_AI_CONTEXT_TEST_CORRUPT=zzz run GEN --update
  [ "$status" -eq 0 ]
  GEN_AI_CONTEXT_TEST=yes GEN_AI_CONTEXT_TEST_CORRUPT=a run GEN --update
  [ "$status" -eq 0 ]
}

@test "X-B41: names with 0xF5, 0xC0 and an encoded surrogate never reach PROJECT.md; strict UTF-8 passes" {
  export LC_ALL=C
  local n
  for n in $'d\365x' $'d\300x' $'d\355\240\200x'; do
    mkdir -p "$n"; echo 'x=1' > "$n/a.py"
  done
  run GEN --init
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  run GEN --check
  [ "$status" -eq 0 ]
  obytes PROJECT.md > bytes.all
  absent -qxE 'f5|c0' bytes.all
  iconv -f UTF-8 -t UTF-8 PROJECT.md > /dev/null
  [ "$(n_begin)" -eq 1 ]
}

@test "X-B42: Thai, emoji and accented Latin directory names are preserved byte-identically" {
  export LC_ALL=C
  local n
  for n in 'ไทย' $'\360\237\230\200' 'café'; do
    mkdir -p "$n"; echo 'x=1' > "$n/a.py"
  done
  run GEN --init
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  run GEN --check
  [ "$status" -eq 0 ]
  grep -qF '| ไทย | `ไทย/` |' PROJECT.md
  grep -qF '| café | `café/` |' PROJECT.md
  grep -qF "| $(printf '\360\237\230\200') |" PROJECT.md
}

@test "X-B43: a multi-block PROJECT.md updates the first block and keeps the others byte for byte" {
  export LC_ALL=C
  GEN --init >/dev/null 2>&1
  printf '\n<!-- AUTO-GEN:BEGIN second -->\nkeep me\n<!-- AUTO-GEN:END -->\ntail\n' >> PROJECT.md
  cp PROJECT.md before.md
  echo 'x=1' > newdir.py; mkdir -p extra; echo 'x=1' > extra/a.py
  run GEN --update
  [ "$status" -eq 0 ]
  [ "$(n_begin)" -eq 2 ]
  grep -qx 'keep me' PROJECT.md
  grep -qF '`extra/`' PROJECT.md
  [ "$(tail -n 5 PROJECT.md)" = "$(tail -n 5 before.md)" ]
}

@test "X-B44: ESC and Latin-1 bytes in prose outside the block behave as on origin/main (kept)" {
  export LC_ALL=C
  GEN --init >/dev/null 2>&1
  { printf 'pre \033[1m \351\n'; cat PROJECT.md; printf 'post \033[2m \351\n'; } > new.md
  mv new.md PROJECT.md
  run GEN --update
  [ "$status" -eq 0 ]
  grep -qaF -- "$(printf 'pre \033[1m \351')" PROJECT.md
  grep -qaF -- "$(printf 'post \033[2m \351')" PROJECT.md
}

@test "X-B45: SIGTERM mid-run leaves no PROJECT.md.tmp.* behind" {
  export LC_ALL=C
  local real
  real=$(command -v iconv)
  mkdir -p "$BATS_TEST_TMPDIR/shim" "$BATS_TEST_TMPDIR/started"
  cat > "$BATS_TEST_TMPDIR/shim/iconv" <<SH
#!/bin/sh
t=\$(mktemp "$BATS_TEST_TMPDIR/shim/in.XXXXXX") || exit 3
cat > "\$t"
if grep -q SLOWHERE "\$t"; then : > "$BATS_TEST_TMPDIR/started/\$\$"; sleep 2; fi
"$real" "\$@" < "\$t"; rc=\$?
rm -f "\$t"
exit \$rc
SH
  chmod +x "$BATS_TEST_TMPDIR/shim/iconv"
  GEN --init >/dev/null 2>&1
  echo '{"main":"SLOWHERE.js"}' > package.json   # entry text reaches a sink in the generator, then in the file group
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update >/dev/null 2>&1 &
  local pid=$! i=0
  while [ "$(ls "$BATS_TEST_TMPDIR/started" | wc -l)" -lt 2 ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  [ "$(ls "$BATS_TEST_TMPDIR/started" | wc -l)" -ge 2 ]
  ls PROJECT.md.tmp.* > /dev/null   # the temp file exists while the run is in flight
  kill -TERM "$pid"
  local rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 143 ]
  [ -z "$(ls PROJECT.md.tmp.* 2>/dev/null)" ]
}

# fc_clean: nothing the script created is left behind
fc_clean() {
  [ -z "$(ls PROJECT.md.tmp.* PROJECT.md.init.* 2>/dev/null)" ]
  [ -z "$(ls -d .PROJECT.md.gen.* 2>/dev/null)" ]
}

@test "X-B48: --init with a failing sink leaves no PROJECT.md, and a second --init without the fault succeeds" {
  export LC_ALL=C
  fc_shim iconv
  local d
  d=$(mktemp -d "$BATS_TEST_TMPDIR/fi.XXXXXX"); cd "$d"
  git init -q . && mkdir -p .prp src && cp -r "$REPO_ROOT/templates" .prp/templates
  echo '@app.get("/x")' > FAILHERE.py
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --init < /dev/null
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [ ! -e PROJECT.md ]
  fc_clean
  rm FAILHERE.py
  run GEN --init
  [ "$status" -eq 0 ]
  [ -s PROJECT.md ]
  [ "$(n_begin)" -eq 1 ]
  fc_clean
}

@test "X-B49: a failed stack scan keeps the stored Stack line and exits 0 (behaviour unchanged)" {
  export LC_ALL=C
  local d real
  d=$(fc_new); cd "$d"
  grep -q '^- \*\*Stack:\*\* ' PROJECT.md
  sed -i 's/^- \*\*Stack:\*\* .*/- **Stack:** Kept, Line/' PROJECT.md
  real=$(command -v grep); mkdir -p "$BATS_TEST_TMPDIR/shim"
  printf '#!/bin/sh\ncase "$*" in *"from fastapi"*) echo boom >&2; exit 2;; esac\nexec "%s" "$@"\n' "$real" > "$BATS_TEST_TMPDIR/shim/grep"
  chmod +x "$BATS_TEST_TMPDIR/shim/grep"
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  grep -qx -- '- \*\*Stack:\*\* Kept, Line' PROJECT.md
  [[ "$output" == *"kept the existing Stack line"* ]]
  fc_clean
}

@test "X-B50: a quote in engines.node does not abort the run (pure-bash trim, no xargs)" {
  export LC_ALL=C
  local d
  d=$(fc_new); cd "$d"
  printf '%s\n' '{"engines":{"node":">=18 \"x"}}' > package.json
  run GEN --update < /dev/null
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  grep -qF -- 'Node.js >=18 "x' PROJECT.md
  fc_clean
}

# ─── #412: a PROJECT.md symlink is refused by --init/--update ───

@test "X-B67: --init on a dangling PROJECT.md symlink refuses (rc 1), link and missing target untouched (#412)" {
  local d target
  d=$(mktemp -d "$BATS_TEST_TMPDIR/bi.XXXXXX"); cd "$d"
  git init -q . && mkdir -p .prp src && cp -r "$REPO_ROOT/templates" .prp/templates
  target="$d/outside-target.md"
  ln -s "$target" PROJECT.md
  run GEN --init < /dev/null
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" == *"is a symlink"* ]]
  [ -L PROJECT.md ]
  [ "$(readlink PROJECT.md)" = "$target" ]
  [ ! -e "$target" ]
  fc_clean
}

@test "X-B68: --init on a live PROJECT.md symlink refuses (rc 1), target bytes unchanged" {
  local d
  d=$(mktemp -d "$BATS_TEST_TMPDIR/bi.XXXXXX"); cd "$d"
  git init -q . && mkdir -p .prp src && cp -r "$REPO_ROOT/templates" .prp/templates
  printf '# Real\nbody\n' > real.md
  cp real.md "$BATS_TEST_TMPDIR/real-before.md"
  ln -s "$d/real.md" PROJECT.md
  run GEN --init < /dev/null
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" == *"is a symlink"* ]]
  [ -L PROJECT.md ]
  [ "$(readlink PROJECT.md)" = "$d/real.md" ]
  cmp real.md "$BATS_TEST_TMPDIR/real-before.md"
  fc_clean
}

@test "X-B69: --update on a live PROJECT.md symlink refuses (rc 1), link and target unchanged, no temps" {
  local d
  d=$(fc_new); cd "$d"
  mv PROJECT.md real.md
  cp real.md "$BATS_TEST_TMPDIR/real-before.md"
  ln -s "$d/real.md" PROJECT.md
  run GEN --update < /dev/null
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" == *"is a symlink"* ]]
  [ -L PROJECT.md ]
  [ "$(readlink PROJECT.md)" = "$d/real.md" ]
  cmp real.md "$BATS_TEST_TMPDIR/real-before.md"
  fc_clean
  run GEN --update --quiet < /dev/null
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" == *"is a symlink"* ]]
  [ -L PROJECT.md ]
  fc_clean
}

mk_markerless() { # DIR: a project whose template has no AUTO-GEN markers
  mkdir -p "$1/.prp/templates" && cd "$1" && git init -q .
  printf '# {PROJECT_NAME}\nplain body\n' > .prp/templates/PROJECT.md.tmpl
}

@test "X-B51: markerless --init template is validated: a control byte is refused, no PROJECT.md" {
  export LC_ALL=C
  local d; d=$(mktemp -d "$BATS_TEST_TMPDIR/ml.XXXXXX"); mk_markerless "$d"
  printf 'bad \001 line\n' >> .prp/templates/PROJECT.md.tmpl
  run GEN --init < /dev/null
  [ "$status" -eq 1 ]
  [ ! -e PROJECT.md ]
  [ -z "$(ls -A | grep 'PROJECT.md\.' || true)" ]
}

@test "X-B52: markerless --init template with invalid UTF-8 is refused, no PROJECT.md" {
  export LC_ALL=C
  local d; d=$(mktemp -d "$BATS_TEST_TMPDIR/ml.XXXXXX"); mk_markerless "$d"
  printf 'bad \300 byte\n' >> .prp/templates/PROJECT.md.tmpl
  run GEN --init < /dev/null
  [ "$status" -eq 1 ]
  [ ! -e PROJECT.md ]
}

@test "X-B53: a clean markerless --init template still succeeds, mode 0644" {
  export LC_ALL=C
  local d; d=$(mktemp -d "$BATS_TEST_TMPDIR/ml.XXXXXX"); mk_markerless "$d"
  umask 077
  run GEN --init < /dev/null
  [ "$status" -eq 0 ]
  grep -qF 'plain body' PROJECT.md
  [ "$(stat -c %a PROJECT.md)" = "644" ]
}

@test "X-B54: --init with markers creates PROJECT.md with mode 0644" {
  export LC_ALL=C
  local d; d=$(fc_new); cd "$d"
  [ "$(stat -c %a PROJECT.md)" = "644" ]
  fc_clean
}

@test "X-B55: --check works in a read-only project directory" {
  skip_root
  export LC_ALL=C
  local d; d=$(fc_new); cd "$d"
  chmod 555 .
  run GEN --check < /dev/null
  chmod 755 .
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  fc_clean
}

# ─── #367 part 2: hostile names reach find/basename/dirname as operands, failed manifest reads warn ───
# Expected rc values were measured against ed85121 (the origin/main before this PR); no baseline runs at test time.

# hostile_dir NAME CODE: top-level dir NAME holding a.py (CODE=1) or only readme.txt (CODE=0)
hostile_dir() {
  mkdir -- "$1"
  if [ "$2" = 1 ]; then echo 'x=1' > "./$1/a.py"; else echo 'hi' > "./$1/readme.txt"; fi
}

@test "X-B56: hostile dir names (-L, --, (, !) with NO code: no Context Map row, --check rc 0, no 'not in Context Map'" {
  # ed85121: -L row written (find scanned .), rc 1 (basename abort); -- and ( rc 1 (find error); ! row written, rc 0
  local d n
  for n in -L -- '(' '!'; do
    d=$(fc_new); cd "$d"
    hostile_dir "$n" 0
    run GEN --update
    [ "$status" -eq 0 ]
    absent -qF -- "| $n |" PROJECT.md
    run GEN --check
    echo "name=$n status=$status output=$output" >&2
    [ "$status" -eq 0 ]
    [[ "$output" != *"Directory '$n/' not in Context Map"* ]]
    [[ "$output" != *"could not scan"* ]]
  done
}

@test "X-B57: hostile dir names (-L, --, (, !) WITH code: one Context Map row, --update then --check rc 0" {
  # ed85121: -L rc 1 (basename abort at the map entry); -- and ( no row + rc 1; ! row + rc 0
  local d n
  for n in -L -- '(' '!'; do
    d=$(fc_new); cd "$d"
    hostile_dir "$n" 1
    run GEN --update
    [ "$status" -eq 0 ]
    [ "$(grep -cxF -- "| $n | \`$n/\` |" PROJECT.md)" -eq 1 ]
    run GEN --check
    echo "name=$n status=$status output=$output" >&2
    [ "$status" -eq 0 ]
  done
}

@test "X-B58: a new dir -L missing from the map: --check warns and exits 1 (same rc as a normal new dir)" {
  # ed85121: rc 1 for both
  local d
  d=$(fc_new); cd "$d"
  hostile_dir -L 1
  run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"Directory '-L/' not in Context Map"* ]]
}

@test "X-B59: a Context Map entry starting with - does not break basename in --check" {
  # ed85121: basename: missing operand, ERR trap, rc 1; now rc 0 (intended, RT1)
  local d
  d=$(fc_new); cd "$d"
  sed -i 's#^| Source code | `src/` |#| x | `-a/` |\n&#' PROJECT.md
  grep -qF -- '`-a/`' PROJECT.md
  run GEN --check
  echo "status=$status output=$output" >&2
  [[ "$output" != *"basename:"* ]]
  [ "$status" -eq 0 ]
}

@test "X-B60: a dir named -s holding __main__.py: --update rc 0 and the entry point is listed" {
  # ed85121: dirname: invalid option, rc 1
  local d
  d=$(fc_new); cd "$d"
  mkdir -- -s
  echo 'x=1' > ./-s/__main__.py
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  grep -qF -- 'python -m -s' PROJECT.md
}

# stack_pkg STACKLINE: repo with a package.json (node >=18 + react), initialised, Stack line stored
stack_pkg() {
  local d
  d=$(fc_new); cd "$d"
  echo '{"engines":{"node":">=18"},"dependencies":{"react":"1"}}' > package.json
  GEN --update >/dev/null 2>&1
  grep -qxF -- '- **Stack:** Node.js >=18, React' PROJECT.md
}

# entry_pkg: repo with a package.json (main + scripts.start/build) and a bin/ tool, initialised, sections stored
entry_pkg() {
  local d
  d=$(fc_new); cd "$d"
  echo '{"main":"dist/index.js","scripts":{"start":"node dist/index.js","build":"tsc"}}' > package.json
  mkdir -p bin; printf '#!/bin/sh\necho tool\n' > bin/tool; chmod +x bin/tool
  GEN --update >/dev/null 2>&1
  grep -qF -- '- **Entry points:** dist/index.js, npm start → node dist/index.js, bin/tool' PROJECT.md
  grep -qxF -- '## Exports' PROJECT.md
}

# sect FILE: prints the Entry points line and the Exports section (heading through the END marker)
sect() {
  sed -n '/^- \*\*Entry points:\*\* /p' "$1"
  sed -n '/^## Exports$/,/^<!-- AUTO-GEN:END -->$/p' "$1"
}

@test "X-B61: unreadable package.json: warning (also --quiet), --update keeps the stored Stack line, --check rc 1" {
  skip_root
  # ed85121: --update rewrote the line to 'Node.js' with no warning; --check rc 1, silent
  stack_pkg
  chmod 000 package.json
  run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read package.json (exit 2)"* ]]
  [[ "$output" == *"Stack compared on partial data"* ]]
  run GEN --check --quiet
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read package.json (exit 2)"* ]]
  run GEN --update
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read package.json (exit 2)"* ]]
  grep -qxF -- '- **Stack:** Node.js >=18, React' PROJECT.md
}

@test "X-B62: malformed package.json (jq exit 5): its own warning, stored Stack line kept, --check rc 1" {
  # ed85121: --update rewrote the line to 'Node.js' (jq failure read as no version); --check rc 1, silent for the Stack
  stack_pkg
  echo '{"engines":' > package.json
  run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read package.json (exit 5)"* ]]
  run GEN --update
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read package.json (exit 5)"* ]]
  grep -qxF -- '- **Stack:** Node.js >=18, React' PROJECT.md
}

@test "X-B63: grep exit 2 on package.json (framework reads): warning, stored Stack line kept, --check rc 1" {
  # ed85121: the framework greps read exit 2 as 'not React'; --update rewrote the line without React
  stack_pkg
  local real; real=$(command -v grep); mkdir -p "$BATS_TEST_TMPDIR/shim"
  cat > "$BATS_TEST_TMPDIR/shim/grep" <<SH
#!/bin/sh
for a in "\$@"; do [ "\$a" = "package.json" ] && exit 2; done
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/shim/grep"
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read package.json (grep exit 2)"* ]]
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run GEN --update
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read package.json (grep exit 2)"* ]]
  grep -qxF -- '- **Stack:** Node.js >=18, React' PROJECT.md
}


@test "X-B70 K1: unreadable package.json: --update keeps stored Entry points and Exports byte-identical, warns, rc 0" {
  skip_root
  entry_pkg
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  chmod 000 package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Entry points line unchanged"* ]]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  # mutant self-check: with the keep skipped the stored sections change, so the cmp above is real
  GEN_AI_CONTEXT_TEST=1 GEN_AI_CONTEXT_TEST_NOKEEP=1 run GEN --update
  [ "$status" -eq 0 ]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/nokeep.sect"
  if cmp -s "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/nokeep.sect"; then false; fi
}

@test "X-B71 K2: malformed package.json (jq exit 5): entry points + scripts warnings, both sections kept, rc 0" {
  entry_pkg
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read package.json entry points (jq exit 5)"* ]]
  [[ "$output" == *"could not read package.json scripts (jq exit 5)"* ]]
  [[ "$output" == *"package.json read failed — kept the existing Entry points line unchanged"* ]]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  # mutant self-check: with the keep skipped the stored sections change
  GEN_AI_CONTEXT_TEST=1 GEN_AI_CONTEXT_TEST_NOKEEP=1 run GEN --update
  [ "$status" -eq 0 ]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/nokeep.sect"
  if cmp -s "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/nokeep.sect"; then false; fi
}

@test "X-B72 K3: jq fails only on the .scripts read: Exports kept, Entry points regenerated normally" {
  entry_pkg
  echo '@app.get("/x")' > api.py
  echo 'print(1)' > server.py
  local real; real=$(command -v jq); mkdir -p "$BATS_TEST_TMPDIR/shimjq3"
  cat > "$BATS_TEST_TMPDIR/shimjq3/jq" <<SH
#!/bin/sh
for a in "\$@"; do case "\$a" in *'.scripts //'*) exit 5 ;; esac; done
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/shimjq3/jq"
  sect PROJECT.md | sed -n '/^## Exports$/,$p' > "$BATS_TEST_TMPDIR/before.exports"
  PATH="$BATS_TEST_TMPDIR/shimjq3:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read package.json scripts (jq exit 5)"* ]]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  [[ "$output" != *"Entry points line unchanged"* ]]
  sect PROJECT.md | sed -n '/^## Exports$/,$p' > "$BATS_TEST_TMPDIR/after.exports"
  cmp "$BATS_TEST_TMPDIR/before.exports" "$BATS_TEST_TMPDIR/after.exports"
  grep -qF -- 'server.py' PROJECT.md
  absent -qF -- 'api.py:1:@app.get("/x")' PROJECT.md
}

@test "X-B73 K4: jq fails only on the .main read: Entry points kept, Exports regenerated normally" {
  entry_pkg
  echo '@app.get("/x")' > api.py
  local real; real=$(command -v jq); mkdir -p "$BATS_TEST_TMPDIR/shimjq4"
  cat > "$BATS_TEST_TMPDIR/shimjq4/jq" <<SH
#!/bin/sh
for a in "\$@"; do case "\$a" in *'.main'*) exit 5 ;; esac; done
exec "$real" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/shimjq4/jq"
  PATH="$BATS_TEST_TMPDIR/shimjq4:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read package.json entry points (jq exit 5)"* ]]
  [[ "$output" == *"package.json read failed — kept the existing Entry points line unchanged"* ]]
  [[ "$output" != *"Exports section unchanged"* ]]
  grep -qxF -- '- **Entry points:** dist/index.js, npm start → node dist/index.js, bin/tool' PROJECT.md
  grep -qF -- 'api.py:1:@app.get("/x")' PROJECT.md
}

@test "X-B74 K5: failed read with stored Entry/Exports still the template placeholder: fresh output written, warns nothing stored to keep" {
  local d
  d=$(fc_new); cd "$d"
  cp "$REPO_ROOT/templates/PROJECT.md.tmpl" PROJECT.md
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — no stored Entry points line to keep"* ]]
  [[ "$output" == *"package.json read failed — no stored Exports section to keep"* ]]
  grep -qxF -- '- **Entry points:** (none detected)' PROJECT.md
  grep -qxF -- '(no exports detected — add manually)' PROJECT.md
  grep -qxF -- '## Exports' PROJECT.md
}

@test "X-B75 K6: failed read keeps a golden-shape Exports section (API Endpoints fence + CLI + npm) byte-identical" {
  entry_pkg
  echo '@app.get("/x")' > api.py
  GEN --update >/dev/null 2>&1
  grep -qxF -- '### API Endpoints' PROJECT.md
  grep -qF -- 'api.py:1:@app.get("/x")' PROJECT.md
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  grep -qxF -- '### API Endpoints' PROJECT.md
  grep -qxF -- '### CLI Commands' PROJECT.md
  grep -qxF -- '### npm Scripts' PROJECT.md
  [ "$(n_end)" -eq 1 ]
  [ "$(n_begin)" -eq 1 ]
}

@test "X-B76 K7: with no read failure --update is unchanged (no keep warnings, repeated run byte-identical)" {
  entry_pkg
  GEN --update >/dev/null 2>&1
  cp PROJECT.md "$BATS_TEST_TMPDIR/run1.md"
  run GEN --update
  [ "$status" -eq 0 ]
  [[ "$output" != *"package.json read failed"* ]]
  cmp "$BATS_TEST_TMPDIR/run1.md" PROJECT.md
}

@test "X-B77 K8: stored block without a ## Exports heading: failed read writes fresh output and warns, never aborts" {
  entry_pkg
  sed -i '/^## Exports$/d' PROJECT.md
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Entry points line unchanged"* ]]
  [[ "$output" == *"package.json read failed — no stored Exports section to keep"* ]]
  grep -qxF -- '## Exports' PROJECT.md
  grep -qF -- '### CLI Commands' PROJECT.md
  [ "$(n_end)" -eq 1 ]
}

@test "X-B78 K9: stored Exports with no blank line after ## Exports is kept byte-identical (first content line not lost)" {
  entry_pkg
  awk '{ if (skip) { skip=0; if ($0 == "") next } if ($0 == "## Exports") skip=1; print }' PROJECT.md > "$BATS_TEST_TMPDIR/p.md"
  cp "$BATS_TEST_TMPDIR/p.md" PROJECT.md
  grep -qxF -- '## Exports' PROJECT.md
  # the line directly after the heading is now real content, not a blank line
  [ -n "$(awk '/^## Exports$/{getline; print; exit}' PROJECT.md)" ]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  grep -qF -- '### CLI Commands' PROJECT.md
}

@test "X-B79 K10: stored Exports with a trailing blank line before END is kept byte-identical" {
  entry_pkg
  awk '/^<!-- AUTO-GEN:END -->$/ && !d { print ""; d = 1 } { print }' PROJECT.md > "$BATS_TEST_TMPDIR/p.md"
  cp "$BATS_TEST_TMPDIR/p.md" PROJECT.md
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  [ "$(n_end)" -eq 1 ]
}

@test "X-B80 K11: ## Exports is the last line before END: failed read writes fresh output with its blank line and warns no stored section" {
  entry_pkg
  awk 'BEGIN{skip=0} /^## Exports$/{print; skip=1; next} /^<!-- AUTO-GEN:END -->$/{skip=0} !skip{print}' PROJECT.md > "$BATS_TEST_TMPDIR/p.md"
  cp "$BATS_TEST_TMPDIR/p.md" PROJECT.md
  # the heading is directly followed by the END marker
  awk '/^## Exports$/{getline; print; exit}' PROJECT.md | grep -qxF '<!-- AUTO-GEN:END -->'
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — no stored Exports section to keep"* ]]
  [[ "$output" != *"kept the existing Exports section unchanged"* ]]
  # fresh output with the normal blank line after the heading
  [ "$(awk '/^## Exports$/{getline; print; exit}' PROJECT.md)" = "" ]
  grep -qxF -- '### CLI Commands' PROJECT.md
  [ "$(n_end)" -eq 1 ]
}

# awk shim that fails the keep pass only (matched by its unique -v keepmode=1 argument)
keep_awk_shim() { # DIR BODY-SCRIPT: writes an awk shim in DIR; other awk calls exec the real awk
  local dir=$1 body=$2 real
  real=$(command -v awk)
  mkdir -p "$dir"
  cat > "$dir/awk" <<SH
#!/bin/sh
for a in "\$@"; do [ "\$a" = "keepmode=1" ] && { $body ; }; done
exec "$real" "\$@"
SH
  chmod +x "$dir/awk"
}

@test "X-B81 K12: awk keep pass exits 2: rc 1, PROJECT.md byte-identical, no kept warning (I-ONE-READ)" {
  entry_pkg
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  # the shim models an awk that died after writing its outputs (e.g. a close() failure): masking
  # the exit status with "|| true" would then let the run continue as if the keep had succeeded
  keep_awk_shim "$BATS_TEST_TMPDIR/shimawk12" 'printf "%s\n" "dist/index.js, npm start → node dist/index.js, bin/tool" > "$KD/keep.entry"; printf "%s\n" "### CLI Commands" "" "- \`tool\`" > "$KD/keep.exports"; printf "%s %s\n" K K > "$KD/keep.meta"; exit 2'
  echo '{"engines":' > package.json
  PATH="$BATS_TEST_TMPDIR/shimawk12:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" != *"kept the existing Entry points"* ]]
  [[ "$output" != *"kept the existing Exports"* ]]
  cmp "$BATS_TEST_TMPDIR/before.md" PROJECT.md
}

@test "X-B82 K13: awk keep pass exits 0 writing nothing: meta read fails, rc 1, PROJECT.md byte-identical" {
  entry_pkg
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  keep_awk_shim "$BATS_TEST_TMPDIR/shimawk13" 'exit 0'
  echo '{"engines":' > package.json
  PATH="$BATS_TEST_TMPDIR/shimawk13:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" != *"kept the existing Entry points"* ]]
  [[ "$output" != *"kept the existing Exports"* ]]
  cmp "$BATS_TEST_TMPDIR/before.md" PROJECT.md
}

@test "X-B83 K14: awk keep pass writes a bad keep.meta token: keep: bad meta, rc 1, PROJECT.md byte-identical" {
  entry_pkg
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  keep_awk_shim "$BATS_TEST_TMPDIR/shimawk14" 'printf "X K\n" > "$KD/keep.meta"; exit 0'
  echo '{"engines":' > package.json
  PATH="$BATS_TEST_TMPDIR/shimawk14:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" == *"keep: bad meta"* ]]
  cmp "$BATS_TEST_TMPDIR/before.md" PROJECT.md
}

@test "X-B86 K14b: one-token keep.meta KK is rejected token-wise (keep: bad meta), rc 1, PROJECT.md byte-identical" {
  entry_pkg
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  keep_awk_shim "$BATS_TEST_TMPDIR/shimawk86" 'printf "KK\n" > "$KD/keep.meta"; exit 0'
  echo '{"engines":' > package.json
  PATH="$BATS_TEST_TMPDIR/shimawk86:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 1 ]
  [[ "$output" == *"keep: bad meta"* ]]
  cmp "$BATS_TEST_TMPDIR/before.md" PROJECT.md
}

@test "X-B87 K9b: an Entry-prefixed line inside Exports stays in the kept Exports section (never stolen as the Entry keep)" {
  entry_pkg
  # remove the stored Entry line, then put an Entry-prefixed line inside the Exports section
  awk 'index($0, "- **Entry points:** ") == 1 { next } { print }' PROJECT.md > "$BATS_TEST_TMPDIR/p.md"
  cp "$BATS_TEST_TMPDIR/p.md" PROJECT.md
  awk 'BEGIN{done=0} /^### CLI Commands$/ && !done { print; print ""; print "- **Entry points:** INJECTED-IN-EXPORTS"; done=1; next } { print }' PROJECT.md > "$BATS_TEST_TMPDIR/p2.md"
  cp "$BATS_TEST_TMPDIR/p2.md" PROJECT.md
  grep -qF -- '- **Entry points:** INJECTED-IN-EXPORTS' PROJECT.md
  sect PROJECT.md | sed -n '/^## Exports$/,$p' > "$BATS_TEST_TMPDIR/before.exports"
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"no stored Entry points line to keep"* ]]
  [[ "$output" == *"kept the existing Exports section unchanged"* ]]
  sect PROJECT.md | sed -n '/^## Exports$/,$p' > "$BATS_TEST_TMPDIR/after.exports"
  cmp "$BATS_TEST_TMPDIR/before.exports" "$BATS_TEST_TMPDIR/after.exports"
  # the Entry keep was N: the Entry line is fresh output (bin/tool); the Exports line stays in Exports
  grep -qxF -- '- **Entry points:** bin/tool' PROJECT.md
}

@test "X-B84 K15: --init with a failed package.json read: template placeholders become P, fresh output written, warns no stored" {
  local d
  d=$(mktemp -d "$BATS_TEST_TMPDIR/init.XXXXXX"); cd "$d"
  git init -q .; mkdir -p .prp; cp -r "$REPO_ROOT/templates" .prp/templates
  echo '{"engines":' > package.json
  run GEN --init
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — no stored Entry points line to keep"* ]]
  [[ "$output" == *"package.json read failed — no stored Exports section to keep"* ]]
  [[ "$output" != *"kept the existing"* ]]
  grep -qxF -- '- **Entry points:** (none detected)' PROJECT.md
  grep -qxF -- '(no exports detected — add manually)' PROJECT.md
}

@test "X-B85 K16: duplicate ## Exports heading in a hand-edited block: the first heading anchors, the rest is content, kept byte-identical" {
  entry_pkg
  awk '/^<!-- AUTO-GEN:END -->$/ && !d { print "## Exports"; d = 1 } { print }' PROJECT.md > "$BATS_TEST_TMPDIR/p.md"
  cp "$BATS_TEST_TMPDIR/p.md" PROJECT.md
  [ "$(grep -cxF -- '## Exports' PROJECT.md)" -ge 2 ]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  echo '{"engines":' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  [ "$(n_end)" -eq 1 ]
}

@test "X-B88 K18: an Entry/Exports-only keep reads the stored block once (no sed -n begin,end p on PROJECT.md); sections kept byte-identical" {
  entry_pkg
  local begin end
  begin=$(grep -n '^<!-- AUTO-GEN:BEGIN' PROJECT.md | cut -d: -f1)
  end=$(grep -n '^<!-- AUTO-GEN:END -->$' PROJECT.md | cut -d: -f1)
  [ -n "$begin" ] && [ -n "$end" ] && [ "$begin" -lt "$end" ]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/before.sect"
  # jq shim: only the .main (Entry) and .scripts // (Exports) reads fail; the Stack reads stay fine
  local realjq; realjq=$(command -v jq); mkdir -p "$BATS_TEST_TMPDIR/shimjq18"
  cat > "$BATS_TEST_TMPDIR/shimjq18/jq" <<SH
#!/bin/sh
for a in "\$@"; do case "\$a" in *'.main'*|*'.scripts //'*) exit 5 ;; esac; done
exec "$realjq" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/shimjq18/jq"
  # sed shim: log every sed invocation that names PROJECT.md itself (not the .tmp. file the validator reads)
  local realsed; realsed=$(command -v sed); mkdir -p "$BATS_TEST_TMPDIR/shimsed18"
  cat > "$BATS_TEST_TMPDIR/shimsed18/sed" <<SH
#!/bin/sh
for a in "\$@"; do case "\$a" in */PROJECT.md|PROJECT.md) echo "sed \$*" >> "$BATS_TEST_TMPDIR/shimsed18/log"; break ;; esac; done
exec "$realsed" "\$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/shimsed18/sed"
  PATH="$BATS_TEST_TMPDIR/shimsed18:$BATS_TEST_TMPDIR/shimjq18:$PATH" run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"package.json read failed — kept the existing Entry points line unchanged"* ]]
  [[ "$output" == *"package.json read failed — kept the existing Exports section unchanged"* ]]
  sect PROJECT.md > "$BATS_TEST_TMPDIR/after.sect"
  cmp "$BATS_TEST_TMPDIR/before.sect" "$BATS_TEST_TMPDIR/after.sect"
  # the sed shim saw the before/after reads (log non-empty) but never the stored block's begin..end range
  [ -s "$BATS_TEST_TMPDIR/shimsed18/log" ]
  if ! absent -qF -- "${begin},${end}p" "$BATS_TEST_TMPDIR/shimsed18/log"; then
    echo "the keep path read the stored block with sed (${begin},${end}p), or grep failed" >&2
    cat "$BATS_TEST_TMPDIR/shimsed18/log" >&2
    return 1
  fi
}

@test "X-B64: unreadable go.mod fails closed with a named warning: rc 1, PROJECT.md unchanged" {
  skip_root
  # ed85121: rc 1 for --update and --check (ERR trap), no warning naming go.mod
  local d
  d=$(fc_new); cd "$d"
  printf 'module m\n\ngo 1.22\n' > go.mod
  GEN --update >/dev/null 2>&1
  grep -qxF -- '- **Stack:** Go 1.22' PROJECT.md
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  chmod 000 go.mod
  run GEN --update
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read go.mod (exit 2)"* ]]
  cmp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  run GEN --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read go.mod (exit 2)"* ]]
}

@test "X-B65: unreadable pyproject.toml fails closed with a named warning: --update rc 1, PROJECT.md unchanged" {
  skip_root
  # ed85121: --update rc 1 (ERR trap), no warning naming pyproject.toml
  local d
  d=$(fc_new); cd "$d"
  printf '[project.scripts]\ncli = "m:main"\n' > pyproject.toml
  GEN --update >/dev/null 2>&1
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  chmod 000 pyproject.toml
  run GEN --update
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read pyproject.toml (exit 2)"* ]]
  cmp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
}

# x_l6_lint FILE (#419 part 1, v4): fail closed, no tokenizer. On every non-comment logical line
# (backslash continuations joined; a full-line comment never continues), at every command word
# find|basename|dirname|cat|head|tail|ls (word bounds: preceded by line start or a char outside
# [A-Za-z0-9_-], followed by line end or a char outside [A-Za-z0-9_-]), let REST be the rest of
# the line. If REST contains a `$`, REST must match
#   ^([ \t]+-[A-Za-z0-9-]+([ \t]+[0-9]+)?)*[ \t]+--([ \t]|$)
# i.e. only option tokens (each optionally followed by a bare number) before its ` -- `;
# otherwise the line is a hit: printed as "<lineno>: <trimmed logical line>" (first physical line
# of the logical line), rc 1. There is no segment splitting, no quote tracking and no owned-name
# exemption: a quote, redirection, substitution, separator or the `)` of `<(…)` between the word
# and its ` -- ` is a hit. The allow-list compares the WHOLE trimmed logical line (never a
# substring); each entry is preceded by a `# reason:` line by convention.
# Exit contract (v4, non-colliding): rc 0 (clean) only when awk exited 0, its last stdout line is
# the completion marker `__X_L6_END__ <n>`, and there is no hit line; rc 1 (flagged) only when awk
# exited 42, the marker is present, and at least one hit line `^[0-9]+: ` is present; every other
# outcome (any other awk status, a missing marker, rc 42 without a hit line, a hit line with rc 0)
# returns 2 with a message on stderr — never reported as clean.
x_l6_lint() {
  [ "$#" -eq 1 ] || { echo "x_l6_lint: expected 1 path, got $#" >&2; return 2; }
  [ -n "$1" ] && [ -f "$1" ] && [ -r "$1" ] || { echo "x_l6_lint: cannot read ${1:-<empty>}" >&2; return 2; }
  local allow rc out last body marker h hs
  rc=0
  read -r -d '' allow <<'EOF' || rc=$?
# reason: loop variable initialized from $PWD (absolute), walked up by dirname; $PROJECT_DIR is derived from it
dir=$(dirname "$dir")
# reason: $PROJECT_DIR is the absolute project path (from $PWD, not symlink-resolved)
PROJECT_NAME=$(basename "$PROJECT_DIR")
# reason: the $ before -- is arithmetic
tail_out=$(tail -n +"$((b + 1))" -- "$file") || return 3
# reason: ./ prefix cannot start with -; must be updated when the find line at script :481 changes
if ! dir_scan=$(find "./$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.java" -o -name "*.yaml" -o -name "*.yml" -o -name "*.sh" \) -print -quit \)); then
# reason: ./ prefix cannot start with -; must be updated when the find line at script :991 changes
if ! dir_scan=$(find "./$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.sh" -o -name "*.yaml" \) -print -quit \)); then
EOF
  [ "$rc" -eq 1 ] && [ -n "$allow" ] || { echo "x_l6_lint: allow-list read failed (rc=$rc)" >&2; return 2; }
  out=$(X_L6_ALLOW="$allow" awk '
function check(line, start) {
  t = line
  sub(/^[ \t]+/, "", t)
  sub(/[ \t]+$/, "", t)
  if (t == "" || t ~ /^#/ || (t in allowed)) return
  pos = 1
  while (pos <= length(line)) {
    seg = substr(line, pos)
    if (!match(seg, /(find|basename|dirname|cat|head|tail|ls)/)) break
    w = pos + RSTART - 1
    e = w + RLENGTH - 1
    before = (w > 1) ? substr(line, w - 1, 1) : ""
    after = substr(line, e + 1, 1)
    if ((before == "" || before !~ /[A-Za-z0-9_-]/) && (after == "" || after !~ /[A-Za-z0-9_-]/)) {
      tail = substr(line, e + 1)
      if (tail ~ /\$/ && tail !~ /^([ \t]+-[A-Za-z0-9-]+([ \t]+[0-9]+)?)*[ \t]+--([ \t]|$)/) { print start ": " t; any = 1; break }
    }
    pos = e + 1
  }
}
BEGIN {
  n = split(ENVIRON["X_L6_ALLOW"], al, "\n")
  for (i = 1; i <= n; i++) if (al[i] != "" && substr(al[i], 1, 1) != "#") allowed[al[i]] = 1
  buf = ""; start = 0; any = 0
}
{
  sub(/\r$/, "")
  if (buf == "") {
    if ($0 ~ /^[ \t]*#/) next
    start = NR
  }
  if ($0 ~ /\\$/) { buf = buf substr($0, 1, length($0) - 1); next }
  line = buf $0
  buf = ""
  check(line, start)
}
END {
  if (buf != "") check(buf, start)
  print "__X_L6_END__ " NR
  exit any ? 42 : 0
}
' < "$1")
  rc=$?
  last=${out##*$'\n'}
  marker=0
  [[ $last =~ ^__X_L6_END__\ [0-9]+$ ]] && marker=1
  body=${out%"$last"}
  h=0
  if grep -qE '^[0-9]+: ' <<<"$body"; then
    h=1
  else
    hs=$?
    [ "$hs" -eq 1 ] || { echo "x_l6_lint: hit detection failed (grep exit $hs) on $1" >&2; return 2; }
  fi
  if [ "$rc" -eq 0 ] && [ "$marker" -eq 1 ] && [ "$h" -eq 0 ]; then return 0; fi
  if [ "$rc" -eq 42 ] && [ "$marker" -eq 1 ] && [ "$h" -eq 1 ]; then printf '%s' "$body"; return 1; fi
  echo "x_l6_lint: awk failed or incomplete (exit $rc, marker=$marker, hits=$h) on $1" >&2
  return 2
}

@test "X-B66: valid package.json whose engines is not an object is readable: no warning, --update converges, --check rc 0" {
  # ed85121: --update wrote the Stack line with no version and --check rc 0 afterwards; a read failure must not flip this (#418 R1, I-VERDICT)
  local d
  d=$(fc_new); cd "$d"
  echo '{"engines":"node 18","dependencies":{"react":"1"}}' > package.json
  run GEN --update
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" != *"could not read package.json"* ]]
  grep -qE -- '^- \*\*Stack:\*\* Node\.js,? ?React' PROJECT.md
  run GEN --check
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
}

@test "X-L6: no bare variable operand reaches find/basename/dirname/cat/head/tail/ls (I-OPERAND), with negative self-tests" {
  local script="$REPO_ROOT/scripts/gen-ai-context.sh" copy="$BATS_TEST_TMPDIR/mutant.sh" d="$BATS_TEST_TMPDIR/l6" i=0 rc=0 out="" err="" shim="$BATS_TEST_TMPDIR/awkshim"
  mkdir -p "$d"
  rc=0; out=$(x_l6_lint "$script") || rc=$?
  [ "$rc" -eq 0 ] && [ -z "$out" ] || { echo "live script flagged (rc=$rc, out=$out)" >&2; return 1; }
  # self-test: every finding probe, red-team probe and allow-list tamper probe must be flagged with rc 1 (fail closed).
  # (a negated command never fails a bats test, so each self-test fails explicitly)
  while IFS= read -r probe; do
    i=$((i + 1))
    printf '%s\n' "$probe" > "$d/bad$i"
    rc=0
    out=$(x_l6_lint "$d/bad$i") || rc=$?
    [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "not flagged at line 1 (rc=$rc, out=$out): $probe" >&2; return 1; }
  done <<'EOF'
cat <in "$f"
cat >out "$f"
head -n 1 <in "$f"
find . -name x >out "$d"
cat <(echo x) "$f"
x=$(cat <(echo a) "$f")
cat "${PROJECT_DIR}x"
tail -n +$((b + 1)) "$e"
cat 2>err "$f"
cat -- "$a" | head "$b"
cat "x|$f"
cat " -- " "$f"
cat <(grep -- y z) "$f"
/bin/cat "$f"
dir=$(dirname "$dir")x
dir=$(dirname "$dir"); cat "$f"
EOF
  # a backslash-continued logical line (operand on the next physical line) is joined and still flagged
  printf 'cat \\\n  "$f"\n' > "$d/cont"
  rc=0; out=$(x_l6_lint "$d/cont") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:\ *'"$f"'* ]] || { echo "continued line not flagged at line 1 (rc=$rc): $out" >&2; return 1; }
  # a full-line comment ending in \ does not continue in bash: the next line must still be flagged
  printf '# note \\\ncat "$f"\n' > "$d/comment-cont"
  rc=0; out=$(x_l6_lint "$d/comment-cont") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 2:* ]] || { echo "comment continuation not flagged at line 2 (rc=$rc): $out" >&2; return 1; }
  # a trailing continuation at EOF is still checked (pending buffer flushed)
  printf 'cat "$f" \\\n' > "$d/eof-cont"
  rc=0; out=$(x_l6_lint "$d/eof-cont") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "EOF continuation not flagged at line 1 (rc=$rc): $out" >&2; return 1; }
  # CRLF line endings do not hide a continuation join
  printf 'cat \\\r\n  "$f"\r\n' > "$d/crlf-cont"
  rc=0; out=$(x_l6_lint "$d/crlf-cont") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "CRLF continuation not flagged at line 1 (rc=$rc): $out" >&2; return 1; }
  # unreadable input is never "clean": a directory or missing path returns 2
  rc=0; err=$(x_l6_lint "$d" 2>&1 >/dev/null) || rc=$?
  [ "$rc" -eq 2 ] && [[ "$err" == x_l6_lint:* ]] || { echo "directory input not rc 2 with stderr (rc=$rc, err=$err)" >&2; return 1; }
  rc=0; err=$(x_l6_lint "$d/nope" 2>&1 >/dev/null) || rc=$?
  [ "$rc" -eq 2 ] && [[ "$err" == x_l6_lint:* ]] || { echo "missing input not rc 2 with stderr (rc=$rc, err=$err)" >&2; return 1; }
  # exactly one path (I-ARGC, #426): extra paths are not silently ignored, and no path is rc 2
  rc=0; err=$(x_l6_lint "$d/cont" "$d/bad1" 2>&1 >/dev/null) || rc=$?
  [ "$rc" -eq 2 ] && [[ "$err" == x_l6_lint:* ]] || { echo "two paths not rc 2 with stderr (rc=$rc, err=$err)" >&2; return 1; }
  rc=0; err=$(x_l6_lint 2>&1 >/dev/null) || rc=$?
  [ "$rc" -eq 2 ] && [[ "$err" == x_l6_lint:* ]] || { echo "no path not rc 2 with stderr (rc=$rc, err=$err)" >&2; return 1; }
  # engine-failure and incomplete-verdict shims: every outcome without positive evidence is rc 2.
  # Contract: clean needs awk exit 0 + marker + no hit line; a hit needs exit 42 + marker + hit line.
  shim_rc2() { # NAME BODY-LINE [BODY-LINE...]: the shim prints these lines, then exits with $1
    local want="$1"; shift
    printf '%s\n' '#!/bin/sh' "$@" > "$shim/awk"; chmod +x "$shim/awk"
    rc=0; err=$(PATH="$shim:$PATH" x_l6_lint "$d/ok1" 2>&1 >/dev/null) || rc=$?
    [ "$rc" -eq 2 ] && [[ "$err" == x_l6_lint:* ]] || { echo "shim $want not rc 2 with stderr (rc=$rc, err=$err)" >&2; return 1; }
  }
  mkdir -p "$shim"
  printf 'cat -- "$f"\n' > "$d/ok1"
  shim_rc2 'exit 1 (no output)' 'exit 1' || return 1
  shim_rc2 'exit 2 (no output)' 'exit 2' || return 1
  shim_rc2 'exit 0 no marker' 'exit 0' || return 1
  shim_rc2 '42 marker no hit line' 'printf "%s\n" "__X_L6_END__ 1"' 'exit 42' || return 1
  shim_rc2 'hit line exit 0' 'printf "%s\n" "1: x" "__X_L6_END__ 1"' 'exit 0' || return 1
  shim_rc2 'hit line no marker exit 42' 'printf "%s\n" "1: x"' 'exit 42' || return 1
  shim_rc2 'two hit lines no marker exit 42' 'printf "%s\n" "1: x" "2: y"' 'exit 42' || return 1
  shim_rc2 'hit line no marker exit 1' 'printf "%s\n" "1: x"' 'exit 1' || return 1
  shim_rc2 'hit line marker exit 1' 'printf "%s\n" "1: x" "__X_L6_END__ 1"' 'exit 1' || return 1
  shim_rc2 'hit line marker exit 2' 'printf "%s\n" "1: x" "__X_L6_END__ 1"' 'exit 2' || return 1
  # sanity: a complete hit verdict from the shim itself is accepted (rc 1 + hit line)
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "1: x" "__X_L6_END__ 1"' 'exit 42' > "$shim/awk"; chmod +x "$shim/awk"
  rc=0; out=$(PATH="$shim:$PATH" x_l6_lint "$d/ok1") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "shim complete hit verdict not rc 1 (rc=$rc, out=$out)" >&2; return 1; }
  # an empty file under the real awk is clean: marker __X_L6_END__ 0 and rc 0
  : > "$d/empty"
  rc=0; x_l6_lint "$d/empty" > /dev/null || rc=$?
  [ "$rc" -eq 0 ] || { echo "empty file not rc 0 (rc=$rc)" >&2; return 1; }
  # a hit on the last line without a trailing newline is still reported at line 1
  printf 'cat "$f"' > "$d/nonl"
  rc=0; out=$(x_l6_lint "$d/nonl") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "no-trailing-newline hit not flagged at line 1 (rc=$rc, out=$out)" >&2; return 1; }
  # a script line whose text is the marker does not forge a clean verdict
  printf 'echo "__X_L6_END__ 7"\n' > "$d/marker-clean"
  rc=0; out=$(x_l6_lint "$d/marker-clean") || rc=$?
  [ "$rc" -eq 0 ] && [ -z "$out" ] || { echo "marker-text clean file not rc 0 clean (rc=$rc, out=$out)" >&2; return 1; }
  printf 'echo "__X_L6_END__ 7"\ncat "$f"\n' > "$d/marker-hit"
  rc=0; out=$(x_l6_lint "$d/marker-hit") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 2:* ]] || { echo "marker-text + hit not flagged at line 2 (rc=$rc, out=$out)" >&2; return 1; }
  # a bare "-" path is a real file here: the helper opens it rather than treating it as stdin
  printf 'cat "$f"\n' > "$d/-"
  rc=0; out=$(cd "$d" && x_l6_lint -) || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "dash path not flagged (rc=$rc, out=$out)" >&2; return 1; }
  # the script copy with one bare operand re-inserted is flagged
  cp "$script" "$copy"
  printf 'x=$(find "$dir" -maxdepth 2)\n' >> "$copy"
  rc=0; out=$(x_l6_lint "$copy") || rc=$?
  [ "$rc" -eq 1 ] && grep -qE "^$(wc -l < "$copy"): " <<<"$out" || { echo "mutant copy not flagged at its last line (rc=$rc): $out" >&2; return 1; }
  # legal shapes stay legal
  while IFS= read -r ok; do
    i=$((i + 1))
    printf '%s\n' "$ok" > "$d/ok$i"
    rc=0; out=$(x_l6_lint "$d/ok$i") || rc=$?
    [ "$rc" -eq 0 ] && [ -z "$out" ] || { echo "legal shape flagged (rc=$rc, out=$out): $ok" >&2; return 1; }
  done <<'EOF'
cat -- "$f"
x=$(basename -- "$e")
head -n 1 -- "$f"
# cat "$f"
ls -d -- "$@"
EOF
}

# _first_dir fails closed (I-FD, #426). fd_shim_ls MODE: a PATH shim for ls in $BATS_TEST_TMPDIR/shimls;
# only `ls` calls with -d among their args are faked (every other ls call execs the real one).
# MODE eio: print an EIO message for each operand and exit 2; MODE empty: print nothing and exit 0;
# MODE partial: print the first operand on stdout and exit 2 (a later operand failed).
fd_shim_ls() {
  local realls; realls=$(command -v ls); mkdir -p "$BATS_TEST_TMPDIR/shimls"
  case "$1" in
    partial) printf '%s\n' '#!/bin/sh' \
      'for a in "$@"; do [ "$a" = -d ] && { for o in "$@"; do case "$o" in -*) ;; *) echo "$o"; exit 2 ;; esac; done; exit 2; }; done' \
      "exec \"$realls\" \"\$@\"" > "$BATS_TEST_TMPDIR/shimls/ls" ;;
    eio) printf '%s\n' '#!/bin/sh' \
      'for a in "$@"; do [ "$a" = -d ] && { for o in "$@"; do case "$o" in -*) ;; *) echo "ls: cannot access '"'"'$o'"'"': Input/output error" >&2 ;; esac; done; exit 2; }; done' \
      "exec \"$realls\" \"\$@\"" > "$BATS_TEST_TMPDIR/shimls/ls" ;;
    empty) printf '%s\n' '#!/bin/sh' \
      'for a in "$@"; do [ "$a" = -d ] && exit 0; done' \
      "exec \"$realls\" \"\$@\"" > "$BATS_TEST_TMPDIR/shimls/ls" ;;
  esac
  chmod +x "$BATS_TEST_TMPDIR/shimls/ls"
}

# fd_load: define _first_dir from the live script (and a log_warn stub printing W:<msg> on stderr) in this shell.
fd_load() {
  local src; src=$(sed -n '/^_first_dir() {/,/^}/p' "$REPO_ROOT/scripts/gen-ai-context.sh")
  [ -n "$src" ] || { echo "_first_dir not found in the script" >&2; return 1; }
  eval "$src"
  log_warn() { echo "W:$1" >&2; }
}

@test "X-FD1: ls fails on an existing Context Map candidate under --init: exit non-zero, no PROJECT.md, named warning (#426)" {
  mkdir -p src/routes; echo 'x=1' > src/routes/a.py
  fd_shim_ls eio
  run env PATH="$BATS_TEST_TMPDIR/shimls:$PATH" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  echo "status=$status output=$output" >&2
  [ "$status" -ne 0 ]
  [ ! -e PROJECT.md ]
  [[ "$output" == *"could not list src/routes"* ]]
  [[ "$output" == *"PROJECT.md not changed"* ]]
}

@test "X-FD2: ls fails on an existing Context Map candidate under --update: exit non-zero, PROJECT.md byte-identical (#426)" {
  mkdir -p src/routes; echo 'x=1' > src/routes/a.py
  run GEN --init
  [ "$status" -eq 0 ]
  cp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  echo 'y=2' > src/b.py
  fd_shim_ls eio
  run env PATH="$BATS_TEST_TMPDIR/shimls:$PATH" bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  echo "status=$status output=$output" >&2
  [ "$status" -ne 0 ]
  cmp PROJECT.md "$BATS_TEST_TMPDIR/before.md"
  [[ "$output" == *"could not list src/routes"* ]]
}

@test "X-FD3: _first_dir with no existing candidate returns non-zero and prints nothing (#426)" {
  fd_load
  mkdir -p "$BATS_TEST_TMPDIR/fd3"; cd "$BATS_TEST_TMPDIR/fd3"
  local rc=0 out
  out=$(_first_dir nope1 nope2 2>/dev/null) || rc=$?
  [ "$rc" -ne 0 ] || { echo "rc 0 with no candidate (out=$out)" >&2; return 1; }
  [ -z "$out" ] || { echo "stdout not empty: $out" >&2; return 1; }
}

@test "X-FD4: _first_dir when ls exits 0 with empty output returns non-zero, prints nothing, warns (#426)" {
  fd_load
  mkdir -p "$BATS_TEST_TMPDIR/fd4/a"; cd "$BATS_TEST_TMPDIR/fd4"
  fd_shim_ls empty
  local rc=0 out err
  out=$(PATH="$BATS_TEST_TMPDIR/shimls:$PATH" _first_dir a 2>"$BATS_TEST_TMPDIR/fd4.err") || rc=$?
  err=$(cat "$BATS_TEST_TMPDIR/fd4.err")
  [ "$rc" -ne 0 ] || { echo "rc 0 on empty ls output (out=$out)" >&2; return 1; }
  [ -z "$out" ] || { echo "stdout not empty: $out" >&2; return 1; }
  [ "$err" = "W:could not list a (exit 0 from ls -d)" ] || { echo "unexpected stderr: $err" >&2; return 1; }
}

@test "X-FD6: _first_dir when ls prints a path but exits 2 returns 2, prints nothing, warns (#426)" {
  fd_load
  mkdir -p "$BATS_TEST_TMPDIR/fd6/a" "$BATS_TEST_TMPDIR/fd6/b"; cd "$BATS_TEST_TMPDIR/fd6"
  fd_shim_ls partial
  local rc=0 out err
  out=$(PATH="$BATS_TEST_TMPDIR/shimls:$PATH" _first_dir a b 2>"$BATS_TEST_TMPDIR/fd6.err") || rc=$?
  err=$(cat "$BATS_TEST_TMPDIR/fd6.err")
  [ "$rc" -eq 2 ] || { echo "rc $rc on partial ls output (out=$out)" >&2; return 1; }
  [ -z "$out" ] || { echo "stdout not empty: $out" >&2; return 1; }
  [ "$err" = "W:could not list a b (exit 2 from ls -d)" ] || { echo "unexpected stderr: $err" >&2; return 1; }
}

@test "X-FD5: a Context Map candidate that is a plain file or dangling symlink is skipped; the next directory is listed (#426)" {
  echo x > routes
  ln -s missing-target src/routes
  mkdir -p src/api; echo 'x=1' > src/api/a.py
  run GEN --init
  echo "status=$status output=$output" >&2
  [ "$status" -eq 0 ]
  grep -qF -- '| API/endpoints | `src/api/` |' PROJECT.md
}

@test "X-L5: no other GEN_AI_CONTEXT_TEST variable is read by the script" {
  local script="$REPO_ROOT/scripts/gen-ai-context.sh" names
  names=$(grep -o 'GEN_AI_CONTEXT_TEST[A-Z_]*' "$script" | sort -u | tr '\n' ' ')
  [ "$names" = "GEN_AI_CONTEXT_TEST GEN_AI_CONTEXT_TEST_CORRUPT GEN_AI_CONTEXT_TEST_NOKEEP " ]
}

@test "X-L4: no bash-4-only syntax in the script" {
  local script="$REPO_ROOT/scripts/gen-ai-context.sh"
  absent -nE '^[^#]*(declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|\|&|;;&|local -[[:space:]]|coproc)' "$script"
}

# x_l7_lint FILE [ALLOW]: every logical line with a command substitution must be one statement-initial
# NAME=$( (after optional NAME=VALUE; prefixes, no &&, optionally || handler) or an exact allow-listed
# line (#415, I-SUB: the ERR trap is live there, or the site handles its own status). rc 0 clean,
# 1 hits ("N: line" on stdout), 2 cannot lint. ALLOW replaces the built-in allow-list (tamper test).
x_l7_lint() {
  [ -n "$1" ] && [ -f "$1" ] && [ -r "$1" ] || { echo "x_l7_lint: cannot read ${1:-<empty>}" >&2; return 2; }
  local allow rc out last body
  if [ "$#" -ge 2 ]; then allow=$2; else
  rc=0
  read -r -d '' allow <<'EOF' || rc=$?
# reason: the sink helper; its own || _sink_fatal handles the status
_tc() { _TC=$(term_clean "$1") || _sink_fatal; }
# reason: NAME=$( statement whose && is inside the awk program text (continuation joined)
pyproject_scripts=$(awk '/^\[project\.scripts\]/{found=1; next} found && /^\[/{exit} found && /=/ { k=$0; sub(/=.*/, "", k); gsub(/[ \t]/, "", k); print k; if (++n == 3) exit }' pyproject.toml) || { rc=$?; _read_fail pyproject.toml "$rc"; return "$rc"; }
# reason: the parent ERR fires on a failed array assignment (T-SUB2)
[ -f "$f" ] && entries+=("python -m $(dirname -- "$f")")
# reason: if ! — a failed find warns (could not scan) and the scan reads as no entry
if ! java_entry=$(find src/main/java -maxdepth 6 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "Application.java" -o -name "Main.java" \) -print -quit \)); then
# reason: if ! — a failed find warns (could not scan) and the dir is skipped
if ! dir_scan=$(find "./$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.java" -o -name "*.yaml" -o -name "*.yml" -o -name "*.sh" \) -print -quit \)); then
# reason: validator message only; a failed sed shows "?"
if [ "$b" -gt 1 ]; then got=$(sed -n "1,$((b - 1))p" "$tmp") || got="?"; else got=""; fi
# reason: --check only (outside I-SUB); || _sink_fatal handles the status
elif cur_line=$(one_line "$current_stack") || _sink_fatal
# reason: --check only (outside I-SUB); if ! warns (could not scan)
if ! dir_scan=$(find "./$dir" -maxdepth 2 \( -type d -name '.sandbox-*' -prune \) -o \( -type f \( -name "*.py" -o -name "*.ts" -o -name "*.js" -o -name "*.go" -o -name "*.rs" -o -name "*.sh" -o -name "*.yaml" \) -print -quit \)); then
EOF
  [ "$rc" -eq 1 ] || { echo "x_l7_lint: allow-list read failed (rc=$rc)" >&2; return 2; }
  fi
  [ -n "$allow" ] || { echo "x_l7_lint: empty allow-list" >&2; return 2; }
  rc=0
  out=$(X_L7_ALLOW="$allow" awk '
function check(line, start,   t, s, n) {
  t = line; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
  if (t ~ /^#/ || (t in allowed)) return
  s = t; gsub(/\$\(\(/, "", s); n = gsub(/\$\(/, "", s)
  if (n == 0) return
  if (n == 1 && t !~ /&&/ && t ~ /^([A-Za-z_][A-Za-z0-9_]*=[^ \t;$]*;[ \t]*)*[A-Za-z_][A-Za-z0-9_]*=\$\(/) return
  print start ": " t; any = 1
}
BEGIN { n = split(ENVIRON["X_L7_ALLOW"], al, "\n"); for (i = 1; i <= n; i++) if (al[i] != "" && al[i] !~ /^#/) allowed[al[i]] = 1 }
{
  sub(/\r$/, "")
  if (buf == "") { if ($0 ~ /^[ \t]*#/) next; start = NR } else sub(/^[ \t]+/, "")
  if ($0 ~ /\\$/) { buf = buf substr($0, 1, length($0) - 1); next }
  check(buf $0, start); buf = ""
}
END { if (buf != "") check(buf, start); print "__X_L7_END__"; exit any ? 42 : 0 }
' < "$1") || rc=$?
  last=${out##*$'\n'}; body=${out%"$last"}
  [ "$last" = "__X_L7_END__" ] || { echo "x_l7_lint: awk failed or incomplete (exit $rc) on $1" >&2; return 2; }
  if [ "$rc" -eq 0 ] && [ -z "$body" ]; then return 0; fi
  if [ "$rc" -eq 42 ] && [ -n "$body" ]; then printf '%s' "$body"; return 1; fi
  echo "x_l7_lint: inconsistent verdict (exit $rc) on $1" >&2; return 2
}

@test "X-L7: every command substitution is NAME=\$( statement-initial or allow-listed (#415), with negative self-tests" {
  local script="$REPO_ROOT/scripts/gen-ai-context.sh" d="$BATS_TEST_TMPDIR/l7" i=0 rc out
  mkdir -p "$d/shim"
  rc=0; out=$(x_l7_lint "$script") || rc=$?
  [ "$rc" -eq 0 ] && [ -z "$out" ] || { echo "live script flagged (rc=$rc): $out" >&2; return 1; }
  while IFS= read -r probe; do
    i=$((i + 1)); printf '%s\n' "$probe" > "$d/bad$i"
    rc=0; out=$(x_l7_lint "$d/bad$i") || rc=$?
    [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "not flagged (rc=$rc, out=$out): $probe" >&2; return 1; }
  done <<'EOF'
emit_line "$(tool)"
local v=$(tool)
[ -n "$(tool)" ] && x
if [ -n "$(tool)" ]; then
x=$(tool) && y
x=$(a); echo "$(b)"
echo "$(
EOF
  printf 'echo \\\n  "$(tool)"\n' > "$d/cont"
  rc=0; out=$(x_l7_lint "$d/cont") || rc=$?
  [ "$rc" -eq 1 ] && [[ "$out" == 1:* ]] || { echo "continued line not flagged (rc=$rc): $out" >&2; return 1; }
  # tamper: an emptied allow-list makes the live script fail
  rc=0; out=$(x_l7_lint "$script" '# none') || rc=$?
  [ "$rc" -eq 1 ] && [ "$(grep -c '^[0-9]*: ' <<< "$out")" -eq 8 ] || { echo "emptied allow-list not 8 hits (rc=$rc): $out" >&2; return 1; }
  # cannot lint: a directory, or an awk that dies, is rc 2, never clean
  rc=0; x_l7_lint "$d" 2> /dev/null || rc=$?
  [ "$rc" -eq 2 ] || { echo "directory input not rc 2 (rc=$rc)" >&2; return 1; }
  printf '#!/bin/sh\nexit 2\n' > "$d/shim/awk"; chmod +x "$d/shim/awk"
  rc=0; PATH="$d/shim:$PATH" x_l7_lint "$d/bad1" 2> /dev/null || rc=$?
  [ "$rc" -eq 2 ] || { echo "dead awk not rc 2 (rc=$rc)" >&2; return 1; }
  while IFS= read -r ok; do
    i=$((i + 1)); printf '%s\n' "$ok" > "$d/ok$i"
    rc=0; out=$(x_l7_lint "$d/ok$i") || rc=$?
    [ "$rc" -eq 0 ] && [ -z "$out" ] || { echo "legal shape flagged (rc=$rc, out=$out): $ok" >&2; return 1; }
  done <<'EOF'
x=$(tool)
rc=0; x=$(tool) || rc=$?
echo "$((a + 1))"
# emit_line "$(tool)"
EOF
}

# ── batch P1 (#417, #424, #415) ──
p1_bare() { # a project with no sub-directory: its AUTO-GEN block has no backticked dir/ entry
  local d; d=$(mktemp -d "$BATS_TEST_TMPDIR/p1.XXXXXX"); cd "$d" || return 1
  git init -q . && mkdir -p .prp && cp -r "$REPO_ROOT/templates" .prp/templates && GEN --init >/dev/null 2>&1
}

@test "T-417a: --check on a block without a backticked dir entry prints no ERROR line, exit 0 as main" {
  p1_bare
  run GEN --check < /dev/null
  [ "$status" -eq 0 ]
  absent -q 'ERROR:' <<< "$output"
}

@test "T-417b: grep exit 2 in the --check reverse scan prints ERROR once; exit code unchanged" {
  p1_bare
  local real s0 s1; real=$(command -v grep)
  mkdir -p .shim-bin
  printf '#!/usr/bin/env bash\ncase "$1 $2" in "-oE "*%s*) exit 2 ;; esac\nexec %q "$@"\n' '\`' "$real" > .shim-bin/grep
  chmod +x .shim-bin/grep
  s0=0; GEN --check > /dev/null 2>&1 < /dev/null || s0=$?   # reference: the same tree without the shim
  s1=0; PATH="$PWD/.shim-bin:$PATH" GEN --check > c.out 2> c.err < /dev/null || s1=$?
  [ "$s1" -eq "$s0" ] || { echo "status $s1, without the shim $s0" >&2; return 1; }
  [ "$(grep -c 'ERROR: a command failed (exit 2' c.err)" -eq 1 ]
  absent -q 'PROJECT.md not changed' < c.err
}

@test "T-417c: markerless --init prints the Created line, rc 0" {
  local d; d=$(mktemp -d "$BATS_TEST_TMPDIR/ml.XXXXXX"); mk_markerless "$d"
  run GEN --init < /dev/null
  [ "$status" -eq 0 ]
  grep -q 'Created PROJECT.md' <<< "$output"
  grep -q 'Template has no AUTO-GEN markers' <<< "$output"
  absent -q 'Skipping update' <<< "$output"
  [ -f PROJECT.md ]
}

@test "T-424a: --check on a dangling or directory PROJECT.md symlink names the link, exit 1, no --init hint" {
  ln -s nowhere PROJECT.md
  run GEN --check < /dev/null
  [ "$status" -eq 1 ]
  grep -q 'does not resolve to a regular file' <<< "$output"
  absent -q 'run: gen-ai-context.sh --init' <<< "$output"
  rm PROJECT.md; mkdir d; ln -s d PROJECT.md
  run GEN --check < /dev/null
  [ "$status" -eq 1 ]
  grep -q 'does not resolve to a regular file' <<< "$output"
  absent -q 'run: gen-ai-context.sh --init' <<< "$output"
}

@test "T-424b: --check through a live PROJECT.md symlink warns and exits as for the same regular file" {
  local s1 s2
  GEN --init > /dev/null 2>&1
  mv PROJECT.md real.md; ln -s real.md PROJECT.md
  s1=0; GEN --check > l.out 2> l.err < /dev/null || s1=$?
  grep -q 'is a symlink' l.err
  rm PROJECT.md; cp real.md PROJECT.md
  s2=0; GEN --check > /dev/null 2>&1 < /dev/null || s2=$?
  [ "$s1" -eq "$s2" ]
}

# p1_sub FAIL-SUFFIX: pkg/__main__.py project, a dirname shim that exits 1 when its operand ends in
# FAIL-SUFFIX, and PLANTED = a script copy with a future-style argument-position $( ) after the
# __main__.py entries+= line. Its operand carries .p1plant, so the shim can fail it alone (the
# entries+= line itself already fails closed in the parent: T-SUB2). Optional 2nd arg: another
# PLANT line; optional 3rd arg: another ANCHOR (a substring of the line the plant follows).
p1_sub() {
  local anchor=${3:-'entries+=("python -m $(dirname -- "$f")")'} plant=${2:-': "$(dirname -- "$f.p1plant")"'}
  mkdir -p pkg .shim-bin && touch pkg/__main__.py
  printf '#!/usr/bin/env bash\ncase "${2:-}" in *%s) exit 1 ;; esac\nexec %q "$@"\n' "$1" "$(command -v dirname)" > .shim-bin/dirname
  chmod +x .shim-bin/dirname
  PLANTED="$BATS_TEST_TMPDIR/planted.sh"
  P1_PLANT=$plant awk -v a="$anchor" '{ print } index($0, a) { print ENVIRON["P1_PLANT"] }' "$REPO_ROOT/scripts/gen-ai-context.sh" > "$PLANTED"
  [ "$(grep -cF -- "$plant" "$PLANTED")" -eq 1 ]
}

@test "T-SUB1: a tool failing inside an argument-position \$( ) refuses --update: rc 1, PROJECT.md byte-identical, no temp left" {
  GEN --init > /dev/null 2>&1
  p1_sub .p1plant
  mkdir newdir && echo 'x=1' > newdir/a.py   # --update would change the Context Map
  cp PROJECT.md before.md
  PATH="$PWD/.shim-bin:$PATH" run bash "$PLANTED" --update
  [ "$status" -eq 1 ]
  cmp PROJECT.md before.md
  grep -q 'failed inside a subshell' <<< "$output"
  absent -E '^(\.PROJECT\.md\.gen\.|PROJECT\.md\.tmp\.)' <<< "$(ls -A)"
}

@test "T-SUB2: the live __main__.py entries+= site fails closed in the parent: rc 1, PROJECT.md byte-identical" {
  GEN --init > /dev/null 2>&1
  p1_sub __main__.py
  mkdir newdir && echo 'x=1' > newdir/a.py
  cp PROJECT.md before.md
  PATH="$PWD/.shim-bin:$PATH" run GEN --update
  [ "$status" -eq 1 ]
  cmp PROJECT.md before.md
}

@test "T-SUB3: a subshell failure under --init: rc 1, no PROJECT.md, no temp left" {
  p1_sub .p1plant
  PATH="$PWD/.shim-bin:$PATH" run bash "$PLANTED" --init
  [ "$status" -eq 1 ]
  [ ! -e PROJECT.md ]
  absent -E '^(\.PROJECT\.md\.gen\.|PROJECT\.md\.(init|tmp)\.)' <<< "$(ls -A)"
}

@test "T-SUB3b: a subshell failure under a markerless --init: rc 1, no PROJECT.md, no temp left" {
  local d; d=$(mktemp -d "$BATS_TEST_TMPDIR/ml.XXXXXX"); mk_markerless "$d"
  p1_sub .p1plant ': "$(dirname -- "x.p1plant")"' 'safe_name=$(printf'
  PATH="$PWD/.shim-bin:$PATH" run bash "$PLANTED" --init
  [ "$status" -eq 1 ]
  [ ! -e PROJECT.md ]
  grep -q 'failed inside a subshell' <<< "$output"
  absent -E '^(\.PROJECT\.md\.gen\.|PROJECT\.md\.(init|tmp)\.)' <<< "$(ls -A)"
}

@test "T-SUB6: the sentinel cannot be written (read-only temp dir): the run aborts, rc 1, PROJECT.md byte-identical" {
  local g
  skip_root   # root writes into a read-only directory, so the sentinel would be recorded
  GEN --init > /dev/null 2>&1
  p1_sub .p1plant ': "$(chmod a-w "$_GEN_DIR"; dirname -- "$f.p1plant")"'
  mkdir newdir && echo 'x=1' > newdir/a.py   # --update would change the Context Map
  cp PROJECT.md before.md
  PATH="$PWD/.shim-bin:$PATH" run bash "$PLANTED" --update
  while IFS= read -r g; do [ -z "$g" ] || chmod -R u+w -- "$g"; done <<< "$(ls -A | grep '^\.PROJECT\.md\.gen\.' || true)"
  [ "$status" -eq 1 ]
  cmp PROJECT.md before.md
  grep -q 'could not record a subshell failure' <<< "$output"
  grep -q 'could not be recorded; PROJECT.md not changed' <<< "$output"
  # case (c), unreachable on valid input: _sub_check refuses without a temp dir
  grep -q 'no temp directory for the subshell sentinel' "$REPO_ROOT/scripts/gen-ai-context.sh"
}

@test "T-SUB4: no subshell failure: the planted copy and the live script both write (rc 0)" {
  GEN --init > /dev/null 2>&1
  p1_sub .no-such-suffix
  run bash "$PLANTED" --update
  [ "$status" -eq 0 ]
  run GEN --update
  [ "$status" -eq 0 ]
  grep -q 'python -m pkg' PROJECT.md
}

@test "T-SUB5: a failure after the mv never says 'not changed'" {
  GEN --init > /dev/null 2>&1
  mkdir newdir && echo 'x=1' > newdir/a.py   # --update changes the Context Map
  cp PROJECT.md before.md
  run bash -c 'bash "$1" --update > /dev/full' _ "$REPO_ROOT/scripts/gen-ai-context.sh"
  [ "$status" -ne 0 ]
  grep -q 'after PROJECT.md was written' <<< "$output"
  absent -q 'not changed' <<< "$output"
  if cmp -s PROJECT.md before.md; then echo "PROJECT.md was not replaced" >&2; return 1; fi
}

# usr1_ign MODE: the script started by a parent that ignores SIGUSR1 (bash cannot trap it then)
usr1_ign() { run bash -c "trap '' USR1; exec bash \"\$1\" \"\$2\"" _ "$REPO_ROOT/scripts/gen-ai-context.sh" "$1"; }

@test "T-USR1a: SIGUSR1 ignored at entry refuses --update: rc 1, PROJECT.md byte-identical; without it --update writes" {
  GEN --init > /dev/null 2>&1
  mkdir newdir && echo 'x=1' > newdir/a.py   # --update would change the Context Map
  cp PROJECT.md before.md
  usr1_ign --update
  [ "$status" -eq 1 ]
  cmp PROJECT.md before.md
  grep -q 'SIGUSR1 cannot be delivered' <<< "$output"
  absent -E '^\.PROJECT\.md\.gen\.' <<< "$(ls -A)"
  run GEN --update
  [ "$status" -eq 0 ]
  if cmp -s PROJECT.md before.md; then echo "PROJECT.md was not replaced" >&2; return 1; fi
}

@test "T-USR1b: SIGUSR1 ignored at entry refuses --init: rc 1, no PROJECT.md" {
  usr1_ign --init
  [ "$status" -eq 1 ]
  [ ! -e PROJECT.md ]
  grep -q 'SIGUSR1 cannot be delivered' <<< "$output"
}

@test "T-USR1c: SIGUSR1 ignored at entry does not change --check (no write, no refusal)" {
  GEN --init > /dev/null 2>&1
  s0=0; GEN --check > /dev/null 2>&1 < /dev/null || s0=$?
  usr1_ign --check
  [ "$status" -eq "$s0" ]
  absent -q 'SIGUSR1' <<< "$output"
}

@test "T-USR1d: the SIGUSR1 check is a behavioural self-probe, not trap text parsing (regression guard)" {
  run grep -c 'trap -p' "$REPO_ROOT/scripts/gen-ai-context.sh"
  [ "$output" = 0 ]
  grep -qF "trap '_USR1_OK=1' USR1" "$REPO_ROOT/scripts/gen-ai-context.sh"
}

@test "T-SUB7: a failing \$( ) under --check: exit code unchanged, no sentinel signal, no refusal text" {
  GEN --init > /dev/null 2>&1
  p1_sub .p1plant ': "$(dirname -- "x.p1plant")"' 'log_ok "PROJECT.md exists ('
  s0=0; GEN --check > /dev/null 2>&1 < /dev/null || s0=$?
  PATH="$PWD/.shim-bin:$PATH" run bash "$PLANTED" --check
  [ "$status" -eq "$s0" ]
  grep -q 'ERROR: a command failed (exit 1' <<< "$output"
  absent -qE 'refuse the write|could not record|could not signal' <<< "$output"
  absent -E '^\.PROJECT\.md\.gen\.' <<< "$(ls -A)"
}
