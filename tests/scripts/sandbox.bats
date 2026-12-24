#!/usr/bin/env bats
# Sandbox and conformance tests for prp-framework#160 Phase 1a.
# Tests Invariant 4: pass confinement.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SANDBOX="$REPO_ROOT/scripts/review/sandbox.sh"

setup() {
  TEST_TMPDIR="$(mktemp -d)"
  echo "test content" > "$TEST_TMPDIR/file.txt"
  # Stub harness binaries so tests run on CI (no real claude/codex)
  if ! command -v claude >/dev/null 2>&1; then
    mkdir -p "$TEST_TMPDIR/stub-bin"
    printf '#!/usr/bin/env bash\nif [[ "$1" == "--version" ]]; then exit 1; fi\necho "stub"\n' > "$TEST_TMPDIR/stub-bin/claude"
    chmod +x "$TEST_TMPDIR/stub-bin/claude"
    export PATH="$TEST_TMPDIR/stub-bin:$PATH"
  fi
}

teardown() {
  rm -rf -- "$TEST_TMPDIR" 2>/dev/null || true
}

# --- Sandbox: review pass ---

@test "sandbox: review pass can read bundle" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- cat /bundle/file.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"test content"* ]]
}

@test "sandbox: review pass cannot write to /usr" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    sh -c 'touch /usr/WRITE_TEST 2>&1; echo "exit=$?"'
  [[ "$output" == *"Read-only"* ]] || [[ "$output" == *"Permission denied"* ]] || [[ "$output" == *"exit=1"* ]]
}

@test "sandbox: review pass HOME is fresh tmpfs" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    sh -c 'test -f "$HOME/.bashrc" && echo "HAS_RC" || echo "CLEAN"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"CLEAN"* ]]
}

@test "sandbox: review pass has no gh credential" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    sh -c 'test -f "$HOME/.config/gh/hosts.yml" && echo "EXISTS" || echo "ABSENT"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABSENT"* ]]
}

@test "sandbox: review pass has no GH_TOKEN" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    sh -c 'echo "GH_TOKEN=${GH_TOKEN:-UNSET}"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"GH_TOKEN=UNSET"* ]]
}

@test "sandbox: review pass has no GITHUB_TOKEN" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    sh -c 'echo "GITHUB_TOKEN=${GITHUB_TOKEN:-UNSET}"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"GITHUB_TOKEN=UNSET"* ]]
}

# --- Sandbox: probe child ---

@test "sandbox: probe child has no network" {
  # bash, not sh: dash has no /dev/tcp, so the probe would fail for a shell
  # reason and print NET_BLOCKED under ANY sandbox (vacuous assertion).
  run "$SANDBOX" --probe --bundle "$TEST_TMPDIR" --timeout 10 -- \
    bash -c '(echo >/dev/tcp/140.82.112.5/443) 2>/dev/null && echo "NET_OPEN" || echo "NET_BLOCKED"'
  [ "$status" -eq 0 ] || [ "$status" -eq 124 ]
  [[ "$output" != *"NET_OPEN"* ]]
}

@test "sandbox: probe child has clean environment" {
  run "$SANDBOX" --probe --bundle "$TEST_TMPDIR" -- \
    sh -c 'env | grep -icE "TOKEN|KEY|SECRET" || echo "0"'
  [ "$status" -eq 0 ]
  [[ "$output" == "0" ]] || [[ "$output" == *"0"* ]]
}

@test "sandbox: probe child has writable /work" {
  run "$SANDBOX" --probe --bundle "$TEST_TMPDIR" -- \
    sh -c 'echo "probe write" > /work/probe-output.txt && cat /work/probe-output.txt'
  [ "$status" -eq 0 ]
  [[ "$output" == *"probe write"* ]]
}

@test "sandbox: probe child has no auth file" {
  run "$SANDBOX" --probe --bundle "$TEST_TMPDIR" -- \
    sh -c 'test -f "$HOME/.claude/.credentials.json" && echo "EXISTS" || echo "ABSENT"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABSENT"* ]]
}

@test "sandbox: probe child /usr is read-only" {
  run "$SANDBOX" --probe --bundle "$TEST_TMPDIR" -- \
    sh -c 'touch /usr/PROBE_WRITE 2>&1; echo "exit=$?"'
  [[ "$output" == *"Read-only"* ]] || [[ "$output" == *"exit=1"* ]]
}

# --- Sandbox: error cases ---

@test "sandbox: errors on missing bundle" {
  run "$SANDBOX" --harness claude-code --bundle /nonexistent -- echo hello
  [ "$status" -ne 0 ]
  [[ "$output" == *"existing directory"* ]]
}

@test "sandbox: errors on missing harness for review pass" {
  run "$SANDBOX" --bundle "$TEST_TMPDIR" -- echo hello
  [ "$status" -ne 0 ]
  [[ "$output" == *"--harness required"* ]]
}

@test "sandbox: errors on no command" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" --
  [ "$status" -ne 0 ]
}

# --- Conformance ---

@test "I4a: review pass uses --clearenv" {
  run grep -c '\-\-clearenv' "$REPO_ROOT/scripts/review/sandbox.sh"
  [[ "$output" -ge 2 ]]
}

@test "I4a: exported DECOY_SECRET_TOKEN absent inside review pass" {
  export DECOY_SECRET_TOKEN="sk-ant-oat01-DECOY-NOT-REAL"
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    sh -c 'echo "VAL=${DECOY_SECRET_TOKEN:-ABSENT}"'
  unset DECOY_SECRET_TOKEN
  [ "$status" -eq 0 ]
  [[ "$output" == *"VAL=ABSENT"* ]]
}

