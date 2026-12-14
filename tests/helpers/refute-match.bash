# Assert that grep scanned the input without finding a match.
refute_match() {
    local -a options=(-q)
    if [[ $1 == -r ]]; then
        options+=(-r)
        shift
    fi
    local pattern=$1 status=0
    shift

    grep "${options[@]}" -- "$pattern" "$@" || status=$?
    case "$status" in
        1) return 0 ;;
        0) printf 'unexpected match: %s in %s\n' "$pattern" "$*" >&2 ;;
        *) printf 'grep error (status %s) scanning %s\n' "$status" "$*" >&2 ;;
    esac
    return 1
}
