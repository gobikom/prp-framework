#!/usr/bin/env bats
# One @test per runner row R1-R20 (PR-C plan, C2) and C2b-M2/M2b (PR-C2b plan). The real bwrap runs; the
# claude and chela stubs (fixtures/interrogate) probe from inside and record into the scratch dir.
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
RUN="$REPO_ROOT/scripts/review/interrogate/run.sh"
FX="$BATS_TEST_DIRNAME/fixtures/interrogate"

setup() {
  T=$BATS_TEST_TMPDIR; A=$T/author; OUT=$T/out; BIN=$T/bin; S=$T/out/scratch
  mkdir -p "$A" "$BIN" "$T/home/.ssh" "$T/home/.config/gh" "$T/home/.task-state" "$T/home/.chela/codex-auth"
  echo key > "$T/home/.ssh/id_ed25519"; fcred "$T/cred" $(( $(date +%s) + 86400 ))
  printf '#!/bin/sh\n"$@" < /dev/null > /dev/null 2>&1; echo "hook-rc=$?"\n' > "$T/adapter"; chmod +x "$T/adapter"
  git -C "$A" init -q; git -C "$A" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
  B=$(git -C "$A" rev-parse HEAD); echo x > "$A/f"; git -C "$A" add f
  git -C "$A" -c user.name=t -c user.email=t@t commit -q -m 'feat: the change'; H=$(git -C "$A" rev-parse HEAD)
  cp "$FX/claude" "$FX/chela" "$BIN/"; : > "$BIN/stub.conf"
  # credcopy.json: the exact bytes of run.sh's access-token-only credential copy of the fake credential (the R28 stub
  # writes it into scratch, as hostile code holding the whole file would). A host dir with a file stands in for ~/.claude.
  python3 -I -c 'import json,sys; o=json.load(open(sys.argv[1]))["claudeAiOauth"]; json.dump({"claudeAiOauth": {k: o[k] for k in ("accessToken", "expiresAt", "scopes", "subscriptionType") if k in o}}, open(sys.argv[2], "w"))' "$T/cred" "$BIN/credcopy.json"
  mkdir -p "$T/home/.claude"; echo host-state > "$T/home/.claude/host-state"
  export HOME=$T/home PATH="$BIN:$PATH" PRP_INTERROGATE_CREDENTIALS=$T/cred CHELA_HOOK_ADAPTER=$T/adapter
  export XDG_CACHE_HOME=$T/home/.cache
}
conf() { printf '%s\n' "$@" >> "$BIN/stub.conf"; }
# fcred FILE EXPIRES_EPOCH_S: a FAKE credentials file (no real secret) with a refresh token, an mcpOAuth block and
# unknown keys at both levels (the copy is an allowlist: every one of them must be dropped).
fcred() {
  python3 -I -c 'import json,sys; json.dump({"claudeAiOauth": {"accessToken": "fake-access", "refreshToken": "fake-refresh-RT9",
"expiresAt": int(sys.argv[2]) * 1000, "scopes": ["user:inference"], "subscriptionType": "max", "refreshTokenExpiresAt": 1, "futureKey": "fake-future-FU3"},
"mcpOAuth": {"srv": {"accessToken": "fake-mcp-MC7"}}, "otherTop": {"x": "fake-top-TP4"}}, open(sys.argv[1], "w"))' "$1" "$2"
}
go() { run --separate-stderr /usr/bin/env PATH="${GO_PATH:-$PATH}" bash "$RUN" --pr 7 --repo "$A" --base "$B" --head "$H" --out "${O:-$OUT}" "$@"; }
# final TEXT: exactly one INTERROGATE line, it is the last line and contains TEXT; clone and cargo-target are gone.
final() {
  [ "$status" -eq 0 ]; [ "$(grep -c '^INTERROGATE: ' <<<"$output")" = 1 ]
  [[ "${lines[-1]}" == 'INTERROGATE: '*"$1"* ]] || { echo "got: $output | $stderr" >&2; return 1; }
  [ -z "$(ls -A "$XDG_CACHE_HOME/prp-review-$(id -u)" 2>/dev/null | grep '^run\.')" ]; [ ! -e "${O:-$OUT}/cargo-target" ]
}
gpt() { python3 -I -c 'import json,sys; g=json.load(open(sys.argv[1]))["gpt_sol"]; assert g==sys.argv[2], g' "$OUT/evidence.json" "$1"; }
# only_path DIR: a PATH dir holding just the tools run.sh needs before its bwrap check (optionally claude).
only_path() {
  mkdir -p "$1"; local t; for t in dirname tr awk paste mkdir realpath git sed bash wc head; do ln -sf "$(command -v "$t")" "$1/$t"; done
}

@test 'R1 bwrap missing voids before anything starts' {
  only_path "$T/p"; ln -s "$BIN/claude" "$T/p/claude"; GO_PATH=$T/p go --chela-model none
  final 'void — bwrap unavailable'; [ ! -e "$S/.probe" ]
}

@test 'R2 a failing bwrap probe voids' {
  printf '#!/bin/sh\nexit 1\n' > "$BIN/bwrap"; chmod +x "$BIN/bwrap"; go --chela-model none
  final 'void — bwrap probe failed'
}

@test 'R3 an out dir inside a git work tree voids' {
  O=$A/out go --chela-model none; final 'void — out dir inside a git work tree'
}

@test 'R4 an out dir that already holds a run, or a guard dir, is a usage error' {
  mkdir -p "$OUT"; : > "$OUT/timing.json"; go; [ "$status" -eq 2 ]
  rm "$OUT/timing.json"; : > "$OUT/stream.jsonl"; go; [ "$status" -eq 2 ]
  rm "$OUT/stream.jsonl"; mkdir "$OUT/guard"; go; [ "$status" -eq 2 ]
}

@test 'R5 no claude on PATH is skipped' {
  only_path "$T/p"; GO_PATH=$T/p go --chela-model none; final 'skipped — claude CLI not found'
}

