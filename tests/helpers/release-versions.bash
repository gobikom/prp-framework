# Release carrier consistency check (prp-framework#306), shared by the repo and fixture tests.
release_versions_check() { # <root>
    local root=$1 changelog readme manifest_version
    local manifest=adapters/claude-code-plugin/plugins/prp-core/.codex-plugin/plugin.json
    local version='[0-9]+\.[0-9]+\.[0-9]+'
    local heading="^## \[($version)\]([[:blank:]]|$)"
    local latest='**Latest release:**'
    local release_line="^v($version)([[:blank:]]|$)"
    local failed=0

    # The release heading is the first "## [" heading other than exactly [Unreleased] (#308);
    # a non-X.Y.Z top heading fails closed instead of falling through to an older one.
    local line=
    while IFS= read -r line; do
        [[ $line == '## [Unreleased]' || $line == '## [Unreleased] '* ]] && continue
        break
    done < <(grep -E '^## \[' "$root/CHANGELOG.md" 2>/dev/null)
    if ! [[ $line =~ $heading ]]; then
        echo 'MISSING CHANGELOG.md'
        return 1
    fi
    changelog=${BASH_REMATCH[1]}

    if ! readme=$(grep -E '^\*\*Latest release:\*\*' "$root/README.md" 2>/dev/null); then
        echo 'MISSING README.md'
        failed=1
    elif [[ $readme == *$'\n'* ]]; then
        echo 'AMBIGUOUS README.md'
        failed=1
    elif [[ ${readme#"$latest "} =~ $release_line ]]; then
        readme=${BASH_REMATCH[1]}
        if [[ $readme != "$changelog" ]]; then
            printf 'MISMATCH README.md: %s (CHANGELOG.md: %s)\n' "$readme" "$changelog"
            failed=1
        fi
    else
        echo 'MISSING README.md'
        failed=1
    fi

    if ! manifest_version=$(python3 -I -c '
import json, re, sys

class ObjectPairs(list):
    pass

with open(sys.argv[1], encoding="utf-8") as manifest:
    data = json.load(manifest, object_pairs_hook=ObjectPairs, parse_constant=lambda value: sys.exit(1))
versions = [value for key, value in data if key == "version"] if isinstance(data, ObjectPairs) else []
if len(versions) != 1 or not isinstance(versions[0], str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", versions[0]):
    sys.exit(1)
print(versions[0])
' "$root/$manifest" 2>/dev/null); then
        printf 'MISSING %s\n' "$manifest"
        failed=1
    elif [[ $manifest_version != "$changelog" ]]; then
        printf 'MISMATCH %s: %s (CHANGELOG.md: %s)\n' "$manifest" "$manifest_version" "$changelog"
        failed=1
    fi

    [[ $failed -eq 0 ]] || return 1
    printf 'ok %s\n' "$changelog"
}
