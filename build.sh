#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "${0:A:h}"
dest="${1:-$PWD/dist/YaoVox.app}"
stage="${SENSE_STAGE:-$PWD/.build/sensevoice}"
signer="${LOCAL_SIGN_ID:--}"
bundle="${YAO_BUNDLE_ID:-io.github.0xmatrix-io.YaoVox}"
root="$dest/Contents"
if [[ "$(uname -m)" != arm64 ]]; then
    print -u2 "YaoVox requires Apple silicon. Run in a native arm64 shell."
    exit 1
fi
if [[ -e "$dest" && ! -f "$root/MacOS/YaoVox" ]]; then
    print -u2 "Choose a new output directory for YaoVox."
    exit 1
fi
if [[ -e "$root/Helpers/openskydive" || -e "$root/Resources/OpenSkydive-MIT.txt" ]]; then
    print -u2 "This output contains a retired helper. Choose a fresh build directory."
    exit 1
fi
if [[ -z "${SENSE_STAGE:-}" ]]; then
    ./scripts/fetch-sensevoice.sh "$stage"
fi
mkdir -p "$root/"{MacOS,Resources} .build/YaoVox.iconset
cp Info.plist "$root/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle" "$root/Info.plist"
swift scripts/Icon.swift Assets/YaoVox.png .build/YaoVox.iconset
iconutil -c icns .build/YaoVox.iconset -o "$root/Resources/YaoVox.icns"
LOCAL_SIGN_ID="$signer" ./Extras/SenseVoice/install.sh "${dest:A}" "${stage:A}"
diveFlags=()
if [[ -n "${YAO_DIVE_STAGE:-}" ]]; then
    cmp Extras/DiveSky/LICENSE.txt "$YAO_DIVE_STAGE/router/LICENSE"
    cp Extras/DiveSky/LICENSE.txt "$root/Resources/DiveSky-MIT.txt"
    diveFlags=(-I "$YAO_DIVE_STAGE/link" "$YAO_DIVE_STAGE/link/libDiveSkyCore.a")
fi
if [[ -z "${YAO_MACWORK_STAGE:-}" && "${YAO_MACWORK:-1}" != 0 ]]; then
    YAO_MACWORK_STAGE="$PWD/.build/macwork-stage"
    mkdir -p "$YAO_MACWORK_STAGE"
    ./scripts/build-macwork.sh "$YAO_MACWORK_STAGE"
fi
if [[ -n "${YAO_MACWORK_STAGE:-}" ]]; then
    git -C "$YAO_MACWORK_STAGE/upstream" show "$(cat "$YAO_MACWORK_STAGE/link/revision"):LICENSE" | cmp Extras/MacWork/LICENSE.txt -
    cp Extras/MacWork/LICENSE.txt "$root/Resources/MacWork-Apache-2.0.txt"
    cp Extras/MacWork/ACKNOWLEDGEMENTS.txt "$root/Resources/Navigation-Acknowledgements.txt"
    diveFlags+=(-I "$YAO_MACWORK_STAGE/link" "$YAO_MACWORK_STAGE/link/libMacWorkAX.a")
fi
swiftc -swift-version 6 -target arm64-apple-macosx26.0 -parse-as-library -whole-module-optimization Sources/*.swift "${diveFlags[@]}" -o "$root/MacOS/YaoVox"
codesign --force --timestamp=none --sign "$signer" --identifier "$bundle" "$dest"
codesign --verify --deep --strict "$dest"
print "Built $dest"
