#!/usr/bin/env bats
# agent-devops#1521: a tracked .gitignore is never edited; PRP rules go to the repo-local exclude.

load ../helpers/refute-match

setup() {
    installer="$BATS_TEST_DIRNAME/../../scripts/install.sh"
    project="$BATS_TEST_TMPDIR/project"
    mkdir "$project"
    git -C "$project" init -q
    ignore="$project/.gitignore"
    exclude="$project/.git/info/exclude"
    before="$BATS_TEST_TMPDIR/before"
}

install_prp() { bash "$installer" "$project" --minimal --no-inject; }
install_at() { bash "$installer" "$1" --minimal --no-inject; }

commit_ignore() {
    git -C "$project" add .gitignore
    git -C "$project" -c user.name=t -c user.email=t@t commit -qm init
}

v2() { printf '# PRP artifacts\n.prp-output/state/\n.prp-output/debug/\n' > "$ignore"; }

clean_tracked() { [ -z "$(git -C "$1" status --porcelain --untracked-files=no)" ]; }

lacks() { refute_match "$@"; }

mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

continued() {
    [ "$status" -eq 0 ]
    [[ "$output" == *'Installed preset:'* ]]
}

refused() {
    [ "$status" -eq 1 ]
    [[ "$output" == *'Installed preset:'* ]]
    [[ "$output" == *'path(s) not installed:'*'.gitignore'* ]]
    [[ "$output" == *'.gitignore was NOT fully configured:'*"$1"* ]]
}

@test "X1 tracked v2 .gitignore stays byte-identical; v3 and local-clone rules go to the exclude" {
    v2; commit_ignore
    cp -p "$ignore" "$before"; ln "$ignore" "$BATS_TEST_TMPDIR/link"
    m=$(mode_of "$ignore")
    run install_prp; continued
    cmp "$before" "$ignore"
    [ "$ignore" -ef "$BATS_TEST_TMPDIR/link" ]
    [ "$(mode_of "$ignore")" = "$m" ]
    clean_tracked "$project"
    grep -qxF '# PRP review scratch (v3)' "$exclude"
    grep -qxF '.prp/' "$exclude"
    lacks -xF '.prp-output/state/' "$exclude"
    git -C "$project" check-ignore -q .prp-output/reviews/pr-1-round
    git -C "$project" check-ignore -q .prp/
    [[ "$output" == *'tracked .gitignore unchanged'* ]]
}

@test "X2 repeat installs leave the exclude byte-identical" {
    v2; commit_ignore
    run install_prp; continued
    cp "$exclude" "$before"
    run install_prp; continued
    cmp "$before" "$exclude"
    run install_prp; continued
    cmp "$before" "$exclude"
    cmp "$ignore" <(git -C "$project" show HEAD:.gitignore)
}

@test "X3 existing exclude lines are a byte-identical prefix" {
    v2; commit_ignore
    mkdir -p "$project/.git/info"
    printf '**/.claude/settings.local.json\n.serena/' > "$exclude"
    cp "$exclude" "$before"
    run install_prp; continued
    head -c "$(wc -c < "$before")" "$exclude" > "$BATS_TEST_TMPDIR/prefix"
    cmp "$before" "$BATS_TEST_TMPDIR/prefix"
    grep -qxF '# PRP review scratch (v3)' "$exclude"
}

@test "X4 tracked .gitignore with the complete v3 block and .prp/ writes nothing" {
    {
        printf '# PRP artifacts\n.prp-output/state/\n'
        printf '# PRP review scratch (v3)\n.prp-output/reviews/pr-*-round\n.prp-output/reviews/pr-*-rounds.err\n.prp/\n'
    } > "$ignore"
    commit_ignore
    cp "$ignore" "$before"
    [ ! -e "$exclude" ] || cp "$exclude" "$BATS_TEST_TMPDIR/exclude-before"
    run install_prp; continued
    cmp "$before" "$ignore"
    if [ -e "$BATS_TEST_TMPDIR/exclude-before" ]; then
        cmp "$BATS_TEST_TMPDIR/exclude-before" "$exclude"
    else
        [ ! -e "$exclude" ] || lacks 'PRP' "$exclude"
    fi
}

