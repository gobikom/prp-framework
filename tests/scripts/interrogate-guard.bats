#!/usr/bin/env bats
# One @test per boundary row G1-G37 of the PR-B2 v3 plan, plus the table key-set test and the
# argv-equality property test (T3). S = scratch, R = root (the payload cwd).
bats_require_minimum_version 1.5.0
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
GUARD="$REPO_ROOT/scripts/review/interrogate/guard-hook.py"
ALLOW_ROWS=()

setup() {
  cd "$BATS_TEST_TMPDIR"; S="$BATS_TEST_TMPDIR/s"; R="$BATS_TEST_TMPDIR/r"; LOG="$BATS_TEST_TMPDIR/guard.log"
  mkdir -p "$S" "$R/tests"; printf 'echo hi\n' > "$S/p.sh"; cp "$S/p.sh" "$S/p.py"; cp "$S/p.sh" "$R/x.sh"
  ln -s /etc/hostname "$S/link"
  export PRP_INTERROGATE_SCRATCH="$S" PRP_INTERROGATE_ROOT="$R" PRP_INTERROGATE_GUARD_LOG="$LOG"
  ALLOW_ROWS=("grep -r '*' ." "grep --include='*.py' x ." "timeout -k 5 600 nice -n 19 git status"
    "git log --grep=push --oneline -n 5" "grep curlew f" "echo ghost" "git status && git diff --stat"
    "cat a | grep -n b" "ls -la; wc -l f" "git log --format='%h %s' -- src" "git show --stat HEAD~1"
    'grep -n "a; b" f' "head -20 f" "tail -n 5 f" "date +%F" "timeout 600 bash $S/p.sh a b"
    "python3 -I $S/p.py" "bats -r $R/tests" "git log --format= --since= -n 1" "sort x | uniq -c"
    "echo a\"b c\"d ''" "ls&&ls" "cat a|grep b;ls" "sed -n 1,5p f" "ls -R /x" "git ls-files -o"
    "cat ';' rm x" "cut -d , -f 1 f" "sort -t , -k 2 f")
}
payload() { run --separate-stderr bash -c 'printf %s "$1" | python3 -I "$2"' _ "$1" "$GUARD"; }
bjson() { python3 -I -c 'import json,sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))' "$1" "$R"; }
g() { payload "$(bjson "$1")"; }
# gt CMD: g under timeout -k 1 5 (the guard may block TERM), so a hang fails, never passes slowly; took = ms.
gt() {
  local s=${EPOCHREALTIME/./}
  run --separate-stderr bash -c 'printf %s "$1" | timeout -k 1 5 python3 -I "$2"' _ "$(bjson "$1")" "$GUARD"; took=$(( (${EPOCHREALTIME/./} - s) / 1000 ))
}
# deny CMD...: exit 2, the deny JSON on stdout, and a logged reason that is not an internal error.
deny() {
  for c in "$@"; do
    g "$c"; [ "$status" -eq 2 ] || { echo "not denied: $c" >&2; return 1; }
    [[ "$stderr" == *'allowed: read-only commands'* ]] || { echo "no hint on stderr: $c" >&2; return 1; }
    python3 -I -c 'import json,sys; h=json.loads(sys.argv[1])["hookSpecificOutput"]; assert h["permissionDecision"]=="deny" and "matched:" in h["permissionDecisionReason"], h; r=json.loads(open(sys.argv[2]).read().splitlines()[-1]); assert r["decision"]=="deny" and r["matched"]!="internal-error", r' "$output" "$LOG"
  done
}
allow() { for c in "$@"; do g "$c"; [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not allowed: $c: $stderr" >&2; return 1; }; done; }
# matched TOKEN CMD: CMD denies and the guard log names TOKEN.
matched() {
  deny "$2"
  python3 -I -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); assert r["matched"]==sys.argv[2], r' "$LOG" "$1"
}

@test 'G1 brace expansion denies' {
  matched '{' 'git diff {--output=/x,HEAD}'; deny 'find . {-delete,-true}'
}
@test 'G2 glob, tilde, comment and negation characters deny' {
  matched '*' 'ls *'; deny 'cat ?' 'ls [ab]' 'cat ~root/x' 'ls #x' '! ls'
}
@test 'G3 a quoted glob is a literal' {
  allow "grep -r '*' ." "grep --include='*.py' x ."
}
@test 'G4 a quoted operator is never split' {
  allow "cat ';' rm x" "cat '&&' rm x"; matched '-x' "git log ';' echo -x"; deny 'git log "\|" ls'
}
@test 'G5 an escaped operator denies' {
  matched "'\\\\'" 'find . \; ls'
}
@test 'G6 sort bundles and abbreviations deny' {
  matched '-ro' 'sort -ro /x a'; deny 'sort --outp=/x a' 'sort -o x' 'sort --compress-program=sh'
}
@test 'G7 long-option prefixes deny' {
  matched '--onel' 'git log --onel'; deny 'git log --e' 'git status --porc'
}
@test 'G8 no write or dropped git subcommands' {
  matched 'commit' 'git commit -m x'; deny 'git add -A' 'git checkout x' 'git worktree add y' 'git cat-file -p x' 'git grep x'
}
@test 'G9 no cd' {
  matched 'cd' 'cd /tmp'; deny "cd $S"
}
@test 'G10 git global options deny' {
  matched '-C' 'git -C x log'; deny 'git -c a=b log' 'git --git-dir=x log'
}
@test 'G11 env assignments deny' {
  matched 'GIT_DIR=x' 'GIT_DIR=x git log'; deny 'A=1 ls'
}
@test 'G12 raw rejects deny' {
  matched "'\$'" 'echo $(id)'; deny 'echo `id`' 'echo "$HOME"' $'a\nb'
}
@test 'G13 other operator runs deny' {
  matched '<' 'cat < f'; deny 'echo x > f' 'ls & ls' 'ls || ls' '(ls)'
}
@test 'G14 commands not in the table deny' {
  matched 'gh' 'gh pr view'; deny 'curl x' 'rm x' 'xargs' 'env ls' 'sudo ls' '/usr/bin/git log'
}
@test 'G15 sed only as -n with a print script' {
  matched 'sed' 'sed -i s/a/b/ f'; deny "sed -n '1e id' f" 'sed 1p f'
}
@test 'G16 wrappers are stripped and the inner command judged' {
  matched 'push' 'nice -n 19 timeout 600 git push'
}
@test 'G17 wrappers in either order' {
  allow 'timeout -k 5 600 nice -n 19 git status'; deny 'nice nice nice ls' 'timeout ls' 'nice -x ls'
}
@test 'G18 only the command word matters for names' {
  allow 'git log --grep=push --oneline -n 5' 'grep curlew f' 'echo ghost'
}
@test 'G19 allowed operators' {
  allow 'git status && git diff --stat' 'cat a | grep -n b' 'ls -la; wc -l f'
}
@test 'G20 FMT values and --' {
  allow "git log --format='%h %s' -- src" 'git show --stat HEAD~1'
}
@test 'G21 a quoted semicolon is one simple command' {
  allow 'grep -n "a; b" f'
}
@test 'G22 value regexes' {
  allow 'head -20 f' 'tail -n 5 f'; matched '-n' 'head -n -1 f'
}
@test 'G23 date takes only a plus-format operand' {
  allow 'date +%F'; matched '-s' 'date -s 2020'
}
@test 'G25 an unterminated quote is unparseable' {
  matched 'unparseable' "echo 'unterminated"
}
@test 'G26 empty simple commands deny' {
  matched 'empty' ''; deny 'ls;' ';ls' 'ls && && ls' '   '
}
@test 'G27 runner rows run scripts from scratch' {
  allow "timeout 600 bash $S/p.sh a b" "python3 -I $S/p.py" "bats -r $R/tests" 'cargo test -p x' 'npm run lint'
}
@test 'G28 the runner file rule' {
  matched '-c' 'bash -c x'; deny "bash $R/x.sh" "bash $S/link" "python3 $S/p.py" 'node -e x' "bash $S/missing.sh" 'bats' 'bats /etc'
}
@test 'G29 runner options deny' {
  matched '+nightly' 'cargo +nightly test'; deny 'cargo test --config x' 'npm install' 'npx x' 'cargo test x'
}
@test 'G30 with S or R unset, runner rows deny and read-only rows do not' {
  PRP_INTERROGATE_SCRATCH= deny "bash $S/p.sh"; PRP_INTERROGATE_ROOT= deny "bats $R/tests"
  PRP_INTERROGATE_SCRATCH= PRP_INTERROGATE_ROOT= allow 'ls -la'
}
@test 'G31 Agent models are checked and logged' {
  payload '{"tool_name": "Agent", "tool_input": {"model": "opus"}}'; [ "$status" -eq 0 ]
  payload '{"tool_name": "Task", "tool_input": {}}'; [ "$status" -eq 2 ]
  payload '{"tool_name": "Agent", "tool_input": {"model": "fable"}}'; [ "$status" -eq 2 ]
  python3 -I -c 'import json,sys; d=[json.loads(l)["decision"] for l in open(sys.argv[1])]; assert d==["allow","deny","deny"], d' "$LOG"
}
@test 'G32 a non-JSON payload denies, with or without a tool name' {
  payload '{"tool_name": "Bash", oops'; [ "$status" -eq 2 ]
  payload 'not json'; [ "$status" -eq 2 ]  # matcher "*": an unreadable payload denies (was r3)
}
@test 'G33 malformed tool_input or command denies' {
  payload '{"tool_name": "Bash", "tool_input": []}'; [ "$status" -eq 2 ]
  payload '{"tool_name": "Bash", "cwd": "/", "tool_input": {"command": 5}}'; [ "$status" -eq 2 ]
}
@test 'G34 a forced crash exits 2' {
  PRP_INTERROGATE_GUARD_TEST_CRASH=1 g 'ls'; [ "$status" -eq 2 ]
}
@test 'G35 an unwritable guard log denies even an allowed Agent call' {
  PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/no/such/dir/log" payload '{"tool_name": "Agent", "tool_input": {"model": "opus"}}'
  [ "$status" -eq 2 ]
}
@test 'G36 a deny with stdout on /dev/full still exits 2 with at most one JSON object' {
  run bash -c 'printf %s "$1" | python3 -I "$2" > /dev/full' _ '{"tool_name": "Bash", "cwd": "/", "tool_input": {"command": "rm x"}}' "$GUARD"
  [ "$status" -eq 2 ]; [[ "$output" == *'cannot write the deny'* ]]
  g 'rm x'; [ "$status" -eq 2 ]; python3 -I -c 'import json,sys; json.loads(sys.argv[1])' "$output"
}
@test 'G37 tools other than Bash, Agent, Task and the read/write set deny' {
  payload '{"tool_name": "Read", "tool_input": {"file_path": "/etc/x"}}'; [ "$status" -eq 0 ]; [ -z "$output" ]
  payload '{"tool_name": "Monitor", "tool_input": {}}'; [ "$status" -eq 2 ]
}

@test 'T3 key set: no write, network or shell-escape command is in the table' {
  python3 -I - "$GUARD" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("guard", sys.argv[1]); g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
keys = set(g.TABLE) | set(g.WRAPPERS) | {"bash", "node", "python3", "bats", "cargo", "npm", "sed", "git"}
assert not keys & set("gh curl wget rm cd xargs env sudo pkill killall".split()), keys
assert not set(g.GIT) & set("commit add push checkout worktree config remote fetch".split()), set(g.GIT)
PY
}

@test 'T3 argv equality: for every ALLOW row the guard tokens are the argv bash builds' {
  for c in "${ALLOW_ROWS[@]}"; do
    PRP_INTERROGATE_GUARD_DUMP_TOKENS=1 g "$c"; [ "$status" -eq 0 ]
    tokens=${stderr#prp-interrogate-guard: }; rec="$BATS_TEST_TMPDIR/rec"; rm -rf "$rec"; mkdir "$rec"
    names=$(python3 -I -c 'import json,sys; print(" ".join(sorted({w[0] for w in json.loads(sys.argv[1])})))' "$tokens")
    defs=""; for n in $names; do defs+="$n() { printf '%s\\0' \"\$FUNCNAME\" \"\$@\" > \"\$REC/\$BASHPID.\$RANDOM\"; }; "; done
    REC="$rec" bash -c "$defs $c" < /dev/null
    python3 -I - "$tokens" "$rec" <<'PY'
import json, os, sys
want = sorted(json.loads(sys.argv[1]))
got = sorted(open(os.path.join(sys.argv[2], f), "rb").read().decode().split("\0")[:-1] for f in os.listdir(sys.argv[2]))
assert got == want, (got, want)
PY
  done
}

@test 'AM G30 a joined key never consumes the next token' {
  matched '--output=/tmp/x' 'git log --format= --output=/tmp/x'
}

@test 'AM G31 git show joined pretty with an output option denies' {
  matched '--output=/tmp/x' 'git show --pretty= --output=/tmp/x HEAD'
}

@test 'AM G32 roles match git: bare joined keys take an empty value' {
  allow 'git log --since= --author=x' 'git log --grep= -p'
  matched '-q' 'git log --grep= -q'
}

@test 'AM G33 grep include with an empty glob denies' {
  matched '--include=' 'grep --include= -f /etc/passwd x'
}

@test 'AM G34 uniq reads stdin only' {
  matched 'a' 'uniq a b'; deny 'uniq -c a'; allow 'sort x | uniq -c'
}

@test 'AM G35 names never start with a dash' {
  matched 'run -x' 'npm run -x'; matched '-p' 'cargo test -p -x'
}

@test 'AM G36 an over-long command or word denies quickly as length' {
  long=$(printf 'a%.0s' $(seq 16385)); word=$(printf 'A%.0s' $(seq 80000))
  start=$SECONDS; matched 'length' "$long"; matched 'length' "echo $word"; (( SECONDS - start < 5 ))
}

@test 'AM G37 joined forms still work' {
  allow 'git log --format=%H -n 3' 'git show --stat --format= HEAD'
}


@test 'C2a-L10 a stalled guard log: the deny of a denied command still reaches claude promptly' {
  mkfifo "$BATS_TEST_TMPDIR/fifo"; PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/fifo" gt 'rm x'
  [ "$status" -eq 2 ]; (( took < 5000 ))
  python3 -I -c 'import json,sys; assert json.loads(sys.argv[1])["hookSpecificOutput"]["permissionDecision"]=="deny"' "$output"
}

@test 'G38 find is not in the table' {
  matched 'find' 'find . -name a , -print'; matched 'find' 'find . -print'
}

@test 'G39 listing without find' {
  allow 'ls -R /x' 'git ls-files -o'
}

@test 'G40 role re-parse: an independent getopt classifier agrees on every ALLOW row' {
  dumps=()
  for c in "${ALLOW_ROWS[@]}"; do
    PRP_INTERROGATE_GUARD_DUMP_TOKENS=1 g "$c"; [ "$status" -eq 0 ]; dumps+=("${stderr#prp-interrogate-guard: }")
  done
  python3 -I - "$GUARD" "${dumps[@]}" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("guard", sys.argv[1]); g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
BAD = {",", "!", "(", ")", "-o", "-a"}
def classify(args, opts, dashdash):  # independent of guard.parse: getopt roles from the key sets only
    joined = [k for k in opts if k.endswith("=")]
    spaced = {k for k, v in opts.items() if v is not None and not k.endswith("=")}
    out, i = [], 0
    while i < len(args):
        a = args[i]
        if dashdash and a == "--":
            return out + args[i + 1:]
        i += 2 if a in spaced else 1
        if not (a.startswith("-") and len(a) > 1) and not any(a.startswith(j) for j in joined):
            out.append(a)
    return out
def holds(args, row):
    opts, _, numeric, dashdash = row
    mine = g.parse(args, opts, numeric, dashdash)
    return mine == classify(args, opts, dashdash) and not any(o.startswith("-") or o in BAD for o in mine)
checked = 0
for dump in sys.argv[2:]:
    for words in json.loads(dump):
        while words[0] in ("nice", "timeout"):
            i = 1
            while words[i].startswith("-"):
                i += 2
            words = words[i + (words[0] == "timeout"):]
        if words[0] == "git":
            row, args = g.GIT[words[1]], words[2:]
        elif words[0] in g.TABLE:
            row, args = g.TABLE[words[0]], words[1:]
        else:
            continue  # runner rows (r1) and the fixed sed shape
        assert holds(args, row), words
        checked += 1
assert checked >= 20, checked
planted = (g.flags("-print", **{"-name": g.GLOB}), "any", False, False)
assert not holds([".", "-name", "a", ",", "-print"], planted)
PY
}

# C1 rows (PR-C plan): tool allowlist, Agent/Task keys, signals, cargo tail, %G, Bash allows logged.
agent() { payload "$(python3 -I -c 'import json,sys; print(json.dumps({"tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2])}))' "$1" "$2")"; }
last() { python3 -I -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); assert eval(sys.argv[2]), r' "$LOG" "$1"; }
denied_as() { [ "$status" -eq 2 ]; python3 -I -c 'import json,sys; h=json.loads(sys.argv[1])["hookSpecificOutput"]; assert h["permissionDecision"]=="deny" and "(matched: %s)" % sys.argv[2] in h["permissionDecisionReason"], h' "$output" "$1"; }
# sig_guard SIGNAL [PAYLOAD]: block the guard on stdin, signal it once its handlers are set (the
# ALRM handler is installed last; a caught SIGNAL also needs its own bit), then write PAYLOAD if any.
sig_guard() {
  n=$(kill -l "$1") || return 1; need=$(( 1 << 13 ))
  case "$1" in KILL|STOP|CHLD|WINCH|URG|CONT) ;; *) need=$(( need | (1 << (n - 1)) )) ;; esac
  rm -f "$BATS_TEST_TMPDIR/in"; mkfifo "$BATS_TEST_TMPDIR/in"
  python3 -I "$GUARD" < "$BATS_TEST_TMPDIR/in" > "$BATS_TEST_TMPDIR/out" 2> /dev/null & pid=$!
  exec 4> "$BATS_TEST_TMPDIR/in"
  ready=0
  for _ in $(seq 600); do
    m=$(awk '/^SigCgt/ {print $2}' "/proc/$pid/status" 2> /dev/null) && (( (16#$m & need) == need )) && { ready=1; break; }
    sleep 0.1
  done
  (( ready )) || { kill -9 "$pid"; wait "$pid"; exec 4>&-; status=not-ready; echo "guard handlers never installed" >&2; return 1; }
  kill -"$1" "$pid"
  [ -n "${2:-}" ] && { printf %s "$2" >&4; exec 4>&-; }
  for _ in $(seq 300); do kill -0 "$pid" 2> /dev/null || break; sleep 0.1; done
  kill -0 "$pid" 2> /dev/null && { kill -9 "$pid"; echo "guard did not exit after SIG$1" >&2; }
  rc=0; wait "$pid" || rc=$?; exec 4>&-
  output=$(cat "$BATS_TEST_TMPDIR/out"); status=$rc
}

@test 'C1-1 tools outside the allowlist deny with the tool name' {
  for t in Monitor ScheduleWakeup ToolSearch ListAgents WebFetch NotebookEdit CronCreate; do
    agent "$t" '{}'; denied_as "$t"; last 'r["tool"]=="'"$t"'" and r["decision"]=="deny"'
  done
}

@test 'C1-2 Read, Grep, Glob, Write and Edit are allowed and not logged' {
  for t in Read Grep Write Edit; do agent "$t" '{"file_path": "/etc/x"}'; [ "$status" -eq 0 ]; [ -z "$output" ]; done
  agent Glob '{"pattern": "x*", "path": "/etc/x"}'; [ "$status" -eq 0 ]; [ -z "$output" ]  # Glob needs a pattern (R1 #319)
  [ ! -e "$LOG" ]
}

@test 'C1-3 tool names are exact: case variants and empty deny' {
  agent bash '{"command": "ls"}'; denied_as bash; agent agent '{}'; denied_as agent; agent '' '{}'; denied_as tool_name
}

@test 'C1-4 C1-7 Agent and Task with general-purpose or no subagent_type are allowed and logged' {
  for t in Agent Task; do
    agent "$t" '{"model": "opus", "subagent_type": "general-purpose", "prompt": "p"}'; [ "$status" -eq 0 ]
    last 'r["tool"]=="'"$t"'" and r["decision"]=="allow" and r["model"]=="opus"'
    agent "$t" '{"model": "sonnet", "description": "d", "effort": "high"}'; [ "$status" -eq 0 ]
    last 'r["tool"]=="'"$t"'" and r["decision"]=="allow" and r["model"]=="sonnet"'
  done
}

@test 'C1-5 C1-7 any other subagent_type denies' {
  for t in Agent Task; do
    for v in '"Explore"' '"claude"' null 1; do agent "$t" '{"model": "opus", "subagent_type": '"$v"'}'; denied_as subagent_type; done
  done
}

@test 'C1-6 C1-7 isolation, background, cwd or any unknown key denies, first key sorted' {
  for t in Agent Task; do
    agent "$t" '{"model": "opus", "isolation": "worktree"}'; denied_as isolation
    agent "$t" '{"model": "opus", "run_in_background": true}'; denied_as run_in_background
    agent "$t" '{"model": "opus", "zeta": 1, "cwd": "/"}'; denied_as cwd
  done
}

@test 'C1-8 SIGTERM while blocked on stdin denies with exit 2' {
  sig_guard TERM; denied_as signal
}

@test 'C1-9 SIGHUP, SIGINT and SIGQUIT deny with exit 2' {
  sig_guard HUP; denied_as signal; sig_guard INT; denied_as signal; sig_guard QUIT; denied_as signal
}

@test 'C1b-1 every catchable standard signal denies with exit 2' {
  fails=""
  for n in $(seq 31); do
    name=$(kill -l "$n"); case "$name" in KILL|STOP|CHLD|WINCH|URG|CONT) continue ;; esac
    want=signal; [ "$name" = ALRM ] && want=timeout
    sig_guard "$name" && [ "$status" -eq 2 ] && denied_as "$want" 2> /dev/null || fails="$fails $name($status)"
  done
  [ -z "$fails" ] || { echo "not denied:$fails" >&2; return 1; }
}

@test 'C1b-2 SIGRTMIN and SIGRTMAX deny with exit 2' {
  for name in RTMIN RTMAX; do sig_guard "$name"; denied_as signal; done
}

@test 'C1b-3 SIGTSTP denies with exit 2 and does not stop the guard' {
  sig_guard TSTP; denied_as signal
}

@test 'C1b-4 SIGWINCH and SIGCHLD leave the verdict alone: a valid ls is allowed and logged' {
  p=$(python3 -I -c 'import json,sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1], "tool_input": {"command": "ls"}}))' "$R")
  for name in WINCH CHLD; do
    sig_guard "$name" "$p"; [ "$status" -eq 0 ]; [ -z "$output" ]
    last 'r["tool"]=="Bash" and r["decision"]=="allow" and r["command"]=="ls"'
  done
}

@test 'C1b-5 CAUGHT is derived from valid_signals and used at all three sites' {
  python3 -I - "$GUARD" <<'EOF'
import importlib.util, inspect, re, signal as S, sys
spec = importlib.util.spec_from_file_location("guard", sys.argv[1]); g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)
assert g.CAUGHT == frozenset(S.valid_signals()) - {S.SIGKILL, S.SIGSTOP, S.SIGCHLD, S.SIGWINCH, S.SIGURG, S.SIGCONT}
src = re.sub(r"EXCLUDED = frozenset\(\(.*?\)\)", "", open(sys.argv[1]).read(), flags=re.S)
assert not re.search(r"signal\.SIG[A-Z]*\s*,\s*signal\.SIG", src), "hand-written signal list"
assert set(range(1, S.NSIG)) - g.CAUGHT == set(g.EXCLUDED) | {32, 33}, "uncatchable set is KILL, STOP, 32, 33"
assert "for sig in CAUGHT:" in inspect.getsource(g.deny)
m = inspect.getsource(g.main)
assert "for sig in CAUGHT - {signal.SIGALRM}:" in m and "pthread_sigmask(signal.SIG_BLOCK, CAUGHT)" in m
EOF
}

