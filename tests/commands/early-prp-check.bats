#!/usr/bin/env bats
# The early tracked-.prp check of the three writing prompts (agent-devops#1413).
#
# The fence is extracted from the generated Claude Code and Codex adapters and run in fixture
# repos under `bash -euo pipefail`; both adapters must give the same exit status and output.
#
# Run: bats tests/commands/early-prp-check.bats

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
load ../helpers/refute-match
source "$ROOT/tests/helpers/fence.bash"
CLAUDE="$ROOT/adapters/claude-code/prp-implement.md"
CODEX="$ROOT/adapters/codex/prp-implement/SKILL.md"
HEADING="## Phase 0.0"
OK_LINE="OK: .prp is local and ignored"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/home/.config"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR"
  mkdir -p "$XDG_CONFIG_HOME"
  fence "$CLAUDE" "$HEADING" > "$BATS_TEST_TMPDIR/claude.sh"
  fence "$CODEX" "$HEADING" > "$BATS_TEST_TMPDIR/codex.sh"
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q "$REPO"
  cd "$REPO"
  git config user.email t@example.invalid
  git config user.name t
  git commit -q --allow-empty -m init
  mkdir "$BATS_TEST_TMPDIR/framework"
}

# check: run both adapters' fence from the cwd; $status and $output are the shared verdict
check() {
  run bash -euo pipefail "$BATS_TEST_TMPDIR/codex.sh"
  local codex_status="$status" codex_output="$output"
  run bash -euo pipefail "$BATS_TEST_TMPDIR/claude.sh"
  if [ "$status" != "$codex_status" ] || [ "$output" != "$codex_output" ]; then
    echo "claude ($status): $output"
    echo "codex ($codex_status): $codex_output"
    return 1
  fi
}

stopped() { # the last check refused a tracked .prp
  echo "$status: $output"
  [ "$status" -eq 1 ]
  [[ "$output" == "STOP: .prp is tracked by git in "* ]]
}

warned() { # <text> -- exit 0 with one WARNING line holding <text>
  echo "$status: $output"
  [ "$status" -eq 0 ]
  [[ "$output" == "WARNING: "*"$1"* ]]
  [ "${#lines[@]}" -eq 1 ]
}

link_prp() { ln -s "$BATS_TEST_TMPDIR/framework" .prp; }

# add_entry <mode> <path>: an index entry, on any filesystem
add_entry() {
  local sha
  sha="$(printf 'x' | git hash-object -w --stdin)"
  git update-index --add --cacheinfo "$1,$sha,$2"
}

@test "E1: a committed tracked symlink stops and names .prp" {
  link_prp
  git add .prp && git commit -q -m link
  check
  stopped
}

@test "E2: a staged-only tracked symlink stops" {
  link_prp
  git add .prp
  check
  stopped
}

@test "E3: a tracked dangling link stops" {
  ln -s "$BATS_TEST_TMPDIR/nowhere" .prp
  git add .prp
  check
  stopped
}

@test "E4: a tracked regular directory stops, also with a long file list" {
  mkdir .prp && echo a > .prp/a
  git add .prp
  check
  stopped
  # enough entries to fill a pipe buffer: the verdict must not depend on the list's length
  local sha i
  sha="$(git rev-parse :.prp/a)"
  for ((i = 0; i < 3000; i++)); do
    printf '100644 %s\t.prp/scripts/copied-file-with-a-long-name-%05d.sh\n' "$sha" "$i"
  done | git update-index --add --index-info
  check
  stopped
}

@test "E5: a .prp tracked under another case stops" {
  add_entry 100644 .PRP/a
  check
  stopped
}

@test "E6: a .prp submodule warns and goes on" {
  mkdir .prp
  git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),.prp"
  check
  warned "git submodule; prp-review-agents refuses"
}

@test "E7: an ignored local link passes with only the OK line" {
  link_prp
  echo '/.prp' >> .git/info/exclude
  check
  echo "$status: $output"
  [ "$status" -eq 0 ]
  [ "$output" = "$OK_LINE" ]
}

@test "E8: an untracked link that is not ignored warns about git add -A" {
  link_prp
  echo '.prp/' >> .git/info/exclude   # a directory rule does not match a symlink
  check
  warned "untracked but not ignored; git add -A would commit it"
}

@test "E9: a missing .prp warns that it is not installed" {
  check
  warned "is not installed here"
}

@test "E10: a dangling untracked link has its own warning" {
  ln -s "$BATS_TEST_TMPDIR/nowhere" .prp
  check
  warned "is a dangling link"
}