@test "X5 tracked .gitignore that re-includes .prp-output is reported, not edited" {
    printf '# PRP artifacts\n.prp-output/state/\n!.prp-output/**\n' > "$ignore"
    commit_ignore
    cp "$ignore" "$before"
    run install_prp
    refused 'tracked'
    [[ "$output" == *'overrides'* ]]
    [[ "$output" == *'.prp-output/reviews/pr-1-round'* ]]
    cmp "$before" "$ignore"
}

@test "X6 tracked v1 .gitignore asks for a by-hand migration and gets no negations" {
    printf '# PRP Framework - artifacts\n.prp-output/\n' > "$ignore"
    commit_ignore
    cp "$ignore" "$before"
    run install_prp
    refused 'v1 PRP rules'
    cmp "$before" "$ignore"
    [ ! -e "$exclude" ] || lacks -xF '!.prp-output/**' "$exclude"
    clean_tracked "$project"
}

@test "X7 linked worktree writes to the common dir exclude and leaves its .gitignore alone" {
    v2; commit_ignore
    wt="$BATS_TEST_TMPDIR/wt"
    git -C "$project" worktree add -q -b wtb "$wt"
    cp "$wt/.gitignore" "$before"
    run install_at "$wt"; continued
    cmp "$before" "$wt/.gitignore"
    grep -qxF '# PRP review scratch (v3)' "$exclude"
    [ ! -e "$wt/.git/info/exclude" ]
    git -C "$wt" check-ignore -q .prp-output/reviews/pr-1-round
    clean_tracked "$wt"
}

@test "X8 missing info/ dir is created together with the exclude" {
    v2; commit_ignore
    rm -rf "$project/.git/info"
    run install_prp; continued
    [ -d "$project/.git/info" ]
    grep -qxF '# PRP review scratch (v3)' "$exclude"
}

@test "X9 symlinked, non-regular or read-only exclude is refused" {
    v2; commit_ignore; cp "$ignore" "$before"
    mkdir -p "$project/.git/info"
    printf 'x\n' > "$BATS_TEST_TMPDIR/ext"; cp "$BATS_TEST_TMPDIR/ext" "$BATS_TEST_TMPDIR/ext.orig"
    rm -f "$exclude"; ln -s "$BATS_TEST_TMPDIR/ext" "$exclude"
    run install_prp; refused 'is a symlink'
    cmp "$BATS_TEST_TMPDIR/ext" "$BATS_TEST_TMPDIR/ext.orig"
    cmp "$before" "$ignore"
    rm "$exclude"; mkdir "$exclude"
    run install_prp; refused 'is not a regular file'
    rmdir "$exclude"
    if [ "$(id -u)" -ne 0 ]; then
        printf 'x\n' > "$exclude"; chmod 444 "$exclude"
        run install_prp; refused 'is not readable and writable'
        cmp "$before" "$ignore"
    fi
}

@test "X10 a partial append to the exclude rolls back and install continues" {
    [[ $(uname -s) == Linux ]] || skip 'requires Linux Bash file-size limit units'
    v2; commit_ignore; cp "$ignore" "$BATS_TEST_TMPDIR/ignore.orig"
    mkdir -p "$project/.git/info"
    printf '# %0997d\n' 0 > "$exclude"
    [ "$(wc -c < "$exclude")" -eq 1000 ]
    cp "$exclude" "$before"
    limited() ( trap '' XFSZ; ulimit -f 1; install_prp )
    run limited; refused 'original bytes preserved'
    cmp "$before" "$exclude"
    cmp "$BATS_TEST_TMPDIR/ignore.orig" "$ignore"
}

