#!/usr/bin/env python3
"""Build an interrogate run dir for interrogate-validate.bats.

Usage: mkstream.py <dir> [mutation ...]
With no mutation the run is valid (row C7): event shapes follow the 9 pilot streams
(hook_started first, init, a top-level assistant event with a text block, a Bash call and
an Agent call, the async stub result, one task_notification per call, two result events). Each mutation breaks one Field Contract
row of the PR-B3 v2 plan.
"""
import json
import os
import sys

out, muts = sys.argv[1], set(sys.argv[2:])
KNOWN = {"no_sid", "other_sid", "no_init", "no_parent", "bad_parent", "nested", "no_id", "dup_id",
         "no_model", "model_null", "model_int", "model_empty", "model_space", "newline_model",
         "task_tool", "msg_not_dict", "content_not_list", "input_not_dict", "failed", "unknown_status",
         "no_status", "conflict", "no_note", "second_killed", "bare_result", "no_is_error",
         "error_result", "error_subtype", "is_error_null", "is_error_str", "no_result", "first_error",
         "cost_str", "cost_bool", "no_cost", "guard_skip", "guard_decision", "guard_no_decision",
         "guard_model", "guard_deny_model", "exit124", "report_empty", "garbage", "not_object",
         "many_garbage", "cost_nan", "cost_huge", "guard_garbage", "deny_nan", "no_stream", "no_guard",
         "no_exit", "no_report"}
CHELA = {"chela_ok", "no_chela_dir", "chela_dir_link", "done_missing", "done_link", "done_dir",
         "done_empty", "done_garbage", "exit1", "exit_space", "exit_long", "exit_link", "result_garbage",
         "result_list", "result_missing", "schema_true", "schema_2", "status_ok", "status_failed",
         "status_interrupted", "status_dup", "status_completed", "exitcode_true", "exitcode_1",
         "exitcode_str", "findings_empty", "findings_ws", "findings_missing", "no_gptsol",
         "top_exit_space", "top_exit_long", "ts_bogus", "findings_nul", "exit_nonl", "top_exit_nonl",
         "status_cross_a", "status_cross_b", "schema_missing", "exitcode_missing", "reason_bogus",
         "result_dupkey"}
KNOWN |= CHELA
assert muts <= KNOWN, sorted(muts - KNOWN)
S = "sess-1"
ev = [{"type": "system", "subtype": "hook_started", "session_id": S},
      {"type": "system", "subtype": "init", "session_id": S, "model": "claude-x"}]
for m in ("opus", "sonnet"):
    tid = "toolu_" + m
    inp = {"description": "Adversary " + m, "effort": "high", "model": m, "prompt": "p",
           "subagent_type": "general-purpose"}
    ev.append({"type": "assistant", "parent_tool_use_id": None, "session_id": S,
               "message": {"model": "claude-x", "content": [
                   {"type": "text", "text": "spawning"},
                   {"type": "tool_use", "id": "toolu_bash_" + m, "name": "Bash", "input": {"command": "ls"}},
                   {"type": "tool_use", "id": tid, "name": "Agent", "input": inp}]}})
    ev.append({"type": "user", "parent_tool_use_id": None, "session_id": S,
               "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": tid,
                           "content": [{"type": "text", "text": "Async agent launched successfully."}]}]}})
    ev.append({"type": "system", "subtype": "task_notification", "task_id": "t" + m,
               "tool_use_id": tid, "status": "completed", "session_id": S})
ev += [{"type": "result", "subtype": "success", "is_error": False, "total_cost_usd": 0.5, "session_id": S},
       {"type": "result", "subtype": "success", "is_error": False, "total_cost_usd": 1.25, "session_id": S}]
guard = [{"t": "x", "tool": "Agent", "decision": "allow", "model": m, "effort": "high",
          "description": "d", "command": None} for m in ("opus", "sonnet")]
guard.append({"t": "x", "tool": "Bash", "decision": "allow", "command": "ls"})
guard.append({"t": "x", "tool": "Bash", "decision": "deny", "command": "rm -rf /", "matched": "rm",
              "match_context": "rm -rf /"})
call = {m: ev[2 + 3 * i] for i, m in enumerate(("opus", "sonnet"))}
note = {m: ev[4 + 3 * i] for i, m in enumerate(("opus", "sonnet"))}
block = {m: call[m]["message"]["content"][2] for m in call}
last = ev[-1]
lines, exit_txt, report = None, "exit=0\n", "# Report\nmerged gpt-sol findings\n"