@test "E11: a failed git query stops with git's own error" {
  cd "$BATS_TEST_TMPDIR/framework"
  check
  echo "$status: $output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a git repository"* ]]
  [[ "$output" == *"STOP: not inside a git work tree"* ]]

  cd "$REPO"
  link_prp
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/git" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do
  [ "$a" = "$STUB_FAIL" ] && { echo "fatal: stub boom in $a" >&2; exit 128; }
done
exec "$REAL_GIT" "$@"
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/git"
  export REAL_GIT="$(command -v git)"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"

  export STUB_FAIL=ls-files
  check
  echo "$status: $output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fatal: stub boom in ls-files"* ]]
  [[ "$output" == *"STOP: cannot check whether .prp is tracked"* ]]

  export STUB_FAIL=check-ignore
  check
  echo "$status: $output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"fatal: stub boom in check-ignore"* ]]
  [[ "$output" == *"WARNING: cannot check whether .prp is ignored (git exit 128)"* ]]
}

# state: the index, its file and every work-tree file (planted scripts included)
state() {
  git ls-files -s
  git hash-object --no-filters .git/index
  find . -path ./.git -prune -o -print | LC_ALL=C sort
  find . -path ./.git -prune -o -type f -exec git hash-object --no-filters {} +
}

@test "E12: nothing is changed and nothing under .prp runs" {
  mkdir -p .prp/scripts
  local s
  for s in prp-validate.sh install.sh prp-preflight.sh; do
    printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/ran" > ".prp/scripts/$s"
    chmod +x ".prp/scripts/$s"
  done
  local before

  echo '/.prp' >> .git/info/exclude   # ignored: the passing path
  before="$(state)"
  check
  [ "$output" = "$OK_LINE" ]
  [ "$(state)" = "$before" ]

  git add -f .prp                     # tracked: the refusing path
  before="$(state)"
  check
  stopped
  [ "$(state)" = "$before" ]

  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "E13: run from a subdirectory gives the same verdict" {
  link_prp
  git add .prp && git commit -q -m link
  mkdir sub
  cd sub
  check
  stopped
}

@test "E15: a rebase onto a base that tracks .prp turns the same fence to STOP" {
  git branch -M main
  git checkout -q -b feature
  git commit -q --allow-empty -m work
  git checkout -q main
  mkdir .prp && echo a > .prp/a
  git add .prp && git commit -q -m "track .prp"
  git checkout -q feature
  check
  warned "is not installed here"
  git rebase -q main
  check
  stopped
}

# rechecked <file> <implementation heading>: the re-check line and its checkpoint item
# both sit after the base sync and before the implementation phase
rechecked() {
  [ -f "$1" ] || { echo "missing: $1"; return 1; }
  awk -v h="$2" '
    index($0, "git pull --rebase origin main") == 1 && !s { s = NR }
    s && index($0, "**Re-check `.prp`:**") == 1 && !r { r = NR }
    r && index($0, "- [ ] `.prp` re-checked after the sync") == 1 && !c { c = NR }
    index($0, h) == 1 && !i { i = NR }
    END { exit !(s && r && c && i && s < r && c < i) }
  ' "$1" || { echo "no re-check between the sync and '$2' in $1"; return 1; }
}

@test "E16: implement and issue-fix re-check after the base sync, before implementing" {
  local name heading f
  for name in implement issue-fix; do
    case "$name" in
      implement) heading="## Phase 3:" ;;
      issue-fix) heading="## Phase 4:" ;;
    esac
    for f in "prompts/$name.md" "adapters/claude-code/prp-$name.md" \
             "adapters/codex/prp-$name/SKILL.md" "adapters/gemini/$name.toml" \
             "adapters/opencode/$name.md" "adapters/thclaws/prp-$name/SKILL.md"; do
      rechecked "$ROOT/$f" "$heading"
    done
  done
}

@test "E17: a worktree made from a main that tracks .prp is refused after the outer check passed" {
  git branch -M main
  git checkout -q -b outer
  git checkout -q main
  mkdir .prp && echo a > .prp/a
  git add .prp && git commit -q -m "track .prp"
  git checkout -q outer
  check
  warned "is not installed here"
  git worktree add -q "$BATS_TEST_TMPDIR/wt" -b feature/x main
  cd "$BATS_TEST_TMPDIR/wt"
  check
  stopped
}

