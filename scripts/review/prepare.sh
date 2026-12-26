#!/usr/bin/env bash
# Round preparation for prp-review-agents (review kernel A2): phases 2.0, 2.0a and 2.0b.
#
# Invariant: the saved files (reviewed-head, round, mode, tier), the messages and the exit codes are
# those of the three prompt fences these functions were moved from, unchanged.
# Boundaries, stated:
# - The CALLER checks .prp (a symlink, not tracked by the reviewed tree) BEFORE running this file:
#   a script cannot vouch for itself. Run it only through the prompt's fences.
# - The working directory is the reviewed repo; every .prp-output path is relative to it. The
#   installed framework is found from this file's own real location, never from the reviewed tree.
# - No `set -e` / `set -u`: the moved bodies check each status themselves.
# exit 0 = done; 1 = FATAL or refusal (the bodies' own); 2 = usage error, nothing read or touched.

usage() {
  cat >&2 <<'USG'
usage: prepare.sh head <PR number>
       prepare.sh mode <PR number>
       prepare.sh tier <PR number>
USG
}

# D-NO-FOLLOW (#373): true when a symlink the reviewed tree committed sits at .prp-output or reviews.
# The same line as every dlink in the prompt (tests pin them identical).
dlink() { local p T R; for p in .prp-output .prp-output/reviews; do [ -L "$p" ] || continue; T=$(git -c core.quotepath=on ls-files -s 2>/dev/null) || { T=$(git -c core.quotepath=on ls-files -s 2>&1 >/dev/null | head -c 300); echo "WARNING: cannot check whether $p is tracked (git ls-files failed: $T) — treated as tracked" >&2; return 0; }; R=$(printf '%s\n' "$T" | awk -F'\t' -v p="$p" 'index($1, "120000 ") == 1 { q = $2; if (substr(q, 1, 1) == "\"") q = substr(q, 2, length(q) - 2); n = split(q, a, "/"); if (n != split(p, b, "/")) next; u = 0; for (i = 1; i <= n; i++) { c = tolower(a[i]); t = tolower(b[i]); if (index(c, "\\") == 0) { if (c != t) next; continue }; u = 1; gsub(/\\[0-7][0-7][0-7]/, "", c); gsub(/\\./, "", c); j = 1; for (k = 1; k <= length(c); k++) { while (j <= length(t) && substr(t, j, 1) != substr(c, k, 1)) j++; if (j > length(t)) next; j++ } }; if (u) g = 1; else f = 1 } END { print (f ? "tracked" : (g ? "folded" : "untracked")) }'); case "$R" in untracked) ;; tracked) return 0 ;; folded) echo "WARNING: the index holds a symlink whose quoted (non-ASCII or escaped) name may be a case variant of $p — treated as tracked" >&2; return 0 ;; *) echo "WARNING: cannot check whether $p is tracked (awk gave no verdict: $R) — treated as tracked" >&2; return 0 ;; esac; done; return 1; }   # refuse when ANY symlinked component (.prp-output or reviews; each is checked, none hides the other) whose own index entry is a symlink (mode 120000, any ASCII letter case: macOS folds case); a same-depth symlink whose name git quotes (a non-ASCII byte as \ooo, or ", \ or a control character) and whose remaining ASCII characters, possibly none, fit the component in order also counts (APFS/HFS+ fold non-ASCII case and ignore some code points, #441); an untracked one is the worktree link prp-implement/run-all make, even when files under it are tracked; git or awk failing counts as tracked

