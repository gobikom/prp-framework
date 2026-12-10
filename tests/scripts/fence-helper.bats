#!/usr/bin/env bats
# Direct tests for the shared fence() extractor in tests/helpers/fence.bash (#219).

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

setup() {
  # shellcheck source=../helpers/fence.bash
  source "$REPO_ROOT/tests/helpers/fence.bash"
  TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMP"
}

@test "FENCE-MISSING: a missing prompt file returns 1 with the read-failure message" {
  run fence "$TMP/does-not-exist.md" "## Step"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: cannot read prompt text from $TMP/does-not-exist.md"* ]]
}

@test "FENCE-BAD-TOML: an undecodable TOML prompt returns 1 with the read-failure message" {
  printf '%s\n' 'prompt = "unterminated' > "$TMP/bad.toml"
  run fence "$TMP/bad.toml" "## Step"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: cannot read prompt text from $TMP/bad.toml"* ]]
}

@test "FENCE-NO-HEADING: a heading with no bash fence returns 1 with the empty-extraction message" {
  printf '%s\n' '## Other' '```bash' 'echo hi' '```' > "$TMP/p.md"
  run fence "$TMP/p.md" "## Step"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: empty extraction for heading '## Step'"* ]]
}

@test "FENCE-OK: the fence after the heading is returned with {NUMBER} filled in with 7" {
  printf '%s\n' '## Other' '```bash' 'echo no' '```' '## Step' '```bash' 'echo {NUMBER}' '```' > "$TMP/p.md"
  run fence "$TMP/p.md" "## Step"
  [ "$status" -eq 0 ]
  [ "$output" = "echo 7" ]
}

@test "FENCE-TOML-OK: a TOML prompt is decoded before extraction" {
  printf '%s\n' 'prompt = """' '## Step' '```bash' 'echo {NUMBER}' '```' '"""' > "$TMP/p.toml"
  run fence "$TMP/p.toml" "## Step"
  [ "$status" -eq 0 ]
  [ "$output" = "echo 7" ]
}

@test "FENCE-EXTRACT-FAIL: an extraction pipeline that fails returns 1 with the extraction-failed message" {
  printf '%s\n' '## Step' '```bash' 'echo hi' '```' > "$TMP/p.md"
  mkdir -p "$TMP/shim"
  printf '#!/usr/bin/env bash\nexit 2\n' > "$TMP/shim/awk"
  chmod +x "$TMP/shim/awk"
  PATH="$TMP/shim:$PATH" run fence "$TMP/p.md" "## Step"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: extraction failed for heading '## Step' in $TMP/p.md"* ]]
}
