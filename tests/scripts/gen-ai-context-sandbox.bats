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
  ! grep -qF "Directory 'foo/' not in Context Map" <<< "$output"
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
  ! grep -qi 'sandbox' <<< "$output"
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
  ! grep -q 'PROJECT.md is up-to-date' <<< "$output"
}

@test "S-J1-CONTROL: readable src/main/java lists the entry and warns nothing" {
  mkdir -p src/main/java/app
  echo 'class Application {}' > src/main/java/app/Application.java
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  grep -qF 'src/main/java/app/Application.java' PROJECT.md
  ! grep -q "could not scan 'src/main/java/'" <<< "$output"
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
  ! grep -q "could not scan 'src/main/java/'" stdout.log
}

@test "S-J4-FAIL-VISIBLE-ELSEWHERE: a scan that errors after printing a match discards it and still warns" {
  # A1 (psak, 2026-11-05): the old J4 relied on readdir visiting the unreadable
  # sibling before -print -quit quit at the match — order luck (CI red
  # 41880242912 at e5d51d2). A find shim makes the arm deterministic: the java
  # scan prints its match, errors on stderr, exits 1. The script must warn,
  # read the scan as no entry (Main.java never listed), and not abort --init.
  # Trigger is the literal first arg src/main/java — the only call shaped that
  # way; the map scans (for dir in */) pass top-level names. The shim dir is a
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
  ! grep -q 'Main\.java' PROJECT.md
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
if [ "\$1" = "foo" ]; then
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
  ! grep -q "could not scan 'foo/'" stdout.log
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
  ! grep -q 'Stack is up-to-date' <<< "$output"
}

@test "S3-FILES-ONLY: a repo with no top-level dirs never scans a phantom glob" {
  # A2 (psak, 2026-11-05): with no non-hidden dirs, `for dir in */` stays
  # unexpanded as the literal `*/`; the dir guard must skip it instead of
  # running find on it — otherwise a files-only repo is permanently STALE.
  rm -rf src .sandbox-home .sandbox-tmp .sandbox-custom
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --init
  [ "$status" -eq 0 ]
  ! grep -qF "could not scan '*/'" <<< "$output"
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  ! grep -qF "could not scan '*/'" <<< "$output"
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
  local s1 e1 s2 e2
  s1=$(grep -n '^autogen_span() {' "$script" | cut -d: -f1)
  e1=$(awk -v s="$s1" 'NR>s && /^}/{print NR; exit}' "$script")
  s2=$(grep -n '^autogen_begin_count() {' "$script" | cut -d: -f1)
  e2=$(awk -v s="$s2" 'NR>s && /^}/{print NR; exit}' "$script")
  [ -n "$s1" ] && [ -n "$e1" ] && [ -n "$s2" ] && [ -n "$e2" ]
  local bad=0 ln
  while IFS= read -r ln; do
    [ -n "$ln" ] || continue
    if ! { [ "$ln" -ge "$s1" ] && [ "$ln" -le "$e1" ]; } && ! { [ "$ln" -ge "$s2" ] && [ "$ln" -le "$e2" ]; }; then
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
  ! grep -q 'Updated AUTO-GEN sections' <<< "$output"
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
  ! grep -q 'up-to-date' <<< "$output"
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
  ! grep -q 'Skipping update' u.out
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >c.out 2>c.err && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  grep -q 'cannot read' c.err
  ! grep -q 'up-to-date' c.out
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
  ! grep -q 'Skipping update' <<< "$output"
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
  ! grep -q 'Skipping update' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  ! grep -q 'up-to-date' <<< "$output"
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
  ! grep -q 'Skipping update' <<< "$output"
  cmp PROJECT.md PROJECT.md.copy
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  ! grep -q 'up-to-date' <<< "$output"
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
  ! grep -q 'up-to-date' <<< "$output"
  # NUL BEFORE the BEGIN line — the probe covers the whole file, not the tail only
  { head -c 1 /dev/zero; cat PROJECT.md.copy; } > PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --update
  [ "$status" -eq 1 ]
  grep -q 'cannot read' <<< "$output"
  ! grep -q 'Skipping update' <<< "$output"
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
  ! grep -q 'matches backup-dir skip pattern' <<< "$output"
}

