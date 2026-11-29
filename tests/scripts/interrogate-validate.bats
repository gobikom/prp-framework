#!/usr/bin/env bats
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
VALIDATE="$REPO_ROOT/scripts/review/interrogate/validate.py"
# spawn MODEL [ERR]: an Agent tool_use and its paired tool_result (is_error=ERR, default false)
spawn() {
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t_%s","name":"Agent","input":{"model":"%s","effort":"high"}}]}}\n' "$1" "$1"
  printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t_%s","is_error":%s}]}}\n' "$1" "${2:-false}"
}
allow() { printf '{"tool":"Agent","decision":"allow","model":"%s"}\n' "$1"; }
# A valid run: both models spawned and allowed by the guard, report merged with gpt-sol, chela ok.
setup() {
  OUT="$BATS_TEST_TMPDIR/run a%b"; mkdir -p "$OUT/chela"; cd "$OUT"
  { spawn opus; echo 'not json'; echo null; spawn sonnet
    echo '{"type":"result","is_error":false,"total_cost_usd":0.5}'
    echo '{"type":"result","is_error":false,"total_cost_usd":1.75}'; } > stream.jsonl
  { allow opus; allow sonnet; } > guard.log
  echo 'exit=0' > exit.txt
  printf '# report\nF1 (gpt-sol) verified\n' > interrogate-report.md
  touch chela/done chela/findings.md; echo 'exit=0' > chela/exit.txt
  echo '{"status":"ok","duration_secs":60,"cost":{"usd":null}}' > chela/result.json
}
check() { run python3 -I "$VALIDATE" "$OUT" --expect-models opus,sonnet --expect-chela "$OUT/chela"; [ "$status" -eq 0 ]; }
field() { python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1])); print(json.dumps(eval(sys.argv[2], {}, {"v": v})))' "$OUT/validity.json" "$1"; }
verdict() { [ "$(field 'v["verdict"]')" = "\"$1\"" ]; }

@test 'valid: both models ran and were allowed, report and chela ok; cost from the final result event' {
  check
  [[ "$output" == valid* ]]
  verdict valid
  [ "$(field 'v["models_spawned"]')" = '["opus", "sonnet"]' ]
  [ "$(field 'v["cost_usd_claude"]')" = 1.75 ]
  [ "$(field 'v["chela"]["status"]')" = '"ok"' ]
}
@test 'partial: chela exit=1, missing done, unreadable result.json, symlinked findings, or report without gpt-sol' {
  echo 'exit=1' > chela/exit.txt
  check; verdict partial; [[ "$output" == *'chela: exit=1'* ]]
  echo 'exit=0' > chela/exit.txt; rm chela/done
  check; verdict partial
  touch chela/done; echo '[1]' > chela/result.json
  check; verdict partial; [[ "$output" == *'no readable result.json'* ]]
  echo '{}' > chela/result.json; rm chela/findings.md; ln -s /etc/hostname chela/findings.md
  check; verdict partial; [[ "$output" == *'no findings.md'* ]]
  rm chela/findings.md; touch chela/findings.md; echo '# report' > interrogate-report.md
  check; verdict partial
  run python3 -I "$VALIDATE" "$OUT" --expect-models opus,sonnet --expect-chela "$OUT/missing"
  [ "$status" -eq 0 ]; [[ "$output" == partial* ]]
}
@test 'void: sonnet missing, or its subagent errored, or its tool_use has no result' {
  grep -v sonnet stream.jsonl > s && mv s stream.jsonl
  check; verdict void; [[ "$output" == *'not spawned (no successful tool_result): sonnet'* ]]
  spawn sonnet true >> stream.jsonl
  check; verdict void; [ "$(field 'v["models_spawned"]')" = '["opus"]' ]
  grep -v tool_result stream.jsonl > s && mv s stream.jsonl
  check; verdict void; [ "$(field 'v["models_spawned"]')" = '[]' ]
}
@test 'void: report missing, empty, or whitespace only' {
  rm interrogate-report.md
  check; verdict void
  : > interrogate-report.md
  check; verdict void
  printf '  \n\t\n' > interrogate-report.md
  check; verdict void
}
@test 'void: exit=124, no stream, or an error result event; bool and NaN cost are null' {
  echo 'exit=124' > exit.txt
  check; verdict void; [[ "$output" == *'exit=124'* ]]
  echo 'exit=0' > exit.txt; echo '{"type":"result","is_error":true,"total_cost_usd":true}' >> stream.jsonl
  check; verdict void; [ "$(field 'v["cost_usd_claude"]')" = null ]
  echo '{"type":"result","is_error":false,"total_cost_usd":NaN}' >> stream.jsonl
  check; verdict valid; [ "$(field 'v["cost_usd_claude"]')" = null ]
  python3 -I -c 'import json,sys; json.loads(open(sys.argv[1]).read(), parse_constant=lambda c: 1/0)' "$OUT/validity.json"
  rm stream.jsonl
  check; verdict void
}
@test 'void: no guard.log, or an expected model with no allow record' {
  rm guard.log
  check; verdict void; [[ "$output" == *'no readable guard.log'* ]]
  allow opus > guard.log
  check; verdict void; [[ "$output" == *'no allow record for: sonnet'* ]]
}
@test 'void: an Agent deny never retried; a retried deny stays valid' {
  echo '{"tool":"Agent","decision":"deny","model":null}' >> guard.log
  check; verdict void; [[ "$output" == *'never retried'* ]]
  allow opus >> guard.log
  echo '{"tool":"Bash","decision":"deny","matched":"gh"}' >> guard.log
  check; verdict valid; [ "$(field 'len(v["guard_denies"])')" = 2 ]
}
@test 'without --expect-chela the chela part is not checked' {
  rm -r chela
  run python3 -I "$VALIDATE" "$OUT" --expect-models opus,sonnet
  [ "$status" -eq 0 ]; verdict valid; [ "$(field 'v["chela"]')" = null ]
}
@test 'usage errors exit 0 and remove a stale validity.json; a missing out dir writes nothing' {
  for args in '' '--expect-chela' '--bogus x' '--expect-models ,'; do
    echo '{"verdict":"valid"}' > "$OUT/validity.json"
    run python3 -I "$VALIDATE" "$OUT" $args
    [ "$status" -eq 0 ]; [[ "$output" == *usage* ]]; [ ! -e "$OUT/validity.json" ]
  done
  run python3 -I "$VALIDATE"
  [ "$status" -eq 0 ]; [[ "$output" == *usage* ]]
  run python3 -I "$VALIDATE" "$OUT/none" --expect-models opus
  [ "$status" -eq 0 ]; [ ! -e "$OUT/none" ]
}
@test 'an unwritable out dir exits 0 with no validity.json' {
  [ "$(id -u)" -ne 0 ] || skip 'root ignores directory permissions'
  chmod a-w "$OUT"
  check; chmod u+w "$OUT"
  [[ "$output" == *'cannot write validity.json'* ]]; [ ! -e "$OUT/validity.json" ]
}