# 2.0 — capture the reviewed head: unchanged-head/tree refusal and round cap; saves reviewed-head and round.
prepare_head() {
# D-NO-FOLLOW (prp-framework#373): no write into $D follows a symlink the reviewed tree committed. The directories are refused here, before mkdir or rm can follow them.
D=.prp-output/reviews; dlink && { echo "FATAL: $D or .prp-output is a symlink in the reviewed tree — refusing to write review scratch through it, no agents started" >&2; exit 1; }
mkdir -p "$D" || { echo "FATAL: cannot create $D" >&2; exit 1; }
rm -f "$D/pr-$PR-reviewed-head" "$D/pr-$PR-round" || { echo "FATAL: cannot clear an earlier round's head/round files" >&2; exit 1; }
# every per-PR file a later step writes (redirect or Write tool): a symlink there is removed (rm never follows it); a regular file, e.g. a tracked agents-review.md, is kept
for f in "$D/pr-$PR-tier.err" "$D/pr-$PR-rounds.err" "$D/pr-$PR-mode" "$D/pr-$PR-tier" "$D/pr-$PR-round-invariants" "$D/pr-$PR-l2-run.env" "$D/pr-$PR-l2-run.env.used" "$D/pr-$PR-l2-code-reviewer.md" "$D/pr-$PR-l2-security-reviewer.md" "$D/pr-$PR-l2-silent-failure-hunter.md" "$D/pr-$PR-agents-review.md"; do
  [ -L "$f" ] && rm -f "$f"; [ -L "$f" ] && { echo "FATAL: cannot clear $f (a symlink in the reviewed tree) — no agents started" >&2; exit 1; }
done
# the Round Check's invariants file belongs to one round: an earlier round's file at the same head must never be compared (#225 M2; advisory, never FATAL)
rm -f "$D/pr-$PR-round-invariants" 2>/dev/null || echo "WARNING: cannot remove an earlier round's $D/pr-$PR-round-invariants — the Round Check may compare a stale file" >&2
# always from the PR (each Bash call is a fresh shell; never from the environment), then bound to the local checkout
REVIEWED_HEAD_SHA=$(gh pr view $PR --json headRefOid -q .headRefOid) || { echo "FATAL: cannot read the PR head (gh failed) — no agents started" >&2; exit 1; }
LOCAL_HEAD=$(git rev-parse HEAD) || LOCAL_HEAD=""
printf '%s' "$LOCAL_HEAD" | grep -qxE '[0-9a-f]{40}' || { echo "FATAL: cannot read the local HEAD — no agents started" >&2; exit 1; }
[ "$REVIEWED_HEAD_SHA" = "$LOCAL_HEAD" ] || { echo "FATAL: the PR head ('$REVIEWED_HEAD_SHA') is not the local HEAD ($LOCAL_HEAD) the agents would read — sync the checkout, no agents started" >&2; exit 1; }
# unchanged-head refusal: only when the stop rule is already met at this head — the latest round is a valid clean FULL-DIFF round (0 Critical, 0 Important, valid line 1–3 headers and footer, Review-mode: full) at this head; merger-policy review_evidence is the binding text
# Trust only comments from the account this session itself authenticates as (every legitimate agent run posts under one shared GitHub identity, prp-framework#228) — never a forged comment from an outside account on this public repo, which could otherwise fake a clean round and block real review.
# If we can't learn our own login, fail OPEN: skip the unchanged-head check entirely (no refusal, run the review) rather than refusing to start — a false refusal blocks real review, which is the worse direction here.
TRUSTED_LOGIN=$(gh api user --jq '.login' 2>"$D/pr-$PR-tier.err") || TRUSTED_LOGIN=""
[ -n "$TRUSTED_LOGIN" ] || { LOGIN_ERR=$(head -n1 "$D/pr-$PR-tier.err" 2>/dev/null); echo "WARNING: cannot read our own gh login — unchanged-head check skipped (fail-open)${LOGIN_ERR:+: $LOGIN_ERR}" >&2; }
if [ -n "$TRUSTED_LOGIN" ]; then
  export TRUSTED_LOGIN   # `gh api --jq` takes one jq expression and nothing else — no --arg passthrough — so the
                          # login reaches jq via its own env builtin, not bash-side string interpolation into the filter
  CLEAN_ROWS=$(gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate --jq '
      .[] | select(.user.login == env.TRUSTED_LOGIN) | .body | sub("\\s+$"; "") as $b
      | select($b | test("(^|\n)Generated-by: prp-review-agents ")) | ($b | split("\n")) as $l
      | ([$l[-1] | capture("^Generated-by: prp-review-agents v[^ ]+ run=(?<run>[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}) pass=(?<pass>[a-z-]+)(?<t> tier=trivial)?$")] | first) as $f
      | select($f != null)
      | (if ($l[0] | test("^Reviewed head: [0-9a-f]{40}$")) then ($l[0] | capture("^Reviewed head: (?<h>[0-9a-f]{40})$").h) else "" end) as $head
      | ([$l[] | select(test("^### Critical Issues \\([0-9]+ found\\)$"))] | if length == 1 then first | capture("\\((?<c>[0-9]+) found\\)").c else "999" end) as $crit
      | ([$l[] | select(test("^### Important Issues \\([0-9]+ found\\)$"))] | if length == 1 then first | capture("\\((?<i>[0-9]+) found\\)").i else "999" end) as $imp
      | (if ($f.t) then ($f.pass == "code-reviewer") else ($f.pass | IN("code-reviewer","security-reviewer","silent-failure-hunter")) end) as $passok
      | (($l[1] // "" | . == ("Passes run: " + $f.pass)) and $passok) as $line2ok
      | (if ($l[2] // "" | test("^Review-mode: (full|delta [0-9a-f]{40}\\.\\.[0-9a-f]{40})$")) then $l[2] else "" end) as $mode
      | (if ($mode != "" and ($mode | test("^Review-mode: delta [0-9a-f]{40}\\.\\."))) then ($mode | capture("\\.\\.(?<s>[0-9a-f]{40})$").s) else null end) as $deltasha
      | (if $deltasha != null and $deltasha != $head then "" else $mode end) as $validmode
      | ([$l[] | select(startswith("Reviewed head:"))] | length == 1) as $uniq_head
      | ([$l[] | select(startswith("Passes run:"))] | length == 1) as $uniq_passes
      | ([$l[] | select(startswith("Review-mode:"))] | length == 1) as $uniq_mode
      | ([$l[] | select(startswith("Generated-by:"))] | length == 1) as $uniq_gen
      | ($uniq_head and $uniq_passes and $uniq_mode and $uniq_gen) as $uniq
      | [$f.run, $head, $crit, $imp, $f.pass, (if $f.t then "trivial" else "" end), (if $line2ok then "1" else "0" end), $validmode, (if $uniq then "1" else "0" end)] | @tsv') \
    || { echo "FATAL: cannot read the PR comments (gh failed) — unchanged-head not checkable, no agents started" >&2; exit 1; }
else
  CLEAN_ROWS=""
fi
# A round (one run id) only counts as clean once ALL of its expected per-pass comments are present (3 core
# passes, or the single trivial-tier pass) and every one reports 0 Critical / 0 Important, AND every pass
# has valid line 1–3 headers (line2ok, uniq) and a valid Review-mode (full or delta with correct head) — a
# run with fewer passes is incomplete, a run whose passes fail line validation is invalid evidence, and
# neither may be read as clean. A run with no `Reviewed head:` line, or with passes naming different heads,
# is still a round (it keeps its place in the order) but is never clean. Passes with different Review-mode
# values within one run mark it dirty (mixed modes).
# Refuse only when the stop rule is already met at this head: the LATEST round (highest run id — the id
# starts with a UTC timestamp, so string order is time order) is clean, at this head, AND its Review-mode
# is `Review-mode: full` (FULL-DIFF). A clean delta round at this head does NOT trigger the refusal — at
# gate tier only a FULL-DIFF clean round satisfies the stop rule, and the guard has no reliable tier input,
# so this is fail-open by design. merger-policy review_evidence is the binding text. Every other case runs.
# Each reason a round is not clean is printed to stderr as a `note:` line (#237); stdout, and so the refusal, is unchanged.
STOP_MET_HEAD=$(printf '%s\n' "$CLEAN_ROWS" | awk -F'\t' '
    function notclean(r, why) { dirty[r]=1; printf "note: round %s not clean: %s\n", r, why > "/dev/stderr" }
    $1 != "" {
      run=$1; seen[run]=1
      if ($2 == "") notclean(run, "pass " $5 " has no valid Reviewed head line")
      else if (!(run in head)) head[run]=$2
      else if (head[run] != $2) notclean(run, "passes name different heads")
      if ($3+0!=0 || $4+0!=0) notclean(run, "pass " $5 " reports Critical=" $3 " Important=" $4 " (999 = heading missing or repeated)")
      if ($7+0!=1) notclean(run, "pass " $5 " has an invalid Passes run line or pass name")
      if ($9+0!=1) notclean(run, "pass " $5 " repeats a header or footer line")
      if ($8 == "") notclean(run, "pass " $5 " has no valid Review-mode line")
      else if (!(run in mode)) mode[run]=$8
      else if (mode[run] != $8) notclean(run, "passes have different Review-mode lines")
      key=run SUBSEP $5
      if (!(key in seenpass)) { seenpass[key]=1; passcount[run]++ }
      if ($6 == "trivial") istrivial[run]=1
    }
    function clean(r) {
      if (r == "" || (r in dirty) || !(r in head)) return 0
      return (r in istrivial) ? (passcount[r] == 1) : (passcount[r] == 3)
    }
    END {
      last=""
      for (r in seen) { if (r > last) last=r }
      if (clean(last) && mode[last] == "Review-mode: full") print head[last]
    }')
if [ -n "$STOP_MET_HEAD" ] && [ "$STOP_MET_HEAD" = "$REVIEWED_HEAD_SHA" ]; then
  echo "UNCHANGED-HEAD: refused — head $REVIEWED_HEAD_SHA already has a valid clean FULL-DIFF round (0 Critical, 0 Important; stop rule met); nothing to review" >&2
  exit 1
fi
# unchanged-tree refusal (agent-devops#1335 improvement 4): the stop rule is met at a DIFFERENT head whose tree is
# this head's tree — an empty re-queue commit, or a rebase/amend that changes no file. The agents would read
# byte-identical files, so the clean round at that head already covers them; a new round would only cost tokens.
# Judged by `git rev-parse <sha>^{tree}` on both commits (the peel fails on an unknown object; the clean head is
# fetched by SHA first when the checkout lacks it). Every lookup failure fails OPEN — the review runs — because a
# false refusal blocks real review, the worse direction. UNCHANGED-TREE is as final as UNCHANGED-HEAD.
if [ -n "$STOP_MET_HEAD" ] && [ "$STOP_MET_HEAD" != "$REVIEWED_HEAD_SHA" ]; then
  git cat-file -e "$STOP_MET_HEAD^{commit}" 2>/dev/null || git fetch -q origin "$STOP_MET_HEAD" 2>/dev/null || true
  HEAD_TREE=$(git rev-parse --verify -q "$REVIEWED_HEAD_SHA^{tree}" 2>/dev/null) || HEAD_TREE=""
  CLEAN_TREE=$(git rev-parse --verify -q "$STOP_MET_HEAD^{tree}" 2>/dev/null) || CLEAN_TREE=""
  if [ -z "$HEAD_TREE" ] || [ -z "$CLEAN_TREE" ]; then
    echo "WARNING: cannot read the tree of $REVIEWED_HEAD_SHA or of $STOP_MET_HEAD (git rev-parse failed) — unchanged-tree check skipped, the review runs" >&2
  elif [ "$HEAD_TREE" = "$CLEAN_TREE" ]; then
    echo "UNCHANGED-TREE: refused — head $REVIEWED_HEAD_SHA has the same tree ($HEAD_TREE) as $STOP_MET_HEAD, which already has a valid clean FULL-DIFF round (0 Critical, 0 Important; stop rule met); the files are byte-identical, nothing to review" >&2
    exit 1
  fi
fi
# round cap (prp-framework#151): count the review runs already on the PR (the last line of each comment), from the installed framework's copy
# Same comment-trust rule as CLEAN_ROWS above (prp-framework#228): an untrusted commenter can post a
# run-id-shaped line with no footer formatting at all, which would otherwise both exhaust the round
# cap early and (new in this plan) make 2.3 skip conditional agents on what is really the PR's first
# round. Refuse when the trusted login is unavailable, because the cap cannot be proven.
if [ -n "$TRUSTED_LOGIN" ]; then
  FOOTERS=$(gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate --jq '.[] | select(.user.login == env.TRUSTED_LOGIN) | .body | rtrimstr("\n") | split("\n") | last') \
    || { echo "FATAL: cannot read the PR comments (gh failed) — round cap not checkable, no agents started" >&2; exit 1; }
else
  echo "FATAL: trusted GitHub identity unavailable — round cap not checkable, no agents started" >&2
  exit 1
fi
ROUND_GUARD_OUT=$(printf '%s\n' "$FOOTERS" | bash "$PRP_DIR/scripts/review/round-guard.sh" --cap 2) \
  || { echo "FATAL: round cap — no agents started" >&2; exit 1; }
echo "$ROUND_GUARD_OUT"
ROUND=$(printf '%s\n' "$ROUND_GUARD_OUT" | grep -oE 'this is round [0-9]+$' | grep -oE '[0-9]+$')
printf '%s' "$ROUND" | grep -qxE '[0-9]+' || { echo "FATAL: could not parse the round number from round-guard.sh's output — no agents started" >&2; exit 1; }
printf '%s\n' "$REVIEWED_HEAD_SHA" > "$D/pr-$PR-reviewed-head" || { echo "FATAL: cannot save the reviewed head" >&2; exit 1; }
printf '%s\n' "$ROUND" > "$D/pr-$PR-round" || { echo "FATAL: cannot save the round number" >&2; exit 1; }
echo "REVIEWED_HEAD_SHA=$REVIEWED_HEAD_SHA ROUND=$ROUND"
}

# 2.0a — review mode (full or delta, --l2-comments only); saves mode.
prepare_mode() {
D=.prp-output/reviews
# D-NO-FOLLOW (#373): each Bash call is a fresh shell, so the tree is checked again; a symlink is never written through
ERRF="$D/pr-$PR-tier.err"
if dlink; then echo "WARNING: $D or .prp-output is a symlink in the reviewed tree — tool errors below are not saved" >&2; ERRF=/dev/null
else [ -L "$ERRF" ] && rm -f "$ERRF"; [ -L "$ERRF" ] && { echo "WARNING: cannot remove the symlink $ERRF in the reviewed tree — tool errors below are not saved" >&2; ERRF=/dev/null; }; fi
REVIEWED_HEAD_SHA=$(cat "$D/pr-$PR-reviewed-head" 2>/dev/null) || REVIEWED_HEAD_SHA=""
printf '%s' "$REVIEWED_HEAD_SHA" | grep -qxE '[0-9a-f]{40}' || { echo "FATAL: run Phase 2.0 first — no agents started" >&2; exit 1; }
MODE=full; BASE_SHA=""
GATE2=1
if ! command -v pr-risk-tier >/dev/null 2>&1; then
  echo "WARNING: pr-risk-tier is not installed — gate tier unknown, Review-mode stays full" >&2
elif RT=$(env -u PR_RISK_TIER_GH pr-risk-tier --rounds $PR 2>"$ERRF"); then
  [ "$RT" != 2 ] && GATE2=0
else
  RT_ERR=$(head -n1 "$ERRF" 2>/dev/null)
  echo "WARNING: pr-risk-tier --rounds failed${RT_ERR:+: $RT_ERR} — gate tier unknown, Review-mode stays full" >&2
fi
# A tool failure that lands on full is named on stderr; a legitimate "no" (exit 1: not an ancestor) stays silent. Outcomes are unchanged.
anc() { local rc; git merge-base --is-ancestor "$1" "$2" 2>/dev/null; rc=$?; [ "$rc" -le 1 ] || echo "WARNING: git merge-base --is-ancestor failed (exit $rc) for $1 — Review-mode stays full" >&2; return "$rc"; }
# Same comment-trust rule as Phase 2.0's CLEAN_ROWS (prp-framework#228): PREV/LAST_FULL drive the
# posted Review-mode line and must come only from this session's own GitHub identity, never an
# outside commenter forging a "Reviewed head: <ancestor sha>" line. Fail OPEN to MODE=full (never
# refuse, never skip the round) when the login lookup itself fails.
TRUSTED_LOGIN=$(gh api user --jq '.login' 2>"$ERRF") || TRUSTED_LOGIN=""
[ -n "$TRUSTED_LOGIN" ] || { LOGIN_ERR=$(head -n1 "$ERRF" 2>/dev/null); echo "WARNING: cannot read our own gh login — review-mode delta check skipped (fail-open to full)${LOGIN_ERR:+: $LOGIN_ERR}" >&2; }
if [ "$GATE2" -eq 0 ] && [ -n "$TRUSTED_LOGIN" ]; then
  export TRUSTED_LOGIN
  if HEADS=$(gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate --jq '.[] | select(.user.login == env.TRUSTED_LOGIN) | .body | select(startswith("Reviewed head: ")) | split("\n")[0] | ltrimstr("Reviewed head: ")'); then
    PREV=$(printf '%s\n' "$HEADS" | grep -xE '[0-9a-f]{40}' | tail -n1)
    if [ -n "$PREV" ] && [ "$PREV" != "$REVIEWED_HEAD_SHA" ] && anc "$PREV" "$REVIEWED_HEAD_SHA"; then
      FULLS=$(gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate --jq '.[] | select(.user.login == env.TRUSTED_LOGIN) | .body | select(startswith("Reviewed head: ")) | select((split("\n")[2]) == "Review-mode: full") | split("\n")[0] | ltrimstr("Reviewed head: ")' 2>/dev/null) || { FULLS=""; echo "WARNING: cannot read the PR comments for the last full round (gh api failed) — Review-mode stays full" >&2; }
      LAST_FULL=$(printf '%s\n' "$FULLS" | grep -xE '[0-9a-f]{40}' | tail -n1)
      if [ -n "$LAST_FULL" ] && anc "$LAST_FULL" "$REVIEWED_HEAD_SHA"; then
        if ! TOTAL=$(gh pr view $PR --json additions,deletions -q '.additions + .deletions' 2>"$ERRF"); then
          GH_ERR=$(head -n1 "$ERRF" 2>/dev/null)
          echo "WARNING: cannot read the PR size (gh pr view failed${GH_ERR:+: $GH_ERR}) — Review-mode stays full" >&2
        elif ! [[ "$TOTAL" =~ ^[0-9]+$ ]]; then
          echo "WARNING: the PR size is not a number ('$TOTAL') — Review-mode stays full" >&2
        elif [ "$TOTAL" -gt 0 ]; then
          # git's own exit status decides (#229 a): a failed numstat leaves CUM empty, so the check below keeps MODE=full
          if NUMSTAT=$(git diff --numstat "$LAST_FULL..$REVIEWED_HEAD_SHA" 2>"$ERRF"); then
            CUM=$(printf '%s\n' "$NUMSTAT" | awk '{a+=$1; d+=$2} END{print a+d+0}')
          else
            CUM=""; GIT_ERR=$(head -n1 "$ERRF" 2>/dev/null)
            echo "WARNING: git diff --numstat $LAST_FULL..$REVIEWED_HEAD_SHA failed${GIT_ERR:+: $GIT_ERR} — Review-mode stays full" >&2
          fi
          [[ "$CUM" =~ ^[0-9]+$ ]] && (( CUM * 100 <= TOTAL * 40 )) && { MODE=delta; BASE_SHA="$PREV"; }
        fi
      fi
    fi
  else
    echo "WARNING: cannot read the PR comments (gh api failed) — Review-mode stays full" >&2
  fi
fi
dlink && { echo "FATAL: cannot save the review mode — $D or .prp-output is a symlink in the reviewed tree, no agents started" >&2; exit 1; }
[ -L "$D/pr-$PR-mode" ] && rm -f "$D/pr-$PR-mode"; [ -L "$D/pr-$PR-mode" ] && { echo "FATAL: cannot save the review mode — $D/pr-$PR-mode is a symlink in the reviewed tree, no agents started" >&2; exit 1; }
printf '%s\n%s\n' "$MODE" "$BASE_SHA" > "$D/pr-$PR-mode" || { echo "FATAL: cannot save the review mode — no agents started" >&2; exit 1; }
echo "MODE=$MODE BASE_SHA=$BASE_SHA"
}

# 2.0b — risk tier (--l2-comments only); saves tier.
prepare_tier() {
D=.prp-output/reviews
REVIEWED_HEAD_SHA=$(cat "$D/pr-$PR-reviewed-head" 2>/dev/null) || REVIEWED_HEAD_SHA=""
printf '%s' "$REVIEWED_HEAD_SHA" | grep -qxE '[0-9a-f]{40}' || { echo "FATAL: run Phase 2.0 first — no agents started" >&2; exit 1; }
TIER=standard
# D-NO-FOLLOW (#373): checked again in this fresh shell; a symlink is never written through
ERRF="$D/pr-$PR-tier.err"
if dlink; then echo "WARNING: $D or .prp-output is a symlink in the reviewed tree — tool errors below are not saved" >&2; ERRF=/dev/null
else [ -L "$ERRF" ] && rm -f "$ERRF"; [ -L "$ERRF" ] && { echo "WARNING: cannot remove the symlink $ERRF in the reviewed tree — tool errors below are not saved" >&2; ERRF=/dev/null; }; fi
if command -v pr-risk-tier >/dev/null 2>&1; then
  T=$(env -u PR_RISK_TIER_GH pr-risk-tier --head "$REVIEWED_HEAD_SHA" $PR 2>"$ERRF") && [ "$T" = trivial ] && TIER=trivial
fi
dlink && { echo "FATAL: cannot save the tier — $D or .prp-output is a symlink in the reviewed tree, no agents started" >&2; exit 1; }
[ -L "$D/pr-$PR-tier" ] && rm -f "$D/pr-$PR-tier"; [ -L "$D/pr-$PR-tier" ] && { echo "FATAL: cannot save the tier — $D/pr-$PR-tier is a symlink in the reviewed tree, no agents started" >&2; exit 1; }
printf '%s\n' "$TIER" > "$D/pr-$PR-tier" || { echo "FATAL: cannot save the tier — no agents started" >&2; exit 1; }
echo "TIER=$TIER"
}

[ $# -eq 2 ] && [[ "$2" =~ ^[1-9][0-9]*$ ]] || { usage; exit 2; }
case "$1" in
  head | mode | tier) ;;
  *) usage; exit 2 ;;
esac
PR=$2
PRP_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P) \
  || { echo "FATAL: cannot resolve the installed prp-framework — no agents started" >&2; exit 1; }
case "$1" in
  head) prepare_head ;;
  mode) prepare_mode ;;
  tier) prepare_tier ;;
esac