@test "R-BACKUP-PROSE: a backup-style path in body prose never warns" {
  init_ok
  printf '%s\n' 'see `old/` for legacy notes' >> PROJECT.md
  run bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check
  [ "$status" -eq 0 ]
  ! grep -q 'matches backup-dir skip pattern' <<< "$output"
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
  ! grep -q "could not scan 'locked/'" stdout.log
}

# ─── Invariant W (r4 of #245): every warning reaches stderr ───

@test "W1: missing-section warning is on stderr, not stdout" {
  init_ok
  sed -i '/^## Key Decisions$/d' PROJECT.md
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'Key Decisions section MISSING' stderr.log
  ! grep -q 'Key Decisions section MISSING' stdout.log
}

@test "W2: --quiet emits no warning on either stream" {
  init_ok
  sed -i '/^## Key Decisions$/d' PROJECT.md
  bash "$REPO_ROOT/scripts/gen-ai-context.sh" --check --quiet >stdout.log 2>stderr.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  [ ! -s stderr.log ]
  ! grep -q 'section MISSING' stdout.log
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
  ! grep -qF "Directory 'a[b/' not in Context Map" <<< "$output"
}

# ─── #367: single-file reads surface errors; scanned data cannot inject; a failed route scan keeps the stored Exports ───
# Tests shim grep/jq (never chmod): they must also pass as root.

GEN="$REPO_ROOT/scripts/gen-ai-context.sh"
EXPRESS_PAT='app\.\(get\|post\|put\|delete\|patch\)\|router\.\(get\|post\|put\|delete\|patch\)'
AUTOGEN_END='<!-- AUTO-GEN:END -->'

# jq shim: when any argument contains $SHIM_JQ it prints $SHIM_JQ_MSG on stderr and exits 5.
jq_shim() {
  local real_jq
  real_jq=$(command -v jq)
  mkdir -p .shim-bin
  cat > .shim-bin/jq <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  case "\$a" in *"\${SHIM_JQ:-@@none@@}"*) printf '%s\n' "\${SHIM_JQ_MSG:-jq: shimmed}" >&2; exit 5 ;; esac
done
exec "$real_jq" "\$@"
SH
  chmod +x .shim-bin/jq
  export PATH="$PWD/.shim-bin:$PATH"
}

# grep shim that prints a partial route line, then fails (exit 2) on $SHIM_PATTERN.
grep_partial_shim() {
  local real_grep
  real_grep=$(command -v grep)
  mkdir -p .shim-bin
  cat > .shim-bin/grep <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = "\${SHIM_PATTERN:-}" ]; then printf './z.js\\0%s\\n' '1:app.get("/partial")'; echo "grep: ./locked: Permission denied" >&2; exit 2; fi
done
exec "$real_grep" "\$@"
SH
  chmod +x .shim-bin/grep
  export PATH="$PWD/.shim-bin:$PATH"
}

stack_line() { grep -m1 '^- \*\*Stack:\*\* ' PROJECT.md; }

@test "T-PKG-SCAN-FAIL: a package.json framework grep that errors warns, never reads as absent, never flips --check or erases the stored Stack" {
  printf '%s\n' '{"dependencies":{"react":"1","next":"1","vue":"1","fastify":"1","express":"1","vite":"1"}}' > package.json
  init_ok
  local before pat
  before=$(stack_line)
  grep -q 'React' <<< "$before"
  grep_shim
  for pat in '"react"' '"next"' '"vue"' '"fastify"' '"express"' '"vite"'; do
    SHIM_PATTERN="$pat" bash "$GEN" --check --quiet >o.log 2>e.log && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || { echo "$pat: check rc=$rc" >&2; return 1; }
    grep -q 'could not scan for' e.log || { echo "$pat: no warning" >&2; return 1; }
    ! grep -q 'Stack may be outdated' e.log o.log || { echo "$pat: STALE" >&2; return 1; }
    SHIM_PATTERN="$pat" bash "$GEN" --update >o.log 2>e.log && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || { echo "$pat: update rc=$rc" >&2; return 1; }
    [ "$(stack_line)" = "$before" ] || { echo "$pat: Stack changed" >&2; return 1; }
  done
}