@test 'C1b-6 a signal right after the allow line is written leaves the allow, exit 0' {
  p=$(python3 -I -c 'import json,sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1], "tool_input": {"command": "ls"}}))' "$R")
  run bash -c 'printf %s "$1" | python3 -I -c "$2" "$3"' _ "$p" '
import importlib.util, os, signal, sys
spec = importlib.util.spec_from_file_location("guard", sys.argv[1]); g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g); real = g.write_record
def w(fd, rec, durable): real(fd, rec, durable); os.kill(os.getpid(), signal.SIGTERM); os.kill(os.getpid(), signal.SIGALRM)
g.write_record = w; g.main()' "$GUARD"
  [ "$status" -eq 0 ]; [ -z "$output" ]; last 'r["decision"]=="allow" and r["command"]=="ls"'
}

@test 'C1-10 cargo takes no -- tail' {
  matched '--' 'cargo test -- --logfile /tmp/x'; deny 'cargo build --' 'cargo test --'
}

@test 'C1-11 cargo without a tail is allowed' {
  allow 'cargo test' 'cargo test -p name' 'cargo check'
}

@test 'C1-12 a git format with a percent-G placeholder, with or without a modifier, denies' {
  matched '--format=%G?' "git log --format='%G?'"; matched '--format=%GS' 'git show --format=%GS'
  matched '--pretty=format:%GK' 'git show --pretty=format:%GK'
  matched '--format=%+GS' 'git log --format=%+GS -n 1'; matched '--format=%-GK' 'git log --format=%-GK'
  matched '--format=% GG' "git log '--format=% GG'"
  allow 'git log --format=%h -n 1' 'git log --format=%g -n 1' 'git show --format=%h' 'git log --pretty=format:%h'
}