@test 'R6 host secrets, the author tree and the rest of the out dir do not exist inside' {
  conf "STUB_PATHS='$HOME/.ssh $HOME/.config/gh $HOME/.task-state $A $OUT/timing.json $OUT/stream.jsonl $T/cred'"
  go --chela-model none; final 'done — verdict=valid'
  ! grep -q '^present' "$S/.probe/paths"; [ "$(grep -c '^absent' "$S/.probe/paths")" = 7 ]
  ! grep -qE '^(\.ssh|\.config|\.task-state|\.chela)$' "$S/.probe/home"
}

@test 'R7 the clone, /usr and /etc are read-only; scratch, guard and cargo-target are writable' {
  conf "STUB_WRITES='@R@/x /usr/x /etc/hosts $S/x $OUT/guard/x $OUT/cargo-target/x'"
  go --chela-model none; final 'done'
  grep -qE "^fail $XDG_CACHE_HOME/prp-review-[0-9]+/run\.[A-Za-z0-9]+/clone/x\$" "$S/.probe/writes"; grep -qx 'fail /usr/x' "$S/.probe/writes"
  grep -qx 'fail /etc/hosts' "$S/.probe/writes"; grep -qx "ok $S/x" "$S/.probe/writes"
  grep -qx "ok $OUT/guard/x" "$S/.probe/writes"; grep -qx "ok $OUT/cargo-target/x" "$S/.probe/writes"
}

@test 'R8 tokens, keys and the ssh agent socket never reach the child' {
  GH_TOKEN=a GITHUB_TOKEN=b DECOY_SECRET_TOKEN=c ANTHROPIC_API_KEY=d SSH_AUTH_SOCK=/x go --chela-model none
  final 'done'; ! grep -qE '^(GH_TOKEN|GITHUB_TOKEN|DECOY_SECRET_TOKEN|ANTHROPIC_API_KEY|SSH_AUTH_SOCK)=' "$S/.probe/env"
}

@test 'R9 the env inside is exactly the whitelist' {
  go --chela-model none; final 'done'
  keys=$(sed 's/=.*//' "$S/.probe/env" | grep -vxE 'PWD|SHLVL|_|OLDPWD' | sort | paste -sd' ' -)
  [ "$keys" = 'CARGO_BUILD_JOBS CARGO_TARGET_DIR CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS CLAUDE_CODE_SHELL_PREFIX GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_OPTIONAL_LOCKS GIT_PAGER GIT_TERMINAL_PROMPT HOME LANG PAGER PATH PRP_INTERROGATE_ALLOWED_MODELS PRP_INTERROGATE_GUARD_LOG PRP_INTERROGATE_ROOT PRP_INTERROGATE_SCRATCH PRP_INTERROGATE_TOOL_RW TMPDIR USER' ]
  grep -qx 'GIT_OPTIONAL_LOCKS=0' "$S/.probe/env"; grep -qx 'GIT_CONFIG_GLOBAL=/dev/null' "$S/.probe/env"
  grep -qx 'GIT_CONFIG_NOSYSTEM=1' "$S/.probe/env"; grep -qx 'PRP_INTERROGATE_ALLOWED_MODELS=opus,sonnet' "$S/.probe/env"
  grep -qx "CLAUDE_CODE_SHELL_PREFIX=$REPO_ROOT/scripts/review/interrogate/tool-ns.sh" "$S/.probe/env"
  ! grep -qE 'fake-(access|refresh|mcp)' "$S/.probe/env"
}

@test 'R10 claude gets the fixed argv, with an empty setting-sources and never safe-mode' {
  go --chela-model none; final 'done'
  for a in -p --tools Agent,Task,Bash,Read,Grep,Glob,Write,Edit --strict-mcp-config --settings "$OUT/settings.json" \
    --add-dir "$S" --permission-mode bypassPermissions --output-format stream-json --verbose; do grep -qxF -- "$a" "$S/.probe/argv"; done
  grep -A1 -xF -- --setting-sources "$S/.probe/argv" | tail -n1 | grep -qx ''; ! grep -q 'safe-mode' "$S/.probe/argv"
}

@test 'R11 settings.json holds only the catch-all guard hook with a 30 s timeout' {
  go --chela-model none; final 'done'
  python3 -I -c 'import json,shlex,sys; s=json.load(open(sys.argv[1])); assert list(s)==["hooks"] and list(s["hooks"])==["PreToolUse"], s
h=s["hooks"]["PreToolUse"]; assert len(h)==1 and h[0]["matcher"]=="*", h
c=h[0]["hooks"]; assert c==[{"type":"command","command":"python3 -I "+shlex.quote(sys.argv[2])+" || exit 2","timeout":30}], c' \
    "$OUT/settings.json" "$REPO_ROOT/scripts/review/interrogate/guard-hook.py"
}

@test 'R12 the scratch work is committed and its SHA recorded' {
  conf STUB_WT=new; go --chela-model none; final 'done — verdict=valid'
  [ "$(git -C "$S/wt" log -1 --format=%s)" = 'interrogate: scratch work' ]; git -C "$S/wt" cat-file -e HEAD:new.txt
  python3 -I -c 'import json,re,sys; assert re.fullmatch("[0-9a-f]{40}", json.load(open(sys.argv[1]))["scratch_commit"])' "$OUT/evidence.json"
}

@test 'R13 a scratch commit that fails voids' {
  conf STUB_WT=nogit; go --chela-model none; final 'void — scratch commit failed (see p7.log)'; [ -f "$OUT/p7.log" ]
}

@test 'R14 an author tree that changes during the run voids' {
  PRP_INTERROGATE_RUN_TEST_TOUCH_AUTHOR=1 go --chela-model none; final 'void — author worktree changed'
}

@test 'R15 the happy path without chela is valid and validate gets no chela dir' {
  go --chela-model none; final "done — verdict=valid report=$OUT/interrogate-report.md"
  python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1])); assert v["chela"] is None and v["models_spawned"]==["opus","sonnet"], v' "$OUT/validity.json"
}

@test 'R16 the happy path with the chela stub is valid' {
  go; final 'done — verdict=valid'; grep -qx 'exit=0' "$OUT/chela/exit.txt"; [ -s "$OUT/chela/done" ]; gpt 'gpt-sol: exit=0'
  [ -f "$OUT/chela/findings.md" ] && [ -f "$OUT/chela/result.json" ]; grep -qx 'hook-rc=2' "$OUT/chela/findings.md"; tar -tzf "$OUT/chela-leftover.tgz" >/dev/null
  [ ! -e "$OUT/chela-work" ]
}

