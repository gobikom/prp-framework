#!/usr/bin/env bats
# One @test per boundary row V1-V13 of the PR-B3 plan (§V). Fixtures are built by
# mk_run from the event shapes of the real pilot streams (plan "Real-data sample").
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
VALIDATE="$REPO_ROOT/scripts/review/interrogate/validate.py"

setup() { cd "$BATS_TEST_TMPDIR"; OUT="$BATS_TEST_TMPDIR/a b%c"; mkdir "$OUT"; }

# mk_run <dir> [knob=value ...]
#   notify_<m>=completed|failed|none   stub_only_<m>=1   nested_<m>=1   guard_skip=<m>
#   guard=ok|missing|garbage|dir   garbage_line=<n>   exit=<text>|missing
#   report=ok|empty|missing   result=ok|error|none|errsubtype   cost=<json literal>
#   chela=ok|exit1|nodone|nofindings|nogptsol   sync_<m>=ok|error
mk_run() {
  python3 -I - "$@" <<'PY'
import json, os, sys
out, k = sys.argv[1], dict(a.split("=", 1) for a in sys.argv[2:])
models = ["opus", "sonnet"]
lines = [{"type": "system", "subtype": "init", "session_id": "s"}]
for i, m in enumerate(models):
    tid = "toolu_%02d%s" % (i, m)
    parent = "toolu_parent" if k.get("nested_" + m) else None
    lines.append({"type": "assistant", "parent_tool_use_id": parent, "message": {
        "model": "claude-x", "content": [{"type": "tool_use", "id": tid, "name": "Agent", "input": {
            "description": "Adversary " + m, "effort": "high", "model": m, "prompt": "p",
            "subagent_type": "general-purpose"}}]}})
    sync = k.get("sync_" + m)
    if sync:
        res = {"type": "tool_result", "tool_use_id": tid, "content": [{"type": "text", "text": "report"}]}
        if sync == "error":
            res["is_error"] = True
    else:
        res = {"type": "tool_result", "tool_use_id": tid, "content": [{"type": "text",
               "text": "Async agent launched successfully.\nagentId: a1"}]}
    lines.append({"type": "user", "parent_tool_use_id": parent,
                  "message": {"role": "user", "content": [res]}})
    note = k.get("notify_" + m, "none" if sync or k.get("stub_only_" + m) else "completed")
    if note != "none":
        lines.append({"type": "system", "subtype": "task_notification", "task_id": "t" + m,
                      "tool_use_id": tid, "status": note, "summary": "done"})
result = {"type": "result", "subtype": "success", "is_error": False, "total_cost_usd": 1.25}
if k.get("result") == "error":
    result["is_error"] = True
if k.get("result") == "errsubtype":
    result["subtype"] = "error_max_turns"
if k.get("result") != "none":
    lines += [dict(result, total_cost_usd=0.5), result]
text = [json.dumps(l) for l in lines]
if "cost" in k:
    text[-1] = text[-1].replace('"total_cost_usd": 1.25', '"total_cost_usd": ' + k["cost"])
if "garbage_line" in k:
    text.insert(int(k["garbage_line"]) - 1, '{"type": "assistant", "trunc')
with open(os.path.join(out, "stream.jsonl"), "w") as f:
    f.write("".join(t + "\n" for t in text))
guard = k.get("guard", "ok")
gpath = os.path.join(out, "guard.log")
if guard == "dir":
    os.mkdir(gpath)
elif guard != "missing":
    with open(gpath, "w") as f:
        for m in models:
            if k.get("guard_skip") != m:
                f.write(json.dumps({"t": "x", "tool": "Agent", "decision": "allow", "model": m,
                                    "effort": "high", "description": "d", "command": None}) + "\n")
        f.write(json.dumps({"t": "x", "tool": "Bash", "decision": "deny", "command": "rm -rf /",
                            "matched": "rm", "match_context": "rm -rf /"}) + "\n")
        if guard == "garbage":
            f.write("not json\n")
if k.get("exit", "exit=0") != "missing":
    open(os.path.join(out, "exit.txt"), "w").write(k.get("exit", "exit=0") + "\n")
rep = k.get("report", "ok")
if rep != "missing":
    open(os.path.join(out, "interrogate-report.md"), "w").write(
        "" if rep == "empty" else "# Report\nmerged gpt-sol findings\n"
        if k.get("chela") != "nogptsol" else "# Report\n")
ch = k.get("chela")
if ch:
    cd = os.path.join(out, "chela")
    os.mkdir(cd)
    if ch != "nodone":
        open(os.path.join(cd, "done"), "w").close()
    open(os.path.join(cd, "exit.txt"), "w").write("exit=1\n" if ch == "exit1" else "exit=0\n")
    open(os.path.join(cd, "result.json"), "w").write('{"status": "ok"}')
    if ch != "nofindings":
        open(os.path.join(cd, "findings.md"), "w").write("finding\n")
PY
}

