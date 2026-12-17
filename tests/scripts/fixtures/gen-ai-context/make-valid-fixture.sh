#!/usr/bin/env bash
# make-valid-fixture.sh DEST TEMPLATES_DIR
# Builds a deterministic VALID-input repo in DEST (its basename must be
# "fixture-repo": PROJECT_NAME appears in the output) for the I-SAME goldens of
# gen-ai-context.sh (#367). The goldens in this directory were generated from the
# UNEDITED origin/main script (77b0ea5) in a repo built by this file.
#
# Tool versions the goldens were generated with (RT12): GNU grep 3.11, GNU coreutils,
# bash 5.x, jq 1.7. G-GOLDEN skips when grep is not GNU. Nothing is normalised.
set -euo pipefail
dest=$1
tmpl=$2
mkdir -p "$dest"
cd "$dest"
git init -q .
mkdir -p .prp
cp -r "$tmpl" .prp/templates

# FastAPI routes (one with a TAB in the line) + a CRLF source file
mkdir -p api
printf '%s\n' 'from fastapi import FastAPI' '@app.get("/a")' $'@app.post("/b\tx")' > api/main.py
printf '%s\r\n' '@router.get("/crlf")' > api/crlf.py
# Express routes
mkdir -p web
printf '%s\n' 'app.get("/e1", h);' 'router.post("/e2", h);' > web/server.js
# bin/tool (executable)
mkdir -p bin
printf '#!/bin/sh\necho hi\n' > bin/tool
chmod +x bin/tool
# package.json
cat > package.json <<'EOF'
{
  "name": "fx",
  "main": "dist/index.js",
  "engines": {"node": ">=18"},
  "scripts": {"start": "node dist/index.js", "build": "tsc", "test": "jest"},
  "dependencies": {"react": "1", "express": "4"}
}
EOF
# Go
printf 'module fx\n\ngo 1.22\n' > go.mod
mkdir -p cmd/srv
printf 'package main\nfunc main() {}\n' > cmd/srv/main.go
# Rust
mkdir -p src/bin
printf 'fn main() {}\n' > src/main.rs
printf 'fn main() {}\n' > src/bin/x.rs
# Python pyproject + package
printf '[project]\nname = "fx"\n\n[project.scripts]\nfoo = "a:b"\n' > pyproject.toml
mkdir -p pkg
: > pkg/__main__.py
# Java
mkdir -p src/main/java/App
printf 'class Main {}\n' > src/main/java/App/Main.java
# plain top-level dirs
mkdir -p lib docs
printf 'export const x = 1;\n' > lib/a.ts
printf '# docs\n' > docs/readme.md