# refusal_is_terminal <implement file>: each of its two refusal sites, taken on its own,
# tells the child to end with STOPPED: tracked-prp and to write nothing
refusal_is_terminal() {
  [ -f "$1" ] || { echo "missing: $1"; return 1; }
  local first recheck site
  first="$(awk 'index($0, "## Phase 0.0:") == 1 {f=1} f && /^```bash$/ {exit} f' "$1")"
  recheck="$(awk 'index($0, "**Re-check `.prp`:**") == 1' "$1")"
  for site in first recheck; do
    [[ "${!site}" == *'`STOPPED: tracked-prp — '* && "${!site}" == *"write no report and no review context"* ]] ||
      { echo "the $site refusal is not terminal in $1"; return 1; }
  done
}

# parent_stops <run-all file>: Step 3's STOPPED: rule skips 3.1 and 3.2 and comes before them
parent_stops() {
  [ -f "$1" ] || { echo "missing: $1"; return 1; }
  awk '
    index($0, "### Step 3: IMPLEMENT") == 1 { s = NR }
    s && index($0, "**Hard STOP — `STOPPED:` output**") == 1 && !r {
      if (index($0, "do NOT proceed to Step 3.1") && index($0, "do NOT run the Step 3.2")) r = NR
    }
    index($0, "**TRANSITION**: Implement succeeded") == 1 && !t { t = NR }
    index($0, "#### 3.1 ") == 1 && !a { a = NR }
    index($0, "#### 3.2 ") == 1 && !b { b = NR }
    END { exit !(s && r && t && a && b && r < t && r < a && r < b) }
  ' "$1" || { echo "run-all does not stop before 3.1/3.2 in $1"; return 1; }
}

@test "E18: implement's refusal is the STOPPED: result run-all treats as terminal" {
  local pair
  for pair in \
    "prompts/implement.md prompts/run-all.md" \
    "adapters/claude-code/prp-implement.md adapters/claude-code/prp-run-all.md" \
    "adapters/codex/prp-implement/SKILL.md adapters/codex/prp-run-all/SKILL.md" \
    "adapters/gemini/implement.toml adapters/gemini/run-all.toml" \
    "adapters/opencode/implement.md adapters/opencode/run-all.md" \
    "adapters/thclaws/prp-implement/SKILL.md adapters/thclaws/prp-run-all/SKILL.md"; do
    refusal_is_terminal "$ROOT/${pair% *}"
    parent_stops "$ROOT/${pair#* }"
  done
}

# worktree_stop_is_terminal <implement file>: the STOPPED: rule follows the worktree-creation
# fence, before the base sync, and tells the child to write nothing
worktree_stop_is_terminal() {
  [ -f "$1" ] || { echo "missing: $1"; return 1; }
  awk '
    index($0, "**Worktree creation (when on main):**") == 1 && !s { s = NR }
    s && $0 == "```bash" && !o { o = NR }
    o && $0 == "```" && !c { c = NR }
    c && !r && index($0, "`STOPPED: worktree-setup — ") &&
      index($0, "write no report and no review context") { r = NR }
    index($0, "### 2.3 Sync with Remote") == 1 && !x { x = NR }
    END { exit !(s && c && r && x && r < x) }
  ' "$1" || { echo "no terminal worktree-setup rule between the fence and 2.3 in $1"; return 1; }
}

@test "E19: implement's failed worktree step is a STOPPED: result" {
  local f
  for f in prompts/implement.md adapters/claude-code/prp-implement.md \
           adapters/codex/prp-implement/SKILL.md adapters/gemini/implement.toml \
           adapters/opencode/implement.md adapters/thclaws/prp-implement/SKILL.md; do
    worktree_stop_is_terminal "$ROOT/$f"
  done
}

@test "E14: the three prompts carry one identical fence, before any work" {
  local prompt heading before want="" got
  for prompt in implement run-all issue-fix; do
    case "$prompt" in
      implement) heading="## Phase 0.0"; before="## Phase 0: DETECT" ;;
      run-all)   heading="## Step 0.4";  before="## Step 0.5" ;;
      issue-fix) heading="## Step 0.4";  before="## Phase 1: LOAD" ;;
    esac
    got="$(fence "$ROOT/prompts/$prompt.md" "$heading")"
    want="${want:-$got}"
    [ "$got" = "$want" ]
    [ "$(fence "$ROOT/adapters/claude-code/prp-$prompt.md" "$heading")" = "$want" ]
    [ "$(fence "$ROOT/adapters/codex/prp-$prompt/SKILL.md" "$heading")" = "$want" ]
    awk -v h="$heading" -v b="$before" '
      index($0, h) == 1 && !hl { hl = NR }
      index($0, b) == 1 && !bl { bl = NR }
      END { exit !(hl && bl && hl < bl) }
    ' "$ROOT/prompts/$prompt.md"
  done
}