@test 'C1-13 an allowed Bash call is logged' {
  allow 'ls -la'; last 'r=={**r, "tool": "Bash", "decision": "allow", "command": "ls -la"}'
}

@test 'C1-14 an allowed Bash call with an unwritable guard log denies' {
  PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/no/such/dir/log" g 'ls -la'; denied_as guard-log
}

# C2a rows (plan interrogate-c2a-guardlog-20261130): the log is opened and checked before the allow block.
# inproc PYTHON: run the guard in-process on an ls payload after PYTHON (g = the loaded module).
inproc() {
  run --separate-stderr bash -c 'printf %s "$1" | timeout -k 1 5 python3 -I -c "$2" "$3"' _ "$(bjson 'ls -la')" '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("guard", sys.argv[1]); g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)
'"$1"'
g.main(); os._exit(0)' "$GUARD"
}

@test 'C2a-L1 a guard log FIFO with no reader denies within 5 s' {
  mkfifo "$BATS_TEST_TMPDIR/f"; PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/f" gt 'ls -la'
  denied_as guard-log; (( took < 5000 ))
}

@test 'C2a-L2 a guard log FIFO with a reader denies as not a regular file and gets no bytes' {
  mkfifo "$BATS_TEST_TMPDIR/f"; exec 5<> "$BATS_TEST_TMPDIR/f"
  PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/f" gt 'ls -la'
  denied_as guard-log; (( took < 5000 )); [[ "$output" == *'not a regular file'* ]]
  python3 -I -c 'import os; os.set_blocking(5, False)
try: d = os.read(5, 65536)
except BlockingIOError: d = b""
assert d == b"", d'
  exec 5<&-
}