@test "T-ENG-JQ-FAIL: a malformed package.json warns with jq's first error line and flags the scan as failed" {
  echo '{' > package.json
  bash "$GEN" --init >o.log 2>e.log
  grep -q 'could not read package.json engines (jq exit [0-9]*): jq: ' e.log
  grep -q '^- \*\*Stack:\*\* Node.js$' PROJECT.md
  # the failed scan never turns --check red: the Stack comparison is skipped
  bash "$GEN" --check --quiet >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not read package.json engines' e.log
}

@test "T-ENG-NONSTRING: a numeric, null or absent engines.node renders as on main" {
  printf '%s\n' '{"engines":{"node":18}}' > package.json
  init_ok
  [ "$(stack_line)" = '- **Stack:** Node.js 18' ]
  rm PROJECT.md
  printf '%s\n' '{"engines":null}' > package.json
  init_ok
  [ "$(stack_line)" = '- **Stack:** Node.js' ]
  rm PROJECT.md
  printf '%s\n' '{"engines":{"bun":">=1.2.0"}}' > package.json
  init_ok
  [ "$(stack_line)" = '- **Stack:** Node.js' ]
}

@test "T-ENG-CTRL: control, format and separator characters in engines.node never reach PROJECT.md" {
  printf '%s\n' '{"engines":{"node":"\u001b]0;x\u0007>=18\u0085 ​‮"}}' > package.json
  init_ok
  [ -z "$(LC_ALL=C grep -a "$(printf '\033')" PROJECT.md || true)" ]
  [ -z "$(LC_ALL=C grep -a "$(printf '\007')" PROJECT.md || true)" ]
  [ -z "$(grep -F -e "$(printf '\xc2\x85')" -e "$(printf '\xe2\x80\xa8')" -e "$(printf '\xe2\x80\x8b')" -e "$(printf '\xe2\x80\xae')" PROJECT.md || true)" ]
  grep -qF '>=18' <<< "$(stack_line)"
}

@test "T-STALE-INERT: the stale-Stack warning prints the stack as data, never through echo -e" {
  printf '%s\n' '{"engines":{"node":"\\\\033]0;PWNED\\\\007"}}' > package.json
  init_ok
  printf '%s\n' '{"engines":{"node":"\\\\033]0;PWNED\\\\007"},"dependencies":{"react":"1"}}' > package.json
  bash "$GEN" --check >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  grep -qF 'Stack may be outdated' e.log
  # the stack join keeps the backslashes (xargs used to eat one): echo -e would make ESC/BEL of them, printf %s keeps the text
  grep -qF '\\033]0;PWNED\\007' e.log
  [ -z "$(LC_ALL=C grep -a "$(printf '\007')" e.log || true)" ]
}

@test "T-GO-SCAN-FAIL: a go.mod grep that errors warns and flags the scan as failed; T-GO-NOLINE: no go line is not a failure" {
  printf 'module x\n\ngo 1.21.3\n' > go.mod
  grep_shim
  SHIM_PATTERN='^go [0-9.]+' bash "$GEN" --init >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not scan for Go version (grep exit 2)' e.log
  grep -q '^- \*\*Stack:\*\* .*Go$' PROJECT.md
  rm PROJECT.md
  printf 'module x\n' > go.mod
  bash "$GEN" --init >o.log 2>e.log
  [ -z "$(grep 'could not scan' e.log || true)" ]
  grep -q '^- \*\*Stack:\*\* .*Go$' PROJECT.md
  rm PROJECT.md
  printf 'module x\n\ngo 1.21.3\n' > go.mod
  bash "$GEN" --init >o.log 2>e.log
  grep -q '^- \*\*Stack:\*\* .*Go 1\.21\.3$' PROJECT.md
}

