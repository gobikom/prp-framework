#!/usr/bin/env bats
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
TIMING="$REPO_ROOT/scripts/review/interrogate/timing.sh"
setup() { cd "$BATS_TEST_TMPDIR"; mkdir 'a b%c'; FILE='a b%c/timing.json'; }
@test 'first stamp writes matching UTC and integer epoch fields' {
  run bash "$TIMING" stamp "$FILE" r1_start
  [ "$status" -eq 0 ]
  python3 -I - "$FILE" <<'PY'
import datetime, json, sys
with open(sys.argv[1]) as f:
    stamp = json.load(f)['r1_start']
assert type(stamp['epoch']) is int
assert datetime.datetime.fromisoformat(stamp['iso'].replace('Z', '+00:00')).timestamp() == stamp['epoch']
PY
}
@test 're-stamp preserves the first value and file bytes' {
  printf '{"r1_start":{"iso":"2000-01-01T00:00:00Z","epoch":946684800}}\n' > "$FILE"
  cp "$FILE" before
  run bash "$TIMING" stamp "$FILE" r1_start
  [ "$status" -eq 0 ]; [ "$output" = kept ]; cmp before "$FILE"
}
@test 'unknown stamp is refused' {
  run bash "$TIMING" stamp "$FILE" unknown
  [ "$status" -eq 2 ]; [ ! -e "$FILE" ]
}
@test 'missing parent is refused' {
  run bash "$TIMING" stamp missing/timing.json r1_start
  [ "$status" -eq 2 ]; [ ! -e missing ]
}
@test 'invalid cost and billing do not create a result' {
  run bash "$TIMING" set "$FILE" cost_usd_claude NaN
  [ "$status" -eq 2 ]; [ ! -e "$FILE" ]
  run bash "$TIMING" set "$FILE" gpt_sol_billing metered
  [ "$status" -eq 2 ]; [ ! -e "$FILE" ]
}
@test 'set merges typed fields without replacing stamps' {
  bash "$TIMING" stamp "$FILE" r1_agents_start
  bash "$TIMING" set "$FILE" cost_usd_claude 1.54
  bash "$TIMING" set "$FILE" gpt_sol_billing subscription
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["cost_usd_claude"] == 1.54 and d["gpt_sol_billing"] == "subscription" and "r1_agents_start" in d' "$FILE"
}
@test 'concurrent stamps preserve distinct keys and keep exactly one repeat' {
  bash "$TIMING" stamp "$FILE" r1_start > first & first=$!
  bash "$TIMING" stamp "$FILE" r1_start > second & second=$!
  bash "$TIMING" stamp "$FILE" r1_end & third=$!
  wait "$first"; wait "$second"; wait "$third"
  [ "$(cat first second)" = kept ]
  python3 -I -c 'import json,sys; assert set(json.load(open(sys.argv[1]))) == {"r1_start", "r1_end"}' "$FILE"
}
@test 'malformed JSON is not silently overwritten' {
  printf 'invalid\n' > "$FILE"
  run bash "$TIMING" stamp "$FILE" r1_end
  [ "$status" -eq 2 ]; [ "$(cat "$FILE")" = invalid ]
}
@test 'deeply nested JSON reports an error without touching the file' {
  python3 -I -c 'print("[" * 2000 + "0" + "]" * 2000)' > "$FILE"
  cp "$FILE" before
  run bash "$TIMING" stamp "$FILE" r1_end
  [ "$status" -eq 2 ]; [[ "$output" == 'error: '* ]]; cmp before "$FILE"
}