@test "X11 untracked, missing and non-git .gitignore keep today's behaviour" {
    v2    # untracked in a git repo
    run install_prp; continued
    grep -qxF '# PRP review scratch (v3)' "$ignore"
    [ ! -e "$exclude" ] || lacks 'PRP' "$exclude"
    rm "$ignore"
    run install_prp; continued
    grep -qxF '.prp/' "$ignore"
    plain="$BATS_TEST_TMPDIR/plain"; mkdir "$plain"
    run install_at "$plain"; continued
    grep -qxF '.prp/' "$plain/.gitignore"
}

@test "X12 an unresolvable exclude fails closed without touching the tracked file" {
    v2; commit_ignore; cp "$ignore" "$before"
    mkdir "$BATS_TEST_TMPDIR/bin"
    real_git=/usr/bin/git
    printf '#!/bin/sh\ncase "$*" in *git-common-dir*) exit 1 ;; esac\nexec %s "$@"\n' "$real_git" > "$BATS_TEST_TMPDIR/bin/git"
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'cannot resolve the repo-local exclude'
    cmp "$before" "$ignore"
    clean_tracked "$project"
}

@test "X13 a re-run still reports an override that appeared after the rules were written" {
    v2; commit_ignore
    run install_prp; continued
    printf '!.prp-output/**\n' >> "$ignore"
    git -C "$project" -c user.name=t -c user.email=t@t commit -qam override
    run install_prp
    refused 'tracked'
    [[ "$output" == *'overrides'* ]]
}

@test "X14 a symlinked .prp is not reported as an override" {
    v2; commit_ignore
    mkdir "$BATS_TEST_TMPDIR/fw"; ln -s "$BATS_TEST_TMPDIR/fw" "$project/.prp"
    run install_prp; continued
    [[ "$output" != *'overrides'* ]]
}

@test "X15 a tracked .gitignore deleted from the work tree is not recreated" {
    v2; commit_ignore
    rm "$ignore"
    run install_prp
    refused 'missing from the work tree'
    [ ! -e "$ignore" ]
}

@test "X16 a git failure while asking whether .gitignore is tracked fails closed" {
    v2; commit_ignore; cp "$ignore" "$before"
    mkdir "$BATS_TEST_TMPDIR/bin"
    real_git=/usr/bin/git
    printf '#!/bin/sh\ncase "$*" in *ls-files*) exit 128 ;; esac\nexec %s "$@"\n' "$real_git" > "$BATS_TEST_TMPDIR/bin/git"
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'cannot resolve the repo-local exclude'
    cmp "$before" "$ignore"
}

@test "X17 a check-ignore that cannot run is reported as cannot verify, not passed" {
    v2; commit_ignore; cp "$ignore" "$before"
    mkdir "$BATS_TEST_TMPDIR/out"; ln -s "$BATS_TEST_TMPDIR/out" "$project/.prp-output"
    run install_prp
    refused 'cannot verify'
    [[ "$output" == *'check-ignore exit 128'* ]]
    cmp "$before" "$ignore"
}

# A subdirectory of a repo whose tracked .gitignore lives in that subdirectory.
sub_repo() {
    sub="$project/sub"; mkdir "$sub"
    printf '# PRP artifacts\n.prp-output/state/\n' > "$sub/.gitignore"
    git -C "$project" add sub/.gitignore
    git -C "$project" -c user.name=t -c user.email=t@t commit -qm sub
    cp -p "$sub/.gitignore" "$before"
}

@test "X18 a subdirectory target in a repo git cannot read fails closed, tracked file untouched" {
    sub_repo
    printf 'garbage\n' > "$project/.git/HEAD"
    run install_at "$sub"
    [ "$status" -eq 1 ]
    [[ "$output" == *'cannot resolve the repo for'*'git rev-parse exit 128'* ]]
    cmp "$before" "$sub/.gitignore"
    lacks -xF '.prp/' "$sub/.gitignore"
    [ ! -e "$exclude" ] || lacks -xF '# PRP review scratch (v3)' "$exclude"
}

@test "X19 a subdirectory target of a tracked-mode repo is refused; tracked file and exclude byte-identical" {
    sub_repo
    cp -p "$exclude" "$BATS_TEST_TMPDIR/exclude-before"
    run install_at "$sub"
    [ "$status" -eq 1 ]
    [[ "$output" == *'only written from the repo root'*'run install from'* ]]
    cmp "$before" "$sub/.gitignore"
    cmp "$BATS_TEST_TMPDIR/exclude-before" "$exclude"
}