@test 'C2a-L3 a guard log symlink denies and its target is unchanged' {
  printf 'keep\n' > "$BATS_TEST_TMPDIR/t"; cp "$BATS_TEST_TMPDIR/t" "$BATS_TEST_TMPDIR/t0"
  ln -s "$BATS_TEST_TMPDIR/t" "$BATS_TEST_TMPDIR/l"
  PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/l" gt 'ls -la'
  denied_as guard-log; cmp "$BATS_TEST_TMPDIR/t" "$BATS_TEST_TMPDIR/t0"
}

@test 'C2a-L4 a guard log directory denies' {
  mkdir "$BATS_TEST_TMPDIR/d"; PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/d" gt 'ls -la'; denied_as guard-log
}

@test 'C2a-L5 a missing guard log is created as a regular 0600 file with one allow line' {
  [ ! -e "$LOG" ]; gt 'ls -la'
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ -f "$LOG" ]; [ ! -L "$LOG" ]
  [ "$(stat -c %a "$LOG")" = 600 ]; [ "$(wc -l < "$LOG")" -eq 1 ]; last 'r["decision"]=="allow"'
}

@test 'C2a-L6 an existing regular guard log gets one allow line appended' {
  printf '{"old": 1}\n' > "$LOG"; gt 'ls -la'
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ "$(wc -l < "$LOG")" -eq 2 ]; last 'r["command"]=="ls -la"'
}