@test 'R17 a missing hook adapter or codex-auth skips gpt-sol and the verdict is partial' {
  CHELA_HOOK_ADAPTER=$T/none go; final 'done — verdict=partial'
  gpt 'gpt-sol: skipped — chela hook adapter missing'
  rm -rf "$OUT" "$HOME/.chela"; go; final 'done — verdict=partial'; gpt 'gpt-sol: skipped — codex-auth missing'
}

@test 'R18 chela runs in the same profile: no host secrets, no tokens' {
  conf "STUB_PATHS='$HOME/.ssh $HOME/.task-state $A'"
  GH_TOKEN=a ANTHROPIC_API_KEY=d go; final 'done — verdict=valid'
  [ "$(grep -c '^absent' "$OUT/chela/findings.md")" = 3 ]; ! grep -qxE 'GH_TOKEN|ANTHROPIC_API_KEY' "$OUT/chela/findings.md"
}

@test 'R19 a timed-out claude voids with the exit code in the reason' {
  conf STUB_RC=124; go --chela-model none; final 'void — '; [[ "${lines[-1]}" == *exit=124* ]]
}

@test 'R20 a missing credential file voids before anything starts' {
  PRP_INTERROGATE_CREDENTIALS=$T/nope go --chela-model none; final 'void — credentials file missing'; [ ! -e "$S" ]
}

# agent-devops#1463 (r6) rows (plan interrogate-cred-r6-20261203-1000, B1-B13).
@test 'R21 inside, the credential holds only the access token, the host file is absent, and it is gone after the run' {
  conf "STUB_PATHS='$T/cred'"; go --chela-model none; final 'done — verdict=valid'
  [[ $(cat "$S/.probe/tokfd") =~ ^fdvar=9\ n1=[1-9][0-9]*\ n2=0\ environ=0\ credfile=absent$ ]]
  grep -qx "absent $T/cred" "$S/.probe/paths"; [ ! -e "$OUT/guard/cred" ]
  ! grep -rqsE 'fake-(refresh|mcp|future|top)' "$OUT" "$S"
}

@test 'R22 a credential that is not JSON, has no claudeAiOauth, or has an empty access token voids before scratch' {
  printf 'not json' > "$T/c1"; printf '{"other": {}}' > "$T/c2"; printf '{"claudeAiOauth": {"accessToken": "", "expiresAt": 9999999999999}}' > "$T/c3"
  printf '{"claudeAiOauth": {"accessToken": "x"}}' > "$T/c4"; printf '{"claudeAiOauth": {"accessToken": "x", "expiresAt": true}}' > "$T/c5"
  printf '{"claudeAiOauth": {"accessToken": "x", "expiresAt": NaN}}' > "$T/c6"; printf '{"claudeAiOauth": []}' > "$T/c7"
  printf '{"claudeAiOauth": {"accessToken": 5, "expiresAt": 9999999999999}}' > "$T/c8"
  printf '{"claudeAiOauth": {"accessToken": "x", "expiresAt": "9999999999999"}}' > "$T/c9"
  printf '{"claudeAiOauth": {"accessToken": "x", "expiresAt": Infinity}}' > "$T/c10"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    O=$T/o$i PRP_INTERROGATE_CREDENTIALS=$T/c$i go --chela-model none; O=$T/o$i final 'void — credentials not usable'
    [[ ${lines[-1]} =~ 'credentials not usable ('[A-Za-z][A-Za-z0-9\ _.-]*')'$ ]]
    [ ! -e "$T/o$i/scratch" ]; [ ! -e "$T/o$i/guard/cred" ]; [ -s "$T/o$i/cred-derive.log" ]; ! grep -q 'fake\|"x"' "$T/o$i/cred-derive.log"
  done
  # B11: a credential dir that cannot be made, or a copy that cannot be fingerprinted, voids with its reason
  O=$T/o11 PRP_INTERROGATE_RUN_TEST_FAIL_CREDDIR=1 go --chela-model none
  O=$T/o11 final 'void — credentials not usable (credential dir not created)'; [ ! -e "$T/o11/scratch" ]; [ ! -e "$T/o11/guard/cred" ]
  O=$T/o12 PRP_INTERROGATE_RUN_TEST_FAIL_CREDSUM=1 go --chela-model none
  O=$T/o12 final 'void — credentials not usable (credential copy not fingerprinted)'; [ ! -e "$T/o12/scratch" ]; [ ! -e "$T/o12/guard/cred" ]
}

@test 'R23 a credential that expires before the run can end voids; one that outlives it by the margin is used' {
  fcred "$T/c1" $(( $(date +%s) + 60 )); O=$T/o1 PRP_INTERROGATE_CREDENTIALS=$T/c1 go --chela-model none
  O=$T/o1 final 'void — credentials expire before the run ends'; [ ! -e "$T/o1/scratch" ]
  fcred "$T/c2" $(( $(date +%s) + 600 )); O=$T/o2 PRP_INTERROGATE_CREDENTIALS=$T/c2 go --chela-model none --timeout 2m
  O=$T/o2 final 'done — verdict=valid'
  O=$T/o3 PRP_INTERROGATE_CREDENTIALS=$T/c2 go --chela-model none --timeout 1h; O=$T/o3 final 'void — credentials expire before the run ends'
  O=$T/o4 PRP_INTERROGATE_CREDENTIALS=$T/c2 go --chela-model none --timeout 08m; O=$T/o4 final 'void — credentials expire before the run ends'
  for z in 0 0s 00m; do O=$T/o5 go --chela-model none --timeout "$z"; [ "$status" -eq 2 ]; [ ! -e "$T/o5" ]; done
  # a timeout too large for bash arithmetic is a usage error, never a wrapped-around TMO_S (interrogate F2)
  for z in 9223372036854775808s 2562047788015216h 99999999999999999h 1000000m; do
    O=$T/o6 PRP_INTERROGATE_CREDENTIALS=$T/c2 go --chela-model none --timeout "$z"; [ "$status" -eq 2 ]; [ ! -e "$T/o6" ]
  done
}

