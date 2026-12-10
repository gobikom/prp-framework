#!/usr/bin/env bats
# Structure tests for prp-review-agents round discipline (prp-framework#151).
# Parts 1 + 2.4 (One Wake Per Round, no idle status pings) were pinned here first. Parts 2.1
# (pass timebox) and 2.2 (round cap) came back as STATELESS scripts (scripts/review/
# pass-budget.sh, round-guard.sh; plan 151-timebox-round-cap): the ledger / run-state / completion-
# proof machinery of the scope-cut attempt (#152 -> #154) must still not exist in any file, and the
# script references must be present in the prompt and all six adapters.
#
# Invariant (round-8 re-plan): every test here FAILS whenever the property it
# names does not hold — including when an input file is missing, unreadable,
# renamed, or the adapter set changes. The helpers never treat a grep ERROR
# (exit 2: bad pattern, unreadable file) as a pass, and the file set is an
# explicit expected list, so a renamed adapter breaks the set test loudly.
#
# Every test writes only under "$BATS_TEST_TMPDIR".
#
# Round-1 follow-up (prp-framework#156): the prose/param tests now cover every
# adapter individually (the blocking claim may appear only where every dispatch
# block carries the parameter), counting goes through count() so a grep error
# can never masquerade as a zero, and no test calls a `fail` helper — bats
# defines none; this file's echo+return 1 convention is used throughout.
#
# Run: bats tests/commands/review-rounds.bats

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
ADAPTER="$ROOT/adapters/claude-code/prp-review-agents.md"
source "$ROOT/tests/helpers/fence.bash"   # prompt_text: B31 must count the guard in gemini's TOML-decoded text, not the escaped raw file

# The ONE explicit expected file set: the prompt + all 6 adapters (7 files).
# A moved/renamed/deleted adapter changes this list's membership and fails
# the set test; every structure check below runs over this FULL list.
EXPECTED_FILES="
prompts/review-agents.md
adapters/antigravity/prp-review-agents.md
adapters/claude-code/prp-review-agents.md
adapters/codex/prp-review-agents/SKILL.md
adapters/gemini/review-agents.toml
adapters/opencode/review-agents.md
adapters/thclaws/prp-review-agents/SKILL.md
"

# The six adapter paths (EXPECTED_FILES minus the prompt) and the five
# non-claude-code adapters, as plain strings — bats' preprocessor accepts
# multi-line quoted strings (EXPECTED_FILES above) but not multi-line command
# substitution at top level. The list test below ("the adapter lists ...")
# asserts set-equality of these lists against EXPECTED_FILES, so adding or
# removing an adapter fails the tests until every list is updated (round-6
# Important B: the comment used to claim a cross-check that did not exist).
ADAPTER_FILES="adapters/antigravity/prp-review-agents.md
adapters/claude-code/prp-review-agents.md
adapters/codex/prp-review-agents/SKILL.md
adapters/gemini/review-agents.toml
adapters/opencode/review-agents.md
adapters/thclaws/prp-review-agents/SKILL.md"
OTHER_ADAPTERS="adapters/antigravity/prp-review-agents.md
adapters/codex/prp-review-agents/SKILL.md
adapters/gemini/review-agents.toml
adapters/opencode/review-agents.md
adapters/thclaws/prp-review-agents/SKILL.md"

# check_file FILE — fail unless FILE exists and is a readable regular file.
check_file() { # <file>
  if [ ! -e "$1" ]; then
    echo "input file missing: $1" >&2
    return 1
  fi
  if [ -L "$1" ] || [ ! -f "$1" ]; then
    echo "input is not a regular file: $1" >&2
    return 1
  fi
  if [ ! -r "$1" ]; then
    echo "input file unreadable: $1" >&2
    return 1
  fi
  return 0
}

# neg FILE ERE — the extended regex MUST NOT match FILE. Passes only on a clean
# "no match" (grep exit 1). A forbidden match (exit 0) or ANY error (exit >= 2:
# bad pattern, unreadable file) fails. Never silently passes on breakage.
# (grep runs inside `if` so bats' errexit cannot abort before the rc is seen.)
neg() { # <file> <ERE>
  check_file "$1" || return 1
  rc=0
  grep -qE -- "$2" "$1" || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "forbidden pattern '$2' matched $1" >&2
    return 1
  fi
  if [ "$rc" -ne 1 ]; then
    echo "neg: grep error (exit $rc) for pattern '$2' on $1 — not a pass" >&2
    return 1
  fi
  return 0
}