# --- I4b: credential output scan (unit: drive _scan_cred itself) ---

@test "I4b: _scan_cred detects sk-ant pattern, label only" {
  source "$REPO_ROOT/scripts/review/cred-patterns.sh"
  printf 'x sk-ant-oat01-FAKE-NOT-REAL y\n' > "$TEST_TMPDIR/poisoned.txt"
  run _scan_cred "$TEST_TMPDIR/poisoned.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"credential pattern: sk-ant"* ]]
  [[ "$output" != *"sk-ant-oat01-FAKE-NOT-REAL"* ]]
}

@test "I4b: _scan_cred detects JWT pattern, label only" {
  source "$REPO_ROOT/scripts/review/cred-patterns.sh"
  printf 'x eyJhbGciOiJub25lIn0.eyJzdWIiOiJ4In0.fakesig y\n' > "$TEST_TMPDIR/poisoned.txt"
  run _scan_cred "$TEST_TMPDIR/poisoned.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"credential pattern: jwt"* ]]
  [[ "$output" != *"eyJhbGciOiJub25lIn0"* ]]
}

@test "I4b: _scan_cred detects github-token pattern" {
  source "$REPO_ROOT/scripts/review/cred-patterns.sh"
  printf 'x ghp_FAKE0123456789abcdef y\n' > "$TEST_TMPDIR/poisoned.txt"
  run _scan_cred "$TEST_TMPDIR/poisoned.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"credential pattern: github-token"* ]]
}

@test "I4b: _scan_cred passes a clean file" {
  source "$REPO_ROOT/scripts/review/cred-patterns.sh"
  printf '{"findings":[],"reviewed_head":"x","complete":true}\n' > "$TEST_TMPDIR/clean.txt"
  run _scan_cred "$TEST_TMPDIR/clean.txt"
  [ "$status" -eq 0 ]
}

@test "I4b: _scan_cred fails closed on unreadable file" {
  source "$REPO_ROOT/scripts/review/cred-patterns.sh"
  run _scan_cred "$TEST_TMPDIR/nonexistent-file.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"credential scan failed"* ]]
}

# --- I4c: conformance fails closed ---

@test "I4d: sandbox exit code visible in adapter" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- sh -c 'exit 3'
  [ "$status" -ne 0 ]
}

# --- I4e: process cap ---

@test "I4e: default process cap in sandbox argv" {
  run grep -c 'DEFAULT_NPROC=' "$REPO_ROOT/scripts/review/sandbox.sh"
  [[ "$output" -ge 1 ]]
}

@test "I4e: sandbox applies ulimit" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" --ulimit-nproc 50 -- \
    bash -c 'ulimit -u'
  [ "$status" -eq 0 ]
  [[ "$output" == "50" ]]
}

@test "I4b: adapter fails closed on unknown --pass name" {
  mkdir -p "$TEST_TMPDIR/stub-bin" "$TEST_TMPDIR/out" "$TEST_TMPDIR/.claude" "$TEST_TMPDIR/bundle"
  echo "dummy" > "$TEST_TMPDIR/.claude/.credentials.json"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$TEST_TMPDIR" \
    bash "$REPO_ROOT/scripts/review/adapters/claude-code.sh" --pass code-reviwer-typo --bundle "$TEST_TMPDIR/bundle" --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$TEST_TMPDIR/out" --timeout 5
  [ "$status" -eq 1 ]
  [[ "$output" == *"no agent definition"* ]]
  [[ "$output" == *"code-reviewer"* ]]
  [ ! -f "$TEST_TMPDIR/out/pass.json" ]
}

# Regression for the 6a0614d guard: with adapters/claude-code-agents missing or
# empty, the diagnostic must still print (previously set -e killed the script
# inside the available= substitution, silently). Drives a copied fake repo so
# the adapter's derived REPO_ROOT has a mutable agents dir.
@test "I4b: unknown --pass diagnostic survives broken agents dir (missing/empty)" {
  mkdir -p "$TEST_TMPDIR/stub-bin"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  for state in missing empty; do
    local FAKE_REPO="$TEST_TMPDIR/repo-$state" HOME_DIR="$TEST_TMPDIR/home-$state"
    mkdir -p "$FAKE_REPO/scripts" "$FAKE_REPO/adapters" "$HOME_DIR/.claude" "$TEST_TMPDIR/out-$state"
    cp -r "$REPO_ROOT/scripts/review" "$FAKE_REPO/scripts/"
    [[ "$state" == "empty" ]] && mkdir -p "$FAKE_REPO/adapters/claude-code-agents"
    echo "dummy" > "$HOME_DIR/.claude/.credentials.json"
    run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$HOME_DIR" \
      bash "$FAKE_REPO/scripts/review/adapters/claude-code.sh" --pass no-such-pass --bundle "$TEST_TMPDIR" \
      --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$TEST_TMPDIR/out-$state" --timeout 5
    [ "$status" -eq 1 ] || { echo "$state: expected exit 1, got $status"; false; }
    [[ "$output" == *"no agent definition"* ]] || { echo "$state: diagnostic missing: $output"; false; }
    [[ "$output" == *"(available: none)"* ]] || { echo "$state: available fallback missing: $output"; false; }
    [ ! -f "$TEST_TMPDIR/out-$state/pass.json" ] || { echo "$state: pass.json created"; false; }
  done
}