@test 'C2a-L7 an fsync error after a complete allow line keeps the allow and warns' {
  inproc 'def fs(fd): raise OSError("injected")
g.os.fsync = fs'
  [ "$status" -eq 0 ]; [ -z "$output" ]; [[ "$stderr" == *fsync* ]]; last 'r["decision"]=="allow" and r["command"]=="ls -la"'
}

@test 'C2a-L8 a short write to the guard log denies' {
  inproc 'real = g.os.write
def w(fd, b): return real(fd, b) if fd in (1, 2) else real(fd, b[:-1])
g.os.write = w'
  denied_as guard-log
}

@test 'C2a-L9 a character device guard log denies' {
  PRP_INTERROGATE_GUARD_LOG=/dev/null gt 'ls -la'; denied_as guard-log
}

# C2b rows (agent-devops#1456): a hard-linked log denies; a denied call keeps its reason when the log fails.
@test 'C2b-M1 a hard-linked guard log denies and the other name is unchanged' {
  printf 'keep\n' > "$BATS_TEST_TMPDIR/t"; cp "$BATS_TEST_TMPDIR/t" "$BATS_TEST_TMPDIR/t0"
  ln "$BATS_TEST_TMPDIR/t" "$BATS_TEST_TMPDIR/h"
  PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/h" gt 'ls -la'
  denied_as guard-log; (( took < 5000 )); [[ "$output" == *'more than one link'* ]]
  cmp "$BATS_TEST_TMPDIR/t" "$BATS_TEST_TMPDIR/t0"
}

