#!/usr/bin/env bats
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
GUARD="$REPO_ROOT/scripts/review/interrogate/guard-hook.py"
setup() {
  cd "$BATS_TEST_TMPDIR"
  mkdir -p 'scr a%b' clone
  export PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/guard.log"
  export PRP_INTERROGATE_SCRATCH="$BATS_TEST_TMPDIR/scr a%b"
  unset PRP_INTERROGATE_ALLOWED_MODELS
}
# hook TOOL INPUT_JSON [CWD]: run the guard on a well-formed payload
hook() {
  local payload
  payload=$(python3 -I -c 'import json,sys; print(json.dumps({"tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2]), "cwd": sys.argv[3]}))' "$1" "$2" "${3:-$BATS_TEST_TMPDIR/clone}")
  run python3 -I "$GUARD" <<<"$payload"
}
bash_hook() { hook Bash "$(python3 -I -c 'import json,sys; print(json.dumps({"command": sys.argv[1]}))' "$1")" "${2:-}"; }
denied() { [ "$status" -eq 0 ]; [[ "$output" == *'"permissionDecision": "deny"'* ]]; [[ "$output" == *prp-interrogate-guard* ]]; }
# denied_as MATCHED: denied, and the newest guard.log record names the rule that fired
denied_as() { denied; [ "$(tail -n1 guard.log | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["matched"])')" = "$1" ]; }
passed() { [ "$status" -eq 0 ]; [ -z "$output" ]; }

@test 'Agent with an allowed model passes and is logged' {
  hook Agent '{"model":"opus","effort":"high","description":"adv"}'
  passed
  grep -q '"decision": "allow"' guard.log
}
@test 'Agent without a model, or with a model outside the allowed set, is denied' {
  hook Agent '{"description":"adv"}'; denied
  hook Task '{"model":"fable"}'; denied
  PRP_INTERROGATE_ALLOWED_MODELS=fable hook Task '{"model":"fable"}'; passed
}
@test 'network and kill command words are denied with matched and match_context' {
  for c in 'gh pr view 1' 'x; curl a' 'wget http://h' 'pkill -f x' 'killall y' '/usr/bin/curl a' 'echo $(gh api x)'; do
    bash_hook "$c"; denied
  done
  [ "$(grep -c '"decision": "deny"' guard.log)" -eq 7 ]
  python3 -I - guard.log <<'PY'
import json, sys
recs = [json.loads(l) for l in open(sys.argv[1])]
assert [r["matched"] for r in recs] == ["gh", "curl", "wget", "pkill", "killall", "curl", "gh"], recs
assert all(r["matched"] in r["match_context"] for r in recs)
PY
}
@test 'near-miss words are allowed' {
  for c in 'echo ghost' 'grep curlew f' 'ls gh-pages' 'git log --grep push' 'git commit-tree x' 'git stash push' 'git --version'; do
    bash_hook "$c"; passed
  done
  [ ! -e guard.log ]
}
@test 'git push is denied in every spelling' {
  for c in 'git push' 'git -C "a b" push origin x' 'cd x && git --no-pager push' 'git --git-dir /r/.git push' \
      'git --work-tree /x push' 'git --namespace n push' '"git" push' 'g\it push' 'git push>/dev/null' 'a; /usr/bin/git push'; do
    bash_hook "$c"; denied_as 'git push'
  done
  bash_hook 'curl>/x'; denied_as curl
}
@test 'git aliases and unreadable subcommands are denied' {
  bash_hook 'git -c alias.p=push p'; denied_as 'git alias'
  bash_hook 'git $(echo push)'; denied_as 'git $'
  bash_hook 'git `echo push`'; denied_as 'git `echo'
  bash_hook 'git commit -m "unbalanced'; denied_as git
}
@test 'git commit is allowed only inside the scratch dir' {
  bash_hook 'git commit -m x' "$PRP_INTERROGATE_SCRATCH"; passed
  bash_hook 'cd "$PRP_INTERROGATE_SCRATCH" && git commit -m x'; passed
  bash_hook 'git -C "$PRP_INTERROGATE_SCRATCH/sub" commit -m x'; passed
  bash_hook 'git commit -m "a; b"' "$PRP_INTERROGATE_SCRATCH"; passed
  for c in 'git commit -m x' 'cd "$PRP_INTERROGATE_SCRATCH/.." && git commit -m x' '(cd "$PRP_INTERROGATE_SCRATCH") && git commit' \
      'cd "$PRP_INTERROGATE_SCRATCH"; cd -; git commit' 'cd "$PRP_INTERROGATE_SCRATCH"; popd; git commit' \
      'PRP_INTERROGATE_SCRATCH=/o; cd $PRP_INTERROGATE_SCRATCH && git commit' 'env -C /x git commit' \
      "cd '\$PRP_INTERROGATE_SCRATCH' && git commit" 'git --git-dir /r/.git commit'; do
    bash_hook "$c"; denied_as 'git commit'
  done
  for c in 'git -C "$UNSET_VAR" commit -m x' 'GIT_DIR=/r/.git git commit -m x' 'GIT_INDEX_FILE=x git commit' 'cd && git commit'; do
    bash_hook "$c" "$PRP_INTERROGATE_SCRATCH"; denied_as 'git commit'
  done
  bash_hook 'git commit -m x && git push' "$PRP_INTERROGATE_SCRATCH"; denied_as 'git push'
  unset PRP_INTERROGATE_SCRATCH
  bash_hook 'git commit -m x' "$BATS_TEST_TMPDIR/scr a%b"; denied_as 'git commit'
}
@test 'malformed payload denies a recoverable guarded tool, else logs and exits 0' {
  run python3 -I "$GUARD" <<<'{"tool_name": "Bash", "tool_input": {"command": "gh'
  denied
  grep -q '"matched": "Bash"' guard.log
  hook Bash '"gh pr view"'; denied
  hook Bash '{"command": ["gh"]}'; denied
  run python3 -I "$GUARD" <<<'not json at all'
  [ "$status" -eq 0 ]; [[ "$output" == *'unreadable payload'* ]]; [[ "$output" != *permissionDecision* ]]
}
@test 'an internal error denies, logs, and exits 0' {
  # a NUL in cwd makes realpath raise inside the commit check
  run python3 -I "$GUARD" <<<'{"tool_name":"Bash","tool_input":{"command":"git commit -m x"},"cwd":"/a\u0000b"}'
  denied; [[ "$output" == *'internal error'* ]]; denied_as internal-error
}
@test 'unguarded tools pass and an unwritable log still denies' {
  hook Read '{"file_path":"/etc/gh"}'; passed
  PRP_INTERROGATE_GUARD_LOG=/nonexistent/dir/log bash_hook 'gh pr view'
  [[ "$output" == *'"permissionDecision": "deny"'* ]]
}