@test "X20 a rev-parse that fails while the repo is present fails closed (dubious-ownership style)" {
    sub_repo
    mkdir "$BATS_TEST_TMPDIR/bin"
    real_git=/usr/bin/git
    printf '#!/bin/sh\ncase "$*" in *is-inside-work-tree*) exit 128 ;; esac\nexec %s "$@"\n' "$real_git" > "$BATS_TEST_TMPDIR/bin/git"
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_at "$sub"
    [ "$status" -eq 1 ]
    [[ "$output" == *'cannot resolve the repo for'*'git rev-parse exit 128'* ]]
    cmp "$before" "$sub/.gitignore"
    [ ! -e "$exclude" ] || lacks -xF '# PRP review scratch (v3)' "$exclude"
}

@test "X21 a plain directory with no repo anywhere above it keeps the non-git behaviour" {
    plain="$BATS_TEST_TMPDIR/plain"; mkdir "$plain"
    d=$plain
    while [ "$d" != / ]; do
        if [ -e "$d/.git" ]; then skip "an ancestor of the test tmpdir is a repo"; fi
        d=$(dirname "$d")
    done
    run install_at "$plain"; continued
    grep -qxF '.prp/' "$plain/.gitignore"
}

@test "X22 a symlinked project dir with a failing rev-parse fails closed, nothing written" {
    v2; commit_ignore; cp "$ignore" "$before"
    cp -p "$exclude" "$BATS_TEST_TMPDIR/exclude-before"
    ln -s "$project" "$BATS_TEST_TMPDIR/link"
    mkdir "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\ncase "$*" in *is-inside-work-tree*) exit 128 ;; esac\nexec /usr/bin/git "$@"\n' > "$BATS_TEST_TMPDIR/bin/git"
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_at "$BATS_TEST_TMPDIR/link"
    [ "$status" -eq 1 ]
    [[ "$output" == *'cannot resolve the repo for'*'git rev-parse exit 128'* ]]
    cmp "$before" "$ignore"
    cmp "$BATS_TEST_TMPDIR/exclude-before" "$exclude"
}

@test "X22b a symlinked project dir whose repo git cannot read fails closed (physical walk)" {
    v2; commit_ignore; cp "$ignore" "$before"
    ln -s "$project" "$BATS_TEST_TMPDIR/link"
    printf 'garbage\n' > "$project/.git/HEAD"
    run install_at "$BATS_TEST_TMPDIR/link"
    [ "$status" -eq 1 ]
    [[ "$output" == *'cannot resolve the repo for'* ]]
    cmp "$before" "$ignore"
}

@test "X23 a symlinked project dir in a healthy repo writes the rules to the exclude" {
    v2; commit_ignore; cp "$ignore" "$before"
    ln -s "$project" "$BATS_TEST_TMPDIR/link"
    run install_at "$BATS_TEST_TMPDIR/link"; continued
    cmp "$before" "$ignore"
    grep -qxF '# PRP review scratch (v3)' "$exclude"
    clean_tracked "$project"
}

@test "X24 a linked worktree (.git is a file) writes to the common-dir exclude" {
    v2; commit_ignore
    git -C "$project" worktree add -q "$BATS_TEST_TMPDIR/wt" -b wtb
    [ -f "$BATS_TEST_TMPDIR/wt/.git" ]
    run install_at "$BATS_TEST_TMPDIR/wt"; continued
    grep -qxF '# PRP review scratch (v3)' "$exclude"
    cmp "$ignore" "$BATS_TEST_TMPDIR/wt/.gitignore"
}

