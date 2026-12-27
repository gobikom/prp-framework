#!/usr/bin/env bash
# Round Check for prp-review-agents (review kernel A3): the re-route line and the next-step line.
#
# Invariant: the printed lines, the written file and the exit code are those of the prompt fence
# this body was moved from, unchanged.
# Boundaries, stated:
# - The CALLER checks .prp (a symlink, not tracked by the reviewed tree) BEFORE running this file:
#   a script cannot vouch for itself. Run it only through the prompt's fence.
# - The working directory is the reviewed repo; every .prp-output path is relative to it.
# - The two counts are not validated here as usage: the body says "check by hand" for a non-number.
# - No `set -e` / `set -u`: the moved body checks each status itself.
# Advice, not a gate. exit 0 = both lines printed; 2 = usage error, nothing read or touched.

usage() {
  cat >&2 <<'USG'
usage: round-check.sh <PR number> <Important count> <Critical count>
USG
}

[ $# -eq 3 ] && [[ "$1" =~ ^[1-9][0-9]*$ ]] || { usage; exit 2; }
PR=$1

# run with bash: the comparison below uses process substitution
D=.prp-output/reviews; ERRF="$D/pr-$PR-rounds.err"
# D-NO-FOLLOW (#373): a symlink the reviewed tree committed is never written through (advisory, never FATAL)
dlink() { local p T R; for p in .prp-output .prp-output/reviews; do [ -L "$p" ] || continue; T=$(git -c core.quotepath=on ls-files -s 2>/dev/null) || { T=$(git -c core.quotepath=on ls-files -s 2>&1 >/dev/null | head -c 300); echo "WARNING: cannot check whether $p is tracked (git ls-files failed: $T) — treated as tracked" >&2; return 0; }; R=$(printf '%s\n' "$T" | awk -F'\t' -v p="$p" 'index($1, "120000 ") == 1 { q = $2; if (substr(q, 1, 1) == "\"") q = substr(q, 2, length(q) - 2); n = split(q, a, "/"); if (n != split(p, b, "/")) next; u = 0; for (i = 1; i <= n; i++) { c = tolower(a[i]); t = tolower(b[i]); if (index(c, "\\") == 0) { if (c != t) next; continue }; u = 1; gsub(/\\[0-7][0-7][0-7]/, "", c); gsub(/\\./, "", c); j = 1; for (k = 1; k <= length(c); k++) { while (j <= length(t) && substr(t, j, 1) != substr(c, k, 1)) j++; if (j > length(t)) next; j++ } }; if (u) g = 1; else f = 1 } END { print (f ? "tracked" : (g ? "folded" : "untracked")) }'); case "$R" in untracked) ;; tracked) return 0 ;; folded) echo "WARNING: the index holds a symlink whose quoted (non-ASCII or escaped) name may be a case variant of $p — treated as tracked" >&2; return 0 ;; *) echo "WARNING: cannot check whether $p is tracked (awk gave no verdict: $R) — treated as tracked" >&2; return 0 ;; esac; done; return 1; }   # refuse when ANY symlinked component (.prp-output or reviews; each is checked, none hides the other) whose own index entry is a symlink (mode 120000, any ASCII letter case: macOS folds case); a same-depth symlink whose name git quotes (a non-ASCII byte as \ooo, or ", \ or a control character) and whose remaining ASCII characters, possibly none, fit the component in order also counts (APFS/HFS+ fold non-ASCII case and ignore some code points, #441); an untracked one is the worktree link prp-implement/run-all make, even when files under it are tracked; git or awk failing counts as tracked
if dlink; then echo "WARNING: $D or .prp-output is a symlink in the reviewed tree — pr-risk-tier errors are not saved" >&2; ERRF=/dev/null
else
  mkdir -p "$D" 2>/dev/null || echo "WARNING: cannot create $D — the Round Check files below may be missing, so it will say check by hand" >&2
  [ -L "$ERRF" ] && rm -f "$ERRF"; [ -L "$ERRF" ] && { echo "WARNING: cannot remove the symlink $ERRF in the reviewed tree — pr-risk-tier errors are not saved" >&2; ERRF=/dev/null; }
fi
INV_F="$D/pr-$PR-round-invariants"; RI=$2; RC=$3
H=$(cat "$D/pr-$PR-reviewed-head" 2>/dev/null) || H=""
trim() { sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | grep -vix 'unstated' | sort -u; }
byhand() { echo "Re-route: check by hand ($1)"; }
# only this session's own comments count, as in Phase 2.0 (prp-framework#228)
TRUSTED_LOGIN=$(gh api user --jq '.login' 2>/dev/null) || TRUSTED_LOGIN=""
export TRUSTED_LOGIN
if [ "$RI" = 0 ]; then
  echo "Re-route: n/a (this round has 0 Important)"
