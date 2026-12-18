---
status: pending
plan: pf-419-keep-v3 (#419 part 2, v3 — replaces closed PR #429, which replaced #428)
issue: gobikom/prp-framework#419 item 2
runner: bats (tests/scripts/gen-ai-context-sandbox.bats), bash -n
mode: fast-track
Tier: gate — fail-closed read path of the PROJECT.md generator
base: origin/main b4ad96c + cherry-picked #429 commits be5fea5 7b84df0 667c860 d8ecda6 0a414f4
extends: .prp-output/plans/pf-419-keep-v2-one-read.plan.md (all of v2 still holds, except as amended below)
---

# #419 part 2 v3: the Stack read goes back under its own condition, and I-ONE-READ is scoped to what it covers

## 1. Why v3

#429 reached cap 2/2. Its R2 had one Important from code-reviewer (run 20261218T014718Z-060a8fc2, head eaacda2,
comment 7827361995). R1 had already raised the same point as a Low, so this is a repeated family.

The problem is in `_build_project_md` (`scripts/gen-ai-context.sh:912`):

```bash
old_block=$(sed -n "${begin},${end}p" "$src")
```

That line runs **unconditionally**. So on the keep path the stored block is read twice: once by this sed and once by
the awk pass. That contradicts the declared `I-ONE-READ` ("exactly one command, the awk pass"). It is not fail-open:
the assignment is guarded by errexit. But the invariant as written is false.

On origin/main this sed sits **inside** the Stack-failure `if`. #428 hoisted it out, and v2 kept the hoist.

## 2. Change (one hunk in the script, plus wording and one test)

1. Move `local old_block old_line stack_prefix=…` and `old_block=$(sed -n "${begin},${end}p" "$src")` back inside
   `if [ "$STACK_SCAN_FAILED" -eq 1 ] || [ "$STACK_READ_FAILED" -eq 1 ]; then`. That is exactly where origin/main has
   them. Keep the rc-guarded grep from 2a200f8. If the hoist was there to declare `local`s once, keep the `local`
   declarations above the `if` and move only the `sed` assignment.
2. Re-word **I-ONE-READ** in the script comment, the plan v2 and the PR body: "inside `_keep_sections` (the Entry
   points / Exports keep), the stored block is read by exactly one command, the awk pass … The Stack keep (plan §3.6,
   out of scope) keeps its own rc-guarded sed+grep read, and runs only when a Stack scan or read failed." Update the
   comment at about :910 to match.
3. New test **K18**: in a run where **only** the package.json read fails, and the Stack scan and read are fine, a
   `sed` shim that logs its argv records **no** `sed -n <begin>,<end>p` call. A second assertion: the run still keeps
   Entry and Exports byte-identical, as in K1/K9. This tests the property itself (the keep path makes one read). It
   does not test the symptom.

## 3. Invariants

- **I-KEEP v2**: unchanged from v2.
- **I-ONE-READ (v3 scope)**: as reworded in §2.2.
  - **Verified by:** K12–K14, K17 (from v2), and K18.

## 4. Validation

```bash
cd ~/wt/pf-419-keep3
bash -n scripts/gen-ai-context.sh
bats tests/scripts/gen-ai-context-sandbox.bats    # report ok/total
bats tests/scripts/                               # 0 not ok
git diff origin/main -- scripts/gen-ai-context.sh | grep -n 'old_block=\$(sed'   # the sed line appears only inside the Stack if
```

## 5. PR body

Same as v2 §8, plus:

- "Replaces #429 (closed at cap 2/2; R2 Important = R1 Low, the unconditional old_block sed). Carries its commits."
- the R1/R2 history of #428 and #429 in one line each
- column-0 `Follow-up: https://github.com/gobikom/prp-framework/issues/426`
- `Closes #419`