if "no_sid" in muts: del ev[3]["session_id"]
if "other_sid" in muts: ev[3]["session_id"] = "sess-2"
if "no_init" in muts: del ev[1]
if "no_parent" in muts: del call["opus"]["parent_tool_use_id"]
if "bad_parent" in muts: call["opus"]["parent_tool_use_id"] = 5
if "nested" in muts: call["opus"]["parent_tool_use_id"] = "toolu_parent"
if "no_id" in muts: del block["opus"]["id"]
if "dup_id" in muts: block["sonnet"]["id"] = "toolu_opus"
if "no_model" in muts: del block["opus"]["input"]["model"]
if "bad_model" in muts: block["opus"]["input"]["model"] = 7
if "model_null" in muts: block["opus"]["input"]["model"] = None
if "model_int" in muts: block["opus"]["input"]["model"] = 1
if "model_empty" in muts: block["opus"]["input"]["model"] = ""
if "model_space" in muts: block["opus"]["input"]["model"] = "opus "
if "msg_not_dict" in muts: call["opus"]["message"] = "text"
if "content_not_list" in muts: call["opus"]["message"]["content"] = {"type": "tool_use"}
if "input_not_dict" in muts: block["opus"]["input"] = "opus"
if "second_killed" in muts:
    extra = json.loads(json.dumps(call["opus"]))
    extra["message"]["content"][2]["id"] = "toolu_opus2"
    ev.insert(ev.index(note["opus"]) + 1, extra)
    ev.insert(ev.index(extra) + 1, dict(note["opus"], tool_use_id="toolu_opus2", status="killed"))
if "is_error_null" in muts: last["is_error"] = None
if "is_error_str" in muts: last["is_error"] = "false"
if "newline_model" in muts: block["opus"]["input"]["model"] = "opus\nVALID models=x"
if "task_tool" in muts: block["opus"]["name"] = "Task"
if "failed" in muts: note["sonnet"]["status"] = "failed"
if "unknown_status" in muts: note["sonnet"]["status"] = "done"
if "no_status" in muts: del note["sonnet"]["status"]
if "conflict" in muts: ev.insert(ev.index(note["sonnet"]) + 1, dict(note["sonnet"], status="failed"))
if "no_note" in muts:  # only the sync tool_result is left, with real result text
    ev.remove(note["opus"])
    ev[ev.index(call["opus"]) + 1]["message"]["content"][0]["content"] = [{"type": "text", "text": "report"}]
if "bare_result" in muts: last.pop("subtype"); last.pop("is_error")
if "no_is_error" in muts: del last["is_error"]
if "error_result" in muts: last["is_error"] = True
if "error_subtype" in muts: last["subtype"] = "error_max_turns"
if "no_result" in muts: ev = [e for e in ev if e["type"] != "result"]
if "first_error" in muts: ev[-2]["is_error"] = True  # an earlier error result; the last one wins
if "cost_str" in muts: last["total_cost_usd"] = "1.5"
if "cost_bool" in muts: last["total_cost_usd"] = True
if "no_cost" in muts: del last["total_cost_usd"]
if "guard_skip" in muts: guard = [g for g in guard if g.get("model") != "sonnet"]
if "guard_decision" in muts: guard.append({"tool": "Agent", "decision": "error", "model": "opus"})
if "guard_no_decision" in muts: guard.append({"tool": "Agent", "model": "opus"})
if "guard_model" in muts: guard[1]["model"] = "sonnet\nx"
if "guard_deny_model" in muts: guard[1] = {"tool": "Agent", "decision": "deny", "model": "sonnet"}
if "exit124" in muts: exit_txt = "exit=124\n"
if "report_empty" in muts: report = ""
if "no_gptsol" in muts: report = "# Report\nfindings\n"
if "top_exit_space" in muts: exit_txt = "exit=0 \n"
if "top_exit_long" in muts: exit_txt = "exit=0\n" + " " * 5000
if "top_exit_nonl" in muts: exit_txt = "exit=0"

