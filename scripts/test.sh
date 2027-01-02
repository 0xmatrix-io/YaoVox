#!/bin/zsh
set -euo pipefail
cd "$0:A:h:h"
mkdir -p .build
out="$(mktemp -d "$PWD/.build/tests.XXXXXX")"
trap 'if ! lsof -nP +D "$out" >/dev/null 2>&1; then rm -rf -- "$out"; fi' EXIT
sources=(Sources/*.swift)
sources=("${(@)sources:#Sources/Main.swift}")
diveFlags=()
if [[ -n "${YAO_DIVE_STAGE:-}" ]]; then
    diveFlags=(-I "$YAO_DIVE_STAGE/link" "$YAO_DIVE_STAGE/link/libDiveSkyCore.a")
fi
if [[ -n "${YAO_MACWORK_STAGE:-}" ]]; then
    diveFlags+=(-I "$YAO_MACWORK_STAGE/link" "$YAO_MACWORK_STAGE/link/libMacWorkAX.a")
fi
suites=(Checks BudgetCheck)
if [[ "${YAO_TEST_NATIVE_NAVIGATION:-0}" == 1 ]]; then
    [[ -n "${YAO_MACWORK_STAGE:-}" ]] || { print -u2 "Native navigation checks need YAO_MACWORK_STAGE"; exit 2; }
    suites+=(NativeNavigationCheck DraftRevisionCheck)
fi
if [[ "${YAO_TEST_MODEL:-0}" == 1 ]]; then suites+=(CommandServiceCheck); fi
for suite in "${suites[@]}"; do
    swiftc -swift-version 6 -target arm64-apple-macosx26.0 -parse-as-library -whole-module-optimization "$sources[@]" "Tests/$suite.swift" "${diveFlags[@]}" -o "$out/$suite"
    "$out/$suite" "$out"
done
