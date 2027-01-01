#!/bin/zsh
set -euo pipefail
cd "$0:A:h:h"
mkdir -p .build
out="$(mktemp -d "$PWD/.build/tests.XXXXXX")"
trap 'if ! lsof -nP +D "$out" >/dev/null 2>&1; then rm -rf -- "$out"; fi' EXIT
sources=(Sources/*.swift)
sources=("${(@)sources:#Sources/Main.swift}")
for suite in Checks BudgetCheck; do
    swiftc -swift-version 6 -target arm64-apple-macosx26.0 -parse-as-library -whole-module-optimization "$sources[@]" "Tests/$suite.swift" -o "$out/$suite"
    "$out/$suite" "$out"
done