@test "T-ROUTE-NL: a route file name holding a newline, a fence and an END marker cannot break the fence" {
  mkdir -p r
  printf 'app.get("/x")\n' > "r/$(printf 'a\n```\n%s' "$AUTOGEN_END")x.js"
  printf 'app.get("/ok")\n' > r/ok.js
  init_ok
  [ "$(grep -c "^$AUTOGEN_END\$" PROJECT.md)" -eq 1 ]
  [ -z "$(grep '^```$' PROJECT.md | sed -n '3p')" ] || { echo "extra fence line" >&2; return 1; }
  grep -qF 'r/ok.js:1:app.get("/ok")' PROJECT.md
  cp PROJECT.md first.md
  bash "$GEN" --update >o.log 2>e.log
  [ "$(grep -c "^$AUTOGEN_END\$" PROJECT.md)" -eq 1 ]
  diff first.md PROJECT.md
  bash "$GEN" --check >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
}

@test "T-ROUTE-CTRL: ESC and CR in a route file name or source line never reach PROJECT.md; a TAB in source stays" {
  mkdir -p r
  printf 'app.get("/e")\r\n' > "r/$(printf 'e\033[31m').js"
  printf 'x=1\n\tapp.get("/tab")\n' > r/t.js
  init_ok
  [ -z "$(LC_ALL=C grep -a "$(printf '\033')" PROJECT.md || true)" ]
  # a CR in a path is dropped; a CR ending the source text stays, as on main (CRLF source, T-ROUTE-CRLF)
  [ -z "$(LC_ALL=C grep -a "$(printf '^[^:]*\r[^:]*:1:')" PROJECT.md || true)" ]
  grep -qF "$(printf 'r/t.js:2:\tapp.get("/tab")')" PROJECT.md
}

@test "T-EXPORTS-KEEP: a failed route scan with partial output keeps the stored Exports block; a second update is a no-op" {
  mkdir -p r
  printf 'app.get("/x")\n' > r/a.js
  init_ok
  grep -qF 'r/a.js:1:app.get("/x")' PROJECT.md
  cp PROJECT.md before.md
  grep_partial_shim
  SHIM_PATTERN="$EXPRESS_PAT" bash "$GEN" --update >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not scan for Express routes' e.log
  grep -q 'kept the existing Exports block unchanged' e.log
  [ -z "$(grep 'partial' PROJECT.md || true)" ]
  diff before.md PROJECT.md
  SHIM_PATTERN="$EXPRESS_PAT" bash "$GEN" --update --quiet >o.log 2>e.log
  diff before.md PROJECT.md
  grep -q 'kept the existing Exports block unchanged' e.log
}

@test "T-EXPORTS-INIT: a failed route scan with no stored Exports writes the detected list and warns" {
  grep_partial_shim
  SHIM_PATTERN="$EXPRESS_PAT" bash "$GEN" --init >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -q 'could not scan for Express routes' e.log
  grep -qF 'z.js:1:app.get("/partial")' PROJECT.md
  [ -z "$(grep 'kept the existing Exports' e.log || true)" ]
}

@test "T-EXPORTS-NONE: a scan that finds no routes replaces the stored block with the placeholder, no warning" {
  mkdir -p r
  printf 'app.get("/x")\n' > r/a.js
  init_ok
  rm r/a.js
  bash "$GEN" --update >o.log 2>e.log
  [ -z "$(grep 'could not scan\|kept the existing' e.log || true)" ]
  grep -qF '(no exports detected — add manually)' PROJECT.md
  [ -z "$(grep 'r/a.js' PROJECT.md || true)" ]
}

@test "T-NPM-JQ-MSG: a scripts-read failure shows jq's first error line with control bytes removed, even under --quiet" {
  jq_shim
  SHIM_JQ='npm run' SHIM_JQ_MSG="$(printf 'jq: error: bad \033[31m thing\nsecond line')" bash "$GEN" --init --quiet >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
  grep -qF 'could not read package.json scripts (jq exit 5): jq: error: bad [31m thing' e.log
  [ -z "$(grep 'second line' e.log || true)" ]
  # only the colour prefix of the warning itself may carry an ESC: none follows the message text
  [ -z "$(LC_ALL=C grep -a "bad $(printf '\033')" e.log || true)" ]
}