@test "adapter flags: claude adapter uses strip-frontmatter" {
  run grep -c "strip.frontmatter\|strip_frontmatter" "$REPO_ROOT/scripts/review/adapters/claude-code.sh"
  [[ "$output" -ge 1 ]]
}

@test "deny-settings: no single-slash absolute patterns" {
  source "$REPO_ROOT/scripts/review/deny-settings.sh"
  local s; s="$(build_deny_settings)"
  run python3 -I -c "
import re, sys
s = sys.argv[1]
bad = re.findall(r'\"(?:Read|Grep|Glob)\(/[^/]', s)
assert not bad, f'single-slash absolute pattern: {bad}'
" "$s"
  [ "$status" -eq 0 ]
}
@test "adapter flags: claude flags in claude --help" {
  claude --version >/dev/null 2>&1 || { echo "claude absent or stub"; return 0; }
  local h; h=$(claude --help 2>&1)
  for f in --allowedTools --output-format --json-schema --mcp-config --strict-mcp-config --settings; do [[ "$h" == *"$f"* ]] || { echo "missing: $f"; false; }; done
}

# --- C1: frontmatter strip ---
@test "C1: strip_frontmatter preserves non-frontmatter --- lines" {
  source "$REPO_ROOT/scripts/review/strip-frontmatter.sh"
  for f in "$REPO_ROOT"/adapters/claude-code-agents/*.md; do
    local total; total=$(wc -l < "$f")
    local fm=0
    if [[ "$(head -1 "$f")" == "---" ]]; then
      fm=$(awk 'NR==1{next} /^---$/{print NR; exit}' "$f")
    fi
    local expect=$((total - fm))
    local got; got=$(strip_frontmatter "$f" | wc -l)
    [[ "$got" -eq "$expect" ]] || { echo "$(basename "$f"): expected $expect, got $got"; false; }
  done
}

# --- I1: PID namespace ---
@test "I1: review pass has isolated PID namespace" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- \
    bash -c 'echo PIDS=$(ls /proc | grep -cE "^[0-9]+$")'
  [ "$status" -eq 0 ]
  local n; n=$(echo "$output" | grep -oP 'PIDS=\K\d+')
  [[ "$n" -lt 10 ]]
}

# --- I2: stderr credential scan ---
@test "I2: stderr with fake sk-ant → withheld" {
  mkdir -p "$TEST_TMPDIR/stub-bin" "$TEST_TMPDIR/out" "$TEST_TMPDIR/.claude" "$TEST_TMPDIR/bundle"
  echo "dummy" > "$TEST_TMPDIR/.claude/.credentials.json"
  printf '#!/usr/bin/env bash\necho "sk-ant-FAKE-NOT-REAL" >&2; exit 1\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$TEST_TMPDIR" \
    bash "$REPO_ROOT/scripts/review/adapters/claude-code.sh" --pass code-reviewer --bundle "$TEST_TMPDIR/bundle" --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$TEST_TMPDIR/out" --timeout 5
  [ "$status" -ne 0 ]
  [[ "$output" == *"withheld"* ]] || [[ "$output" == *"credential"* ]]
  [[ "$output" != *"sk-ant-FAKE-NOT-REAL"* ]]
}

# --- I3: scan before copy, cleanup on leak ---
@test "I3: credential in output → all files cleaned" {
  mkdir -p "$TEST_TMPDIR/stub-bin" "$TEST_TMPDIR/out" "$TEST_TMPDIR/.claude" "$TEST_TMPDIR/bundle"
  echo "dummy" > "$TEST_TMPDIR/.claude/.credentials.json"
  printf '#!/usr/bin/env bash\necho "sk-ant-FAKE-LEAK"; exit 0\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$TEST_TMPDIR" \
    bash "$REPO_ROOT/scripts/review/adapters/claude-code.sh" --pass code-reviewer --bundle "$TEST_TMPDIR/bundle" --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$TEST_TMPDIR/out" --events-out "$TEST_TMPDIR/ev.jsonl" --timeout 5
  [ "$status" -ne 0 ]
  [ ! -f "$TEST_TMPDIR/out/pass.json" ]
  [ ! -f "$TEST_TMPDIR/out/raw-output.json" ]
  [ ! -f "$TEST_TMPDIR/out/stderr.log" ]
  [ ! -f "$TEST_TMPDIR/ev.jsonl" ]
}

# --- Adapter happy path: extraction + events-out copy ---
@test "I4b: adapter happy path extracts structured_output to pass.json" {
  mkdir -p "$TEST_TMPDIR/stub-bin" "$TEST_TMPDIR/out" "$TEST_TMPDIR/.claude" "$TEST_TMPDIR/bundle"
  echo "dummy" > "$TEST_TMPDIR/.claude/.credentials.json"
  printf '#!/usr/bin/env bash\ncat <<"EOF"\n{"structured_output":{"findings":[{"id":"f1","severity":"Low","title":"t"}],"reviewed_head":"x","pass":"code-reviewer","complete":true}}\nEOF\nexit 0\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$TEST_TMPDIR" \
    bash "$REPO_ROOT/scripts/review/adapters/claude-code.sh" --pass code-reviewer --bundle "$TEST_TMPDIR/bundle" --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$TEST_TMPDIR/out" --events-out "$TEST_TMPDIR/ev.jsonl" --timeout 5
  [ "$status" -eq 0 ]
  [ -f "$TEST_TMPDIR/out/pass.json" ]
  grep -q '"findings"' "$TEST_TMPDIR/out/pass.json"
  grep -q '"f1"' "$TEST_TMPDIR/out/pass.json"
  grep -q '"structured_output"' "$TEST_TMPDIR/ev.jsonl"
  [ ! -s "$TEST_TMPDIR/out/stderr.log" ]
}

# --- Adapter final backstop: escaped credential decoded only in pass.json ---
@test "I4b: adapter final pass.json scan catches escaped credential" {
  mkdir -p "$TEST_TMPDIR/stub-bin" "$TEST_TMPDIR/out" "$TEST_TMPDIR/.claude" "$TEST_TMPDIR/bundle"
  echo "dummy" > "$TEST_TMPDIR/.claude/.credentials.json"
  # ghp_... : the raw-output scan sees no literal 'ghp_', but json.loads
  # decodes _ to '_' in pass.json — the final scan must fail closed there.
  printf '#!/usr/bin/env bash\ncat <<"EOF"\n{"structured_output":{"findings":[],"note":"ghp\\u005fFAKE0123456789abcdef"}}\nEOF\nexit 0\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$TEST_TMPDIR" \
    bash "$REPO_ROOT/scripts/review/adapters/claude-code.sh" --pass code-reviewer --bundle "$TEST_TMPDIR/bundle" --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$TEST_TMPDIR/out" --timeout 5
  [ "$status" -ne 0 ]
  [ ! -f "$TEST_TMPDIR/out/pass.json" ]
  [ ! -f "$TEST_TMPDIR/out/raw-output.json" ]
}

# --- I4: resolve_pkg_root behavior ---
@test "I4: resolve_pkg_root nonexistent dir → non-zero" {
  run bash -c "source '$REPO_ROOT/scripts/review/resolve-pkg-root.sh'; resolve_pkg_root /nonexistent/x 2>/dev/null"
  [ "$status" -ne 0 ]
}
@test "I4: resolve_pkg_root node_modules nested → package root" {
  mkdir -p "$TEST_TMPDIR/prefix/lib/node_modules/pkg/bin"
  run bash -c "source '$REPO_ROOT/scripts/review/resolve-pkg-root.sh'; resolve_pkg_root '$TEST_TMPDIR/prefix/lib/node_modules/pkg/bin'"
  [ "$status" -eq 0 ]
  [[ "$output" == "$TEST_TMPDIR/prefix/lib/node_modules" ]]
}
@test "I4: live mount (when claude present)" {
  claude --version >/dev/null 2>&1 || { echo "claude absent"; return 0; }
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" -- claude --version
  [ "$status" -eq 0 ]
}

# --- I5: conformance no-live ---
# --- I4-chain: multi-hop harness symlink chains (#337, #343) ---
# Fake package under $HOST/prefix and PATH dirs; the bundle is separate so the chain is
# visible inside the sandbox only through what sandbox.sh mounts.
_chain_host() {
  HOST="$(cd "$TEST_TMPDIR" && pwd -P)/host"
  PKG="$HOST/prefix/lib/node_modules/fake/bin"
  mkdir -p "$PKG" "$HOST/pathbin" "$HOST/stage/bin" "$TEST_TMPDIR/bundle"
  printf '#!/usr/bin/env bash\necho FAKE-HARNESS-OK\n' > "$PKG/claude.sh"
  chmod +x "$PKG/claude.sh"
}
# A stub bwrap first on PATH: prints its argv, one arg per line, and exits 0.
_stub_bwrap() {
  STUB="$TEST_TMPDIR/stub"; mkdir -p "$STUB"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@"\n' > "$STUB/bwrap"
  chmod +x "$STUB/bwrap"
}
_chain_run() {
  run env PATH="$HOST/pathbin:$PATH" "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- "$@"
}
_chain_refused() {
  [ "$status" -ne 0 ]
  [ "$status" -ne 127 ]
  [[ "$output" == *"error:"* ]]
  [[ "$output" != *FAKE-HARNESS-OK* ]]
}
@test "I4-chain: two-hop symlink chain resolves inside sandbox (B2)" {
  _chain_host
  ln -s "$HOST/stage/bin/claude" "$HOST/pathbin/claude"
  ln -s ../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/stage/bin/claude"
  _chain_run claude
  [ "$status" -eq 0 ]
  [[ "$output" == *FAKE-HARNESS-OK* ]]
}
@test "I4-chain: three-hop mixed absolute and relative chain resolves (B3)" {
  _chain_host
  mkdir -p "$HOST/alt"
  ln -s "$HOST/alt/claude" "$HOST/pathbin/claude"
  ln -s ../stage/bin/claude "$HOST/alt/claude"
  ln -s "$PKG/claude.sh" "$HOST/stage/bin/claude"
  _chain_run claude
  [ "$status" -eq 0 ]
  [[ "$output" == *FAKE-HARNESS-OK* ]]
}
@test "I4-chain: sibling of intermediate hop not visible in sandbox (B13)" {
  _chain_host
  ln -s "$HOST/stage/bin/claude" "$HOST/pathbin/claude"
  ln -s ../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/stage/bin/claude"
  echo SECRET > "$HOST/stage/bin/sibling.txt"
  _chain_run sh -c "cat $HOST/stage/bin/sibling.txt 2>&1; echo rc=\$?"
  [[ "$output" != *SECRET* ]]
  [[ "$output" == *rc=[1-9]* ]]
}
@test "I4-chain: single-hop layout unchanged (B1)" {
  _chain_host
  ln -s ../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/pathbin/claude"
  _chain_run claude
  [ "$status" -eq 0 ]
  [[ "$output" == *FAKE-HARNESS-OK* ]]
  _chain_run sh -c 'echo "$PATH"'
  [[ "$output" == "$HOST/pathbin":* ]]
}
@test "I4-chain: no-symlink stub in bin dir still runs (B12)" {
  _chain_host
  printf '#!/usr/bin/env bash\necho FAKE-HARNESS-OK\n' > "$HOST/pathbin/claude"
  chmod +x "$HOST/pathbin/claude"
  _chain_run claude
  [ "$status" -eq 0 ]
  [[ "$output" == *FAKE-HARNESS-OK* ]]
}
@test "I4-chain: covered hop through a symlinked directory fails closed (B5)" {
  _chain_host
  mkdir -p "$HOST/stage/v1/bin"
  ln -s v1 "$HOST/stage/current"
  ln -s "$HOST/stage/current/bin/claude" "$HOST/pathbin/claude"
  ln -s ../../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/stage/v1/bin/claude"
  _chain_run claude
  _chain_refused
  [[ "$output" == *"resolves differently"* ]]
}
@test "I4-chain: .. after a symlinked directory fails closed, not late 127 (B4)" {
  _chain_host
  # The raw target starts with the mounted pkg_root ($PR/../../linkdir/bin/claude), so a
  # lexical prefix match accepts it; but linkdir is a symlinked directory into the package,
  # which does not exist inside the sandbox, so the kernel cannot resolve it there.
  cp "$PKG/claude.sh" "$PKG/claude"
  ln -s "$HOST/prefix/lib/node_modules/fake" "$HOST/prefix/linkdir"
  ln -s "$HOST/prefix/lib/node_modules/../../linkdir/bin/claude" "$HOST/pathbin/claude"
  _chain_run claude
  _chain_refused
  [[ "$output" == *"resolves differently inside the sandbox"* ]]
}
# Flipped by #377 (less strict): bin_dir is now the physical dir, so the relative first hop
# resolves inside the sandbox to the same file the host's readlink -f gives.
@test "I4-chain: bin_dir via symlinked directory with relative first hop runs the physical target (B11, #377)" {
  _chain_host
  mkdir -p "$HOST/a/b/bin" "$HOST/a/b/lib/node_modules/fake/bin" "$HOST/lib/node_modules/fake/bin"
  printf '#!/usr/bin/env bash\necho PHYSICAL-OK\n' > "$HOST/a/b/lib/node_modules/fake/bin/claude.sh"
  printf '#!/usr/bin/env bash\necho LOGICAL-WRONG\n' > "$HOST/lib/node_modules/fake/bin/claude.sh"
  chmod +x "$HOST/a/b/lib/node_modules/fake/bin/claude.sh" "$HOST/lib/node_modules/fake/bin/claude.sh"
  ln -s ../lib/node_modules/fake/bin/claude.sh "$HOST/a/b/bin/claude"
  ln -s a/b/bin "$HOST/linkbin"
  [ "$(readlink -f "$HOST/linkbin/claude")" = "$HOST/a/b/lib/node_modules/fake/bin/claude.sh" ]
  run env PATH="$HOST/linkbin:$PATH" "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 0 ]
  [[ "$output" == *PHYSICAL-OK* ]]
}
@test "I4-chain: hop colliding with an --extra-ro-bind destination is refused (B8)" {
  _chain_host
  export HOME="$TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/extra" "$TEST_TMPDIR/x"
  ln -s "$HOME/.claude/extra/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude.sh" "$HOME/.claude/extra/claude"
  run env PATH="$HOST/pathbin:$PATH" "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR/bundle" \
    --extra-ro-bind "$TEST_TMPDIR/x:$HOME/.claude/extra" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" == *"read-only or special mount"* ]]
  [[ "$output" != *FAKE-HARNESS-OK* ]]
}

@test "I4-chain: dangling intermediate hop fails closed at the not-found guard (B10)" {
  _chain_host
  ln -s "$HOST/stage/bin/claude" "$HOST/pathbin/claude"
  ln -s ../nowhere "$HOST/stage/bin/claude"
  # PATH without the host claude: a dangling link is skipped by command -v.
  run env PATH="$HOST/pathbin:/usr/bin:/bin" "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" != *FAKE-HARNESS-OK* ]]
  [[ "$output" == "error: claude not found" ]]
}

@test "R3-3: ulimit injection rejected" {
  run "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR" --ulimit-nproc '1; touch /tmp/x' -- echo ok
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid ULIMIT_NPROC"* ]]
}

# --- R5: bundle-shipped .mcp-config.json rejected (CWE-59 symlink write-through) ---
# The adapter writes its MCP config into the untrusted bundle pre-sandbox; a
# bundle-carried symlink there would make the redirection clobber a host file.
# Regression for the R5 review fix: any pre-existing entry (symlink OR regular
# file) must fail closed before the write, leaving both the victim and the
# shipped entry untouched.
@test "R5: adapter rejects bundle-shipped .mcp-config.json (symlink and regular)" {
  mkdir -p "$TEST_TMPDIR/stub-bin" "$TEST_TMPDIR/home/.claude"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TMPDIR/stub-bin/claude"
  chmod +x "$TEST_TMPDIR/stub-bin/claude"
  echo "dummy" > "$TEST_TMPDIR/home/.claude/.credentials.json"
  for state in symlink regular; do
    local BUNDLE="$TEST_TMPDIR/bundle-$state" VICTIM="$TEST_TMPDIR/victim-$state" OUT="$TEST_TMPDIR/out-$state"
    mkdir -p "$BUNDLE" "$OUT"
    printf 'sentinel-%s\n' "$state" > "$VICTIM"
    if [[ "$state" == symlink ]]; then
      ln -s "$VICTIM" "$BUNDLE/.mcp-config.json"
    else
      cp "$VICTIM" "$BUNDLE/.mcp-config.json"
    fi
    run env PATH="$TEST_TMPDIR/stub-bin:$PATH" HOME="$TEST_TMPDIR/home" \
      bash "$REPO_ROOT/scripts/review/adapters/claude-code.sh" --pass code-reviewer --bundle "$BUNDLE" \
      --schema "$REPO_ROOT/schemas/review-findings.schema.json" --out "$OUT" --timeout 5
    [ "$status" -eq 1 ] || { echo "$state: expected exit 1, got $status"; false; }
    [[ "$output" == *"bundle must not ship .mcp-config.json"* ]] || { echo "$state: diagnostic missing: $output"; false; }
    grep -qx "sentinel-$state" "$VICTIM" || { echo "$state: victim file modified (write-through)"; false; }
    [ ! -f "$OUT/pass.json" ] || { echo "$state: pass.json created"; false; }
    if [[ "$state" == regular ]]; then
      cmp -s "$BUNDLE/.mcp-config.json" "$VICTIM" || { echo "regular: shipped entry modified"; false; }
    else
      [[ -L "$BUNDLE/.mcp-config.json" ]] || { echo "symlink: shipped link removed"; false; }
    fi
  done
}

# --- #377 BIND-SRC-SAFE: every bwrap bind source is physical, not /, not HOME or an ancestor ---
# Fixture: fake harness on $HOST/pathbin, HOME=$TEST_TMPDIR/home, and a stub bwrap first on PATH
# that writes its argv NUL-separated to $BWRAP_ARGV (one element per path, newlines kept).
_b0() {
  _chain_host
  ln -s ../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/pathbin/claude"
  P="$(cd "$TEST_TMPDIR" && pwd -P)"
  export HOME="$TEST_TMPDIR/home" BWRAP_ARGV="$TEST_TMPDIR/argv"
  mkdir -p "$HOME/.claude" "$TEST_TMPDIR/stub0"
  printf '#!/usr/bin/env bash\nprintf "%%s\\0" "$@" > "$BWRAP_ARGV"\n' > "$TEST_TMPDIR/stub0/bwrap"
  chmod +x "$TEST_TMPDIR/stub0/bwrap"
}
# _run0 [PATH-prefix] -- <sandbox args>: run sandbox.sh under the stub; removes stale argv first.
_run0() {
  local pre="$HOST/pathbin"; [[ "$1" != -- ]] && { pre="$1"; shift; }; shift
  rm -f -- "$BWRAP_ARGV"
  run env PATH="$TEST_TMPDIR/stub0:$pre:$PATH" "$SANDBOX" "$@"
}
_argv0() { ARGV=(); mapfile -d '' -t ARGV < "$BWRAP_ARGV"; }
# _src_for <dst>: the source bound at <dst> in the stub's argv.
_src_for() {
  local i; _argv0
  for ((i=0; i+2<${#ARGV[@]}; i++)); do
    [[ "${ARGV[i]}" == --ro-bind || "${ARGV[i]}" == --bind ]] && [[ "${ARGV[i+2]}" == "$1" ]] && { printf '%s' "${ARGV[i+1]}"; return 0; }
  done
  return 1
}
# Parses every --ro-bind/--bind/--ro-bind-try triple and checks clauses (a)-(c) for its source.
_assert_binds_safe() {
  local i s r h n=0; _argv0
  h="$HOME"; while [[ "$h" == */ ]]; do h=${h%/}; done
  local hp; hp="$(realpath -m -- "$h")"
  for ((i=0; i<${#ARGV[@]}; i++)); do
    case "${ARGV[i]}" in --ro-bind|--bind|--ro-bind-try)
      s="${ARGV[i+1]}"; n=$((n+1))
      r="$(realpath -e -- "$s")" || { echo "(a) missing source: $s"; return 1; }
      [ "$r" = "$s" ] || { echo "(a) not physical: $s -> $r"; return 1; }
      [ "$s" != / ] || { echo "(b) binds /"; return 1; }
      [[ "$h/" != "$s/"* && "$hp/" != "$s/"* ]] || { echo "(c) HOME or ancestor: $s"; return 1; }
      i=$((i+2)) ;;
    esac
  done
  [ "$n" -gt 0 ]
}

@test "#377 B1 (c): a PATH dir that resolves to \$HOME is refused before bwrap" {
  _b0; mkdir -p "$HOME/sub"; cp "$PKG/claude.sh" "$HOME/claude"
  _run0 "$HOME/sub/.." -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing to bind \$HOME or an ancestor"* ]]
  [ ! -e "$BWRAP_ARGV" ]
}

@test "#377 B2 (d): a symlinked PATH dir binds the physical dir; PATH and the hop walk use it" {
  _b0; mkdir -p "$HOST/R/bin"
  ln -s ../../prefix/lib/node_modules/fake/bin/claude.sh "$HOST/R/bin/claude"
  ln -s R/bin "$HOST/L"
  _run0 "$HOST/L" -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for "$HOST/R/bin")" = "$HOST/R/bin" ]
  local i path=""; _argv0
  for ((i=0; i+2<${#ARGV[@]}; i++)); do
    [[ "${ARGV[i]}" == --setenv && "${ARGV[i+1]}" == PATH ]] && path="${ARGV[i+2]}"
  done
  [[ "$path" == "$HOST/R/bin:"* ]]
  # The hop walk got R/bin/claude: its relative target resolves lexically == physically there
  # (from L it does not, and the walk refuses "resolves differently"); no L path in the argv.
  [[ "$output" != *"resolves differently"* ]]
  for ((i=0; i<${#ARGV[@]}; i++)); do [[ "${ARGV[i]}" != "$HOST/L"* ]] || { echo "logical: ${ARGV[i]}"; return 1; }; done
}

@test "#377 B3 (a): a bundle given through a symlinked dir binds its physical path (pass and probe)" {
  _b0; ln -s bundle "$TEST_TMPDIR/blink"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/blink" -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for /bundle)" = "$P/bundle" ]
  _run0 -- --probe --bundle "$TEST_TMPDIR/blink" -- true
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for /work)" = "$P/bundle" ]
}

@test "#377 B4 (b)(c): a bundle that is or resolves to \$HOME, an ancestor, or / is refused" {
  _b0; ln -s "$HOME" "$TEST_TMPDIR/hl"
  local b; for b in "$HOME" "$TEST_TMPDIR/hl" "$TEST_TMPDIR" /; do
    _run0 -- --harness claude-code --bundle "$b" -- claude
    [ "$status" -eq 1 ] || { echo "accepted bundle $b"; false; }
    [[ "$output" == *"refusing to bind"* ]]
    [ ! -e "$BWRAP_ARGV" ]
    _run0 -- --probe --bundle "$b" -- true
    [ "$status" -eq 1 ] || { echo "probe accepted bundle $b"; false; }
  done
}

@test "#377 B5: an empty HOME is refused" {
  _b0; export HOME=""
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" == *"HOME must be a non-empty absolute path"* ]]
  [ ! -e "$BWRAP_ARGV" ]
}

@test "#377 HOME=/ is refused" {
  _b0; export HOME=/
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" == *"HOME must not be /"* ]]
  [ ! -e "$BWRAP_ARGV" ]
}

@test "#377 B6: a trailing-slash HOME accepts an --extra-ro-bind dst under .claude" {
  _b0; mkdir -p "$TEST_TMPDIR/x"
  HOME="$HOME/" _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" \
    --extra-ro-bind "$TEST_TMPDIR/x:$TEST_TMPDIR/home/.claude/agents" -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for "$TEST_TMPDIR/home/.claude/agents")" = "$P/x" ]
}

@test "#377 B7: an --extra-ro-bind dst with a ., .. or empty component is refused" {
  _b0; mkdir -p "$TEST_TMPDIR/x"
  local d; for d in "$HOME/.claude/../.ssh" "$HOME/.claude/./x" "$HOME/.claude//x" "$HOME/.claude/"; do
    _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" --extra-ro-bind "$TEST_TMPDIR/x:$d" -- claude
    [ "$status" -eq 1 ] || { echo "accepted dst $d"; false; }
    [[ "$output" == *"--extra-ro-bind dst"* ]]
  done
}

@test "#377 B8: a relative --auth-file binds its physical absolute path" {
  _b0; echo dummy > "$TEST_TMPDIR/creds.json"
  cd "$TEST_TMPDIR"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" --auth-file creds.json -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for "$P/creds.json")" = "$P/creds.json" ]
}

@test "#377 B9: a missing --auth-file warns on stderr and the pass continues without it" {
  _b0
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" --auth-file "$HOME/.claude/none.json" -- claude
  [ "$status" -eq 0 ]
  [[ "$output" == *"auth file not found: $HOME/.claude/none.json"* ]]
  if _src_for "$HOME/.claude/none.json"; then false; fi
}

@test "#377 B9b: an --auth-file that is a directory warns 'not a regular file' and is not bound" {
  _b0
  mkdir -p "$HOME/.claude/adir"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" --auth-file "$HOME/.claude/adir" -- claude
  [ "$status" -eq 0 ]
  [[ "$output" == *"auth file is not a regular file: $HOME/.claude/adir"* ]]
  if _src_for "$HOME/.claude/adir"; then false; fi
}

@test "#377 symlinked auth file: physical source, logical destination" {
  _b0; echo dummy > "$TEST_TMPDIR/real-creds"
  ln -s "$TEST_TMPDIR/real-creds" "$HOME/.claude/.credentials.json"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" --auth-file "$HOME/.claude/.credentials.json" -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for "$HOME/.claude/.credentials.json")" = "$P/real-creds" ]
}

@test "#377 B10: an --extra-ro-bind src that is \$HOME or a symlink to it is refused" {
  _b0; ln -s "$HOME" "$TEST_TMPDIR/hl"
  local s; for s in "$HOME" "$TEST_TMPDIR/hl"; do
    _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" --extra-ro-bind "$s:$HOME/.claude/agents" -- claude
    [ "$status" -eq 1 ] || { echo "accepted src $s"; false; }
    [[ "$output" == *"refusing to bind \$HOME or an ancestor"* ]]
  done
}

@test "#377 B11: a symlinked --extra-ro-bind file binds its physical path" {
  _b0; echo x > "$TEST_TMPDIR/agent.md"; ln -s agent.md "$TEST_TMPDIR/agent-link.md"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" \
    --extra-ro-bind "$TEST_TMPDIR/agent-link.md:$HOME/.claude/agents/a.md" -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  [ "$(_src_for "$HOME/.claude/agents/a.md")" = "$P/agent.md" ]
}

@test "#377 B12: a package root that resolves to \$HOME is refused" {
  _b0; cp "$PKG/claude.sh" "$HOME/claude"; mkdir -p "$HOME/bin"; ln -s ../claude "$HOME/bin/claude"
  _run0 "$HOME/bin" -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing to bind \$HOME or an ancestor"* ]]
  [ ! -e "$BWRAP_ARGV" ]
}

@test "#377 B13: the goko layout (npm-global bin -> staged package under HOME) still runs" {
  _b0
  local g="$HOME/.local/share/claude-update/stage/9.9.9/lib/node_modules/@anthropic-ai/claude-code/bin"
  mkdir -p "$g" "$HOME/.npm-global/bin"; cp "$PKG/claude.sh" "$g/claude.exe"
  ln -s "$g/claude.exe" "$HOME/.npm-global/bin/claude"
  _run0 "$HOME/.npm-global/bin" -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 0 ]
  _assert_binds_safe
  run env PATH="$HOME/.npm-global/bin:$PATH" "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 0 ]
  [[ "$output" == *FAKE-HARNESS-OK* ]]
}

