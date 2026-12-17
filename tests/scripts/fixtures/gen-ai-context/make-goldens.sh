#!/usr/bin/env bash
# make-goldens.sh SCRIPT OUTDIR TEMPLATES_DIR WORKDIR
# Regenerates the I-SAME goldens (#367) by running SCRIPT (the UNEDITED origin/main
# gen-ai-context.sh) on the fixture built by make-valid-fixture.sh. WORKDIR must be
# an empty dir; the repo is built at WORKDIR/fixture-repo.
set -euo pipefail
script=$1 out=$2 tmpl=$3 work=$4
here=$(cd "$(dirname "$0")" && pwd)
export LC_ALL=C
bash "$here/make-valid-fixture.sh" "$work/fixture-repo" "$tmpl"
cd "$work/fixture-repo"
bash "$script" --init > "$out/golden-init.stdout" 2> "$out/golden-init.stderr"
cp PROJECT.md "$out/golden-init.PROJECT.md"
bash "$script" --update > "$out/golden-update.stdout" 2> "$out/golden-update.stderr"
cp PROJECT.md "$out/golden-update.PROJECT.md"
rc=0
bash "$script" --check > "$out/golden-check.stdout" 2> "$out/golden-check.stderr" || rc=$?
echo "$rc" > "$out/golden-check.rc"
q=0
bash "$script" --check --quiet > "$out/golden-check-quiet.stdout" 2> "$out/golden-check-quiet.stderr" || q=$?
echo "$q" > "$out/golden-check-quiet.rc"
