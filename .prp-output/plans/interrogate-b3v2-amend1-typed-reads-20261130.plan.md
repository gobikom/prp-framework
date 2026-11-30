---
status: pending
amends: interrogate-b3v2-validator-20261130.plan.md (PR gobikom/prp-framework#290)
reason: "#290 R1 @bad9fd8 run 20261130T073750Z-31d497cc: code 0C/1I (F6: present null model read as absent), SFH 0C/2I (chela reads outside the contract; F18 any() hides a failed call). Same family as #288: a present-but-mistyped or unchecked field is read as OK."
---

# Amendment 1: one typed reader, chela cut out, all calls completed (B3 v2, the one R1 fix commit)

> Written by psak (re-plan before the R1 fix; mechanism over rows). The implementer applies it in ONE fix commit.

## Root cause (psak's plan, again)

Every field is a hand-written `.get(...)` that carries a tag naming its Field Contract row. Each call site decides for itself what counts as absent, mistyped or unknown, and the T3 audit only checks that a tag exists, not that the read behind it obeys the row. So the #288 family keeps coming back one call site at a time (F6 `null`, the F5 message/content/input sub-cases). The chela reads were never in the contract at all. Adding rows does not close this; one reader does.

## Invariant (replaces the plan's Invariant line; the F-table stands with the changes below)

Invariant: **validate.py reads a field of parsed JSON only through one function, `take(obj, key, kind, label)`. It returns the value only if `obj` is a dict, `key` is present, and the value has exactly the kind's type (`bool` is never an `int`) and passes the kind's check (closed set, regex or range). In every other case it raises `Void(label)`. A `Void` anywhere voids the whole validity document, naming the label. There is no other read path: no `.get(`, no `[...]` subscript and no `in` test on parsed JSON outside `take`.**
- The only exception is `take_opt(obj, key, kind, label)`, for rows whose contract says absent means a fixed default: absent gives the default, but present and mistyped or unknown is still `Void`. Each use of `take_opt` names a row that says "absent ⇒ default".
- Verified by T3' (below) plus one `@test` per row.

## Changes to the Field Contract

1. **F6:** `input.model` is read with `take_opt(…, MODEL_RE)`. Absent gives the default model; present and null, non-str or not matching `MODEL_RE` ⇒ `Void("F6")`. Rows: null, int, `""`, `"opus "`.
2. **F5 sub-rows:** a top-level assistant event whose `message` is not a dict, whose `content` is not a list, or whose tool_use item has an `input` that is not a dict ⇒ `Void("F5.message")`, `Void("F5.content")` or `Void("F5.input")`. Each is a row and a test.
3. **F18 (psak decision):** **every** top-level Agent/Task call that has a model must end `completed` (via its task_notification, or the sync tool_result per the existing rows). A failed, stopped or never-finished call ⇒ VOID with a reason naming the call's tool_use_id and its status. `any()` is removed. Rationale: an advisory pass that lost a reviewer is not a complete pass; fail closed.
4. **Chela is cut from this PR (scope cut, psak decision):**
   - Remove `check_chela` and the chela reads.
   - `--expect-chela` stays in the usage, but any use of it exits with the usage error `chela validation not implemented (agent-devops#1456 PR-B3c)` and writes a VOID validity. This is fail-closed: a run that expected chela can never come out VALID.
   - The chela contract (done regular file, `exit.txt` == `exit=0`, `result.json` read through `take` with `status` in a closed set from the real pilot sample, `exit_code` int 0 and not bool, a non-empty `findings.md`, the report marker) becomes **PR-B3c**, its own small plan written by psak after #290 merges.
   - **PR-C must not merge before B3c.** Its runner passes `--expect-chela` and would otherwise void every run.

## T3' (replaces T3, the field-read audit)

An `ast` walk over `validate.py`:
- (a) every `Call` whose func is `Attribute(attr="get")` and every `Subscript` and `Compare(In/NotIn)` is allowed only inside the bodies of `take` and `take_opt`, or on a name in a fixed, anchored allowlist of non-JSON locals (e.g. `sys.argv`, the `reasons` list). The allowlist is a literal in the test with a one-line reason each;
- (b) every `take`/`take_opt` call's `label` argument is a string literal naming an existing row id in the contract table that the test embeds;
- (c) a negative self-test: a synthetic module with a raw `.get(` on a parsed object, plus a `take` call with an unknown label, must both be reported.

## Size

Current 729. Cutting chela removes about 60 lines (code and tests), and the reader plus the rows adds about 90–110. Target ≤ 790, **hard stop 800**: over it ⇒ stop, do not push, and report.

## Fix procedure

1. Apply this in ONE fix commit; push.
2. CI green at the new head.
3. R2 `--since-last-review`, FULL-DIFF at gate tier.
4. Clean ⇒ L2 + merger.
5. R2 shows this family again or a new Important that needs a push ⇒ `[DELEGATE-ESCALATE]`; never an R3. psak will then close #290 and re-scope.