# validity <python expression over v>: assert on the written validity.json (strict JSON).
validity() {
  python3 -I - "$OUT/validity.json" "$1" <<'PY'
import json, os, sys
def bad(c): raise ValueError("non-strict JSON constant " + c)
v = json.load(open(sys.argv[1]), parse_constant=bad)
assert eval(sys.argv[2]), (sys.argv[2], v)
PY
}

run_v() { run --separate-stderr python3 -I "$VALIDATE" "$OUT" "$@"; [ "$status" -eq 0 ]; }

@test 'V1 full evidence for opus and sonnet with a good chela run is valid' {
  mk_run "$OUT" chela=ok
  run_v --expect-chela "$OUT/chela"
  [[ "$output" == VALID* ]]
  validity 'v["verdict"] == "valid" and v["reasons"] == [] and v["models_spawned"] == ["opus", "sonnet"]'
  validity 'all(e == {"tool_use": True, "completed": True, "guard_allow": True} for e in v["evidence"].values())'
  validity 'v["guard_denies"]["count"] == 1 and v["cost_usd_claude"] == 1.25 and v["unparsed_lines"] == 0'
}

@test 'V2 a chela failure on an otherwise valid run is partial with the chela reason' {
  for knob in exit1 nodone nofindings nogptsol; do
    case $knob in
      exit1) want="chela: exit.txt is 'exit=1'" ;;
      nodone) want='chela: adversary never finished (no done)' ;;
      nofindings) want='chela: no findings.md' ;;
      nogptsol) want='chela: report never mentions gpt-sol' ;;
    esac
    rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" chela=$knob
    run_v --expect-chela "$OUT/chela"
    [[ "$output" == PARTIAL* ]]
    WANT="$want" validity 'v["verdict"] == "partial" and v["reasons"] == [os.environ["WANT"]]'
  done
}

@test 'V3 a failed task_notification voids with "did not complete"' {
  mk_run "$OUT" notify_sonnet=failed
  run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["sonnet: adversary did not complete"]'
}

@test 'V4 a model missing from guard.log voids with "no guard allow"' {
  mk_run "$OUT" guard_skip=sonnet
  run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["sonnet: no guard allow"]'
}

@test 'V5 only the async-launch stub, no notification, voids' {
  mk_run "$OUT" stub_only_opus=1
  run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["opus: adversary did not complete"]'
}

@test 'V5b a synchronous tool_result counts; a synchronous is_error result does not' {
  mk_run "$OUT" sync_opus=ok
  run_v
  validity 'v["verdict"] == "valid"'
  rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" sync_opus=error
  run_v
  validity 'v["reasons"] == ["opus: adversary did not complete"]'
}

@test 'V5c a completed and a failed notification for the same call is not completed' {
  mk_run "$OUT"
  printf '%s\n' '{"type":"system","subtype":"task_notification","tool_use_id":"toolu_00opus","status":"failed"}' >> "$OUT/stream.jsonl"
  run_v
  validity 'v["reasons"] == ["opus: adversary did not complete"]'
}

@test 'V6 one garbage stream line voids with its line number' {
  mk_run "$OUT" garbage_line=3
  run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["stream.jsonl line 3: unparseable"] and v["unparsed_lines"] == 1'
}

@test 'V6b non-object JSON lines are unparseable, and more than five are capped' {
  mk_run "$OUT"
  printf '[1]\n5\n"s"\nnull\n\n{\n{\n' >> "$OUT/stream.jsonl"
  run_v
  validity 'v["verdict"] == "void" and len(v["reasons"]) == 6 and v["reasons"][-1] == "stream.jsonl: (+2 more) unparseable lines"'
}