# pos FILE ERE — the extended regex MUST match FILE. Passes only on a clean
# match (grep exit 0); no match (1) or any error (>= 2) fails.
pos() { # <file> <ERE>
  check_file "$1" || return 1
  rc=0
  grep -qE -- "$2" "$1" || rc=$?
  if [ "$rc" -eq 0 ]; then
    return 0
  fi
  echo "pos: pattern '$2' not found in $1 (grep exit $rc)" >&2
  return 1
}

# count FILE ERE — print the number of matching lines. A grep error (exit >= 2:
# bad pattern, unreadable/missing file) fails the test instead of printing a
# silent 0 — the old `n=$(grep -c ...) || n=0` idiom coerced errors into zeroes
# and could fabricate an equal-count pass.
count() { # <file> <ERE>
  check_file "$1" || return 1
  rc=0
  n=$(grep -cE -- "$2" "$1" 2>/dev/null) || rc=$?
  if [ "$rc" -ge 2 ]; then
    echo "count: grep error (exit $rc) for pattern '$2' on $1 — not a pass" >&2
    return 1
  fi
  [ "$rc" -eq 1 ] && n=0
  echo "$n"
}

# all_neg ERE / all_pos ERE — run neg/pos over the FULL expected file set.
all_neg() { # <ERE>
  for f in $EXPECTED_FILES; do
    neg "$ROOT/$f" "$1" || return 1
  done
  return 0
}

all_pos() { # <ERE>
  for f in $EXPECTED_FILES; do
    pos "$ROOT/$f" "$1" || return 1
  done
  return 0
}

