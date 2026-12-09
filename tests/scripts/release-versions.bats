#!/usr/bin/env bats

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    load ../helpers/release-versions
    root="$BATS_TEST_TMPDIR/r"
    manifest=adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json
}

mkcopy() {
    mkdir -p "$root/${manifest%/*}"
    cp "$framework/CHANGELOG.md" "$framework/README.md" "$root/"
    cp "$framework/$manifest" "$root/$manifest"
}

expect_failure() {
    run release_versions_check "$root"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$1"* ]]
}

@test "repository release versions agree" {
    run release_versions_check "$framework"
    printf '%s\n' "$output"
    [ "$status" -eq 0 ]
    [[ "$output" == 'ok '* ]]
}

@test "a different CHANGELOG release fails against the other carriers" {
    mkcopy
    printf '## [999.999.999]\n' > "$root/CHANGELOG.md"
    readme_version=$(sed -n 's/^\*\*Latest release:\*\* v\([0-9.]*\).*/\1/p' "$framework/README.md")
    expect_failure "MISMATCH README.md: $readme_version (CHANGELOG.md: 999.999.999)"
    [[ $output == *"MISMATCH $manifest: "*"(CHANGELOG.md: 999.999.999)"* ]]
}

@test "a different README release names README.md" {
    mkcopy
    printf '**Latest release:** v999.999.999\n' > "$root/README.md"
    expect_failure 'MISMATCH README.md: 999.999.999'
}

@test "a different manifest release names plugin.json" {
    mkcopy
    printf '{"version":"999.999.999"}\n' > "$root/$manifest"
    expect_failure "MISMATCH $manifest: 999.999.999"
}

@test "CHANGELOG without a released heading fails" {
    mkcopy
    printf '## [Unreleased]\n' > "$root/CHANGELOG.md"
    expect_failure 'MISSING CHANGELOG.md'
}

@test "README rejects missing, duplicate, and malformed release lines" {
    mkcopy
    printf 'No release here\n' > "$root/README.md"
    expect_failure 'MISSING README.md'
    printf '**Latest release:** v2.15.2\n**Latest release:** unknown\n' > "$root/README.md"
    expect_failure 'AMBIGUOUS README.md'
    printf '**Latest release:** v2.15.2-rc.1\n' > "$root/README.md"
    expect_failure 'MISSING README.md'
}

@test "manifest rejects missing, invalid, and ambiguous versions" {
    mkcopy
    for bad in '{}' '{broken' '{"version":2}' '{"version":"2.15.2","version":"2.15.2"}'; do
        printf '%s\n' "$bad" > "$root/$manifest"
        expect_failure "MISSING $manifest"
    done
}

@test "CHANGELOG skips Unreleased and uses the first numeric release" {
    mkcopy
    printf '## [Unreleased]\n\n## [2.15.2] — 2026-12-02\n## [2.15.1]\n' > "$root/CHANGELOG.md"
    printf '**Latest release:** v2.15.2 — see CHANGELOG\n' > "$root/README.md"
    printf '{"version":"2.15.2"}\n' > "$root/$manifest"
    run release_versions_check "$root"
    [ "$status" -eq 0 ]
    [ "$output" = 'ok 2.15.2' ]
}

@test "CHANGELOG top heading that is not X.Y.Z fails and never falls through" {
    mkcopy
    printf '**Latest release:** v2.15.2 — see CHANGELOG\n' > "$root/README.md"
    printf '{"version":"2.15.2"}\n' > "$root/$manifest"
    for top in '## [2.16.0-rc.1]' '## [2.16]' '## [v2.15.2]' '## [2.15.2]x' '## [unreleased]' '## [Unreleasedx]'; do
        printf '## [Unreleased]\n\n%s\n\n## [2.15.2] — 2026-12-02\n' "$top" > "$root/CHANGELOG.md"
        expect_failure 'MISSING CHANGELOG.md'
    done
}

@test "CHANGELOG ignores a bracketless heading above the first release" {
    mkcopy
    printf '## Breaking Change Policy\n\n## [2.15.2] — 2026-12-02\n' > "$root/CHANGELOG.md"
    printf '**Latest release:** v2.15.2 — see CHANGELOG\n' > "$root/README.md"
    printf '{"version":"2.15.2"}\n' > "$root/$manifest"
    run release_versions_check "$root"
    [ "$status" -eq 0 ]
    [ "$output" = 'ok 2.15.2' ]
}
