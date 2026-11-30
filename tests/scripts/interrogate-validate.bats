#!/usr/bin/env bats
# One @test per Field Contract row F1-F18 and Corollary C1-C8 of the PR-B3 v2 plan (amendment 1:
# typed reads, every call completes, chela cut), plus the ast read audit T3. mkstream.py builds
# the valid run and applies one named mutation.
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
VALIDATE="$REPO_ROOT/scripts/review/interrogate/validate.py"
MK="$BATS_TEST_DIRNAME/fixtures/interrogate/mkstream.py"

setup() { cd "$BATS_TEST_TMPDIR"; OUT="$BATS_TEST_TMPDIR/a b%c"; mkdir "$OUT"; }
fresh() { rm -rf "$OUT"; mkdir "$OUT"; python3 -I "$MK" "$OUT" "$@"; }
run_v() { run --separate-stderr python3 -I "$VALIDATE" "$OUT" "$@"; [ "$status" -eq 0 ]; }

# expect VERDICT [SUBSTRING ...]: validity.json is strict JSON with that verdict, and each
# substring occurs in some reason (valid: no reasons at all).
expect() {
  python3 -I - "$OUT/validity.json" "$@" <<'PY'
import json, sys
def bad(c): raise ValueError("non-strict JSON constant " + c)
v = json.load(open(sys.argv[1]), parse_constant=bad)
verdict, subs = sys.argv[2], sys.argv[3:]
assert v["verdict"] == verdict, (verdict, v)
assert verdict != "valid" or v["reasons"] == [], v
for s in subs:
    assert any(s in r for r in v["reasons"]), (s, v["reasons"])
PY
}
# field EXPR: a python expression over v (validity.json) must hold.
field() { python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1])); assert eval(sys.argv[2]), v' "$OUT/validity.json" "$1"; }
# in_process PYTHON: run validate.main in-process with the module as `mod` (for patched faults).
in_process() {
  run --separate-stderr python3 -I - "$VALIDATE" "$OUT" "$1" <<'PY'
import builtins, importlib.util, sys
from unittest.mock import patch
spec = importlib.util.spec_from_file_location("validate", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
out = sys.argv[2]
exec(sys.argv[3])
PY
}

@test 'F1 a stream line that is not a JSON object voids with its line number' {
  fresh garbage; run_v; expect void 'stream.jsonl line 3: F1 unparseable'
  fresh not_object; run_v; expect void 'line 11: F1 unparseable' 'line 12: F1 unparseable' 'line 13: F1 unparseable'
  fresh many_garbage; run_v; expect void 'stream.jsonl: more lines with F1'
}

@test 'F2 every event needs the one session_id of the stream' {
  fresh no_sid; run_v; expect void 'stream.jsonl line 4: F2 session_id missing'
  fresh other_sid; run_v; expect void 'stream.jsonl line 4: F2 session_id differs'
}

@test 'F3 a stream with no system/init event voids' {
  fresh no_init; run_v; expect void 'stream.jsonl: F3 no system/init event'
}

@test 'F4 an assistant event needs parent_tool_use_id, null or a string' {
  fresh no_parent; run_v; expect void 'line 3: F4 parent_tool_use_id missing' 'opus: no top-level'
  fresh bad_parent; run_v; expect void 'line 3: F4 parent_tool_use_id invalid 5'
  fresh nested; run_v; expect void 'opus: no top-level Agent/Task call'
}

@test 'F5 a top-level Agent call needs a unique string id' {
  fresh no_id; run_v; expect void 'line 3: F5 id missing' 'opus: no top-level'
  fresh dup_id; run_v; expect void "line 6: F5 id duplicate 'toolu_opus'" 'sonnet: no top-level'
  fresh task_tool; run_v; expect valid
}

@test 'F5 sub-rows: a mistyped message, content or input voids' {
  fresh msg_not_dict; run_v; expect void "line 3: F5.message message invalid 'text'"
  fresh content_not_list; run_v; expect void 'line 3: F5.content content invalid'
  fresh input_not_dict; run_v; expect void "line 3: F5.input input invalid 'opus'"
}

@test 'F6 an absent model cannot be evidence, any present bad model voids' {
  fresh no_model; run_v; expect void 'opus: no top-level Agent/Task call'
  field 'v["models_spawned"] == ["sonnet"]'
  fresh model_null; run_v; expect void 'line 3: F6 model invalid None'
  fresh model_int; run_v; expect void 'line 3: F6 model invalid 1'
  fresh model_empty; run_v; expect void "line 3: F6 model invalid ''"
  fresh model_space; run_v; expect void "line 3: F6 model invalid 'opus '"
}

@test 'F7 a notification needs tool_use_id and a known status' {
  fresh unknown_status; run_v; expect void "line 8: F7 status invalid 'done'"
  fresh no_status; run_v; expect void 'line 8: F7 status missing'
}

@test 'F8 a sync tool_result is never read as completion' {
  fresh no_note; run_v; expect void "F18 call 'toolu_opus' (opus): no completion"
  ! grep -q tool_result "$VALIDATE"
}

@test 'F9 the last result needs subtype success and is_error false, both present' {
  for m in bare_result no_is_error error_result error_subtype is_error_null is_error_str; do
    fresh "$m"; run_v; expect void 'final result: F9'
  done
  fresh no_result; run_v; expect void 'final result: F9 missing'
  fresh first_error; run_v; expect valid
}

@test 'F10 a non-finite or non-numeric cost is null and does not void' {
  for m in cost_nan cost_huge cost_str cost_bool no_cost; do
    fresh "$m"; run_v; expect valid; field 'v["cost_usd_claude"] is None'
  done
  fresh; run_v; field 'v["cost_usd_claude"] == 1.25'
}

@test 'F11 a guard.log line that is not a JSON object voids' {
  fresh guard_garbage; run_v; expect void 'guard.log line 5: F11 unparseable'
}

@test 'F12 a guard.log decision other than allow or deny voids' {
  fresh guard_decision; run_v; expect void "guard.log line 5: F12 decision invalid 'error'"
  fresh guard_no_decision; run_v; expect void 'guard.log line 5: F12 decision missing'
}

@test 'F13 a guard allow needs a valid model, and a deny is not an allow' {
  fresh guard_model; run_v; expect void 'guard.log line 2: F13 model invalid' 'sonnet: no guard allow'
  fresh guard_deny_model; run_v; expect void 'sonnet: no guard allow'
}

@test 'F14 the deny summary keeps string fields only, capped at 80' {
  fresh deny_nan; run_v; expect valid
  field 'v["guard_denies"]["count"] == 2 and v["guard_denies"]["first"][1] == {"tool": "Bash", "command": "c" * 80}'
}

@test 'F15 exit.txt must say exit 0 exactly' {
  fresh exit124; run_v; expect void "exit.txt: F15 'exit=124'"
  fresh no_exit; run_v; expect void 'exit.txt: F15 missing or unreadable'
}

@test 'F16 the report must be a non-empty regular file' {
  fresh report_empty; run_v; expect void 'report: F16 empty'
  fresh no_report; run_v; expect void 'report: F16 missing or not a regular file'
}

@test 'F17 symlinked or non-regular evidence files are not read' {
  fresh; mv "$OUT/stream.jsonl" real; ln -s "$PWD/real" "$OUT/stream.jsonl"; run_v
  expect void 'stream.jsonl: unreadable'
  fresh; mv "$OUT/guard.log" real2; ln -s "$PWD/real2" "$OUT/guard.log"; run_v; expect void 'guard.log: unreadable'
  fresh; mv "$OUT/interrogate-report.md" real3; ln -s "$PWD/real3" "$OUT/interrogate-report.md"; run_v
  expect void 'report: F16 missing or not a regular file'
  fresh no_exit; mkfifo "$OUT/exit.txt"; run timeout 20 python3 -I "$VALIDATE" "$OUT"
  [ "$status" -eq 0 ]; expect void 'exit.txt: F15 missing or unreadable'
  fresh no_stream; run_v; expect void 'stream.jsonl: missing'
  fresh no_guard; run_v; expect void 'guard.log: missing'
}

@test 'F18 every top-level call that names a model must complete' {
  fresh failed; run_v; expect void "F18 call 'toolu_sonnet' (sonnet): failed"
  fresh conflict; run_v; expect void "F18 call 'toolu_sonnet' (sonnet): completed,failed"
  fresh second_killed; run_v; expect void "F18 call 'toolu_opus2' (opus): killed"
  field 'v["evidence"]["opus"]["completed"] is False'
}

@test 'F18 each expected model needs a call and a guard allow' {
  fresh guard_skip; run_v; expect void 'sonnet: no guard allow'
  field 'v["evidence"]["sonnet"] == {"tool_use": True, "completed": True, "guard_allow": False}'
  fresh; PRP_INTERROGATE_ALLOWED_MODELS=opus run_v --expect-models opus,fable
  expect void 'fable: no top-level Agent/Task call' 'fable: no guard allow'
}

@test 'C1 a newline in input.model voids and cannot forge the stdout line' {
  fresh newline_model; run_v
  expect void "F6 model invalid 'opus\\nVALID models=x'"
  [ "$output" = 'VOID models=sonnet reasons=2' ]
}

@test 'C2 a NaN in a deny line still leaves a strict validity.json' {
  fresh deny_nan; run_v; expect valid
}

@test 'C3 when the full doc cannot be written, a minimal void doc is' {
  fresh
  in_process '
real = mod.write_validity
def first_fails(o, doc):
    if doc["verdict"] != "void":
        raise ValueError("forced")
    real(o, doc)
with patch.object(mod, "write_validity", side_effect=first_fails):
    mod.main(["validate.py", out])'
  [ "$status" -eq 0 ]; expect void 'validity.json not written: ValueError'
}

@test 'C4 when both writes fail there is one stderr VOID line and exit 0' {
  fresh; printf '{"verdict": "valid"}\n' > "$OUT/validity.json"; mkdir "$OUT/validity.json.tmp"
  run --separate-stderr python3 -I "$VALIDATE" "$OUT"
  [ "$status" -eq 0 ]; [ "$stderr" = 'VOID validity.json not written: IsADirectoryError' ]
  [ ! -e "$OUT/validity.json" ]
  run --separate-stderr python3 -I "$VALIDATE" "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 0 ]; [[ "$stderr" == 'VOID usage'* ]]
}

@test 'C5 an exception in the verdict print gives a stderr VOID line and exit 0' {
  fresh
  in_process '
with patch.object(builtins, "print", side_effect=OSError("broken stdout")):
    mod.main(["validate.py", out])'
  [ "$status" -eq 0 ]; [ "$stderr" = 'VOID verdict line not printed: OSError' ]; expect valid
}

@test 'C6 a stale validity.json is unlinked before anything else' {
  fresh; printf '{"verdict": "valid"}\n' > "$OUT/validity.json"
  in_process '
with patch.object(mod, "write_validity", side_effect=OSError("forced")):
    mod.main(["validate.py", out])'
  [ "$status" -eq 0 ]; [ "$stderr" = 'VOID validity.json not written: OSError' ]; [ ! -e "$OUT/validity.json" ]
  fresh exit124; in_process '
with patch.object(mod, "walk_stream", side_effect=RuntimeError("forced crash")):
    mod.main(["validate.py", out])'
  [ "$status" -eq 0 ]; expect void 'validator crashed: RuntimeError'
}

@test 'C7 the run built from the real-sample shapes is valid' {
  fresh; run_v
  [ "$output" = 'VALID models=opus,sonnet reasons=0' ]; expect valid
  field 'v["models_spawned"] == ["opus", "sonnet"] and v["guard_denies"]["count"] == 1 and v["unparsed_lines"] == 0'
}

@test 'C8 chela is not validated here, so --expect-chela fails closed' {
  fresh; run_v --expect-chela "$OUT/chela"
  expect void 'usage: chela validation not implemented (agent-devops#1456 PR-B3c)'
  fresh; run_v --expect-models; expect void 'usage: bad or repeated argument'
  fresh; run_v --expect-models 'opus,,x'; expect void 'usage: bad --expect-models'
  ! python3 -I "$MK" "$OUT" not_a_mutation 2>/dev/null
}

@test 'T3 parsed JSON is read only through take and take_opt, with real row labels' {
  python3 -I - "$VALIDATE" <<'PY'
import ast, sys
ROWS = {"F%d" % n for n in range(1, 19)} | {"F5.message", "F5.content", "F5.input"}
# Non-JSON names that may be subscripted, .get()-ed or used with in, and why.
ALLOW = {
    "argv": "command-line list", "self": "Reasons internals", "info": "line counters",
    "doc": "the output document", "evidence": "the output evidence", "calls": "id to model map",
    "status": "id to status-set map", "view": "memoryview of the output bytes",
    "allowed": "one_of closure tuple", "text": "a str already checked by type()",
    "AGENT_TOOLS": "constant tuple", "repr": "slice of a repr() string",
    "allows": "set of guard-allowed models", "seen": "set of argv flags seen",
}
def root(node):
    while isinstance(node, (ast.Attribute, ast.Subscript, ast.Call)):
        node = node.func if isinstance(node, ast.Call) else node.value
    return node.id if isinstance(node, ast.Name) else type(node).__name__
def audit(src):
    problems = []
    tree = ast.parse(src)
    skip = set()
    for f in ast.walk(tree):
        if isinstance(f, ast.FunctionDef) and f.name in ("take", "take_opt"):
            skip |= {id(n) for n in ast.walk(f)}
    for n in ast.walk(tree):
        if id(n) in skip:
            continue
        if isinstance(n, ast.Subscript) and root(n.value) not in ALLOW:
            problems.append("line %d: subscript on %s" % (n.lineno, root(n.value)))
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Attribute) and n.func.attr == "get" \
                and root(n.func.value) not in ALLOW:
            problems.append("line %d: .get on %s" % (n.lineno, root(n.func.value)))
        if isinstance(n, ast.Compare):
            for op, right in zip(n.ops, n.comparators):
                if isinstance(op, (ast.In, ast.NotIn)) and not isinstance(right, ast.Tuple) \
                        and root(right) not in ALLOW:
                    problems.append("line %d: in-test on %s" % (n.lineno, root(right)))
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in ("take", "take_opt"):
            label = n.args[3] if len(n.args) > 3 else None
            if not (isinstance(label, ast.Constant) and label.value in ROWS):
                problems.append("line %d: label %s" % (n.lineno, ast.dump(label) if label else None))
    return problems
found = audit(open(sys.argv[1]).read())
assert not found, found
planted = audit('d = {}\nx = d.get("k")\ny = take(d, "k", k_str, "F99")\n')
assert len(planted) == 2 and "get" in planted[0] and "label" in planted[1], planted
PY
}
