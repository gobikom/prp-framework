#!/usr/bin/env bats
# The CI declared-name check (ci.yml split_name) reads a bats test name as bats does: an unescaped " is dropped.
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

sn() {  # sn RAW: the literal segments split_name gives, joined with |
  python3 -I - "$REPO_ROOT/.github/workflows/ci.yml" "$1" <<'PY'
import sys, textwrap
t = open(sys.argv[1]).read()
a = t.index("          ESCAPABLE = ")
b = t.index("          def declared_name")
ns = {"re": __import__("re")}
exec(textwrap.dedent(t[a:b]), ns)
print("|".join(ns["split_name"](sys.argv[2])))
PY
}

@test 'ci-split-name an unescaped double quote is dropped, so a name with one still matches the bats report' {
  [ "$(sn 'a "b" c')" = 'a b c' ]
  [ "$(sn 'R36 path (a space or " -") voids')" = 'R36 path (a space or  -) voids' ]
}

@test 'ci-split-name an escaped double quote and the other escapes are unchanged' {
  [ "$(sn 'a \"b\" c')" = 'a "b" c' ]
  [ "$(sn 'x \$y z')" = 'x $y z' ]
  [ "$(sn 'a $v b')" = 'a | b' ]
}