@test "every Agent dispatch in the claude-code adapter passes run_in_background=false (#151 AC1)" {
  # prp-framework#151 AC1: on Claude Code 2.1.302 an Agent call runs in the
  # background unless run_in_background=false is passed — without it each
  # finished agent is its own task-notification turn (one wake per reviewer).
  # Count 'Agent(' dispatch blocks and 'run_in_background=false' parameters:
  # they must be equal, and at least 10 (3 core + 7 conditional).
  # Round-1 fix 2+4: counts come from count() (a missing/unreadable adapter or
  # grep error fails here instead of counting 0) and failures use this file's
  # echo+return 1 convention — bats defines no `fail` helper.
  local dispatches params
  dispatches=$(count "$ADAPTER" '^Agent\($') || return 1
  params=$(count "$ADAPTER" '^  run_in_background=false,$') || return 1
  [ "$dispatches" -ge 10 ] || {
    echo "expected at least 10 Agent dispatch blocks, counted: $dispatches" >&2
    return 1
  }
  [ "$dispatches" -eq "$params" ] || {
    echo "every Agent dispatch must pass run_in_background=false — dispatches: $dispatches, parameters: $params" >&2
    return 1
  }
  # R3 fix: equal totals do not prove pairing — one block could lose the
  # parameter while another gains a duplicate. Require the parameter on the
  # line directly after EVERY `Agent(` line, block by block.
  local unpaired
  unpaired=$(awk '
    prev == "Agent(" && $0 != "  run_in_background=false," { bad++ }
    { prev = $0 }
    END { print bad + 0 }
  ' "$ADAPTER") || return 1
  [ "$unpaired" -eq 0 ] || {
    echo "$unpaired Agent dispatch block(s) lack run_in_background=false directly after 'Agent('" >&2
    return 1
  }
}

@test "no other-runtime adapter carries the Claude-Code-only blocking kwarg (#151 AC1)" {
  # The kwarg is claude-code-only (adapters.yml: agent_blocking_param); the
  # generator's substitute_placeholders maps {AGENT_BLOCKING_PARAM} to "" for
  # every other runtime. No dispatch block in the other five adapters may
  # contain run_in_background — their Agent tools would reject the parameter.
  # Round-1 fix 2: neg() — a missing/renamed adapter or a grep error (exit 2)
  # now fails this test; the old `if grep -q` shape treated exit 2 as
  # "no match" and passed on a missing file.
  local f
  for f in $OTHER_ADAPTERS; do
    neg "$ROOT/$f" '^  run_in_background=false,$' || return 1
  done
}

@test "the blocking-prose claim is true in every adapter: claimed only where every dispatch carries it (#156 round 1)" {
  # The "therefore passes" sentence asserts that every Agent dispatch in THIS
  # adapter passes run_in_background=false. That is true only where the
  # dispatch blocks actually carry the parameter (claude-code). Where they do
  # not, the adapter must carry the scoped neutral sentence instead — never
  # the unscoped claim. (At f3869af all six adapters carried the claim while
  # five had zero parameters; this test fails on that text.)
  local prompt_params prompt_prose
  prompt_params=$(count "$ROOT/prompts/review-agents.md" '\{AGENT_BLOCKING_PARAM\}') || return 1
  prompt_prose=$(count "$ROOT/prompts/review-agents.md" '\{AGENT_BLOCKING_PROSE\}') || return 1
  local f dispatches params claims
  for f in $ADAPTER_FILES; do
    dispatches=$(count "$ROOT/$f" '^Agent\($') || return 1
    [ "$prompt_params" -eq "$dispatches" ] || {
      echo "$f: prompt has $prompt_params parameter placeholders but adapter has $dispatches dispatch blocks" >&2
      return 1
    }
    params=$(count "$ROOT/$f" '^  run_in_background=false,$') || return 1
    claims=$(count "$ROOT/$f" 'therefore passes') || return 1
    [ "$dispatches" -ge 10 ] || {
      echo "$f: expected at least 10 Agent dispatch blocks, counted: $dispatches" >&2
      return 1
    }
    if [ "$claims" -gt 0 ]; then
      if [ "$params" -ne "$dispatches" ]; then
        echo "$f: prose claims every dispatch passes run_in_background=false, but dispatches: $dispatches, parameters: $params" >&2
        return 1
      fi
    else
      # no claim -> the scoped neutral sentence must carry the scoping instead
      # (matched by its stable first line: the value lives in adapters.yml and
      # its line wrapping may change without changing the scoping itself)
      pos "$ROOT/$f" 'In the Claude Code adapter every Agent' || return 1
    fi
  done
  [ "$prompt_prose" -eq 1 ] || {
    echo "expected exactly 1 {AGENT_BLOCKING_PROSE} placeholder in the prompt, found: $prompt_prose" >&2
    return 1
  }
}

@test "the expected file set is exactly the prompt plus the 6 adapters, all present and readable" {
  n=0
  for f in $EXPECTED_FILES; do
    n=$((n + 1))
    check_file "$ROOT/$f" || return 1
  done
  # exactly 7 entries — an edited list (added/removed adapter) fails loudly
  [ "$n" -eq 7 ]
  # and no adapter file of the set was renamed on disk: each expected adapter
  # must exist (check_file above), and no OTHER file may sit at a renamed
  # variant of these paths (e.g. prp-review-agents.md -> review-agents-v2.md
  # in the same dir). The *feature*-review-agents files are a different
  # command's set and are excluded.
  for d in adapters/antigravity adapters/claude-code adapters/gemini adapters/opencode; do
    extra="$(find "$ROOT/$d" -maxdepth 1 -name '*review-agents*' ! -name '*feature*' -type f | sort)"
    want="$(for f in $EXPECTED_FILES; do case "$f" in "$d"/*) echo "$ROOT/$f";; esac; done | sort)"
    if [ "$extra" != "$want" ]; then
      echo "adapter set in $d differs from the expected list:" >&2
      diff <(echo "$want") <(echo "$extra") >&2 || true
      return 1
    fi
  done
  for d in adapters/codex/prp-review-agents adapters/thclaws/prp-review-agents; do
    n="$(find "$ROOT/$d" -maxdepth 1 -type f | wc -l)"
    [ "$n" -eq 1 ] || { echo "$d should hold exactly one SKILL.md, found $n files" >&2; return 1; }
  done
}

@test "the One Wake Per Round section is present in the prompt and all 6 adapters" {
  # anchored to the heading, not any mention of the phrase
  all_pos '^## One Wake Per Round'
  pos "$ADAPTER" "Dispatch all passes of the round in ONE message"
  pos "$ADAPTER" "Take no caller turn between dispatch and completion"
  pos "$ADAPTER" "No idle status pings"
  pos "$ADAPTER" "One round record, one decision"
  pos "$ADAPTER" "ONE_WAKE_PER_ROUND"
}

@test "the One Wake wait text never prescribes a pattern that hides a failed pass" {
  # ANY wait with two or more $-arguments (quoted or unquoted, any variable
  # names) hides every status but the last — over ALL 7 files. A wait with one
  # $-argument (the prescribed `wait "$pid1"` form) does not match.
  all_neg 'wait[[:space:]]+[^[:space:]]*\$[^[:space:]]*[[:space:]]+[^[:space:]]*\$'
  # waiting for ALL passes as ONE blocking unit is the prescribed shape
  all_pos "ONE blocking unit"
  # a non-zero or missing pass status is classified by Pass outcome
  all_pos "A non-zero or missing status is classified by \*\*Pass outcome\*\* \(2\.2\.0\)"
  # the existing failed/timed-out handling is explicitly kept
  pos "$ADAPTER" "Classify by \*\*Pass outcome\*\* \(2\.2\.0\); core pass spent"
}

@test "no ledger-era timebox machinery remains (scope-cut to 154)" {
  all_neg "PRP_REVIEW_PASS_BUDGET_MIN"
  all_neg "PASS_BUDGET_MIN"
  all_neg "DEADLINE_EPOCH"
  all_neg "pass-deadline"
  all_neg "Timebox: this pass runs under"
  all_neg "## Cut probes"
  all_neg "cut_probes"
}

@test "no completion-proof machinery remains (scope-cut to 154)" {
  all_neg "PASS COMPLETE"
  all_neg "status-dir"
  all_neg "STATUS_DIR"
  all_neg "prp-round-status"
  all_neg "CUT_PROBES"
  all_neg "completion gate"
  all_neg "completion proof"
  all_neg "Record Per-Pass Status"
  all_neg "COMPLETION_PROVEN"
  all_neg "PASS_TIMEBOX_ENFORCED"
}

@test "no ledger-era round-cap machinery remains (scope-cut to 154)" {
  all_neg "Step Cb"
  all_neg "curr-run\.env"
  all_neg "record-pending"
  all_neg "round-recorded"
  all_neg "round 11 refused"
  # 'review-rounds' names this very test file; scope-cut machinery used it as
  # a run-record dir name — match it only as a path-ish usage, not bare prose
  # (the tests dir is not in EXPECTED_FILES, so all_neg is safe here):
  all_neg "\.prp-output/review-rounds"
  # exactly THREE 'If this block prints FATAL' notes: 2.0 (round-cap), 2.1.1
  # (review clone), and 2.2.0 (pass-deadline mint, prp-framework#151 round-6)
  [ "$(grep -c 'If this block prints FATAL' "$ADAPTER")" -eq 3 ]
}

@test "the failed-pass handling of origin/main is pinned, not just diff-claimed" {
  pos "$ADAPTER" "READY TO MERGE verdict is never valid when a core agent is missing"
  pos "$ADAPTER" "MUST be at minimum NEEDS FIXES"
  pos "$ADAPTER" "Classify by \*\*Pass outcome\*\* \(2\.2\.0\); core pass spent"
}

@test "Step A mints a fresh run id every run (agent-devops#1336: through run-id.sh new)" {
  stepA="$BATS_TEST_TMPDIR/stepA.sh"
  awk -v want="**Step A" 'index($0, want) == 1 {f=1} f && /^```bash$/ {b=1; next} b && /^```$/ {exit} b' "$ADAPTER" | sed 's/{NUMBER}/7/g' > "$stepA"
  [ -s "$stepA" ]
  neg "$stepA" 'curr-run\.env'
  pos "$stepA" 'RUN_ID=\$\(bash "\$PRP_DIR/scripts/review/run-id\.sh" new\)'
  neg "$stepA" 'od -An -N4'
}

@test "the FATAL guard and its pass-deadline echo line are pinned in the prompt and all 6 adapters, not just claude-code (round-7 Important)" {
  # The executable test above only extracts and runs the guard from the
  # claude-code adapter — it proves the fix works, but gives the other 6
  # files (which carry the byte-identical block per generate-adapters.py)
  # no regression net at all: any of them could silently lose the FATAL
  # guard or the echo line and CI would stay green. all_pos runs over the
  # FULL EXPECTED_FILES set (prompt + all 6 adapters), so a future edit
  # that drops either line from ANY one of the 7 files fails this test.
  all_pos 'FATAL: cannot mint the pass deadline'
  all_pos 'echo "PASS_DEADLINE=\$PASS_DEADLINE"'
  all_pos 'echo "PRP_DIR=\$PRP_DIR SAVED_HEAD=\$SAVED_HEAD"'   # 2.1.1 prints {PRP_DIR} since #252 PR-B
}

@test "B31: the tracked-.prp guard line appears exactly 4 times in each of the 7 files (plan v2 drift pin)" {
  # M8 pins the drop case: deleting the guard at any ONE of the 4 PRP_DIR resolution sites in the prompt (and
  # regenerating, or not) leaves some file at 3 and this goes red. (A fifth site, 2.0c-pre, was retired by
  # agent-devops#1467.) prompt_text decodes gemini's TOML, so the count is over the text an
  # agent actually executes, not the escaped raw file.
  local f n
  for f in $EXPECTED_FILES; do
    n="$(prompt_text "$ROOT/$f" | grep -cF -- 'TRACKED=$(git ls-files -- .prp)')" || true
    [ "$n" -eq 4 ] || { echo "B31: $f carries the tracked-guard $n times, want 4" >&2; return 1; }
  done
}

@test "B33: the tracked-.prp guard precedes the first PRP_DIR script call in every fence (R4 ordering pin)" {
  # R3's Important: at the 2.2.0 site the guard sat AFTER the PASS_DEADLINE mint, so a
  # tracked .prp ran pass-budget.sh once before the FATAL. The count pin (B31) cannot see
  # ORDER — this walks every ```bash fence of each of the 7 files and fails the moment any
  # fence runs a $PRP_DIR script before the guard has appeared IN THAT FENCE. M10 pins the
  # R3 order itself: re-fusing the 2.2.0 mint turns this red while B31 stays green.
  local f bad=0
  for f in $EXPECTED_FILES; do
    prompt_text "$ROOT/$f" | awk -v ncall='bash "$PRP_DIR/scripts/' -v nguard='TRACKED=$(git ls-files -- .prp)' -v fname="$f" '
      /^```bash/ {infence=1; seen=0; next}
      /^```/     {infence=0; next}
      infence && index($0, nguard) {seen=1}
      infence && index($0, ncall) && !seen {print "B33: " fname ": fence runs $PRP_DIR scripts before the guard (decoded line " NR ")"; bad=1}
      END {exit bad}
    ' || bad=1
  done
  [ "$bad" -eq 0 ]
}

@test "the adapter lists match EXPECTED_FILES exactly (set equality; round-6 Important B)" {
  # ADAPTER_FILES must be EXPECTED_FILES minus the prompt; OTHER_ADAPTERS must
  # be ADAPTER_FILES minus claude-code. Set equality: a 7th adapter (or a
  # removed one) changes EXPECTED_FILES, and these lists must be updated in
  # the same commit or this test fails — no adapter can silently lose coverage.
  local expected_adapters expected_others
  expected_adapters="$(printf '%s\n' $EXPECTED_FILES | grep '^adapters/' | sort)"
  expected_others="$(printf '%s\n' $ADAPTER_FILES | grep -v '^adapters/claude-code/' | sort)"
  [ "$(printf '%s\n' $ADAPTER_FILES | sort)" = "$expected_adapters" ] || {
    echo "ADAPTER_FILES != EXPECTED_FILES adapters:" >&2
    diff <(printf '%s\n' $ADAPTER_FILES | sort) <(printf '%s\n' "$expected_adapters") >&2
    return 1
  }
  [ "$(printf '%s\n' $OTHER_ADAPTERS | sort)" = "$expected_others" ] || {
    echo "OTHER_ADAPTERS != ADAPTER_FILES minus claude-code:" >&2
    diff <(printf '%s\n' $OTHER_ADAPTERS | sort) <(printf '%s\n' "$expected_others") >&2
    return 1
  }
  # and exactly 6 / 5 entries
  [ "$(printf '%s\n' $ADAPTER_FILES | wc -l)" -eq 6 ]
  [ "$(printf '%s\n' $OTHER_ADAPTERS | wc -l)" -eq 5 ]
}

@test "the round-cap and pass-budget scripts are referenced in the prompt and all 6 adapters" {
  all_pos "scripts/review/round-guard\\.sh"
  all_pos "scripts/review/pass-budget\\.sh"
  all_pos "ROUND_CAP_ENFORCED"
  all_pos "PASS_TIMEBOXED_PARTIAL"
}

@test "reviewer dispatches carry the no caller timeout rule in the prompt and all 6 adapters" {
  all_pos "No caller timeout on a reviewer dispatch"
  all_pos "pass budget plus 300 s"
  all_pos "1500 s at the 1200 s default"
  all_pos "A caller cap is the \`capped\` row of \*\*Pass outcome\*\* \(2\.2\.0\)"
  all_pos "stop the capped process first"
  all_pos "PASS-REDISPATCH"
  all_pos "stall detection"
}

@test "Pass outcome table is defined once with rows capped, void, ok, failed in that order (B1-B6, B13)" {
  for f in $EXPECTED_FILES; do
    n=$(count "$ROOT/$f" 'Pass outcome \(definition\)') || return 1
    [ "$n" -eq 1 ] || { echo "definition count $n in $f" >&2; return 1; }
    rows=$(grep -nE '^\| `(capped|void|ok|failed)` \|' "$ROOT/$f" | sed -E 's/^[0-9]+:\| `([a-z]+)`.*/\1/' | tr '\n' ' ')
    [ "$rows" = "capped void ok failed " ] || { echo "rows in $f: '$rows'" >&2; return 1; }
    # the four rows are consecutive table lines, directly after the definition line
    first=$(grep -nE '^\| `capped` \|' "$ROOT/$f" | cut -d: -f1)
    last=$(grep -nE '^\| `failed` \|' "$ROOT/$f" | cut -d: -f1)
    [ $((last - first)) -eq 3 ] || { echo "rows not consecutive in $f" >&2; return 1; }
  done
}

@test "Re-run allowance is defined exactly once" {
  for f in $EXPECTED_FILES; do
    n=$(count "$ROOT/$f" '\*\*Re-run allowance\.\*\* Each pass gets ONE extra dispatch') || return 1
    [ "$n" -eq 1 ] || { echo "allowance definition count $n in $f" >&2; return 1; }
  done
}

@test "Pass outcome rows pin every dispatch result class (B3-B6)" {
  all_pos "whatever its body \(empty or partial\)"
  all_pos "another non-zero exit, a crash, an error message, an empty or malformed body"
  all_pos "exit 0, the body has the pass's required headings, and \`pass-budget.sh check-body\` accepts it"
  all_pos "prints one line \`PASS-REDISPATCH: <pass> reason=<row>\`"
  all_pos "the only row that is posted or aggregated"
  all_pos "stop the capped process first, discard the body, use the Re-run allowance"
  all_pos "the body mentions a timebox in any form"
}

@test "Allowance spent ends the round incomplete in every mode, never a third dispatch (B7-B10)" {
  all_pos "If the re-dispatch's result is any row other than \`ok\`, the allowance is spent"
  all_pos "Never a third dispatch"
  all_pos "emit no L2 marker"
  all_pos "ROUND INCOMPLETE"
  all_pos "never READY TO MERGE"
  all_pos "do not count it as a review round"
  all_pos "escalate naming the pass and both rows"
  all_pos "list its aspect as \`not reviewed\` and continue"
  all_pos "run \*\*Clone cleanup\*\* \(Phase 3\)|Run \*\*Clone cleanup\*\* \(Phase 3\)"
}

@test "no unconditional re-run or proceed wording remains (AC2)" {
  all_neg "Re-run that pass ONCE"
  all_neg "do its one re-run now"
  all_neg "Its one re-run happens"
  all_neg "re-run only this pass once"
  all_neg "proceed with available results"
  all_neg "Nothing else qualifies"
  all_neg "second failure of either kind"
  all_neg "is void and re-run"
}

@test "former uncited re-run sites now cite Pass outcome (B12)" {
  all_pos "each non-\`ok\` pass uses its \*\*Re-run allowance\*\* now"
  all_pos "classify it by \*\*Pass outcome\*\* \(2\.2\.0\)"
  all_pos "\| Agent times out or fails \| Classify by \*\*Pass outcome\*\* \(2\.2\.0\)"
  all_pos "the \`void\` row of \*\*Pass outcome\*\*, 2\.2\.0"
  all_pos "a timeboxed pass is the \`void\` row of \*\*Pass outcome\*\* \(2\.2\.0\)"
  all_pos "after its \*\*Re-run allowance\*\* counts as missing"
}

# Exact pass-handling region (prp-framework#256 v3 amendment R1, B11). Invariant: the pass-handling
# text (Pass outcome table + Re-run allowance + Allowance spent) of every review-agents prompt and
# adapter equals the canonical text in prompts/review-agents.md byte for byte, so any added,
# removed or edited sentence there fails. No keyword selector decides what counts. Outside the
# region a verb guard fails any pass-handling line that does not cite the region.
REGION_BEGIN='<!-- pass-outcome:begin -->'
REGION_END='<!-- pass-outcome:end -->'
PASS_VERBS='re-?run|rerun|re-?dispatch|retry|again|continue|proceed|skip|timed[- ]?out|fails?'
PASS_CITES='Pass outcome|Re-run allowance|Allowance spent'
# Whole-line anchored (each pattern pins the line start after "<n>: "), for lines that match a verb
# but are about something else: the clone verify/cleanup text and the WARNING display template.
# NEVER add a line that grants or describes a pass re-run, retry or proceed.
PASS_VERB_ALLOW='^[0-9]+:  *\|\| \{ echo "FATAL: review clone verify failed|^[0-9]+: If the check fails, abort the review, run \*\*Clone cleanup\*\*|^[0-9]+: A failed `remove` is reported with its message|^[0-9]+: WARNING: \{agent-type\} agent failed/timed out\. '

# region_of <file>: print the region (markers included); fail on missing/empty/unreadable file or
# on a marker that is missing, duplicated, reversed or encloses nothing.
region_of() {
  local f=$1 b e bl el
  [ -f "$f" ] && [ -r "$f" ] && [ -s "$f" ] || { echo "unreadable, missing or empty: $f" >&2; return 1; }
  b=$(grep -cxF -- "$REGION_BEGIN" "$f"); e=$(grep -cxF -- "$REGION_END" "$f")
  [ "$b" -eq 1 ] && [ "$e" -eq 1 ] || { echo "marker count begin=$b end=$e in $f" >&2; return 1; }
  bl=$(grep -nxF -- "$REGION_BEGIN" "$f" | cut -d: -f1); el=$(grep -nxF -- "$REGION_END" "$f" | cut -d: -f1)
  [ "$el" -gt $((bl + 2)) ] || { echo "markers reversed or region empty in $f" >&2; return 1; }
  sed -n "${bl},${el}p" "$f"
}

# region_equal <canonical-file> <file>
region_equal() {
  local want got
  want=$(region_of "$1") || return 1
  got=$(region_of "$2") || return 1
  [ "$want" = "$got" ] || { echo "region differs from canonical in $2" >&2; return 1; }
}

# outside_verbs <file>: pass-handling lines outside the region that use a re-run/proceed verb
# without citing the region. Guarded sections: One Wake Per Round, 2.2.0 Pass Budget, 3.0-3.1.
outside_verbs() {
  awk -v B="$REGION_BEGIN" -v E="$REGION_END" '
    $0==B {skip=1; next}  $0==E {skip=0; next}
    skip {next}
    /^## One Wake Per Round/ || /^### 2\.2\.0 Pass Budget/ || /^### 3\.0 / {on=1}
    /^## Per-File Review Checklist/ || /^### 2\.2 Core Agents/ || /^## Phase 4/ {on=0}
    on {print NR ": " $0}' "$1" | grep -iE -- "$PASS_VERBS" | grep -vE -- "$PASS_CITES" | grep -vE -- "$PASS_VERB_ALLOW" || true
}

verb_guard() {
  local hits; hits=$(outside_verbs "$1" | cut -c1-200)
  [ -z "$hits" ] || { printf 'uncited pass-handling verb in %s:\n%s\n' "$1" "$hits" >&2; return 1; }
}

@test "B11f: every prompt and adapter carries the exact pass-handling region and a clean verb guard" {
  [ "$(printf '%s\n' $EXPECTED_FILES | wc -l)" -eq 7 ]
  for f in $EXPECTED_FILES; do
    region_equal "$ROOT/prompts/review-agents.md" "$ROOT/$f" || return 1
    verb_guard "$ROOT/$f" || return 1
  done
}

b11_copy() { cp "$ROOT/prompts/review-agents.md" "$BATS_TEST_TMPDIR/p.md"; cp "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; }

@test "B11a: a missing adapter fails" {
  b11_copy
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/absent.md"
  [ "$status" -ne 0 ]
}

@test "B11b: an empty or unreadable adapter fails" {
  b11_copy
  : > "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"
  [ "$status" -ne 0 ]
  b11_copy; chmod 000 "$BATS_TEST_TMPDIR/a.md"
  if [ -r "$BATS_TEST_TMPDIR/a.md" ]; then chmod 644 "$BATS_TEST_TMPDIR/a.md"; skip "running as a user that ignores file modes"; fi
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"
  chmod 644 "$BATS_TEST_TMPDIR/a.md"
  [ "$status" -ne 0 ]
}

@test "B11c: a marker missing, duplicated or reversed fails" {
  b11_copy; sed -i "\#^${REGION_BEGIN}\$#d" "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  b11_copy; sed -i "\#^${REGION_END}\$#d" "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  b11_copy; printf '%s\n' "$REGION_BEGIN" >> "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  b11_copy; sed -i "s#^${REGION_BEGIN}\$#@@B@@#; s#^${REGION_END}\$#${REGION_BEGIN}#; s#^@@B@@\$#${REGION_END}#" "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
}

@test "B11d: a sentence added, removed or edited inside the region fails" {
  b11_copy; sed -i "/^\*\*Allowance spent\.\*\*/a If a pass fails, continue with the remaining passes." "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  b11_copy; sed -i 's/Never a third dispatch\. //' "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  b11_copy; sed -i 's/ONE extra dispatch/TWO extra dispatches/' "$BATS_TEST_TMPDIR/a.md"
  run region_equal "$BATS_TEST_TMPDIR/p.md" "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
}

@test "B11e: an uncited re-run or proceed sentence outside the region, in a pass-handling section, fails" {
  b11_copy
  sed -i "/^## One Wake Per Round/a If a pass times out, try it again and continue." "$BATS_TEST_TMPDIR/a.md"
  run verb_guard "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  b11_copy
  sed -i "/^### 3\.0 /a A failed pass is skipped; proceed with the rest." "$BATS_TEST_TMPDIR/a.md"
  run verb_guard "$BATS_TEST_TMPDIR/a.md"; [ "$status" -ne 0 ]
  # the same sentence citing the region passes
  b11_copy
  sed -i "/^## One Wake Per Round/a If a pass times out, the Re-run allowance applies and the round continues." "$BATS_TEST_TMPDIR/a.md"
  run verb_guard "$BATS_TEST_TMPDIR/a.md"; [ "$status" -eq 0 ]
}

@test "every agent prompt carries the pass budget line, in the prompt and all 6 adapters (round-9 Important)" {
  # The prior version of this test hardcoded $ADAPTER (claude-code only), the
  # same single-adapter coverage gap round 7 found and fixed for the
  # FATAL-guard/echo-line checks via all_pos. This test checking a DIFFERENT
  # line (the per-agent pass-budget line) reintroduced that exact gap in new
  # code: a future edit dropping the line from any of the other 6 files would
  # ship green. Looping EXPECTED_FILES via count() closes it the same way.
  for f in $EXPECTED_FILES; do
    n=$(count "$ROOT/$f" 'Read the PR context file at:') || return 1
    b=$(count "$ROOT/$f" 'Pass budget: PASS_DEADLINE=') || return 1
    if ! { [ "$n" -ge 10 ] && [ "$n" -eq "$b" ]; }; then
      echo "mismatch in $f: n=$n b=$b" >&2
      return 1
    fi
  done
}

@test "the helper scripts are executable" {
  [ -x "$ROOT/scripts/review/round-guard.sh" ]
  [ -x "$ROOT/scripts/review/pass-budget.sh" ]
}