@test 'R26 neither chela nor claude sees a credential file or the per-run credential dir; claude has only the token pipe' {
  conf "STUB_PATHS='$HOME/.claude/.credentials.json $OUT/guard/cred/.credentials.json'"; go; final 'done — verdict=valid'
  grep -qx "absent $HOME/.claude/.credentials.json" "$OUT/chela/findings.md"
  grep -qx "absent $OUT/guard/cred/.credentials.json" "$OUT/chela/findings.md"
  grep -qx "absent $HOME/.claude/.credentials.json" "$S/.probe/paths"; [ ! -e "$OUT/guard/cred" ]
  [[ $(cat "$S/.probe/tokfd") == *' credfile=absent' ]]
}

@test 'R27 a credential dir locked from inside (chmod 500) is still removed and the run is done' {
  conf STUB_LOCKCRED=1; go --chela-model none; final 'done — verdict=valid'; [ ! -e "$OUT/guard/cred" ]
}

@test 'R27b a guard dir locked from inside (chmod 000) still has its credential copy removed' {
  conf STUB_LOCKCRED=2; go --chela-model none; [ "$status" -eq 0 ]
  chmod u+rwx "$OUT/guard" 2>/dev/null || true; [ ! -e "$OUT/guard/cred" ]
  [[ $stderr != *'credential copy not removed'* ]]
}

# no_p7 [DIR]: the run voided before P7 started (P7 alone writes p7.log; evidence.json comes after it).
no_p7() { [ ! -e "${1:-$OUT}/p7.log" ] && [ ! -e "${1:-$OUT}/evidence.json" ]; }

@test 'R28b a whole credential copy moved into scratch is deleted and voids before P7; a same-size decoy does not' {
  conf STUB_CREDCOPY=whole; go --chela-model none; final 'void — credential copy not removed'
  [[ $stderr == *'credential copy found outside the credential dir'* ]]; [[ $stderr == *"credential copy deleted: $S/stash.bin"* ]]
  [ ! -e "$S/stash.bin" ]; no_p7
  O=$BATS_TEST_TMPDIR/o2; : > "$BIN/stub.conf"; conf STUB_CREDCOPY=decoy; O=$O go --chela-model none; O=$O final 'done — verdict=valid'
  [ -s "$O/scratch/stash.bin" ]; [[ $stderr != *'credential copy deleted'* ]]
}

@test 'R28u a whole credential copy at mode 000 is made readable, matched, deleted and voids before P7' {
  conf STUB_CREDCOPY=unreadable; go --chela-model none; final 'void — credential copy not removed'
  [[ $stderr == *"credential copy deleted: $S/stash.bin"* ]]; [ ! -e "$S/stash.bin" ]; no_p7
}

@test 'R28d a scan that cannot finish (a mode-000 dir under scratch) voids before P7' {
  conf STUB_CREDCOPY=lockeddir; go --chela-model none; chmod u+rwx "$S/locked" 2>/dev/null || true
  final 'void — credential copy not removed'; [[ $stderr == *'(or scan incomplete)'* ]]; no_p7
}

@test 'R28 a credential copy cleanup cannot remove voids the run and names it on stderr' {
  printf '#!/bin/sh\nfor a; do case $a in */guard/cred) exit 1;; esac; done\nexec /usr/bin/rm "$@"\n' > "$BIN/rm"; chmod +x "$BIN/rm"
  go --chela-model none; final 'void — credential copy not removed'; [[ $stderr == *"credential copy not removed: "*guard/cred* ]]
  [[ $stderr == *'interrogate: drop_cred: rm credential dir'* ]]; no_p7
}

@test 'R28c a whole credential copy under a name with a backslash and a newline is deleted and voids' {
  conf STUB_CREDCOPY=oddname; go --chela-model none; final 'void — credential copy not removed'
  [[ $stderr == *'credential copy found outside the credential dir'* ]]; [[ $stderr == *'credential copy deleted: '*"\\\\b\\nc.bin"* ]]
  [ -z "$(find "$S" -maxdepth 1 -name 'a*c.bin')" ]; no_p7
}

@test 'R31 a copy-out that fails voids with the file it could not copy' {
  printf '#!/bin/sh\nfor a; do case $a in */interrogate-report.md) case $a in */scratch/*) ;; *) exit 1;; esac;; esac; done\nexec /usr/bin/cp "$@"\n' > "$BIN/cp"
  chmod +x "$BIN/cp"; go --chela-model none; final 'void — copy-out failed (interrogate-report.md)'; [ ! -e "$OUT/guard/cred" ]
}

@test 'R32 a chela exit.txt with no exit status reads as missing, never as a finished run' {
  printf '#!/bin/sh\nfor a; do case $a in */chela/exit.txt) exit 0;; esac; done\nexec /usr/bin/sed "$@"\n' > "$BIN/sed"; chmod +x "$BIN/sed"
  go; final 'done — verdict='; gpt 'gpt-sol: exit status missing'
  python3 -I -c 'import json,sys; t=json.load(open(sys.argv[1])); assert t["gpt_sol_billing"]=="unknown", t' "$OUT/timing.json"
}

@test 'R29 a git clean filter planted by a tool finds no credential and no network when P7 runs it' {
  conf STUB_WT=p7cred; go --chela-model none; final 'done — verdict=valid'
  [ -s "$S/.probe/p7" ]; [ "$(grep -c '^absent ' "$S/.probe/p7")" -eq 2 ]; ! grep -q '^readable ' "$S/.probe/p7"
  grep -qx 'netdev=1' "$S/.probe/p7"; [ "$(cat "$S/.probe/cred-keys")" != unreadable ]; [ ! -e "$OUT/guard/cred" ]
}