@test "X25 a subdirectory named with a newline and a star is refused; no bare star reaches the exclude" {
    v2; commit_ignore
    cp -p "$exclude" "$BATS_TEST_TMPDIR/exclude-before"
    sub="$project/$(printf 'nl\n*z')"; mkdir "$sub"
    printf '# PRP artifacts\n.prp-output/state/\n' > "$sub/.gitignore"
    git -C "$project" add -A
    git -C "$project" -c user.name=t -c user.email=t@t commit -qm odd
    run install_at "$sub"
    [ "$status" -eq 1 ]
    [[ "$output" == *'only written from the repo root'* ]]
    cmp "$BATS_TEST_TMPDIR/exclude-before" "$exclude"
    lacks -xF '*' "$exclude"
}

# A git that fails with a message of its own, for the cases below.
git_stub() { # <case pattern> <stderr text> <exit code>
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\ncase "$*" in %s) echo "%s" >&2; exit %s ;; esac\nexec /usr/bin/git "$@"\n' "$1" "$2" "$3" > "$BATS_TEST_TMPDIR/bin/git"
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
}

@test "X26 (a) a git < 2.31 that echoes --path-format back with exit 0 gives one exclude path, no stray directory" {
    v2; commit_ignore
    mkdir "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/git" <<'STUB'
#!/bin/sh
for a in "$@"; do
    if [ "$a" = --path-format=absolute ]; then
        printf '.git\n--path-format=absolute\n'
        exit 0
    fi
done
exec /usr/bin/git "$@"
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp; continued
    grep -qxF '# PRP review scratch (v3)' "$exclude"
    [ -z "$(find "$project" "$PWD" -maxdepth 2 -name '*path-format*' 2>/dev/null)" ]
}

@test "X27 (b) a relative --git-common-dir resolves against the physical project dir, not the cwd" {
    v2; commit_ignore
    ln -s "$project" "$BATS_TEST_TMPDIR/link"
    mkdir -p "$BATS_TEST_TMPDIR/elsewhere/.git/info"
    cd "$BATS_TEST_TMPDIR/elsewhere"
    run install_at "$BATS_TEST_TMPDIR/link"; continued
    grep -qxF '# PRP review scratch (v3)' "$exclude"
    [ ! -e "$BATS_TEST_TMPDIR/elsewhere/.git/info/exclude" ]
}

@test "X28 (c) a git failing with dubious ownership puts git's own words in the ledger reason" {
    v2; commit_ignore; cp "$ignore" "$before"
    git_stub '*git-common-dir*' "fatal: detected dubious ownership in repository at '/x'" 128
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'detected dubious ownership'
    cmp "$before" "$ignore"
    clean_tracked "$project"
}

@test "X29 a rev-parse that fails while asking inside-work-tree carries git's stderr line 1" {
    v2; commit_ignore
    git_stub '*is-inside-work-tree*' "fatal: not a git repository: broken HEAD" 128
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    [ "$status" -eq 1 ]
    [[ "$output" == *'git rev-parse exit 128: fatal: not a git repository: broken HEAD'* ]]
}

@test "X30 a two-line --git-common-dir answer writes nothing and says why" {
    v2; commit_ignore; cp "$ignore" "$before"
    mkdir "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\ncase "$*" in *git-common-dir*) printf ".git\\nextra\\n"; exit 0 ;; esac\nexec /usr/bin/git "$@"\n' > "$BATS_TEST_TMPDIR/bin/git"
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'did not print exactly one line'
    cmp "$before" "$ignore"
}

# A git that counts the calls matching $1 (one line per call in $BATS_TEST_TMPDIR/calls) and fails
# the first with $STUB_E1 and the second with $STUB_E2 (exit 128); every other call is the real git.
count_stub() { # <case pattern>
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/stub-pattern"
    cat > "$BATS_TEST_TMPDIR/bin/git" <<'STUB'
#!/bin/sh
d=$(dirname "$0")/..
case "$*" in
    $(cat "$d/stub-pattern"))
        echo x >> "$d/calls"
        n=$(wc -l < "$d/calls")
        if [ "$n" -eq 1 ]; then printf '%s\n' "$STUB_E1" >&2; exit 128; fi
        if [ "$n" -eq 2 ] && [ -n "$STUB_E2" ]; then printf '%s\n' "$STUB_E2" >&2; exit 128; fi
        ;;
