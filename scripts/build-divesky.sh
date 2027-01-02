#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
root="${0:A:h:h}"
[[ -n "${1:-}" && -d "$1" ]] || { print -u2 "Supply a dedicated build directory"; exit 2; }
stage="${1:A}"
pin=b47f58d1803210494dab5cf9ad069bfbcd09bb76
cd "$stage"
if [[ ! -d upstream/.git ]]; then git init -q upstream; fi
if ! git -C upstream cat-file -e "$pin^{commit}" 2>/dev/null; then
    git -C upstream fetch -q --depth=1 https://github.com/pvasylets/DiveSky.git "$pin"
fi
mkdir -p router
git -C upstream archive "$pin" LICENSE Sources/DiveSkyCore Sources/DiveSky | tar -x -C router
cmp router/LICENSE "$root/Extras/DiveSky/LICENSE.txt"
cd router
mkdir -p Sources/DiveSkyVision
for unit in AXGeometry AppLauncher BrowserScroll Desktop EditorBinding EditorPolicy InputGuard LocalPlanner ModelActivity NavigationShortcut OllamaPlanner PlanRunner RemotePlanner ShortcutEvent SurfaceResolver WindowReader; do
    cp "Sources/DiveSky/$unit.swift" Sources/DiveSkyVision/
done
cp "$root/Extras/DiveSky/VisionBridge.swift" Sources/DiveSkyVision/
# Keep the upstream window reader, observation, planner and review loop.
# Bind the Ollama client to our child process and check consent before each observation.
python3 - <<'PY'
from pathlib import Path
def replace(unit, src, dst):
    path = Path('Sources/DiveSkyVision') / (unit+'.swift')
    data = path.read_text()
    assert data.count(src) == 1, unit
    path.write_text(data.replace(src, dst))
replace('OllamaPlanner', 'http://127.0.0.1:11434/api/chat', r'http://127.0.0.1:\(YaoDive.port)/api/chat')
replace('PlanRunner', 'while progress.canContinue {', 'while progress.canContinue {\n            try settings.validate()')
replace('PlanRunner', 'let step = try await settings.planner.next(', 'try settings.validate()\n            let step = try await settings.planner.next(')
replace('WindowReader', 'private struct TextBlock', 'struct TextBlock')
replace('WindowReader', 'private static func recognize', 'static func recognize')
replace('WindowReader', 'request.recognitionLevel = .accurate', 'request.recognitionLevel = .accurate\n        request.recognitionLanguages = [.init(identifier:"zh-Hans"), .init(identifier:"en-US")]')
PY
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name:"YaoVoxNavigation",platforms:[.macOS(.v26)],
    products:[.library(name:"DiveSkyCore",type:.static,targets:["DiveSkyCore","DiveSkyVision"])],
    targets:[.target(name:"DiveSkyCore",resources:[.embedInCode("Language")]),
             .target(name:"DiveSkyVision",dependencies:["DiveSkyCore"])])
SWIFT
swift build -c release --product DiveSkyCore
out="$(swift build -c release --show-bin-path)"
moduleDir="$out"
if [[ -d "$out/Modules" ]]; then moduleDir="$out/Modules"; fi
test -e "$moduleDir/DiveSkyCore.swiftmodule"
test -f "$out/libDiveSkyCore.a"
mkdir -p "$stage/link"
cp -R "$moduleDir/DiveSkyCore.swiftmodule" "$stage/link/"
cp -R "$moduleDir/DiveSkyVision.swiftmodule" "$stage/link/"
cp "$out/libDiveSkyCore.a" "$stage/link/"
print "$pin" > "$stage/link/revision"