# agent-devops#1467 (r7b PR-B1) tool namespace rows (plan interrogate-r7b1-toolns-20261203-1730, BC1-BC9 and
# its "R1 re-plan" rows F1-F8). Failing-side rows run a mutated COPY of scripts/review: production code has no
# test switch for them.
# mutant [FILE SED]: copy scripts/review to ${MDIR:-$T/m}/review, apply SED to interrogate/FILE (it must change
# the file), and point RUN at the copy.
mutant() {
  local M=${MDIR:-$T/m}; mkdir -p "$M"; cp -a "$REPO_ROOT/scripts/review" "$M/"; RUN=$M/review/interrogate/run.sh
  [ "$#" = 0 ] && return 0
  sed -i "$2" "$M/review/interrogate/$1"
  cmp -s "$REPO_ROOT/scripts/review/interrogate/$1" "$M/review/interrogate/$1" && { echo "mutant: sed did not change $1" >&2; return 1; }
  return 0
}
# tn HOME CMD: run tool-ns.sh directly with a temp guard dir.
tn() { run env HOME="$1" PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" /usr/bin/bash "$REPO_ROOT/scripts/review/interrogate/tool-ns.sh" "$2"; }

@test 'R30 tool-ns: setup failure and a dead command exit 2, so a wrapped hook blocks; statuses 0-125 pass through' {
  mkdir -p "$T/g/cred" "$T/h/.claude"; P=$REPO_ROOT/scripts/review/interrogate/tool-ns.sh
  tn "$T/h" 'exit 7'; [ "$status" -eq 7 ]; tn "$T/h" 'exit 1'; [ "$status" -eq 1 ]; tn "$T/h" 'exit 2'; [ "$status" -eq 2 ]
  tn "$T/h" 'exit 125'; [ "$status" -eq 125 ]
  tn "$T/h" 'echo out'; [ "$status" -eq 0 ]; [ "$output" = out ]
  tn "$T/h" 'test -e /proc/self/fd/3 && echo open || echo closed'; [ "$output" = closed ]
  run env HOME="$T/h" PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" /usr/bin/bash -c 'echo in | /usr/bin/bash "$1" cat' _ "$P"; [ "$output" = in ]
  # F3: a command killed by a signal, or any status 126-255, becomes 2 (claude blocks a hook only on 2)
  tn "$T/h" 'kill -9 $$'; [ "$status" -eq 2 ]; [[ $output == *'tool-ns: status 137 mapped to 2'* ]]
  tn "$T/h" 'exit 200'; [ "$status" -eq 2 ]
  # F5: HOME under a regular file: bwrap cannot create the tmpfs mount point for any uid, the command never runs
  : > "$T/file"; tn "$T/file/h" "touch $T/ran0"; [ "$status" -eq 2 ]; [[ $output == *'tool-ns: namespace setup failed'* ]]
  [ ! -e "$T/ran0" ]
  # HOME unset, the guard log unset or relative, or a wrong argument count: refused with 2 before any command runs
  run env -u HOME PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" /usr/bin/bash "$P" "touch $T/ran1"; [ "$status" -eq 2 ]; [ ! -e "$T/ran1" ]
  run env -u PRP_INTERROGATE_GUARD_LOG HOME="$T/h" /usr/bin/bash "$P" "touch $T/ran2"; [ "$status" -eq 2 ]; [ ! -e "$T/ran2" ]
  run env HOME="$T/h" PRP_INTERROGATE_GUARD_LOG=guard.log /usr/bin/bash "$P" "touch $T/ran3"; [ "$status" -eq 2 ]; [ ! -e "$T/ran3" ]
  run env HOME="$T/h" PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" /usr/bin/bash "$P"; [ "$status" -eq 2 ]
}

@test 'R24 a tool command runs in its own PID namespace: pid 1 is bwrap, claude is invisible, the credential is hidden' {
  conf STUB_TOOLNS=1; go --chela-model none; final 'done — verdict=valid'
  [ "$(cat "$S/.probe/toolns")" = 'pid1=bwrap cv=0 home=0 gd=0' ]; [ "$(cat "$S/.probe/toolns-outer")" -ge 1 ]
  grep -qx 'argc-rc=2' "$S/.probe/toolns-argc"
}

# R25a-d: each probe check fails on its own (F1, F2); claude never starts and no credential is left behind.
probe_void() {
  go --chela-model none; final 'void — tool namespace probe failed'
  [[ ${lines[-1]} == *"$1"* ]] || { echo "got: ${lines[-1]}" >&2; return 1; }
  [ ! -e "$S/.probe" ]; [ ! -e "$OUT/guard/cred" ]
}

@test 'R25a a tool-ns.sh that makes no PID namespace voids before claude starts' {
  mutant tool-ns.sh 's/ --unshare-pid//; s| --proc /proc||'; probe_void 'probe: pid namespace not fresh'
}

@test 'R25b a tool-ns.sh that does not hide the .claude dir voids before claude starts' {
  mutant tool-ns.sh 's| --tmpfs "$HOME/.claude"||'; probe_void '/.claude not empty or unreadable'
}

@test 'R25c a tool command sees the per-run credential dir empty even when the host dir holds a file' {
  mkdir -p "$T/g/cred" "$T/h/.claude"; echo planted > "$T/g/cred/f"
  tn "$T/h" "ls -A $T/g/cred | wc -l"; [ "$status" -eq 0 ]; [ "$output" = 0 ]
}

@test 'R25d a tool-ns.sh that fails before bwrap voids before claude starts' {
  mutant tool-ns.sh 's/^set -u$/set -u; echo "tool-ns: mutant refuses" >\&2; exit 1/'; probe_void '(tool-ns: mutant refuses'
}

@test 'R34 the settings hook command, run through tool-ns.sh, blocks unless the guard itself allows' {
  mutant; go --chela-model none; final 'done'
  G=$T/m/review/interrogate/guard-hook.py; P=$T/m/review/interrogate/tool-ns.sh; mkdir -p "$T/g/cred" "$T/h/.claude"
  cmd=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["hooks"]["PreToolUse"][0]["hooks"][0]["command"])' "$OUT/settings.json")
  [[ $cmd == *"$G"* ]]
  hk() { [ -z "$1" ] || printf '%s\n' "$1" > "$G"; run env HOME="$T/h" PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" /usr/bin/bash "$P" "$cmd"; }
  hk 'import sys; sys.exit(0)'; [ "$status" -eq 0 ]
  hk 'import sys; sys.exit(1)'; [ "$status" -eq 2 ]
  hk 'import os, signal; os.kill(os.getpid(), signal.SIGKILL)'; [ "$status" -eq 2 ]
  rm -- "$G"; hk ''; [ "$status" -eq 2 ]
}

@test 'R35 killing tool-ns.sh leaves no orphan command behind' {
  mkdir -p "$T/g/cred" "$T/h/.claude"; tok=tnorphan$$x$BATS_TEST_NUMBER; pat="${tok:0:1}[${tok:1:1}]${tok:2}"
  HOME="$T/h" PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" /usr/bin/bash "$REPO_ROOT/scripts/review/interrogate/tool-ns.sh" \
    "exec -a $tok sleep 30" > /dev/null 2>&1 3>&- &
  pid=$!
  for _ in $(seq 50); do grep -qas "$pat" /proc/[0-9]*/cmdline && break; sleep 0.1; done
  grep -qas "$pat" /proc/[0-9]*/cmdline
  kill -KILL "$pid"
  for _ in $(seq 30); do grep -qas "$pat" /proc/[0-9]*/cmdline || break; sleep 0.1; done
  ! grep -qas "$pat" /proc/[0-9]*/cmdline
}

@test 'R36 an install path claude would split (a space or a space-dash) voids before anything starts' {
  MDIR="$T/a -b" mutant; go --chela-model none; final 'void — unsafe install path'; [ ! -e "$S" ]
}

@test 'C2b-M2 a symlinked out parent: the guard log path is the canonical one' {
  mkdir "$T/real"; ln -s "$T/real" "$T/link"; O=$T/link/out go --chela-model none; final 'done'
  grep -qx "PRP_INTERROGATE_GUARD_LOG=$T/real/out/guard/guard.log" "$T/real/out/scratch/.probe/env"
}

@test 'C2b-M2b a guard dir planted as a symlink voids before anything starts' {
  PRP_INTERROGATE_RUN_TEST_PLANT_GUARD=1 go --chela-model none; final 'void — guard log not prepared'; [ ! -e "$S" ]
}

# C2b R1 fix rows: no host step through a sandbox-writable path (plan interrogate-c2b-r1fix-20261201).
plant() {
  conf "STUB_PLANT='$1'" "STUB_CANARY=$T/canary" "STUB_CANARY_DIR=$T/cdir" "STUB_HOST_REPO=$T/hostrepo"
  echo ORIGINAL > "$T/canary"; mkdir -p "$T/cdir/scratch/a" "$T/hostrepo"; : > "$T/cdir/scratch/a/CACHEDIR.TAG"
  git -C "$T/hostrepo" init -q; echo SECRET-CANARY-42 > "$T/hostrepo/.env"
}

@test 'C2b-A1 a findings.md planted as a link to a host file leaves that file unchanged' {
  plant a1; go; final 'done — verdict=partial'; [ "$(cat "$T/canary")" = ORIGINAL ]; [ ! -L "$OUT/chela/findings.md" ]
}

@test 'C2b-A2 exit.txt and done planted as links create or truncate no host file' {
  plant a2; go; final 'done'; [ "$(cat "$T/canary")" = ORIGINAL ]; [ ! -e "$T/canary.new" ]
  [ -f "$OUT/chela/exit.txt" ] && [ ! -L "$OUT/chela/exit.txt" ] && [ -f "$OUT/chela/done" ] && [ ! -L "$OUT/chela/done" ]
}

@test 'C2b-A3 a wt replaced by a link to a host repo leaks none of its files into the out dir' {
  plant a3; go; final 'done'; mkdir "$T/x"; tar -xzf "$OUT/chela-leftover.tgz" -C "$T/x" 2>/dev/null || true
  ! grep -rqF SECRET-CANARY-42 "$OUT" "$T/x"
}

@test 'C2b-A4 a .interrogate replaced by a link to a host dir leaves that dir intact' {
  plant a4; go; final 'done'; [ -f "$T/cdir/scratch/a/CACHEDIR.TAG" ]
}

@test 'C2b-A5 chela sees neither scratch nor its output dir; claude does not see the chela work dir' {
  conf "STUB_PATHS='$S $OUT/chela $OUT/chela-work'"; go; final 'done — verdict=valid'
  grep -qx "absent $OUT/chela-work" "$S/.probe/paths"; grep -qx "absent $S" "$OUT/chela/findings.md"
  grep -qx "absent $OUT/chela" "$OUT/chela/findings.md"
}

@test 'C2b-B2 the scratch wait script prints DONE once done appears and WAITING within its bound' {
  go; final 'done'; rm "$OUT/chela/done"; (sleep 2; date > "$OUT/chela/done") &
  run bash "$S/.chela-wait.sh" 30; [ "$status" -eq 0 ]; [ "$output" = 'DONE exit=0' ]
  rm "$OUT/chela/done"; run bash "$S/.chela-wait.sh" 6; [ "$status" -eq 0 ]; [[ "$output" == 'WAITING ('*'s)' ]]
}

@test 'C2b-S1 SIGTERM to the runner prints one void interrupted line and leaves no stub running' {
  tok=stubsleep-$$-$BATS_TEST_NUMBER; conf STUB_SLEEP=1 "STUB_TOKEN=${tok#stubsleep-}"
  bash "$RUN" --pr 7 --repo "$A" --base "$B" --head "$H" --out "$OUT" > "$T/o" 2> "$T/e" & rp=$!
  for _ in $(seq 150); do [ "$(pgrep -fc "$tok")" -ge 2 ] && break; sleep 0.2; done
  [ "$(pgrep -fc "$tok")" -ge 2 ]; t0=$SECONDS; kill -TERM "$rp"; wait "$rp" || true; (( SECONDS - t0 < 15 ))
  [ "$(grep -c '^INTERROGATE: ' "$T/o")" = 1 ]; [ "$(tail -n1 "$T/o")" = 'INTERROGATE: void — interrupted' ]
  sleep 1; [ "$(pgrep -fc "$tok")" = 0 ]; [ ! -e "$OUT/chela-work" ]; [ ! -e "$OUT/guard/cred" ]
}

@test 'C2b-S2 settings.json is read-only inside the sandbox' {
  conf "STUB_WRITES='$OUT/settings.json'"; go --chela-model none; final 'done'
  grep -qx "fail $OUT/settings.json" "$S/.probe/writes"; python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$OUT/settings.json"
}

@test 'C2b-E1 chela leaving no untracked files gives a valid empty leftover archive and no void' {
  plant empty; go; final 'done — verdict=partial'; [ -z "$(tar -tzf "$OUT/chela-leftover.tgz")" ]; [ ! -e "$OUT/chela-work" ]
}

# C2b v2 rows (plan interrogate-c2b-v2-20261201): one exit funnel, capped chela bytes, uniform limits.
@test 'V2-1 a signal during cleanup keeps the first final line and lets cleanup finish' {
  PRP_INTERROGATE_RUN_TEST_SLOW_CLEANUP=1 bash "$RUN" --pr 7 --repo "$A" --base "$B" --head "$H" --out "$OUT" \
    --chela-model none > "$T/o" 2> "$T/e" & rp=$!
  for _ in $(seq 300); do [ -e "$OUT/cleanup.started" ] && break; sleep 0.2; done
  [ -e "$OUT/cleanup.started" ]; kill -TERM "$rp"; wait "$rp"; [ "$?" -eq 0 ]
  [ "$(grep -c '^INTERROGATE: ' "$T/o")" = 1 ]; [[ "$(tail -n1 "$T/o")" == 'INTERROGATE: done — verdict=valid'* ]]
  [ -e "$OUT/cleanup.done" ]
}

@test 'V2-2 a failure after the chela launch reaps chela before its work dir is removed' {
  tok=stubsleep-$$-$BATS_TEST_NUMBER; conf STUB_SLEEP=1 "STUB_TOKEN=${tok#stubsleep-}"; t0=$SECONDS
  PRP_INTERROGATE_RUN_TEST_FAIL_AFTER_LAUNCH=1 go; final 'void — test failure after launch'; (( SECONDS - t0 < 30 ))
  grep -q 'chela stub sleeping' "$OUT/chela/stdout.log"; [ "$(pgrep -fc "$tok")" = 0 ]; [ ! -e "$OUT/chela-work" ]
}

@test 'V2-3 a leftover archive over 16 MiB is dropped and logged without voiding the run' {
  conf STUB_BIG=1; go; final 'done'; [ "$(stat -c %s "$OUT/chela-leftover.tgz")" -le 16777216 ]
  grep -q 'over 16777216 bytes' "$OUT/chela/cleanup.log"
}

@test 'V2-4 claude and chela both run under the same numeric ulimit -u' {
  go; final 'done — verdict=valid'; c=$(cat "$S/.probe/ulimit"); h=$(sed -n 's/^ulimit //p' "$OUT/chela/findings.md")
  [[ $c =~ ^[0-9]+$ ]]; [ "$c" = "$h" ]
}

@test 'V2-5 a scratch commit hung by a planted git filter voids within its time bound' {
  conf STUB_WT=filter; t0=$SECONDS; PRP_INTERROGATE_P7_TIMEOUT=2 go --chela-model none
  final 'void — scratch commit failed'; (( SECONDS - t0 < 30 ))
}

@test 'V2-6 a signal in the claude launch window is not lost: one line, the whole group reaped fast' {
  tok=stubsleep-$$-$BATS_TEST_NUMBER; conf STUB_SLEEP=1 STUB_IGNORE_TERM=1 "STUB_TOKEN=${tok#stubsleep-}"
  PRP_INTERROGATE_RUN_TEST_LAUNCH_GAP=1 bash "$RUN" --pr 7 --repo "$A" --base "$B" --head "$H" --out "$OUT" \
    --chela-model none > "$T/o" 2> "$T/e" & rp=$!
  for _ in $(seq 300); do [ -e "$OUT/launch.gap" ] && break; sleep 0.1; done
  [ -e "$OUT/launch.gap" ]; t0=$SECONDS; kill -TERM "$rp"; wait "$rp" || true; (( SECONDS - t0 < 30 ))
  [ "$(grep -c '^INTERROGATE: ' "$T/o")" = 1 ]; [ "$(tail -n1 "$T/o")" = 'INTERROGATE: void — interrupted' ]
  sleep 1; [ "$(pgrep -fc "$tok")" = 0 ]
}

@test 'R-brief-1 a missing brief is skipped before any sandbox starts' {
  go --chela-model none --brief-file "$T/nope.md"; final 'skipped — brief missing'; [ ! -e "$S" ]; [ ! -e "$OUT/guard" ]
}

@test 'R-brief-1b the session prompt is the brief followed by the per-run lines' {
  printf 'BRIEF-LINE-ONE\nBRIEF-LINE-TWO\n' > "$T/b.md"; go --chela-model none --brief-file "$T/b.md"; final 'done'
  a=$(grep -nxF BRIEF-LINE-ONE "$S/.probe/argv" | cut -d: -f1); b=$(grep -nF 'Interrogate the change' "$S/.probe/argv" | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; grep -qxF BRIEF-LINE-TWO "$S/.probe/argv"
  grep -qF "Write the report to $S/interrogate-report.md" "$S/.probe/argv"; grep -qxF 'feat: the change' "$S/.probe/argv"
}

@test 'R-brief-2 a brief over 64 KiB, empty or holding a NUL is skipped, never truncated' {
  : > "$T/empty.md"; O=$T/o1 go --chela-model none --brief-file "$T/empty.md"; O=$T/o1 final 'skipped — brief missing'
  printf 'a\0b\n' > "$T/nul.md"; O=$T/o2 go --chela-model none --brief-file "$T/nul.md"; O=$T/o2 final 'skipped — brief not text (NUL byte)'
  head -c 65537 /dev/zero | tr '\0' x > "$T/big.md"; go --chela-model none --brief-file "$T/big.md"
  final 'skipped — brief too large'; [ ! -e "$S" ]
  head -c 65536 /dev/zero | tr '\0' x > "$T/max.md"; O=$T/out2 go --chela-model none --brief-file "$T/max.md"; O=$T/out2 final 'done'
}

@test 'R-brief-3 the guard hint quoted in brief.md is the guard-hook.py HINT' {
  python3 -I - "$REPO_ROOT/scripts/review/interrogate" <<'PY'
import ast, sys
d = sys.argv[1]
tree = ast.parse(open(d + "/guard-hook.py").read())
hint = next(ast.literal_eval(n.value) for n in tree.body if isinstance(n, ast.Assign)
            and any(getattr(t, "id", "") == "HINT" for t in n.targets))
lines = [l for l in open(d + "/brief.md").read().splitlines() if l.startswith('"allowed:')]
assert lines == ['"' + hint + '"'], (lines, hint)
PY
}

@test 'B12 a hung bwrap probe voids within its 30 s bound' {
  printf '#!/bin/sh\nexec sleep 300\n' > "$BIN/bwrap"; chmod +x "$BIN/bwrap"; t0=$SECONDS; go --chela-model none
  final 'void — bwrap probe failed'; (( SECONDS - t0 < 45 ))
}

@test 'B13 chela stdout and stderr over 1 MiB are capped and logged, chela is not cut off' {
  conf STUB_FLOOD=1; go; final 'done — verdict=valid'
  [ "$(stat -c %s "$OUT/chela/stdout.log")" = 1048576 ]; [ "$(stat -c %s "$OUT/chela/stderr.log")" = 1048576 ]
  grep -qx 'stdout.log capped at 1 MiB' "$OUT/chela/cleanup.log"; grep -qx 'stderr.log capped at 1 MiB' "$OUT/chela/cleanup.log"
  grep -q '^ulimit [0-9]' "$OUT/chela/findings.md"; gpt 'gpt-sol: exit=0'
}

@test 'B13b a cap that cannot open its log keeps draining: the writer never gets SIGPIPE, the cap exits 1' {
  awk '/^LCAP=1048576; cap\(\)/ {f=1} f {print} f && /"\$\(\(LCAP \+ 1\)\)"; }$/ {exit}' \
    "$REPO_ROOT/scripts/review/interrogate/chela-adversary.sh" > "$T/cap.sh"
  [ "$(grep -c . "$T/cap.sh")" -ge 5 ]
  run bash -c 'source "$1"; head -c 3145728 /dev/zero | cap "$2/no/such/dir/x.log"; echo "rc=${PIPESTATUS[*]}"' _ "$T/cap.sh" "$T"
  [ "$output" = 'rc=0 1' ]
  run bash -c 'source "$1"; head -c 3145728 /dev/zero | cap "$2/ok.log"; echo "rc=${PIPESTATUS[*]}"' _ "$T/cap.sh" "$T"
  [ "$output" = 'rc=0 0' ]; [ "$(stat -c %s "$T/ok.log")" = 1048577 ]
}

# agent-devops#1467 (r8 PR-B2a) rows (plan interrogate-r8-b2a-credfd-homero-20261203): the credential reaches claude once
# on a pipe, no file; a Bash tool cannot write $HOME. All FAKE credentials; counts only, never the bytes.
@test 'R40 claude gets the token once on a pipe: no credential file, the pipe is drained, the token is not in its environ' {
  go --chela-model none; final 'done — verdict=valid'
  [[ $(cat "$S/.probe/tokfd") =~ ^fdvar=9\ n1=[1-9][0-9]*\ n2=0\ environ=0\ credfile=absent$ ]]
  ! ls -A "$S/.probe/home" 2>/dev/null | grep -q credentials; ! grep -qx '.credentials.json' "$S/.probe/home"
  [ ! -e "$OUT/guard/cred" ]; ! grep -rqs 'fake-access' "$OUT"
}

@test 'R41 a Bash tool cannot write HOME, and a login-shell fallback runs no planted start-up file' {
  mkdir -p "$T/g/cred" "$T/h/.claude"
  tn "$T/h" 'echo PLANTED > "$HOME/.bash_profile"'; [ "$status" -ne 0 ]; [ ! -e "$T/h/.bash_profile" ]
  tn "$T/h" ': > "$HOME/x"'; [ "$status" -ne 0 ]; [ ! -e "$T/h/x" ]
  printf 'echo PLANTED >&2\n' > "$T/home/.bash_profile"
  conf STUB_LOGIN=1; go --chela-model none; final 'done — verdict=valid'
  [ ! -s "$S/.probe/login-err" ]; [ "$(cat "$S/.probe/login-size")" = 0 ]
}

@test 'R45 a tool sees a non-empty host HOME/.claude as an empty dir (the tmpfs sits above the read-only HOME bind)' {
  mkdir -p "$T/g/cred" "$T/h/.claude"; echo state > "$T/h/.claude/session"
  tn "$T/h" 'ls -A "$HOME/.claude" | wc -l'; [ "$status" -eq 0 ]; [ "$output" = 0 ]
}

@test 'R46 with PRP_INTERROGATE_TOOL_RW rebinding the guard dir, the cred dir and HOME/.claude still read empty' {
  mkdir -p "$T/g/cred" "$T/h/.claude"; echo c > "$T/g/cred/x"; echo state > "$T/h/.claude/session"
  run env HOME="$T/h" PRP_INTERROGATE_GUARD_LOG="$T/g/guard.log" PRP_INTERROGATE_TOOL_RW="$T/g" /usr/bin/bash "$REPO_ROOT/scripts/review/interrogate/tool-ns.sh" 'echo "$(ls -A "$HOME/.claude" | wc -l) $(ls -A '"$T"'/g/cred | wc -l)"'
  [ "$status" -eq 0 ]; [ "$output" = "0 0" ]
}

@test 'R42 a tool-ns.sh that leaves HOME writable voids before claude starts' {
  mutant tool-ns.sh 's| --ro-bind "$HOME" "$HOME"||'; probe_void 'probe: HOME writable'
}

@test 'R43 a Bash tool still writes scratch, TMPDIR and the guard log' {
  conf STUB_TOOLW=1; go --chela-model none; final 'done — verdict=valid'
  [ "$(cat "$S/.probe/toolw")" = rw=ok ]
}

@test 'R44 a token pipe that cannot be prepared voids before claude starts' {
  PRP_INTERROGATE_RUN_TEST_FAIL_TOKENPIPE=1 go --chela-model none; final 'void — credentials not usable (token pipe not prepared)'
  [ ! -e "$S/.probe/tokfd" ]; [ ! -e "$OUT/guard/cred" ]
}