@test "T-QUIET: --quiet keeps scan warnings and still suppresses the stale warning" {
  printf '%s\n' '{"dependencies":{"react":"1"}}' > package.json
  init_ok
  grep_shim
  SHIM_PATTERN='"next"' bash "$GEN" --check --quiet >o.log 2>e.log && rc=0 || rc=$?
  grep -q 'could not scan for Next.js' e.log
  printf '%s\n' '{"dependencies":{"react":"1","vue":"1"}}' > package.json
  bash "$GEN" --check --quiet >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  [ -z "$(grep 'Stack may be outdated' o.log e.log || true)" ]
  bash "$GEN" --check >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  grep -q 'Stack may be outdated' e.log
}

@test "T-PARITY: a valid fixture produces the stored golden AUTO-GEN block, and the same bytes as origin/main when it is available" {
  mkdir -p r bin
  cat > package.json <<'JSON'
{"name":"p","engines":{"node":">=18","pnpm":">=9"},"dependencies":{"react":"1","next":"1","vue":"1","fastify":"1","express":"1"},"devDependencies":{"vite":"1"},"scripts":{"build":"tsc","test":"bats t"}}
JSON
  printf 'module x\n\ngo 1.21.3\n' > go.mod
  printf 'from fastapi import FastAPI\n' > src/a.py
  printf 'x=1\n\tapp.get("/tab", h)\nrouter.post("/js", h)\n' > r/a.js
  printf '#!/bin/sh\n' > bin/tool; chmod +x bin/tool
  init_ok
  sed -n '/^<!-- AUTO-GEN:BEGIN/,/^<!-- AUTO-GEN:END -->$/p' PROJECT.md > actual.md
  diff "$REPO_ROOT/tests/scripts/fixtures/gen-ai-context-parity.golden.md" actual.md
  if git -C "$REPO_ROOT" show origin/main:scripts/gen-ai-context.sh > main.sh 2>/dev/null; then
    cp PROJECT.md new.md
    rm PROJECT.md
    bash main.sh --init >o.log 2>e.log
    diff new.md PROJECT.md
  else
    echo "origin/main unavailable: parity against main skipped (golden compared)" >&3 2>/dev/null || echo "origin/main unavailable: parity against main skipped (golden compared)" >&2
  fi
}

FASTAPI_PAT='@app\.\(get\|post\|put\|delete\|patch\)\|@router\.\(get\|post\|put\|delete\|patch\)'

@test "T-ROUTE-NLDOT: a directory name ending in newline + '.' cannot start a forged marker line in PROJECT.md" {
  mkdir -p "r/a
."
  printf 'app.get("/x")\n' > "r/a
./<!-- AUTO-GEN:BEGIN x.js"
  printf 'app.get("/ok")\n' > r/ok.js
  init_ok
  [ "$(grep -c '^<!-- AUTO-GEN:BEGIN' PROJECT.md)" -eq 1 ]
  [ -z "$(grep -F 'AUTO-GEN:BEGIN x.js' PROJECT.md || true)" ]
  grep -qF 'r/ok.js:1:app.get("/ok")' PROJECT.md
  bash "$GEN" --check >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 0 ]
}

@test "T-ROUTE-NONUTF8: a non-UTF-8 file name keeps its route and the routes after it" {
  mkdir -p r
  printf 'app.get("/a")\n' > "r/a$(printf '\377').js"
  printf 'app.get("/b")\n' > r/b.js
  printf 'app.get("/c")\n' > r/c.js
  LC_ALL=en_US.UTF-8 bash "$GEN" --init >o.log 2>e.log
  [ "$(grep -c ':1:app.get("/[abc]")' PROJECT.md)" -eq 3 ]
}

@test "T-ROUTE-UNI: C1, bidi and line/paragraph separator characters in a route file name never reach PROJECT.md" {
  mkdir -p r
  printf 'app.get("/u")\n' > "r/d$(printf '\302\233\342\200\250\342\200\251\342\200\256')z.js"
  init_ok
  grep -qF 'r/dz.js:1:app.get("/u")' PROJECT.md
  [ -z "$(LC_ALL=C grep -a "$(printf '\342\200\251')" PROJECT.md || true)" ]
}