@test 'V7 guard.log missing, unreadable or with a garbage line voids' {
  mk_run "$OUT" guard=missing
  run_v
  validity 'v["verdict"] == "void" and v["reasons"][0] == "guard.log missing"'
  rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" guard=dir
  run_v
  validity 'v["verdict"] == "void" and v["reasons"][0].startswith("guard.log unreadable")'
  rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" guard=garbage
  run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["guard.log line 4: unparseable"]'
}

@test 'V8 a missing or empty report, or exit.txt not exit=0, voids' {
  mk_run "$OUT" report=missing
  run_v
  validity 'v["reasons"] == ["interrogate-report.md missing"]'
  rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" report=empty
  run_v
  validity 'v["reasons"] == ["interrogate-report.md empty"]'
  rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" exit=exit=124
  run_v
  validity 'v["reasons"] == ["exit.txt is '"'"'exit=124'"'"', not exit=0"]'
  rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" exit=missing
  run_v
  validity 'v["reasons"] == ["exit.txt missing or unreadable"]'
}

@test 'V9 an error or missing final result event voids' {
  for r in error errsubtype none; do
    rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" result=$r
    run_v
    if [ "$r" = none ]; then validity 'v["reasons"] == ["no result event"]'
    else validity 'v["reasons"] == ["final result event is an error"]'; fi
  done
}

@test 'V10 a forced crash removes the stale file and writes a void file, exit 0' {
  mk_run "$OUT"
  printf '{"verdict": "valid"}\n' > "$OUT/validity.json"
  PRP_INTERROGATE_VALIDATE_TEST_CRASH=1 run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["validator crashed: RuntimeError"]'
  [ ! -e "$OUT/validity.json.tmp" ]
}

@test 'V10b a closed stdout or an unusable out dir still exits 0' {
  mk_run "$OUT"
  bash -c 'python3 -I "$1" "$2" >&-; echo "rc=$?"' _ "$VALIDATE" "$OUT" > rc.txt
  [ "$(cat rc.txt)" = rc=0 ]; validity 'v["verdict"] == "valid"'
  run --separate-stderr python3 -I "$VALIDATE" "$BATS_TEST_TMPDIR/nope"
  [ "$status" -eq 0 ]; [[ "$stderr" == "VOID usage"* ]]
  run --separate-stderr python3 -I "$VALIDATE"
  [ "$status" -eq 0 ]; [[ "$stderr" == "VOID usage"* ]]
}

@test 'V10c a bad argument writes void usage' {
  mk_run "$OUT"
  for args in '--expect-models' '--bogus x' '--expect-models opus --expect-models opus' '--expect-models opus,,x' '--expect-chela '; do
    # shellcheck disable=SC2086
    run_v $args
    validity 'v["verdict"] == "void" and v["reasons"][0].startswith("usage:")'
  done
}

@test 'V11 a non-finite or non-numeric total_cost_usd gives null and strict JSON' {
  for c in NaN Infinity '"1.5"' true; do
    rm -rf "$OUT"; mkdir "$OUT"; mk_run "$OUT" "cost=$c"
    run_v
    validity 'v["cost_usd_claude"] is None'
  done
}

@test 'V12 a nested Agent call does not stand in for a missing top-level one' {
  mk_run "$OUT" nested_opus=1
  run_v
  validity 'v["verdict"] == "void" and v["reasons"] == ["opus: no top-level Agent/Task tool_use"] and v["models_spawned"] == ["sonnet"]'
}

@test 'V12b a subagent-owned notification does not complete a top-level call' {
  mk_run "$OUT" notify_opus=none
  printf '%s\n' '{"type":"system","subtype":"task_notification","owned_by_subagent":true,"tool_use_id":"toolu_00opus","status":"completed"}' >> "$OUT/stream.jsonl"
  run_v
  validity 'v["reasons"] == ["opus: adversary did not complete"]'
}

@test 'V13 an out dir named "a b%c" works and the line reports the verdict' {
  mk_run "$OUT"
  run_v --expect-models sonnet
  [ "$output" = 'VALID models=opus,sonnet denies=1 cost=1.25' ]
  validity 'list(v["evidence"]) == ["sonnet"]'
}

@test 'V13b a FIFO in place of exit.txt voids instead of hanging' {
  mk_run "$OUT" exit=missing
  mkfifo "$OUT/exit.txt"
  run timeout 20 python3 -I "$VALIDATE" "$OUT"
  [ "$status" -eq 0 ]
  validity 'v["reasons"] == ["exit.txt missing or unreadable"]'
}