esac
exec /usr/bin/git "$@"
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    : > "$BATS_TEST_TMPDIR/calls"
}

calls() { wc -l < "$BATS_TEST_TMPDIR/calls" | tr -d ' '; }

@test "X31 a failing --show-toplevel keeps git's exit status and stderr in the ledger" {
    v2; commit_ignore
    mkdir "$project/sub"
    printf '# PRP artifacts\n.prp-output/state/\n' > "$project/sub/.gitignore"
    git -C "$project" add -A
    git -C "$project" -c user.name=t -c user.email=t@t commit -qm sub
    git_stub '*show-toplevel*' 'fatal: toplevel stub' 128
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_at "$project/sub"
    [ "$status" -eq 1 ]
    [[ "$output" == *'only written from the repo root'* ]]
    [[ "$output" == *'--show-toplevel exit 128: fatal: toplevel stub'* ]]
}

@test "X32 when --git-common-dir and --show-prefix both fail, both failures are named" {
    v2; commit_ignore; cp "$ignore" "$before"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/git" <<'STUB'
#!/bin/sh
case "$*" in
    *git-common-dir*) echo "fatal: cd stub" >&2; exit 128 ;;
    *show-prefix*) echo "fatal: pfx stub" >&2; exit 128 ;;
esac
exec /usr/bin/git "$@"
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/git"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'fatal: cd stub'
    [[ "$output" == *'--show-prefix exit 128: fatal: pfx stub'* ]]
    cmp "$before" "$ignore"
}

@test "X33 a git that fails once and would succeed on a re-run is run exactly once, and its failure is reported" {
    v2; commit_ignore
    count_stub '*git-common-dir*'
    STUB_E1='fatal: first' STUB_E2='' PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'fatal: first'
    [ "$(calls)" -eq 1 ]
}

@test "X34 the ledger shows the failing run's stderr, not a re-run's" {
    v2; commit_ignore
    count_stub '*git-common-dir*'
    STUB_E1='fatal: A' STUB_E2='fatal: B' PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'fatal: A'
    [[ "$output" != *'fatal: B'* ]]
    [ "$(calls)" -eq 1 ]
}

@test "X35 an escape sequence in git's stderr is printed literally, in the failure line and the summary" {
    v2; commit_ignore
    count_stub '*git-common-dir*'
    STUB_E1='fatal: \033[31mred' STUB_E2='' PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    refused 'fatal: \033[31mred'
    [[ "$output" != *$'\033[31mred'* ]]
    # both the stderr line and the final summary line carry the text literally
    [ "$(printf '%s\n' "$output" | grep -cF 'fatal: \033[31mred')" -ge 2 ]
}

@test "X36 an unwritable TMPDIR still reports the failure, runs git once, and says stderr was not captured" {
    [ "$(id -u)" -ne 0 ] || skip 'chmod 500 does not block mktemp under uid 0'
    v2; commit_ignore
    count_stub '*git-common-dir*'
    mkdir "$BATS_TEST_TMPDIR/ro"; chmod 500 "$BATS_TEST_TMPDIR/ro"
    TMPDIR="$BATS_TEST_TMPDIR/ro" STUB_E1='fatal: hidden' STUB_E2='' PATH="$BATS_TEST_TMPDIR/bin:$PATH" run install_prp
    chmod 700 "$BATS_TEST_TMPDIR/ro"
    refused 'git stderr not captured: mktemp failed'
    [ "$(calls)" -eq 1 ]
}

@test "X37 the success line prints the exclude path literally when it holds a backslash sequence" {
    project="$BATS_TEST_TMPDIR"'/a\tb'
    mkdir "$project"
    git -C "$project" init -q
    ignore="$project/.gitignore"; exclude="$project/.git/info/exclude"
    v2; commit_ignore
    run install_prp; continued
    [[ "$output" == *'Added PRP rules to '*'/a\tb/.git/info/exclude (tracked .gitignore unchanged)'* ]]
    [[ "$output" != *$'a\tb'* ]]
}
