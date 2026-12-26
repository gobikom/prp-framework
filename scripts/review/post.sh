#!/usr/bin/env bash
# L2 start and post for prp-review-agents --l2-comments (review kernel A1).
#
# Invariant: the posted comments, the saved run file, the messages and the exit codes are those of
# the Step A and Step C prompt fences these two functions were moved from, unchanged.
# Boundaries, stated:
# - The CALLER checks .prp (a symlink, not tracked by the reviewed tree) BEFORE running this file:
#   a script cannot vouch for itself. Run it only through the prompt's fences.
# - The working directory is the reviewed repo; every .prp-output path is relative to it. The
#   installed framework is found from this file's own real location, never from the reviewed tree.
# - No `set -e` / `set -u`: the moved bodies check each status themselves.
# exit 0 = done; 1 = FATAL (the bodies' own refusals); 2 = usage error, nothing read or touched.

usage() {
  cat >&2 <<'USG'
usage: post.sh l2-start <PR number>
       post.sh l2-post <PR number>
USG
}

# Step A — start the run: clear earlier run files, check the saved values, write the run file.
l2_start() {
  D=.prp-output/reviews
  dlink() { local p T R; for p in .prp-output .prp-output/reviews; do [ -L "$p" ] || continue; T=$(git -c core.quotepath=on ls-files -s 2>/dev/null) || { T=$(git -c core.quotepath=on ls-files -s 2>&1 >/dev/null | head -c 300); echo "WARNING: cannot check whether $p is tracked (git ls-files failed: $T) — treated as tracked" >&2; return 0; }; R=$(printf '%s\n' "$T" | awk -F'\t' -v p="$p" 'index($1, "120000 ") == 1 { q = $2; if (substr(q, 1, 1) == "\"") q = substr(q, 2, length(q) - 2); n = split(q, a, "/"); if (n != split(p, b, "/")) next; u = 0; for (i = 1; i <= n; i++) { c = tolower(a[i]); t = tolower(b[i]); if (index(c, "\\") == 0) { if (c != t) next; continue }; u = 1; gsub(/\\[0-7][0-7][0-7]/, "", c); gsub(/\\./, "", c); j = 1; for (k = 1; k <= length(c); k++) { while (j <= length(t) && substr(t, j, 1) != substr(c, k, 1)) j++; if (j > length(t)) next; j++ } }; if (u) g = 1; else f = 1 } END { print (f ? "tracked" : (g ? "folded" : "untracked")) }'); case "$R" in untracked) ;; tracked) return 0 ;; folded) echo "WARNING: the index holds a symlink whose quoted (non-ASCII or escaped) name may be a case variant of $p — treated as tracked" >&2; return 0 ;; *) echo "WARNING: cannot check whether $p is tracked (awk gave no verdict: $R) — treated as tracked" >&2; return 0 ;; esac; done; return 1; }   # refuse when ANY symlinked component (.prp-output or reviews; each is checked, none hides the other) whose own index entry is a symlink (mode 120000, any ASCII letter case: macOS folds case); a same-depth symlink whose name git quotes (a non-ASCII byte as \ooo, or ", \ or a control character) and whose remaining ASCII characters, possibly none, fit the component in order also counts (APFS/HFS+ fold non-ASCII case and ignore some code points, #441); an untracked one is the worktree link prp-implement/run-all make, even when files under it are tracked; git or awk failing counts as tracked
  dlink && { echo "FATAL: $D or .prp-output is a symlink in the reviewed tree — no comments posted (D-NO-FOLLOW, #373)" >&2; exit 1; }
  rm -f "$D/pr-$PR-l2-run.env" "$D/pr-$PR-l2-run.env.used" "$D"/pr-$PR-l2-*-reviewer.md "$D/pr-$PR-l2-silent-failure-hunter.md"
  REVIEWED_HEAD_SHA=$(cat "$D/pr-$PR-reviewed-head" 2>/dev/null) || REVIEWED_HEAD_SHA=""
  [ ${#REVIEWED_HEAD_SHA} -eq 40 ] && printf '%s' "$REVIEWED_HEAD_SHA" | grep -qxE '[0-9a-f]{40}' || { echo "FATAL: no reviewed head saved by Phase 2.0 ($D/pr-$PR-reviewed-head) — re-run the review from Phase 2.0 and every agent after it (the head is captured before the agents, never at posting time)" >&2; exit 1; }
  PRP_VERSION=$(git -C "$PRP_DIR" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null) || { echo "FATAL: cannot read the prp-framework release tag — no comments posted" >&2; exit 1; }
  PRP_VERSION="${PRP_VERSION#v}"   # the latest release tag reachable from the installed framework; the footer adds the v
  printf '%s' "$PRP_VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$' || { echo "FATAL: release tag '$PRP_VERSION' is not a version" >&2; exit 1; }
  RUN_ID=$(bash "$PRP_DIR/scripts/review/run-id.sh" new) || { echo "FATAL: cannot draw a run id" >&2; exit 1; }
  TIER=$(cat "$D/pr-$PR-tier" 2>/dev/null) || TIER=""
  case "$TIER" in trivial|standard) ;; *) echo "FATAL: no tier saved by 2.0b ($D/pr-$PR-tier) — run 2.0b, then the agents" >&2; exit 1 ;; esac
  MF="$D/pr-$PR-mode"
  [ -s "$MF" ] || { echo "FATAL: no review mode saved by 2.0a ($MF) — run 2.0a, then the agents" >&2; exit 1; }
  MODE=$(sed -n 1p "$MF"); BASE_SHA=$(sed -n 2p "$MF")
  case "$MODE" in
    full) [ -z "$BASE_SHA" ] || { echo "FATAL: $MF is not well-formed (full mode with a base sha)" >&2; exit 1; } ;;
    delta) printf '%s' "$BASE_SHA" | grep -qxE '[0-9a-f]{40}' || { echo "FATAL: $MF is not well-formed (delta mode without a base sha)" >&2; exit 1; } ;;
    *) echo "FATAL: $MF is not well-formed (bad MODE '$MODE')" >&2; exit 1 ;;
  esac
  printf 'REVIEWED_HEAD_SHA=%s\nPRP_VERSION=%s\nRUN_ID=%s\nTIER=%s\nMODE=%s\nBASE_SHA=%s\n' "$REVIEWED_HEAD_SHA" "$PRP_VERSION" "$RUN_ID" "$TIER" "$MODE" "$BASE_SHA" > "$D/pr-$PR-l2-run.env" || { echo "FATAL: cannot save the run file" >&2; exit 1; }
  cat "$D/pr-$PR-l2-run.env"
}

