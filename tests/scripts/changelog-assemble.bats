#!/usr/bin/env bats
# Tests for scripts/changelog-assemble.py (prp-framework#362). Every test works on a temp
# fixture root, never on the repository's own CHANGELOG.md or changelog.d/, so no PR is ever
# required to add or format a fragment.
bats_require_minimum_version 1.5.0

setup() {
    framework=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    A="$framework/scripts/changelog-assemble.py"
    load ../helpers/release-versions
    root="$BATS_TEST_TMPDIR/r"
    mkdir -p "$root/changelog.d"
    printf '# Changelog\n\nIntro.\n\n## Breaking Change Policy\n\nPolicy.\n\n## [Unreleased]\n\n## [1.0.0] — 2026-01-01\n\n### Fixed\n- old entry\n' > "$root/CHANGELOG.md"
}

assemble() { run python3 "$A" "$@" --date 2026-12-24 --root "$root"; }

# The run must refuse with exit 1, name <1> on stderr and leave the fixture unchanged.
expect_refused() {
    local before
    before=$(cd "$root" && find . -type f -o -type l | sort | xargs -d '\n' sha256sum)
    run --separate-stderr python3 "$A" 9.9.0 --date 2026-12-24 --root "$root"
    [ "$status" -eq 1 ]
    [[ "$stderr" == "error: "*"$1"* ]]
    [ "$(cd "$root" && find . -type f -o -type l | sort | xargs -d '\n' sha256sum)" = "$before" ]
}

@test "A1: legacy Unreleased entries move under the new release heading" {
    printf '# Changelog\n\n## [Unreleased]\n\n### Fixed\n- legacy one\n- legacy two\n\n## [1.0.0] — 2026-01-01\n\n### Fixed\n- old entry\n' > "$root/CHANGELOG.md"
    assemble 9.9.0
    [ "$status" -eq 0 ]
    [ "$(cat "$root/CHANGELOG.md")" = "$(printf '# Changelog\n\n## [Unreleased]\n\n## [9.9.0] — 2026-12-24\n\n### Fixed\n- legacy one\n- legacy two\n\n## [1.0.0] — 2026-01-01\n\n### Fixed\n- old entry')" ]
    [[ $output == *'assembled 9.9.0: 0 fragment(s), 2 legacy line(s)'* ]]
}

@test "A2: fragments fold in file-name order and are removed, README.md stays" {
    printf '### Fixed\n- from 20\n' > "$root/changelog.d/20-b.md"
    printf '\n### Fixed\n- from 10\n  continued line\n\n' > "$root/changelog.d/10.md"
    printf 'about fragments\n' > "$root/changelog.d/README.md"
    assemble 9.9.0
    [ "$status" -eq 0 ]
    [ "$(sed -n '/^## \[9.9.0\]/,/^## \[1.0.0\]/p' "$root/CHANGELOG.md")" = "$(printf '## [9.9.0] — 2026-12-24\n\n### Fixed\n- from 10\n  continued line\n- from 20\n\n## [1.0.0] — 2026-01-01')" ]
    [ ! -e "$root/changelog.d/10.md" ]
    [ ! -e "$root/changelog.d/20-b.md" ]
    [ -f "$root/changelog.d/README.md" ]
    [[ $output == *'assembled 9.9.0: 2 fragment(s), 0 legacy line(s)'* ]]
}

@test "A3: sections follow Keep a Changelog order, legacy entries before fragments" {
    printf '# C\n\n## [Unreleased]\n\n### Security\n- legacy sec\n\n### Fixed\n- legacy fix\n' > "$root/CHANGELOG.md"
    printf '### Fixed\n- frag fix\n\n### Added\n- frag add\n' > "$root/changelog.d/1.md"
    assemble 9.9.0
    [ "$status" -eq 0 ]
    [ "$(cat "$root/CHANGELOG.md")" = "$(printf '# C\n\n## [Unreleased]\n\n## [9.9.0] — 2026-12-24\n\n### Added\n- frag add\n\n### Fixed\n- legacy fix\n- frag fix\n\n### Security\n- legacy sec')" ]
}

@test "A4: a fragment line that is a level-1 or level-2 heading is refused" {
    printf '### Fixed\n- x\n## [9.9.9]\n' > "$root/changelog.d/1.md"
    expect_refused 'changelog.d/1.md:3'
    printf '# x\n### Fixed\n- x\n' > "$root/changelog.d/1.md"
    expect_refused 'changelog.d/1.md:1'
    printf '### Fixed\n- x\n#### deeper\n' > "$root/changelog.d/1.md"
    expect_refused 'changelog.d/1.md:3'
}