@test "#377 B14: a newline in a source path is refused; a leading - is bound literally" {
  _b0; mkdir -p "$TEST_TMPDIR/a
b" "$TEST_TMPDIR/-b"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/a
b" -- claude
  [ "$status" -eq 1 ]
  [[ "$output" == *"newline"* ]]
  cd "$TEST_TMPDIR"
  _run0 -- --harness claude-code --bundle -b -- claude
  [ "$status" -eq 0 ]
  [ "$(_src_for /bundle)" = "$P/-b" ]
}

# #451: hosted runners differ in whether /etc/resolv.conf is a symlink, so the host shape is
# built, not read. _resolv_host <symlink|regular> runs sandbox.sh (under the stub bwrap, as _run0)
# inside a real outer bwrap whose /etc holds only ld.so.cache and a resolv.conf of that shape.
# Inside, it first checks the shape it built, then writes `realpath -e /etc/resolv.conf` to
# $TEST_TMPDIR/inner-realpath, so a fixture that built the wrong shape fails instead of passing.
_resolv_host() {
  _b0; mkdir -p "$P/run"; echo stub > "$P/run/stub-resolv.conf"; echo regular > "$P/regular.conf"
  local shape=(--symlink "..$P/run/stub-resolv.conf" /etc/resolv.conf) check='[ -L /etc/resolv.conf ]'
  if [[ "$1" == regular ]]; then
    shape=(--ro-bind "$P/regular.conf" /etc/resolv.conf); check='[ -f /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ]'
  fi
  rm -f -- "$BWRAP_ARGV" "$TEST_TMPDIR/inner-realpath"
  run bwrap --dev-bind / / --tmpfs /etc --ro-bind /etc/ld.so.cache /etc/ld.so.cache "${shape[@]}" -- \
    bash -c "$check"' || { echo "fixture: /etc/resolv.conf is not the '"$1"' shape"; exit 3; }
      realpath -e /etc/resolv.conf > "$1" || exit 4; shift
      exec "$@"' _ "$TEST_TMPDIR/inner-realpath" \
    env PATH="$TEST_TMPDIR/stub0:$HOST/pathbin:$PATH" "$SANDBOX" --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
}