elif ! printf '%s' "$RI" | grep -qxE '[0-9]+'; then
  byhand "this round's Important count was not filled in"
elif ! printf '%s' "$H" | grep -qxE '[0-9a-f]{40}' || [ "$(sed -n 1p "$INV_F" 2>/dev/null)" != "head $H" ]; then
  byhand "$INV_F is missing or not written for this reviewed head"
elif [ "$(sed 1d "$INV_F" | grep -c '[^[:space:]]')" -gt "$RI" ]; then
  byhand "$INV_F lists more tags than this round's $RI Important; an earlier round's file?"
elif [ -z "$TRUSTED_LOGIN" ]; then
  byhand "cannot read our own gh login, so no comment can be trusted"
elif ! ROWS=$(gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate --jq '
    .[] | select(.user.login == env.TRUSTED_LOGIN) | .body | sub("\\s+$"; "") as $b
    | select($b | test("(^|\n)Generated-by: prp-review-agents ")) | ($b | split("\n")) as $l
    | ([$l[-1] | capture("^Generated-by: prp-review-agents v[^ ]+ run=(?<run>[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}) pass=(?<pass>[a-z-]+)(?<t> tier=trivial)?$")] | first) as $f
    | if $f == null then (["U", "footer"] | @tsv) else
      (["R", $f.run, $f.pass, (if $f.t then "trivial" else "full" end)] | @tsv),
      ([$b | capture("### Important Issues[^\n]*\n(?<s>[\\s\\S]*?)\n### Suggestions") | .s | split("\n")[] | select(startswith("|")) | [scan("`Invariant: ([^`\n]+)`")] | first // empty | .[0]] | .[] | ["I", $f.run, .] | @tsv)
      end'); then
  byhand "cannot read the PR comments (gh failed)"
elif printf '%s\n' "$ROWS" | grep -q '^U'; then
  byhand "a comment carries a prp-review-agents footer that is not a valid last line"
else
  PREV=$(printf '%s\n' "$ROWS" | awk -F'\t' '$1=="R" && $2 > r {r=$2} END{print r}')   # the greatest run id, not the last row
  PASSES=$(printf '%s\n' "$ROWS" | awk -F'\t' -v r="$PREV" '$1=="R" && $2==r {print $3 "/" $4}' | sort | tr '\n' ' ')
  SHARED=$(comm -12 <(printf '%s\n' "$ROWS" | awk -F'\t' -v r="$PREV" '$1=="I" && $2==r {print $3}' | trim) <(sed 1d "$INV_F" | trim))
  if [ -z "$PREV" ]; then
    byhand "no earlier round on the PR"
  elif [ "$PASSES" != "code-reviewer/full security-reviewer/full silent-failure-hunter/full " ]; then
    byhand "run $PREV is not a full three-pass round: $PASSES"
  elif [ -n "$SHARED" ]; then
    printf '%s\n' "$SHARED" | sed 's/^/RE-ROUTE REQUIRED: /'
  else
    byhand "no Important invariant tag shared with run $PREV; compare the finding families"
  fi
fi
if ! printf '%s' "$RC" | grep -qxE '[0-9]+'; then
  echo "Re-route note: check by hand (this round's Critical count was not filled in; Criticals are not compared)"
elif [ "$RC" -gt 0 ]; then
  echo "Re-route note: this round has $RC Critical (Criticals are not compared)"
fi
N=2; WHY="gate tier"
if ! command -v pr-risk-tier >/dev/null 2>&1; then
  WHY="pr-risk-tier not installed, so 2"
elif ! printf '%s' "$H" | grep -qxE '[0-9a-f]{40}'; then
  WHY="no saved reviewed head, so 2"
elif R=$(env -u PR_RISK_TIER_GH pr-risk-tier --rounds --head "$H" $PR 2>"$ERRF"); then
  if [ "$R" = 1 ]; then N=1; WHY="normal tier"; elif [ "$R" != 2 ]; then WHY="unexpected pr-risk-tier output, so 2"; fi
else
  ERR1=$(head -n1 "$ERRF" 2>/dev/null); SEE=""; [ "$ERRF" = /dev/null ] || SEE=" (see $ERRF)"
  WHY="pr-risk-tier --rounds failed${ERR1:+: $ERR1}$SEE, so 2"
fi
echo "Next step: $N clean round(s) needed (pr-risk-tier --rounds: $WHY). Count clean rounds from the per-pass comments by hand: this line does not count them."
