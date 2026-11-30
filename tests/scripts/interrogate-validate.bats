#!/usr/bin/env bats
# One @test per Field Contract row F1-F18 and Corollary C1-C8 of the PR-B3 v2 plan, plus the
# field-read audit (T3). mkstream.py builds the valid run and applies one named mutation.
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
# field FILE EXPR: a python expression over v (validity.json) must hold.
field() { python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1])); assert eval(sys.argv[2]), v' "$OUT/validity.json" "$1"; }

@test 'F1 a stream line that is not a JSON object voids with its line number' {
  fresh garbage; run_v; expect void 'stream.jsonl line 3: unparseable'
  fresh not_object; run_v; expect void 'line 11: unparseable' 'line 12: unparseable' 'line 13: unparseable'
  fresh many_garbage; run_v; expect void 'stream.jsonl: (+2 more) lines: unparseable'
}

@test 'F2 every event needs the one session_id of the stream' {
  fresh no_sid; run_v; expect void 'stream.jsonl line 4: session_id missing'
  fresh other_sid; run_v; expect void 'stream.jsonl line 4: session_id differs'
}

@test 'F3 a stream with no system/init event voids' {
  fresh no_init; run_v; expect void 'stream.jsonl: no system/init event'
}

@test 'F4 an assistant event needs parent_tool_use_id, null or a string' {
  fresh no_parent; run_v; expect void 'line 3: parent_tool_use_id missing' 'opus: no top-level'
  fresh bad_parent; run_v; expect void 'line 3: parent_tool_use_id invalid'
  fresh nested; run_v; expect void 'opus: no top-level Agent/Task call'
}

@test 'F5 a top-level Agent call needs a unique string id' {
  fresh no_id; run_v; expect void 'line 3: tool_use id missing' 'opus: no top-level'
  fresh dup_id; run_v; expect void 'line 6: tool_use id duplicate' 'sonnet: no top-level'
  fresh task_tool; run_v; expect valid
}

@test 'F6 an absent model cannot be evidence, an invalid model voids' {
  fresh no_model; run_v; expect void 'opus: no top-level Agent/Task call'
  field 'v["models_spawned"] == ["sonnet"]'
  fresh bad_model; run_v; expect void 'line 3: model invalid 7'
}

@test 'F7 only completed is success, other statuses fail or void' {
  fresh failed; run_v; expect void 'sonnet: no completion'
  fresh unknown_status; run_v; expect void "unknown status 'done'"
  fresh no_status; run_v; expect void 'task_notification tool_use_id or status missing' 'sonnet: no completion'
  fresh conflict; run_v; expect void 'conflicting notifications' 'sonnet: no completion'
}

@test 'F8 a sync tool_result is never read as completion' {
  fresh no_note; run_v; expect void 'opus: no completion'
  ! grep -q tool_result "$VALIDATE"
}

@test 'F9 the last result needs subtype success and is_error false, both present' {
  for m in bare_result no_is_error error_result error_subtype; do
    fresh "$m"; run_v; expect void 'final result: subtype/is_error not success'
  done
  fresh no_result; run_v; expect void 'final result: missing'
  fresh first_error; run_v; expect valid
}

@test 'F10 a non-finite or non-numeric cost is null and does not void' {
  for m in cost_nan cost_huge cost_str cost_bool no_cost; do
    fresh "$m"; run_v; expect valid; field 'v["cost_usd_claude"] is None'
  done
  fresh; run_v; field 'v["cost_usd_claude"] == 1.25'
}

@test 'F11 a guard.log line that is not a JSON object voids' {
  fresh guard_garbage; run_v; expect void 'guard.log line 4: unparseable'
}

@test 'F12 a guard.log decision other than allow or deny voids' {
  fresh guard_decision; run_v; expect void 'guard.log line 4: unknown decision'
  fresh guard_no_decision; run_v; expect void 'guard.log line 4: unknown decision'
}

@test 'F13 a guard allow needs a valid model, and a deny is not an allow' {
  fresh guard_model; run_v; expect void 'guard.log line 2: model invalid' 'sonnet: no guard allow'
  fresh guard_deny_model; run_v; expect void 'sonnet: no guard allow'
}

@test 'F14 the deny summary keeps string fields only, capped at 80' {
  fresh deny_nan; run_v; expect valid
  field 'v["guard_denies"]["count"] == 2 and v["guard_denies"]["first"][1] == {"tool": "Bash", "command": "c" * 80}'
}

@test 'F15 exit.txt must say exit 0 exactly' {
  fresh exit124; run_v; expect void "exit.txt: 'exit=124'"
  fresh no_exit; run_v; expect void 'exit.txt: missing or unreadable'
}

@test 'F16 the report must be a non-empty regular file' {
  fresh report_empty; run_v; expect void 'report empty'
  fresh no_report; run_v; expect void 'report missing or not a regular file'
}

@test 'F17 symlinked or non-regular evidence files are not read' {
  fresh; mv "$OUT/stream.jsonl" real; ln -s "$PWD/real" "$OUT/stream.jsonl"; run_v
  expect void 'stream.jsonl: unreadable'
  fresh; mv "$OUT/guard.log" real2; ln -s "$PWD/real2" "$OUT/guard.log"; run_v; expect void 'guard.log: unreadable'
  fresh no_exit; mkfifo "$OUT/exit.txt"; run timeout 20 python3 -I "$VALIDATE" "$OUT"
  [ "$status" -eq 0 ]; expect void 'exit.txt: missing or unreadable'
  fresh no_stream; run_v; expect void 'stream.jsonl: missing'
  fresh no_guard; run_v; expect void 'guard.log: missing'
}