# Step C — check all bodies, then post all of them (nothing is posted unless every body passes).
l2_post() {
  D=.prp-output/reviews
  ENV_F="$D/pr-$PR-l2-run.env"
  [ -r "$PRP_DIR/scripts/review/pass-budget.sh" ] || { echo "FATAL: cannot find the installed prp-framework scripts via .prp — nothing posted" >&2; exit 1; }
  [ -s "$ENV_F" ] || { echo "FATAL: $ENV_F missing — run Step A (a run file is used once; after a failed post, report the incomplete round)" >&2; exit 1; }
  # parse, never execute: exactly six known keys with validated values
  REVIEWED_HEAD_SHA=$(sed -n 's/^REVIEWED_HEAD_SHA=//p' "$ENV_F"); PRP_VERSION=$(sed -n 's/^PRP_VERSION=//p' "$ENV_F"); RUN_ID=$(sed -n 's/^RUN_ID=//p' "$ENV_F"); TIER=$(sed -n 's/^TIER=//p' "$ENV_F")
  MODE=$(sed -n 's/^MODE=//p' "$ENV_F"); BASE_SHA=$(sed -n 's/^BASE_SHA=//p' "$ENV_F")
  [ "$(wc -l < "$ENV_F")" -eq 6 ] \
    && printf '%s' "$REVIEWED_HEAD_SHA" | grep -qxE '[0-9a-f]{40}' \
    && printf '%s' "$PRP_VERSION" | grep -qxE '[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?' \
    && printf '%s' "$RUN_ID" | grep -qxE '[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}' \
    && printf '%s' "$TIER" | grep -qxE 'trivial|standard' \
    && printf '%s' "$MODE" | grep -qxE 'full|delta' \
    && { [ "$MODE" = full ] && [ -z "$BASE_SHA" ] || { [ "$MODE" = delta ] && printf '%s' "$BASE_SHA" | grep -qxE '[0-9a-f]{40}'; }; } \
    || { echo "FATAL: $ENV_F is not a valid run file" >&2; exit 1; }
  if [ "$MODE" = full ]; then EXPECTED_MODE_LINE="Review-mode: full"; else EXPECTED_MODE_LINE="Review-mode: delta $BASE_SHA..$REVIEWED_HEAD_SHA"; fi
  [ "$(cat "$D/pr-$PR-reviewed-head" 2>/dev/null)" = "$REVIEWED_HEAD_SHA" ] || { echo "FATAL: the run file is not from this review (reviewed head differs) — run Step A" >&2; exit 1; }
  NOW_HEAD=$(gh pr view $PR --json headRefOid -q .headRefOid) || { echo "FATAL: cannot read the PR head (gh failed) — nothing posted" >&2; exit 1; }
  [ "$NOW_HEAD" = "$REVIEWED_HEAD_SHA" ] || { echo "FATAL: PR head moved ($REVIEWED_HEAD_SHA -> $NOW_HEAD) — re-run the review, nothing posted" >&2; exit 1; }
  PASSES="code-reviewer security-reviewer silent-failure-hunter"; SUFFIX=""
  if [ "$TIER" = trivial ]; then
    # the gate's own classifier, again, at the reviewed head: a stale or edited tier file posts nothing
    T=$(env -u PR_RISK_TIER_GH pr-risk-tier --head "$REVIEWED_HEAD_SHA" $PR) && [ "$T" = trivial ] \
      || { echo "FATAL: pr-risk-tier no longer says trivial at $REVIEWED_HEAD_SHA — re-run the review from 2.0b (three passes), nothing posted" >&2; exit 1; }
    PASSES="code-reviewer"; SUFFIX=" tier=trivial"
  fi
  BAD=""
  for PASS in $PASSES; do
    F="$D/pr-$PR-l2-$PASS.md"
    [ -s "$F" ] || { echo "FATAL: $F missing — nothing posted" >&2; exit 1; }
    why=""
    [ "$(sed -n 1p "$F")" = "Reviewed head: $REVIEWED_HEAD_SHA" ] || why="line 1"
    [ "$(sed -n 2p "$F")" = "Passes run: $PASS" ] || why="$why line 2"
    [ "$(sed -n 3p "$F")" = "$EXPECTED_MODE_LINE" ] || why="$why line 3 (Review-mode missing, malformed, or disagrees with another pass in this run)"
    [ "$(grep -c '^Reviewed head:' "$F")" = 1 ] && [ "$(grep -c '^Review-mode:' "$F")" = 1 ] && [ "$(grep -c '^Passes run:' "$F")" = 1 ] && [ "$(grep -c '^Generated-by:' "$F")" = 1 ] || why="$why duplicate head/mode/pass/footer line"
    for h in '### Critical Issues \([0-9]+ found\)' '### Important Issues \([0-9]+ found\)' '### Suggestions \([0-9]+ found\)' '### Could not verify'; do
      [ "$(grep -cE "^$h[[:space:]]*\$" "$F")" = 1 ] || why="$why heading '$h'"
    done
    [ "$(grep -ciE '^[[:space:]]*#+[[:space:]]*(critical|important)[[:space:]]+issues' "$F")" = 2 ] || why="$why extra severity heading"
    ! grep -qi 'safe-merge-review' "$F" || why="$why safe-merge-review text"
    [ "$(tail -n1 "$F")" = "Generated-by: prp-review-agents v$PRP_VERSION run=$RUN_ID pass=$PASS$SUFFIX" ] || why="$why footer"
    CB=$(bash "$PRP_DIR/scripts/review/pass-budget.sh" check-body "$F" 2>&1) && CBRC=0 || CBRC=$?
    case "$CBRC" in
      0) ;;
      1) why="$why timeboxed pass, void: round incomplete; the Re-run allowance is used only in 3.0 (2.2.0) ($CB)" ;;
      *) why="$why check-body error, fix the body or the environment, do not re-run blindly ($CB)" ;;
    esac
    [ -z "$why" ] || { echo "FATAL: $F is not in the L2 format ($why)" >&2; BAD="$BAD $PASS"; }
  done
  [ -z "$BAD" ] || { echo "FATAL: nothing posted; bad pass(es):$BAD — the other bodies and the run file are kept" >&2; exit 1; }
  TRUSTED_LOGIN=$(gh api user --jq '.login') && [ -n "$TRUSTED_LOGIN" ] || { echo "FATAL: cannot read the trusted login; nothing posted" >&2; exit 1; }
  RID_DIR=$(mktemp -d) || { echo "FATAL: mktemp failed; nothing posted" >&2; exit 1; }
  gh api "repos/{owner}/{repo}/pulls/$PR/commits" --paginate --jq '.[].sha' > "$RID_DIR/shas" || { echo "FATAL: cannot list PR commits; nothing posted" >&2; exit 1; }
  printf '%s\n' "$NOW_HEAD" >> "$RID_DIR/shas"
  LISTING="$RID_DIR/prior-comments"
  TRUSTED_LOGIN="$TRUSTED_LOGIN" gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate --jq '.[] | select(.user.login == env.TRUSTED_LOGIN) | .body | @base64' > "$LISTING" || { echo "FATAL: cannot read PR comments; nothing posted" >&2; exit 1; }
  bad_footers() { printf 'FATAL: cannot read prior review footers: %s; nothing posted — re-run Step C; if it repeats, inspect %s/prior-comments\n' "$1" "$RID_DIR" >&2; exit 1; }
  # Reject non-protocol bytes before Bash read can drop a raw NUL.
  EXTRA=$(set -o pipefail; LC_ALL=C tr -d 'A-Za-z0-9+/=\n' < "$LISTING" | wc -c) || bad_footers 'listing byte check failed'
  [ "$EXTRA" -eq 0 ] || bad_footers 'invalid listing bytes'
  if [ -s "$LISTING" ]; then
    LAST=$(set -o pipefail; tail -c 1 "$LISTING" | od -An -tx1 | tr -d ' \n') || bad_footers 'cannot read the final listing byte'
    [[ "$LAST" == 0a ]] || bad_footers 'unterminated final record'
  fi
  : > "$RID_DIR/prior" && : > "$RID_DIR/prior-footers" || bad_footers 'cannot initialize decoded output'
  N=0
  while IFS= read -r REC; do
    [[ "$REC" =~ ^[A-Za-z0-9+/]*={0,2}$ ]] && (( ${#REC} % 4 == 0 )) \
      || bad_footers "invalid base64 record at record $((N+1))"
    BODY=$( (set -o pipefail; printf '%s' "$REC" | base64 -d) && printf x ) || bad_footers "cannot decode body at record $((N+1))"
    BODY=${BODY%x}  # sentinel preserves all trailing newlines through command substitution
    DECODED_BYTES=$(set -o pipefail; printf '%s' "$REC" | base64 -d | LC_ALL=C wc -c) || bad_footers "cannot count body at record $((N+1))"
    BODY_BYTES=$(set -o pipefail; printf '%s' "$BODY" | LC_ALL=C wc -c) || bad_footers "cannot measure body at record $((N+1))"
    [ "$DECODED_BYTES" -eq "$BODY_BYTES" ] || bad_footers "NUL byte in body at record $((N+1))"
    printf '%s\n' "$BODY" >> "$RID_DIR/prior" || bad_footers "cannot write body at record $((N+1))"
    # Match the old footer filter: trim at most one LF, then take the last line.
    # An empty API body (not accepted by GitHub) yields an empty footer here.
    T=${BODY%$'\n'}
    printf '%s\n' "${T##*$'\n'}" >> "$RID_DIR/prior-footers" || bad_footers "cannot write footer at record $((N+1))"
    N=$((N+1))
  done < "$LISTING" || bad_footers 'cannot open listing for decoding'
  L=$(wc -l < "$LISTING") && F=$(wc -l < "$RID_DIR/prior-footers") || bad_footers 'cannot count listing or footer records'
  [ "$N" -eq "$L" ] || bad_footers 'listing record count mismatch'
  [ "$N" -eq "$F" ] || bad_footers 'decoded footer count mismatch'
  bash "$PRP_DIR/scripts/review/run-id.sh" check --id "$RUN_ID" --shas-file "$RID_DIR/shas" --prior-file "$RID_DIR/prior" || { echo "FATAL: run id refused; nothing posted" >&2; exit 1; }
  # A partial earlier post already spends its run ID. Match Phase 2.0's final-line count.
  bash "$PRP_DIR/scripts/review/round-guard.sh" --cap 2 < "$RID_DIR/prior-footers" \
    || { echo "FATAL: round cap — nothing posted" >&2; exit 1; }
  mv "$ENV_F" "$ENV_F.used" || { echo "FATAL: cannot consume the run file — nothing posted" >&2; exit 1; }
  POSTED=""
  for PASS in $PASSES; do
    URL=$(gh pr comment $PR --body-file "$D/pr-$PR-l2-$PASS.md") \
      || { echo "FATAL: posting the $PASS comment failed — run $RUN_ID is abandoned (already posted: ${POSTED:-none}); post one plain comment saying so and stop" >&2; exit 1; }
    POSTED="$POSTED $URL"
    echo "$PASS: $URL"
  done
}

[ $# -eq 2 ] && [[ "$2" =~ ^[1-9][0-9]*$ ]] || { usage; exit 2; }
case "$1" in
  l2-start | l2-post) ;;
  *) usage; exit 2 ;;
esac
PR=$2
PRP_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P) \
  || { echo "FATAL: cannot resolve the installed prp-framework — nothing posted" >&2; exit 1; }
case "$1" in
  l2-start) l2_start ;;
  l2-post) l2_post ;;
esac
