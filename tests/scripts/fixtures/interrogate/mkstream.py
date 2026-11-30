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
lines, exit_txt, report = None, "exit=0\n", "# Report\nfindings\n"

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