@test "T-ROUTE-CAP: more than 20 route lines keep exactly the first 20" {
  mkdir -p r
  local i
  for i in $(seq 1 25); do printf 'app.get("/r%s")\n' "$i" > "r/f$i.js"; done
  init_ok
  [ "$(grep -c '^r/f[0-9]*\.js:1:' PROJECT.md)" -eq 20 ]
}

@test "T-ROUTE-CRLF: a CRLF route source file keeps its trailing CR, as before" {
  mkdir -p r
  printf 'app.get("/a")\r\n' > r/a.js
  init_ok
  [ -n "$(LC_ALL=C grep -a "app.get(\"/a\")$(printf '\r')\$" PROJECT.md || true)" ]
}

@test "T-EXPORTS-KEEP-FASTAPI: a failed FastAPI route scan with partial output keeps the stored Exports block" {
  mkdir -p r
  printf '@app.get("/x")\n' > r/a.py
  init_ok
  cp PROJECT.md before.md
  grep_partial_shim
  SHIM_PATTERN="$FASTAPI_PAT" bash "$GEN" --update >o.log 2>e.log
  grep -q 'could not scan for FastAPI routes' e.log
  grep -q 'kept the existing Exports block unchanged' e.log
  diff before.md PROJECT.md
}

@test "T-NPM-KEEP: a failed scripts read keeps the stored Exports block instead of replacing it with a partial list" {
  mkdir -p bin
  printf '#!/bin/sh\n' > bin/tool; chmod +x bin/tool
  printf '%s\n' '{"scripts":{"build":"tsc"}}' > package.json
  init_ok
  grep -q 'npm run build' PROJECT.md
  cp PROJECT.md before.md
  jq_shim
  SHIM_JQ='npm run' bash "$GEN" --update >o.log 2>e.log
  grep -q 'could not read package.json scripts' e.log
  grep -q 'kept the existing Exports block unchanged' e.log
  diff before.md PROJECT.md
}

@test "T-STACK-KEEP-UPDATE: --update keeps the stored Stack when the engines read or the go.mod scan fails" {
  printf '%s\n' '{"engines":{"node":">=18"},"dependencies":{"react":"1"}}' > package.json
  printf 'module x\n\ngo 1.21.3\n' > go.mod
  init_ok
  local before
  before=$(stack_line)
  grep -q 'Go 1.21.3' <<< "$before"
  printf '%s\n' '{"engines":{"node":">=20"},' > package.json
  bash "$GEN" --update >o.log 2>e.log
  grep -q 'could not read package.json engines' e.log
  [ "$(stack_line)" = "$before" ]
  printf '%s\n' '{"engines":{"node":">=18"},"dependencies":{"react":"1"}}' > package.json
  grep_shim
  SHIM_PATTERN='^go [0-9.]+' bash "$GEN" --update >o.log 2>e.log
  grep -q 'could not scan for Go version' e.log
  [ "$(stack_line)" = "$before" ]
}

@test "T-ENG-QUOTE: a quote or backslash in engines.node keeps the Node.js entry (xargs used to drop it)" {
  printf '%s\n' '{"engines":{"node":">=18 \"x"}}' > package.json
  init_ok
  grep -qF -- '- **Stack:** Node.js >=18 "x' PROJECT.md
  printf '%s\n' '{"engines":{"node":"it'"'"'s"}}' > package.json
  rm PROJECT.md
  init_ok
  grep -qF "Node.js it's" PROJECT.md
}

@test "T-INERT-DIR: a directory name or a route text with literal escape text is printed as data by --check" {
  printf '%s\n' 'app.get("`\e]0;PWNED\a.bak/`")' > j.js
  init_ok
  mkdir -p 'q\e]0;PWNED\a'
  printf 'x=1\n' > 'q\e]0;PWNED\a/a.py'
  bash "$GEN" --check >o.log 2>e.log && rc=0 || rc=$?
  [ "$rc" -eq 1 ]
  grep -qF "Directory 'q\\e]0;PWNED\\a/' not in Context Map" e.log
  [ -z "$(LC_ALL=C grep -a "$(printf '\007')" e.log || true)" ]
  # the route text is not a Context Map row: it cannot add a backup-dir warning
  [ -z "$(grep 'matches backup-dir skip pattern' e.log || true)" ]
}
