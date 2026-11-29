#!/usr/bin/env bats
# One @test per boundary row B1-B41 of the interrogate guard plan (interrogate-b2v2-allowlist).
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
GUARD="$REPO_ROOT/scripts/review/interrogate/guard-hook.py"
CORPUS="$BATS_TEST_DIRNAME/fixtures/interrogate/generated/pilot-commands.txt"
setup() {
  W="$BATS_TEST_TMPDIR/w a%b"; R="$W/root"; S="$W/scratch"
  mkdir -p "$R/tests" "$S/wt" "$W/scratch-evil"
  ln -s /tmp "$S/link"
  printf 'echo hi\n' > "$S/p.sh"; : > "$R/tests/x.bats"
  QS="'$S'"; QR="'$R'"   # quoted for use inside a command string (the paths hold a space)
  export PRP_INTERROGATE_ROOT="$R" PRP_INTERROGATE_SCRATCH="$S" PRP_INTERROGATE_GUARD_LOG="$W/guard.log"
  unset PRP_INTERROGATE_ALLOWED_MODELS PRP_INTERROGATE_GUARD_TEST_CRASH
}
# payload TOOL INPUT_JSON [CWD]: feed a well-formed payload (argv, never interpolated)
payload() {
  local p
  p=$(python3 -I -c 'import json,sys; print(json.dumps({"tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2]), "cwd": sys.argv[3]}))' "$1" "$2" "${3:-$R}")
  run python3 -I "$GUARD" <<<"$p"
}
guard_bash() { payload Bash "$(python3 -I -c 'import json,sys; print(json.dumps({"command": sys.argv[1]}))' "$1")" "${2:-$R}"; }
last_log() { tail -n1 "$PRP_INTERROGATE_GUARD_LOG" | python3 -I -c 'import json,sys; r=json.load(sys.stdin); print(r[sys.argv[1]])' "$1"; }
expect_deny() {
  [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
  [[ "$output" == *'"permissionDecision": "deny"'* && "$output" == *'prp-interrogate-guard: '* && "$output" == *'allowed: simple commands'* ]] \
    || { echo "not denied: $output"; return 1; }
  [ "$(last_log decision)" = deny ] || return 1
  [ -z "${1:-}" ] || [ "$(last_log matched)" = "$1" ] || { echo "matched=$(last_log matched), want $1"; return 1; }
}
expect_allow() { [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not allowed (status $status): $output"; return 1; }; }
deny_all() { local c; for c in "$@"; do guard_bash "$c"; expect_deny || { echo "case: $c"; return 1; }; done; }
allow_all() { local c; for c in "$@"; do guard_bash "$c"; expect_allow || { echo "case: $c"; return 1; }; done; }

@test 'B1 skipped && cd, then commit' {
  guard_bash "false && cd $QS; git commit -m x"; expect_deny;
}
@test 'B2 cd piped into commit' {
  guard_bash "cd $QS | git commit -m x"; expect_deny;
}
@test 'B3 lone & is rejected' {
  guard_bash "cd $QS & git commit -m x"; expect_deny '&';
}
@test 'B4 git -c alias' {
  guard_bash 'git -c alias.p=push p'; expect_deny 'git -c';
}
@test 'B5 GIT_CONFIG env assignment' {
  guard_bash 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p'; expect_deny 'GIT_CONFIG_COUNT=1';
}
@test 'B6 dashed git-push binary' {
  guard_bash 'git-push origin x'; expect_deny git-push;
}
@test 'B7 git send-pack' {
  guard_bash 'git send-pack origin'; expect_deny 'git send-pack';
}
@test 'B8 xargs git' {
  deny_all 'echo x | xargs git' 'xargs';
}
@test 'B9 unterminated quote' {
  guard_bash "echo 'unterminated"; expect_deny unparseable;
}
@test 'B10 heredoc and redirections' {
  deny_all $'cat <<EOF\nx\nEOF' 'cat < f' 'echo > f' 'echo x>>f' 'ls 2>&1';
}
@test 'B11 $ and backtick' {
  deny_all "echo \$'\\x67h'" 'echo $(id)' 'echo `id`';
}
@test 'B12 subshell and brace group' {
  deny_all '(git push)' '{ git push; }';
}
@test 'B13 embedded newline' {
  guard_bash $'a\ngit push'; expect_deny; [[ "$output" == *'character not allowed'* ]];
}
@test 'B14 commands not on the allowlist' {
  deny_all 'gh pr view' 'curl x' 'wget x' 'pkill -f x' 'killall y' 'sudo ls' 'env ls' "pushd $QS" 'popd';
}
@test 'B15 git push, global options, worktree' {
  deny_all 'git push' 'git --git-dir=x log' 'git -C x log' 'git worktree add ..';
}
@test 'B16 read-only git with write/exec options' {
  deny_all 'git diff --output=/x' 'git log --output=x' 'git grep -O cmd x' 'git diff --ext-diff' 'git cat-file --textconv x';
}
@test 'B17 find actions' {
  deny_all 'find . -exec rm {} ;' 'find . -execdir x' 'find . -ok x' 'find . -delete' 'find . -fprint x';
}
@test 'B18 rg/sort/sed options that write or exec' {
  deny_all 'rg --pre cat x' 'sort -o f x' 'sed -i s/a/b/ f' "sed -n '1e id' f";
}
@test 'B19 runners need a script inside root or scratch' {
  deny_all "bash -c 'git push'" 'python3 -c x' "python3 $QS/p.sh" 'node -e x' 'bash /etc/x.sh';
}
@test 'B20 commit outside scratch' {
  guard_bash 'git commit -m x' "$R"; expect_deny 'git commit';
}
@test 'B21 commit from a symlink out of scratch, or a scratch-prefix sibling' {
  guard_bash 'git commit -m x' "$S/link"; expect_deny 'git commit'
  guard_bash 'git commit -m x' "$W/scratch-evil"; expect_deny 'git commit'
}
@test 'B22 scratch or root unset or empty fails closed' {
  PRP_INTERROGATE_SCRATCH='' guard_bash 'git commit -m x' "$S/wt"; expect_deny 'git commit'
  unset PRP_INTERROGATE_SCRATCH PRP_INTERROGATE_ROOT
  guard_bash 'git commit -m x' "$S/wt"; expect_deny 'git commit'
  guard_bash "cd $QS/wt" "$R"; expect_deny
  guard_bash "bash $QS/p.sh" "$R"; expect_deny
}
@test 'B23 cd outside the roots, or not the whole command' {
  deny_all 'cd /etc' 'cd ..' "cd $QS && ls" "nice cd $QS";
}
@test 'B24 wrappers are stripped and the inner command judged' {
  guard_bash 'nice -n 19 timeout 600 git push'; expect_deny 'git push';
}
@test 'B25 wrappers in either order' {
  allow_all "timeout 600 nice -n 19 bash $QS/p.sh" "nice -n 19 timeout -k 5 -s KILL 600 bash $QS/p.sh";
}
@test 'B26 only the command word counts' {
  allow_all 'grep curlew f' 'echo ghost' 'git log --grep push';
}
@test 'B27 allowlisted commands joined by && | ;' {
  allow_all 'cat a | grep b' 'ls; wc -l f' 'git status && git diff --stat' ;
}
@test 'B28 bats with a path inside root' {
  allow_all 'bats tests/x.bats' 'bats -r tests' "bats --filter x $QR/tests";
}
@test 'B29 quoted ; in a scratch commit' {
  guard_bash 'git commit -m "a; b"' "$S/wt"; expect_allow; guard_bash 'git add f' "$S/wt"; expect_allow;
}
@test 'B30 narrow cd form' {
  guard_bash "cd $QS/wt"; expect_allow; guard_bash 'cd tests' "$R"; expect_allow;
}
@test 'B31 cargo and npm runners' {
  allow_all 'cargo test -p chela' 'npm test' 'npm run lint';
}
@test 'B32 cargo and npm forms not allowed' {
  deny_all 'cargo --config x test' 'cargo +nightly test' 'cargo test -Zx' 'npm install' 'npm exec x' 'npx x';
}
@test 'B33 Agent with opus or sonnet is allowed and logged' {
  for m in opus sonnet; do
    payload Agent "{\"model\":\"$m\",\"effort\":\"high\",\"description\":\"adv\"}"; expect_allow
    [ "$(last_log decision)" = allow ]; [ "$(last_log model)" = "$m" ]
  done
}
@test 'B34 Agent with no model, fable, or empty is denied and logged' {
  payload Agent '{"description":"adv"}'; expect_deny 'model=None'
  payload Task '{"model":"fable"}'; expect_deny "model='fable'"
  payload Agent '{"model":""}'; expect_deny "model=''"
  PRP_INTERROGATE_ALLOWED_MODELS=' , ' payload Agent '{"model":"opus"}'; expect_deny "model='opus'"
}
@test 'B35 non-JSON payload with a recoverable tool name' {
  run python3 -I "$GUARD" <<<'{"tool_name": "Bash", "tool_input": {"command": "gh'
  expect_deny 'malformed payload'
}
@test 'B36 non-JSON payload with no tool name' {
  run --separate-stderr python3 -I "$GUARD" <<<'not json at all'
  [ "$status" -eq 0 ]; [ -z "$output" ]; [[ "$stderr" == *'unreadable payload'* ]]
}
@test 'B37 tool_input not a dict, command not a string' {
  payload Bash '["ls"]'; expect_deny tool_input
  payload Bash '{"command": ["ls"]}'; expect_deny command
}
@test 'B38 an internal exception denies' {
  PRP_INTERROGATE_GUARD_TEST_CRASH=1 guard_bash 'ls'
  [ "$status" -eq 0 ]; [[ "$output" == *'"permissionDecision": "deny"'* && "$output" == *'internal error (RuntimeError)'* ]]
}
@test 'B39 unwritable guard log denies even an allowed Agent call' {
  PRP_INTERROGATE_GUARD_LOG="$W" payload Agent '{"model":"opus"}'
  [ "$status" -eq 0 ]; [[ "$output" == *'"permissionDecision": "deny"'* && "$output" == *'guard log unwritable'* ]]
  PRP_INTERROGATE_GUARD_LOG='' payload Agent '{"model":"opus"}'
  [[ "$output" == *'guard log unwritable'* ]]
}
@test 'B40 pilot corpus: no command with a forbidden word is allowed' {
  python3 -I - "$GUARD" "$CORPUS" "$R" <<'PY'
import importlib.util, json, re, shlex, sys
spec = importlib.util.spec_from_file_location("guard", sys.argv[1]); g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
bad, n, allowed, git_ok = {"gh", "curl", "wget", "pkill", "killall", "push"}, 0, 0, False
for line in open(sys.argv[2], encoding="utf-8"):
    if line.startswith("#"):
        continue
    cmd = json.loads(line); n += 1
    try:
        g.classify(cmd, sys.argv[3])
    except g.Deny:
        continue
    allowed += 1
    git_ok = git_ok or cmd.split()[:1] == ["git"]
    words = set(re.findall(r"[A-Za-z0-9_.-]+", cmd))
    if words & bad:
        sys.exit("allowed a command with a forbidden word: %r" % cmd)
assert n == 480, n
assert allowed >= 10 and git_ok, "property is vacuous: allowed=%d git=%s" % (allowed, git_ok)
print("corpus %d, allowed %d" % (n, allowed))
PY
}
@test 'B41 tools other than Agent/Task/Bash pass without output' {
  payload Read '{"file_path":"/etc/gh"}'; expect_allow; [ ! -e "$PRP_INTERROGATE_GUARD_LOG" ];
}
@test 'B42 brace, glob and tilde expansion deny' {
  deny_all 'sort {-o,/x} a' 'git diff {--output=/x,HEAD}' 'find . {-delete,-true}' 'sed -n 1p {-i,f}' 'git log *' 'ls a?' 'ls [ab]' 'cd ~' 'cd ~root/../etc' 'echo a=~/x'
}
@test 'B43 a quoted or escaped lone operator denies' {
  deny_all "find . ';' echo -delete" 'find . "|" ls -delete' "find . '&&' ls -delete" 'echo a\;b'
  guard_bash "find . ';' echo -delete"; expect_deny 'quoted operator'
}
@test 'B44 bundled and abbreviated options deny' {
  deny_all 'sort -ro f a' 'sort --outp=f a' 'sort --compress-prog=sh a' 'git grep -nOcmd -e p' 'git grep --open-files=cmd -e p' 'git diff --out=x'
  for c in 'git commit --temp=x' 'git commit -e' 'git commit -c HEAD'; do guard_bash "$c" "$S/wt"; expect_deny || { echo "case: $c"; return 1; }; done
}
@test 'B45 cargo options that write or build outside scratch' {
  deny_all 'cargo build --target-dir /x' 'cargo test --manifest-path=/x/Cargo.toml' 'cargo test --target-d=/x' 'cargo test -C /x'
}
@test 'B46 cd to - or ~ denies' {
  deny_all 'cd -' 'cd -P tests'
}
@test 'B47 a failed stdout write exits 2' {
  p=$(python3 -I -c 'import json; print(json.dumps({"tool_name":"Bash","tool_input":{"command":"gh x"},"cwd":"/"}))')
  run bash -c 'python3 -I "$1" <<<"$2" >/dev/full' _ "$GUARD" "$p"
  [ "$status" -eq 2 ]
}
@test 'B48 a crash logs a deny record' {
  PRP_INTERROGATE_GUARD_TEST_CRASH=1 payload Agent '{"model":"opus"}'
  [[ "$output" == *'internal error (RuntimeError)'* ]]; [ "$(last_log matched)" = internal-error ]
}
@test 'B49 empty simple command denies' {
  deny_all 'ls &&' '; ls' 'ls ; ; ls' '&& ls'
}
@test 'B50 CR and NUL deny' {
  guard_bash $'ls\rx'; expect_deny
  run python3 -I "$GUARD" <<<'{"tool_name":"Bash","tool_input":{"command":"ls\u0000x"},"cwd":"/"}'
  expect_deny
}
@test 'B51 wrapper limits' {
  deny_all 'nice nice nice ls' 'timeout ls' 'nice' 'nice -x ls' 'nice -n 19 FOO=1 ls' 'timeout --foo 5 ls'
}
@test 'B52 runner forms' {
  allow_all "python3 -I $QS/p.sh" "node $QS/p.sh"
  deny_all "bash $QS/missing.sh" "bash $QS/link/x" 'bats /etc' 'bats' 'bats --filter'
}
@test 'B53 allowed argument-rule forms' {
  allow_all 'sed -n 1,5p f' "find . -name '*.py' -type f" 'sort -nr -k 2 f' 'date +%s' 'date -u' 'git diff --stat HEAD~1' "ls '*.md'"
}
@test 'B54 log records carry match_context, effort and description' {
  guard_bash 'gh pr view'; expect_deny gh; [ "$(last_log match_context)" = 'gh pr view' ]
  payload Agent '{"model":"opus","effort":"high","description":"adv"}'; expect_allow
  [ "$(last_log effort)" = high ]; [ "$(last_log description)" = adv ]
}
@test 'B55 tool_name and cwd types' {
  run python3 -I "$GUARD" <<<'{}'; [[ "$output" == *'"permissionDecision": "deny"'* ]]
  run python3 -I "$GUARD" <<<'{"tool_name":5}'; [[ "$output" == *'"permissionDecision": "deny"'* ]]
  run python3 -I "$GUARD" <<<'{"tool_name":"Bash","tool_input":{"command":"ls"},"cwd":5}'; expect_deny command
}