@test 'F18 each expected model needs a call, a completion and a guard allow' {
  fresh guard_skip; run_v; expect void 'sonnet: no guard allow'
  field 'v["evidence"]["sonnet"] == {"tool_use": True, "completed": True, "guard_allow": False}'
  fresh; PRP_INTERROGATE_ALLOWED_MODELS=opus run_v --expect-models opus,fable
  expect void 'fable: no top-level Agent/Task call' 'fable: no guard allow'
}

@test 'C1 a newline in input.model voids and cannot forge the stdout line' {
  fresh newline_model; run_v
  expect void "model invalid 'opus\\nVALID models=x'"
  [ "$output" = 'VOID models=sonnet reasons=2' ]
}

@test 'C2 a NaN in a deny line still leaves a strict validity.json' {
  fresh deny_nan; run_v; expect valid
}

@test 'C3 when the full doc cannot be written, a minimal void doc is' {
  fresh
  run --separate-stderr python3 -I - "$VALIDATE" "$OUT" <<'PY'
import importlib.util, sys
from unittest.mock import patch
spec = importlib.util.spec_from_file_location("validate", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
real = mod.write_validity
def first_fails(out, doc):
    if doc["verdict"] != "void":
        raise ValueError("forced")
    real(out, doc)
with patch.object(mod, "write_validity", side_effect=first_fails):
    mod.main(["validate.py", sys.argv[2]])
PY
  [ "$status" -eq 0 ]; expect void 'validity.json not written: ValueError'
}

@test 'C4 when both writes fail there is one stderr VOID line and exit 0' {
  fresh; printf '{"verdict": "valid"}\n' > "$OUT/validity.json"; mkdir "$OUT/validity.json.tmp"
  run --separate-stderr python3 -I "$VALIDATE" "$OUT"
  [ "$status" -eq 0 ]; [ "$stderr" = 'VOID validity.json not written: IsADirectoryError' ]
  [ ! -e "$OUT/validity.json" ]
  chmod 500 "$OUT"; run --separate-stderr python3 -I "$VALIDATE" "$OUT"; chmod 700 "$OUT"
  [ "$status" -eq 0 ]; [[ "$stderr" == 'VOID usage'* ]]
}

@test 'C5 an exception in the verdict print gives a stderr VOID line and exit 0' {
  fresh
  run --separate-stderr python3 -I - "$VALIDATE" "$OUT" <<'PY'
import builtins, importlib.util, sys
from unittest.mock import patch
spec = importlib.util.spec_from_file_location("validate", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
with patch.object(builtins, "print", side_effect=OSError("broken stdout")):
    sys.exit(mod.main(["validate.py", sys.argv[2]]))
PY
  [ "$status" -eq 0 ]; [ "$stderr" = 'VOID verdict line not printed: OSError' ]; expect valid
}

@test 'C6 a stale validity.json never survives a void run' {
  fresh exit124; printf '{"verdict": "valid"}\n' > "$OUT/validity.json"
  run --separate-stderr python3 -I - "$VALIDATE" "$OUT" <<'PY'
import importlib.util, sys
from unittest.mock import patch
spec = importlib.util.spec_from_file_location("validate", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
with patch.object(mod, "walk_stream", side_effect=RuntimeError("forced crash")):
    mod.main(["validate.py", sys.argv[2]])
PY
  [ "$status" -eq 0 ]; expect void 'validator crashed: RuntimeError'; [ ! -e "$OUT/validity.json.tmp" ]
}

@test 'C7 the run built from the real-sample shapes is valid' {
  fresh; run_v
  [ "$output" = 'VALID models=opus,sonnet reasons=0' ]; expect valid
  field 'v["models_spawned"] == ["opus", "sonnet"] and v["guard_denies"]["count"] == 1 and v["unparsed_lines"] == 0'
}

@test 'C8 a chela failure on a valid Claude run is partial, on a void one stays void' {
  for m in chela_exit1 chela_nodone chela_nofindings no_gptsol; do
    fresh "$m" "$([ "$m" = no_gptsol ] && echo chela_ok)"; run_v --expect-chela "$OUT/chela"; expect partial 'chela:'
  done
  fresh chela_ok; run_v --expect-chela "$OUT/chela"; expect valid
  fresh chela_exit1 failed; run_v --expect-chela "$OUT/chela"; expect void 'sonnet: no completion' 'chela: exit.txt'
  fresh; run_v --expect-models; expect void 'usage: bad or repeated argument'
}

@test 'T3 every field read in validate.py carries its Field Contract row tag' {
  python3 -I - "$VALIDATE" <<'PY'
import re, sys
src = open(sys.argv[1]).read().splitlines()
reads = [(i + 1, l) for i, l in enumerate(src) if re.search(r"\.get\(|\[[\"']", l)]
untagged = [(n, l) for n, l in reads if not re.search(r"# F[0-9]+", l)
            and not l.lstrip().startswith(("doc[", "evidence[", "chela[", "bad[", "info["))
            and "status.get(" not in l
            and "doc[\"" not in l and "chela[\"" not in l]
assert not untagged, untagged
tags = set(re.findall(r"# F([0-9]+)", "\n".join(src)))
missing = [n for n in range(1, 19) if str(n) not in tags]
assert not missing, missing
PY
}