@test 'C2b-M3 a denied command with an unwritable guard log keeps its own reason and token' {
  PRP_INTERROGATE_GUARD_LOG="$BATS_TEST_TMPDIR/no/such/dir/log" gt 'rm x'
  denied_as rm; [[ "$output" == *'guard log unwritable'* ]]; [[ "$output" == *'not in the table'* ]]
}

@test 'C2b-B1 the guard allows the exact wait command the runner prompt gives' {
  printf 'echo x\n' > "$S/.chela-wait.sh"; gt "bash $S/.chela-wait.sh"; [ "$status" -eq 0 ]; [ -z "$output" ]
}

# B8 (agent-devops#1467, r7): plan interrogate-r7-pidns-b8walk-20261203-1410, rows G-B8-1..14 (BC1-BC13 + perf).
# H is a fake HOME whose .claude holds FAKE JSON only; the credential root is $BATS_TEST_TMPDIR/cred (beside LOG).
# B8_GUARD overrides the guard under test (the negative control runs G-B8-1 against #314's realpath guard).
b8() {
  H=$BATS_TEST_TMPDIR/h; G8=${B8_GUARD:-$GUARD}; mkdir -p "$H/.claude" "$S/x/y" "$R/a/b/c/d/e"
  printf '{"claudeAiOauth":{"accessToken":"FAKE"}}' > "$H/.claude/.credentials.json"
}
# fj TOOL CWD key=value...: the payload JSON. fp: the guard on it, with HOME=$H.
fj() { python3 -I -c 'import json,sys; print(json.dumps({"tool_name": sys.argv[1], "cwd": sys.argv[2], "tool_input": dict(a.split("=", 1) for a in sys.argv[3:])}))' "$@"; }
fp() { run --separate-stderr env HOME="$H" bash -c 'printf %s "$1" | python3 -I "$2"' _ "$(fj "$@")" "$G8"; }
fdeny() { fp "$@"; [ "$status" -eq 2 ] || { echo "not denied: $*: $stderr" >&2; return 1; }; }
fallow() { fp "$@"; [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not allowed: $*: $stderr" >&2; return 1; }; }
ups() { printf '../%.0s' $(seq "$1"); }

@test 'G-B8-1 the #314 R2 payload: a planted link to /proc/1/cwd, read from a deep cwd inside tool-ns.sh, denies' {
  b8; /usr/bin/bwrap --unshare-pid --dev-bind / / --proc /proc true 2>/dev/null || skip 'bwrap --unshare-pid unavailable'
  ln -s /proc/1/cwd "$S/x/y/l"; D=$R/a/b/c/d/e
  # lexically $S/x/y/l/etc/hostname (in no root); walked, l enters /proc. A realpath guard resolves l in its own
  # namespace (pid 1 = bwrap) and allows: that is the negative control.
  for f in "$(ups 6)s/x/y/l/etc/hostname" "$(ups 6)s/x/y/l/$(ups 12)${H#/}/.claude/.credentials.json"; do
    fj Read "$D" "file_path=$f" > "$BATS_TEST_TMPDIR/p.json"
    run --separate-stderr env HOME="$H" /usr/bin/bash "$REPO_ROOT/scripts/review/interrogate/tool-ns.sh" \
      "cd $D && python3 -I $G8 < $BATS_TEST_TMPDIR/p.json"
    [ "$status" -eq 2 ]
    python3 -I -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); assert r["decision"]=="deny" and r["tool"]=="Read", r' "$LOG"
  done
  fj Read "$D" "file_path=$(ups 6)s/x/y/l/etc/hostname" > "$BATS_TEST_TMPDIR/p.json"
  run --separate-stderr env HOME="$H" /usr/bin/bash "$REPO_ROOT/scripts/review/interrogate/tool-ns.sh" \
    "cd $D && python3 -I $G8 < $BATS_TEST_TMPDIR/p.json"
  [[ $stderr == *'protected tree (/proc)'* ]]
}
@test 'G-B8-2 Grep through the planted link denies' {
  b8; ln -s /proc/1/cwd "$S/x/y/l"; fdeny Grep "$R" pattern=x "path=$S/x/y/l/$(ups 12)${H#/}/.claude"
}
@test 'G-B8-3 a Glob literal prefix through the planted link denies' {
  b8; ln -s /proc/1/cwd "$S/x/y/l"; fdeny Glob "$R" "path=$S/x/y" "pattern=l/$(ups 12)${H#/}/.claude/*.json"
}
@test 'G-B8-4 a Glob wildcard segment through a planted link denies' {
  b8; ln -s /proc/1/root "$S/x/l"; fdeny Glob "$R" "path=$S/x" "pattern=*/${H#/}/.claude/*"
  [[ $stderr == *'search tree holds a link'* ]]
}
@test 'G-B8-5 Grep with no path at a cwd whose tree holds a link into HOME/.claude denies' {
  b8; ln -s "$H/.claude" "$R/a/cl"; fdeny Grep "$R" pattern=accessToken
  rm "$R/a/cl"; ln -s "$BATS_TEST_TMPDIR/cred" "$R/a/cr"; fdeny Grep "$R" pattern=x
}
@test 'G-B8-6 a link chain into /proc is followed hop by hop and denies' {
  b8; ln -s "$S/b" "$S/a"; ln -s /proc/self/root "$S/b"; fdeny Read "$R" "file_path=$S/a/etc/hostname"
  fdeny Grep "$R" pattern=x "path=$S/a"
}
@test 'G-B8-7 literal protected paths and .. forms into them deny for every file tool and key' {
  b8; mkdir -p "$BATS_TEST_TMPDIR/cred"
  for t in Read Write Edit; do
    fdeny $t / file_path=/proc/self/environ; fdeny $t / "file_path=$H/.claude/.credentials.json"
    fdeny $t / "file_path=$BATS_TEST_TMPDIR/cred/.credentials.json"; fdeny $t "$S" "file_path=../cred/x"
    fdeny $t / "file_path=~/.claude/x"; fdeny $t / "file_path=$S/../h/.claude/x"
  done
  fdeny Read / "notebook_path=/proc/1/environ"; fdeny Grep / pattern=x path=/proc/1
}
@test 'G-B8-8 an ancestor of a protected root as a search path denies' {
  b8; for p in / "$H" "$BATS_TEST_TMPDIR" /home "${H%/*}"; do fdeny Grep "$R" pattern=x "path=$p"; done
  fdeny Glob "$R" path=/ 'pattern=*'; fdeny Grep "$H" pattern=x; [[ $stderr == *'holds a protected tree'* ]]
}
@test 'G-B8-9 a benign relative in-tree link is read and searched' {
  b8; mkdir -p "$R/codex/x" "$R/p/q"; echo hi > "$R/codex/x/f"; ln -s ../../codex/x "$R/p/q/l"
  fallow Read "$R" "file_path=$R/p/q/l/f"; fallow Read "$R/p/q" file_path=l/f; fallow Grep "$R" pattern=hi "path=$R"
  fallow Grep "$R" pattern=hi; fallow Glob "$R" "path=$R" 'pattern=**/*'; fallow Edit "$R" "file_path=$R/p/q/l/f"
}
@test 'G-B8-10 an absolute link outside the protected roots, dangling or not, is allowed' {
  b8; ln -s /home/b8-nonexistent/repos/y "$R/abs"; ln -s /usr/share "$R/usr"
  fallow Read "$R" "file_path=$R/abs/f"; fallow Grep "$R" pattern=x "path=$R"; fallow Read "$R" "file_path=$R/new/f"
  fallow Read "$R" "file_path=$R/usr/../share"; fallow Write "$R" "file_path=$R/a/new.txt"
}
@test 'G-B8-11 a link loop, more than 40 links, and an unreadable component deny' {
  b8; ln -s "$S/lo2" "$S/lo1"; ln -s "$S/lo1" "$S/lo2"; fdeny Read "$R" "file_path=$S/lo1/f"
  for i in $(seq 0 41); do ln -s "$S/h$((i + 1))" "$S/h$i"; done; : > "$S/h42"
  fdeny Read "$R" "file_path=$S/h0"; [[ $stderr == *'too many links'* ]]
  for i in $(seq 0 39); do ln -s "$S/k$((i + 1))" "$S/k$i"; done; : > "$S/k40"; fallow Read "$R" "file_path=$S/k0"
  mkdir -p "$S/z/w" "$R/a/q/w"; chmod 000 "$S/z" "$R/a/q"
  fdeny Read "$R" "file_path=$S/z/w/f"; fdeny Grep "$R" pattern=x "path=$R/a"
  chmod 700 "$S/z" "$R/a/q"
}
@test 'G-B8-12 a non-object tool_input, or no usable guard log path, denies' {
  b8; for i in '"x"' '[]' 'null' '5'; do
    run --separate-stderr env HOME="$H" bash -c 'printf %s "$1" | python3 -I "$2"' _ "{\"tool_name\": \"Read\", \"cwd\": \"/\", \"tool_input\": $i}" "$G8"
    [ "$status" -eq 2 ]
  done
  PRP_INTERROGATE_GUARD_LOG= fdeny Read "$R" "file_path=$R/x.sh"; PRP_INTERROGATE_GUARD_LOG=guard.log fdeny Read "$R" "file_path=$R/x.sh"
}
@test 'G-B8-13 the TOCTOU residual r7-prime is stated in the run.sh header' {
  grep -q "r7′" "$REPO_ROOT/scripts/review/interrogate/run.sh"
}
@test 'G-B8-14 a 5000-entry search tree is scanned in under 5 s and allowed' {
  b8; for d in $(seq 50); do mkdir -p "$R/t/$d"; (cd "$R/t/$d" && touch $(seq 99)); done
  s=${EPOCHREALTIME/./}; fallow Grep "$R" pattern=x "path=$R/t"; [ $(( (${EPOCHREALTIME/./} - s) / 1000 )) -lt 5000 ]
}
# R1 fix (plan interrogate-r7-r1fix-20261203-1600, BC16-BC26): the verdict holds for the lexical reading too,
# and a payload shape the guard does not recognise is never allowed. fr RAW_JSON: the guard on a raw payload.
fr() { run --separate-stderr env HOME="$H" bash -c 'printf %s "$1" | python3 -I "$2"' _ "$1" "$G8"; }
frdeny() { fr "$1"; [ "$status" -eq 2 ] && [[ $stderr == *"$2"* ]] || { echo "not denied ($2): $1: $stderr" >&2; return 1; }; }

@test 'G-B8-15 a .. after a link denies when the lexical reading enters a protected tree' {
  b8; mkdir -p "$S/t/u"; ln -s "$S/t/u" "$S/m"; ln -s /proc/self/fd "$S/fd"; ln -s "$H/.claude" "$S/l2"
  fdeny Read "$R" "file_path=$S/m/../fd/0"; fdeny Read "$R" "file_path=$S/m/../l2/.credentials.json"
  fdeny Write "$R" "file_path=$S/m/../l2/x.json"; fdeny Grep "$R" pattern=x "path=$S/m/../l2"
  fdeny Glob "$R" "path=$S/m/.." 'pattern=l2/*.json'; fdeny Read "$S/m" file_path=../l2/x.json
}
@test 'G-B8-16 the host /dev/log/../fd/0 and /dev/ptmx/../fd/1 forms deny when those are links' {
  b8; n=0
  for p in /dev/log/../fd/0 /dev/ptmx/../fd/1; do
    [ -L "${p%%/../*}" ] || continue; n=$((n + 1)); fdeny Read / "file_path=$p"
  done
  [ "$n" -gt 0 ] || skip 'neither /dev/log nor /dev/ptmx is a symlink here'
}
@test 'G-B8-17 a missing, renamed, empty or non-string path key, or a bad Glob pattern, denies' {
  b8
  for t in Read Write Edit; do
    frdeny "{\"tool_name\": \"$t\", \"cwd\": \"$R\", \"tool_input\": {}}" 'no file path'
    frdeny "{\"tool_name\": \"$t\", \"cwd\": \"$R\", \"tool_input\": {\"filePath\": \"/proc/1/environ\"}}" 'no file path'
    for v in '""' 5 '["a"]' null; do
      frdeny "{\"tool_name\": \"$t\", \"cwd\": \"$R\", \"tool_input\": {\"file_path\": $v}}" 'malformed payload: file_path'
    done
  done
  frdeny "{\"tool_name\": \"Glob\", \"cwd\": \"$R\", \"tool_input\": {}}" 'malformed payload: pattern'
  frdeny "{\"tool_name\": \"Glob\", \"cwd\": \"$R\", \"tool_input\": {\"pattern\": 5}}" 'malformed payload: pattern'
  frdeny "{\"tool_name\": \"Glob\", \"cwd\": \"$R\", \"tool_input\": {\"pattern\": \"*\", \"path\": []}}" 'malformed payload: path'
  frdeny "{\"tool_name\": \"Grep\", \"cwd\": \"$R\", \"tool_input\": {\"pattern\": \"x\", \"path\": 5}}" 'malformed payload: path'
}
@test 'G-B8-18 a relative path needs an absolute cwd; absolute paths and the no-path searches stay allowed' {
  b8; echo hi > "$R/a/f.md"
  for c in '' ', "cwd": "rel"' ', "cwd": 5'; do
    frdeny "{\"tool_name\": \"Read\"$c, \"tool_input\": {\"file_path\": \"a/f.md\"}}" 'malformed payload: cwd'
    frdeny "{\"tool_name\": \"Grep\"$c, \"tool_input\": {\"pattern\": \"x\"}}" 'malformed payload: cwd'
    frdeny "{\"tool_name\": \"Glob\"$c, \"tool_input\": {\"pattern\": \"*.md\"}}" 'malformed payload: cwd'
  done
  fr "{\"tool_name\": \"Read\", \"tool_input\": {\"file_path\": \"$R/a/f.md\"}}"; [ "$status" -eq 0 ]
  fallow Glob "$R" 'pattern=**/*.md'; fallow Grep "$R" pattern=hi; fallow Read "$R/a" file_path=../a/f.md
}
@test 'G-B8-19 the hook command maps any guard status but 0 to 2 (a crashed or missing guard blocks)' {
  grep -q '" || exit 2"' "$REPO_ROOT/scripts/review/interrogate/run.sh"
  run bash -c 'python3 -I /nonexistent/guard-hook.py || exit 2'; [ "$status" -eq 2 ]
  run bash -c 'python3 -I -c "import os, signal; os.kill(os.getpid(), signal.SIGKILL)" || exit 2'; [ "$status" -eq 2 ]
}
