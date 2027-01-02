#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
root="${0:A:h:h}"
[[ -n "${1:-}" && -d "$1" ]] || { print -u2 'Supply a dedicated build directory'; exit 2; }
cd "${1:A}"
pin=3e381e7a7fd7a8916f7428e0697129f7f579588d
if [[ ! -d upstream/.git ]]; then git init -q upstream; fi
if ! git -C upstream cat-file -e "$pin^{commit}" 2>/dev/null; then
    git -C upstream fetch -q --depth=1 https://github.com/gklab/MacWork.git "$pin"
fi
mkdir -p src link
git -C upstream show "$pin:LICENSE" | cmp "$root/Extras/MacWork/LICENSE.txt" -
src=helper/Sources/macwork-helper
# Build the upstream AX implementation, click primitive and RPC data types.
# Do not start the server, event hooks, cloud decider or Python runtime.
git -C upstream show "$pin:$src/AX.swift" > src/AX.swift
git -C upstream show "$pin:$src/RPC.swift" | sed '/^final class Dispatcher/,$d' > src/Types.swift
{
    print 'import AppKit'
    git -C upstream show "$pin:$src/System.swift" | sed -n '/^final class InputTracker {/,/^let input = InputTracker()/p; /^func inputClick(/,/^}/p'
} > src/Click.swift
swiftc -swift-version 5 -target arm64-apple-macosx26.0 -O -parse-as-library -module-name MacWorkAX \
    -emit-library -static -emit-module -emit-module-path link/MacWorkAX.swiftmodule \
    src/AX.swift src/Types.swift src/Click.swift "$root/Extras/MacWork/Bridge.swift" -o link/libMacWorkAX.a
print "$pin" > link/revision
