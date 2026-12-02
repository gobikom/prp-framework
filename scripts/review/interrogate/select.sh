#!/usr/bin/env bash
# Invariant: inspect local Git data only; never run code from the reviewed diff.
# Boundaries: forced results bypass Git; only kept paths and added lines are scanned.
# Usage: select.sh --repo DIR --base SHA --head SHA [--interrogate|--no-interrogate] [--max-added N]
# Exit 0: FIRE on stdout; 1: SKIP on stdout; 2: error on stderr; 3: truncated on stderr.
set -eEuo pipefail
export LC_ALL=C
umask 077
err() { printf 'error: %s\n' "$*" >&2 || :; exit 2; }
trap 'err "selector failed at line $LINENO"' ERR
repo='' base='' head='' max=20000 on=0 off=0
while (( $# )); do
  case "$1" in
    --repo|--base|--head|--max-added)
      [[ $# -ge 2 ]] || err "$1 needs a value"
      case "$1" in
        --repo) repo=$2;; --base) base=$2;; --head) head=$2;; --max-added) max=$2;;
      esac
      shift 2;;
    --interrogate) on=1; shift;;
    --no-interrogate) off=1; shift;;
    *) err "unknown argument";;
  esac
done
[[ -n "$repo" && "$base" =~ ^[a-f0-9]{7,40}$ && "$head" =~ ^[a-f0-9]{7,40}$ ]] || err 'repo, base and head are required (use hex SHAs)'
[[ "$max" =~ ^[0-9]{1,9}$ ]] || err 'invalid --max-added'
(( ! (on && off) )) || err 'overrides are mutually exclusive'
if (( on )); then echo 'FIRE forced'; exit 0; fi
if (( off )); then echo 'SKIP forced-off'; exit 1; fi
max=$((10#$max))
tmp=$(mktemp -d) || err 'cannot create scratch'
trap 'rm -rf -- "$tmp"' EXIT
run_diff() {
  local first
  if ! git -C "$repo" --literal-pathspecs diff --no-ext-diff --no-textconv --no-renames "$@" >"$tmp/diff" 2>"$tmp/error"; then
    IFS= read -r first <"$tmp/error" || true
    err "git diff failed: $first"
  fi
}
run_diff --numstat -z "$base" "$head" --
exclude='(^|/)(package-lock\.json|pnpm-lock\.yaml|yarn\.lock|bun\.lockb|Cargo\.lock|[^/]*\.lock)$|\.gen\.[a-z]+$|(^|/)schema\.gen\.|(^|/)openapi/[^/]*\.json$|\.md$|(^|/)docs/'
kept=() path_hit=
path_re=('^\.github/workflows/' gate pars valid scan '(^|/)auth' policy security)
while IFS= read -r -d '' row; do
  [[ "$row" == *$'\t'*$'\t'* ]] || err 'invalid numstat record'
  row=${row#*$'\t'}
  path=${row#*$'\t'}
  [[ -n "$path" ]] || err 'empty numstat path'
  [[ "$path" =~ $exclude ]] && continue
  kept+=("$path")
  if [[ -z "$path_hit" ]]; then
    lower=$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')  # tr, not the bash-4 case expansion: macOS bash 3.2 (#310)
    for re in "${path_re[@]}"; do
      if [[ "$lower" =~ $re ]]; then path_hit=$re; break; fi
    done
  fi
done <"$tmp/diff"
if (( ${#kept[@]} == 0 )); then echo 'SKIP no-hit'; exit 1; fi
# Override configured prefixes and indicators so the hunk parser sees normal Git framing.
run_diff --text --color=never --src-prefix=a/ --dst-prefix=b/ --output-indicator-new=+ \
  --output-indicator-old=- --output-indicator-context=' ' -U0 "$base" "$head" -- "${kept[@]}"
# Headers outside a hunk are not added lines, including +++ <path>.
count=0 in_hunk=0
while IFS= read -r line; do
  case "$line" in
    'diff --git '*) in_hunk=0;;
    '@@ '*) in_hunk=1;;
    +*) if (( in_hunk )); then
          count=$((count + 1))
          if (( count > max )); then echo truncated >&2; exit 3; fi
          printf '%s\n' "${line:1}"
        fi;;
  esac
done <"$tmp/diff" >"$tmp/added"
if [[ -n "$path_hit" ]]; then printf 'FIRE path:%s\n' "$path_hit"; exit 0; fi
families=(state-machine concurrency parser subprocess)
patterns=('enum [A-Za-z_]*(State|Phase)\b|match [a-z_.]*phase|fn step\('
          '\bAtomic[A-Z][a-z]+|\bMutex\b|thread::spawn|tokio::spawn|Promise\.all'
          '\bfn parse|\bfunction parse|JSON\.parse|\bserde\b'
          '\bspawn\(|\bexecFile|Command::new|subprocess\.(run|Popen)')
for i in "${!families[@]}"; do
  rc=0
  grep -aE "${patterns[i]}" "$tmp/added" >/dev/null || rc=$?
  (( rc <= 1 )) || err "grep failed (exit $rc)"
  if (( rc == 0 )); then printf 'FIRE content:%s\n' "${families[i]}"; exit 0; fi
done
echo 'SKIP no-hit'
exit 1