@test "A5: unknown section, text before a heading, empty fragment and empty section are refused" {
    printf '### Notes\n- x\n' > "$root/changelog.d/1.md"
    expect_refused 'only "### <'
    printf -- '- x\n### Fixed\n- y\n' > "$root/changelog.d/1.md"
    expect_refused 'text before the first'
    printf '\n\n' > "$root/changelog.d/1.md"
    expect_refused 'empty fragment'
    printf '### Fixed\n\n### Added\n- y\n' > "$root/changelog.d/1.md"
    expect_refused '"### Fixed" heading has no entry'
    rm -- "$root/changelog.d/1.md"
    printf '# C\n\n## [Unreleased]\nloose note\n\n## [1.0.0]\n' > "$root/CHANGELOG.md"
    expect_refused 'CHANGELOG.md [Unreleased]:1: text before the first'
}

@test "A6: bad version or date, existing version, missing or doubled Unreleased, nothing to release" {
    printf '### Fixed\n- x\n' > "$root/changelog.d/1.md"
    run python3 "$A" 1.2 --root "$root"
    [ "$status" -eq 1 ]
    [[ $output == *'version must be X.Y.Z'* ]]
    run python3 "$A" 9.9.0 --date 2026-13-01 --root "$root"
    [ "$status" -eq 1 ]
    [[ $output == *'--date must be YYYY-MM-DD'* ]]
    printf '# C\n\n## [Unreleased]\n\n## [9.9.0] — 2026-01-01\n' > "$root/CHANGELOG.md"
    expect_refused 'already has a "## [9.9.0]" heading'
    printf '# C\n\n## [1.0.0]\n' > "$root/CHANGELOG.md"
    expect_refused 'found 0'
    printf '# C\n\n## [Unreleased]\n\n## [Unreleased] again\n' > "$root/CHANGELOG.md"
    expect_refused 'found 2'
    rm -- "$root/changelog.d/1.md"
    printf '# C\n\n## [Unreleased]\n\n## [1.0.0]\n' > "$root/CHANGELOG.md"
    expect_refused 'nothing to release'
}

@test "A7: non-md entries and symlinks are refused" {
    printf '### Fixed\n- x\n' > "$root/changelog.d/1.md"
    printf 'note\n' > "$root/changelog.d/x.txt"
    expect_refused 'unexpected entry in changelog.d/ (only *.md fragments): x.txt'
    rm -- "$root/changelog.d/x.txt"
    mkdir "$root/changelog.d/sub.md"
    expect_refused 'fragment is not a regular file'
    rmdir -- "$root/changelog.d/sub.md"
    printf '### Fixed\n- outside\n' > "$BATS_TEST_TMPDIR/outside.md"
    ln -s "$BATS_TEST_TMPDIR/outside.md" "$root/changelog.d/2.md"
    expect_refused 'fragment is not a regular file'
    [ -f "$BATS_TEST_TMPDIR/outside.md" ]
    rm -- "$root/changelog.d/2.md"
    mv -- "$root/CHANGELOG.md" "$BATS_TEST_TMPDIR/real.md"
    ln -s "$BATS_TEST_TMPDIR/real.md" "$root/CHANGELOG.md"
    expect_refused 'CHANGELOG.md is not a regular file'
}

@test "A8: --dry-run prints exactly what a real run writes and changes nothing" {
    printf '### Fixed\n- frag\n' > "$root/changelog.d/1.md"
    cp -- "$root/CHANGELOG.md" "$BATS_TEST_TMPDIR/before.md"
    run --separate-stderr python3 "$A" 9.9.0 --date 2026-12-24 --root "$root" --dry-run
    [ "$status" -eq 0 ]
    [[ $stderr == *"would remove $root/changelog.d/1.md"* ]]
    printf '%s\n' "$output" > "$BATS_TEST_TMPDIR/dry.md"
    cmp -- "$root/CHANGELOG.md" "$BATS_TEST_TMPDIR/before.md"
    [ -f "$root/changelog.d/1.md" ]
    assemble 9.9.0
    [ "$status" -eq 0 ]
    cmp -- "$root/CHANGELOG.md" "$BATS_TEST_TMPDIR/dry.md"
}

@test "A9: release-versions check and the install.sh version grep read the new release" {
    printf '### Fixed\n- frag\n' > "$root/changelog.d/1.md"
    assemble 9.9.0
    [ "$status" -eq 0 ]
    manifest=adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json
    mkdir -p "$root/${manifest%/*}"
    printf '**Latest release:** v9.9.0\n' > "$root/README.md"
    printf '{"version":"9.9.0"}\n' > "$root/$manifest"
    run release_versions_check "$root"
    [ "$status" -eq 0 ]
    [ "$output" = 'ok 9.9.0' ]
    [ "$(grep -oP '## \[\K[0-9]+\.[0-9]+\.[0-9]+' "$root/CHANGELOG.md" | head -1)" = 9.9.0 ]
    [ "$(grep -c '^## \[Unreleased\]$' "$root/CHANGELOG.md")" = 1 ]
}

