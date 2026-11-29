#!/usr/bin/env bats
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
VALIDATE="$REPO_ROOT/scripts/review/interrogate/validate.py"
spawn() { printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"model":"%s","effort":"high"}}]}}\n' "$1"; }
# A valid run: both models spawned, report merged with gpt-sol, chela ok.
setup() {
  OUT="$BATS_TEST_TMPDIR/run a%b"; mkdir -p "$OUT/chela"; cd "$OUT"
  { spawn opus; echo 'not json'; echo null; spawn sonnet
    echo '{"type":"result","is_error":false,"total_cost_usd":0.5}'
    echo '{"type":"result","is_error":false,"total_cost_usd":1.75}'; } > stream.jsonl
  echo 'exit=0' > exit.txt
  printf '# report\nF1 (gpt-sol) verified\n' > interrogate-report.md
  touch chela/done chela/findings.md; echo 'exit=0' > chela/exit.txt
  echo '{"status":"ok","duration_secs":60,"cost":{"usd":null}}' > chela/result.json
}
check() { run python3 -I "$VALIDATE" "$OUT" --expect-models opus,sonnet --expect-chela "$OUT/chela"; [ "$status" -eq 0 ]; }
field() { python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1])); print(eval(sys.argv[2], {}, {"v": v}))' "$OUT/validity.json" "$1"; }

@test 'valid: both models, report and chela ok; cost from the final result event' {
  check
  [[ "$output" == valid* ]]
  [ "$(field 'v["verdict"]')" = valid ]
  [ "$(field 'v["models_spawned"]')" = "['opus', 'sonnet']" ]
  [ "$(field 'v["cost_usd_claude"]')" = 1.75 ]
  [ "$(field 'v["chela"]["status"]')" = ok ]
}
@test 'partial: chela exit=1, missing done, or report without gpt-sol' {
  echo 'exit=1' > chela/exit.txt
  check; [ "$(field 'v["verdict"]')" = partial ]; [[ "$output" == *'chela: exit=1'* ]]
  echo 'exit=0' > chela/exit.txt; rm chela/done
  check; [ "$(field 'v["verdict"]')" = partial ]
  touch chela/done; echo '# report' > interrogate-report.md
  check; [ "$(field 'v["verdict"]')" = partial ]
}
@test 'void: sonnet missing' {
  grep -v sonnet stream.jsonl > s && mv s stream.jsonl
  check; [ "$(field 'v["verdict"]')" = void ]; [[ "$output" == *'not spawned: sonnet'* ]]
}
@test 'void: report missing or empty' {
  rm interrogate-report.md
  check; [ "$(field 'v["verdict"]')" = void ]
  : > interrogate-report.md
  check; [ "$(field 'v["verdict"]')" = void ]
}
@test 'void: exit=124, no stream, or an error result event' {
  echo 'exit=124' > exit.txt
  check; [ "$(field 'v["verdict"]')" = void ]; [[ "$output" == *'exit=124'* ]]
  echo 'exit=0' > exit.txt; echo '{"type":"result","is_error":true,"total_cost_usd":"x"}' >> stream.jsonl
  check; [ "$(field 'v["verdict"]')" = void ]; [ "$(field 'v["cost_usd_claude"]')" = None ]
  rm stream.jsonl
  check; [ "$(field 'v["verdict"]')" = void ]
}
@test 'void: an Agent deny never retried; a retried deny stays valid' {
  echo '{"tool":"Agent","decision":"deny","model":null}' > guard.log
  check; [ "$(field 'v["verdict"]')" = void ]
  echo '{"tool":"Agent","decision":"allow","model":"opus"}' >> guard.log
  echo '{"tool":"Bash","decision":"deny","matched":"gh"}' >> guard.log
  check; [ "$(field 'v["verdict"]')" = valid ]; [ "$(field 'len(v["guard_denies"])')" = 2 ]
}
@test 'without --expect-chela the chela part is not checked' {
  rm -r chela
  run python3 -I "$VALIDATE" "$OUT" --expect-models opus,sonnet
  [ "$status" -eq 0 ]; [ "$(field 'v["verdict"]')" = valid ]; [ "$(field 'v["chela"]')" = None ]
}
@test 'usage errors and a missing out dir exit 0 without validity.json' {
  rm -r "$OUT"; mkdir "$OUT"
  for args in '' '--expect-models opus' "$OUT --expect-models" "$OUT --bogus x"; do
    run python3 -I "$VALIDATE" $args
    [ "$status" -eq 0 ]; [[ "$output" == *usage* ]]
  done
  run python3 -I "$VALIDATE" "$OUT/none" --expect-models opus
  [ "$status" -eq 0 ]; [ ! -e "$OUT/validity.json" ]
}