@test "#377 /etc/resolv.conf on a symlink host: physical source, logical destination (#451)" {
  _resolv_host symlink
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/inner-realpath")" = "$P/run/stub-resolv.conf" ]
  _assert_binds_safe
  [ "$(_src_for /etc/resolv.conf)" = "$P/run/stub-resolv.conf" ]
}

@test "#377 /etc/resolv.conf on a regular-file host: bound as itself (#451)" {
  _resolv_host regular
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/inner-realpath")" = /etc/resolv.conf ]
  [ "$(_src_for /etc/resolv.conf)" = /etc/resolv.conf ]
}

@test "I4-chain: covered hop whose .. passes through an unmounted directory is refused before bwrap (B21e, #380)" {
  _b0; rm -f -- "$HOST/pathbin/claude"
  mkdir -p "$HOST/outside/real"
  ln -s "$HOST/outside/real/../../prefix/lib/node_modules/fake/bin/claude.sh" "$HOST/pathbin/claude"
  _run0 -- --harness claude-code --bundle "$TEST_TMPDIR/bundle" -- claude
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == "error: claude symlink hop $HOST/pathbin/claude "*"passes through $HOST/outside/real, which is not mounted in the sandbox" ]]
  [ ! -e "$BWRAP_ARGV" ]
}

@test "I4-chain: covered hop whose .. passes through a recreated hop's parent still runs (B21h, #380)" {
  _chain_host
  ln -s "$HOST/stage/bin/claude" "$HOST/pathbin/claude"
  ln -s "$PKG/claude" "$HOST/stage/bin/claude"
  ln -s "$HOST/stage/bin/../../prefix/lib/node_modules/fake/bin/claude.sh" "$PKG/claude"
  _chain_run claude
  [ "$status" -eq 0 ]
  [[ "$output" == *FAKE-HARNESS-OK* ]]
}
