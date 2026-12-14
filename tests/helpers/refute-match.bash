# Assert that grep scanned the input without finding a match.
refute_match() {
    local -a options=()
    local allowed='^-[rFEixwv]+$' status=0
    while (( $# )); do
        if [[ $1 == -- ]]; then
            shift
            break
        elif [[ $1 =~ $allowed ]]; then
            options+=("$1")
            shift
        elif [[ $1 == -* ]]; then
            printf 'refute_match: unsupported option %s\n' "$1" >&2
            return 1
        else
            break
        fi
    done
    if (( ! $# )); then
        printf 'refute_match: missing pattern\n' >&2
        return 1
    fi
    local pattern=$1
    shift

    grep "${options[@]}" -- "$pattern" "$@" >/dev/null || status=$?
    case "$status" in
        1) return 0 ;;
        0) printf 'unexpected match: %s in %s\n' "$pattern" "$*" >&2 ;;
        *) printf 'grep error (status %s) scanning %s\n' "$status" "$*" >&2 ;;
    esac
    return 1
}