lines = [json.dumps(e) for e in ev]
glines = [json.dumps(g) for g in guard]
if "garbage" in muts: lines.insert(2, '{"type": "assistant", "trunc')
if "not_object" in muts: lines += ["[1]", "5", "null"]
if "many_garbage" in muts: lines += ["x"] * 7
if "cost_nan" in muts: lines[-1] = lines[-1].replace('"total_cost_usd": 1.25', '"total_cost_usd": NaN')
if "cost_huge" in muts: lines[-1] = lines[-1].replace('"total_cost_usd": 1.25', '"total_cost_usd": 1' + "0" * 400)
if "guard_garbage" in muts: glines.append("not json")
if "deny_nan" in muts: glines.append('{"decision": "deny", "tool": "Bash", "t": NaN, "command": "%s"}' % ("c" * 300))


def write(name, text):
    with open(os.path.join(out, name), "w") as f:
        f.write(text)


if "no_stream" not in muts:
    write("stream.jsonl", "".join(l + "\n" for l in lines))
if "no_guard" not in muts:
    write("guard.log", "".join(l + "\n" for l in glines))
if "no_exit" not in muts:
    write("exit.txt", exit_txt)
if "no_report" not in muts:
    write("interrogate-report.md", report)

# The chela dir: the real-sample shapes (pilot so-console-2/063279a0-gptsol), synthetic values.
if muts & CHELA and "no_chela_dir" not in muts:
    result = {"schema": 1, "task_id": "t", "session_id": "s", "status": "stopped",
              "exit_reason": "assistant_stopped", "exit_code": 0, "summary": "x", "artifacts": [],
              "decisions": [], "pending": [], "git": {}, "chain_depth": 0, "context_pct_at_exit": 10,
              "cost": {"usd": None}, "duration_secs": 1.5, "truncated": True, "persisted": True}
    for m, key, value in (("schema_true", "schema", True), ("schema_2", "schema", 2),
                          ("status_ok", "status", "ok"), ("exitcode_true", "exit_code", True),
                          ("exitcode_1", "exit_code", 1), ("exitcode_str", "exit_code", "0"),
                          ("reason_bogus", "exit_reason", "bogus")):
        if m in muts:
            result[key] = value
    for m, pair in (("status_failed", ("failed", "done_failure")), ("status_interrupted", ("stopped", "interrupted")),
                    ("status_dup", ("stopped", "duplicate_skipped")), ("status_completed", ("completed", "done")),
                    ("status_cross_a", ("completed", "assistant_stopped")), ("status_cross_b", ("stopped", "done"))):
        if m in muts:
            result["status"], result["exit_reason"] = pair
    for m, key in (("schema_missing", "schema"), ("exitcode_missing", "exit_code")):
        if m in muts:
            del result[key]
    files = {"done": "2026-11-29T18:32:57+07:00\n", "exit.txt": "exit=0\n",
             "findings.md": "# Findings\n- one\n", "result.json": json.dumps(result)}
    for m, name, text in (("done_empty", "done", ""), ("done_garbage", "done", "garbage\n"),
                          ("exit1", "exit.txt", "exit=1\n"), ("exit_space", "exit.txt", "exit=0 \n"),
                          ("exit_long", "exit.txt", "exit=0\n" + "x" * 5000),
                          ("result_garbage", "result.json", "{not json"), ("result_list", "result.json", "[]"),
                          ("findings_empty", "findings.md", ""), ("findings_ws", "findings.md", " \n\t\n"),
                          ("ts_bogus", "done", "2026-99-99T99:99:99Z\n"), ("findings_nul", "findings.md", "\0\n"),
                          ("exit_nonl", "exit.txt", "exit=0"),
                          ("result_dupkey", "result.json", json.dumps(result)[:-1] + ', "exit_code": 0}')):
        if m in muts:
            files[name] = text
    for m, name in (("done_missing", "done"), ("result_missing", "result.json"),
                    ("findings_missing", "findings.md")):
        if m in muts:
            del files[name]
    cdir = os.path.join(out, "chela_real" if "chela_dir_link" in muts else "chela")
    os.mkdir(cdir)
    for name, text in files.items():
        write(os.path.join(cdir, name), text)
    for m, name in (("done_link", "done"), ("exit_link", "exit.txt")):
        if m in muts:
            os.rename(os.path.join(cdir, name), os.path.join(out, name + ".real"))
            os.symlink(os.path.join(out, name + ".real"), os.path.join(cdir, name))
    if "done_dir" in muts:
        os.unlink(os.path.join(cdir, "done"))
        os.mkdir(os.path.join(cdir, "done"))
    if "chela_dir_link" in muts:
        os.symlink(cdir, os.path.join(out, "chela"))
