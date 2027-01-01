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
if [[ -z "${SENSE_STAGE:-}" ]]; then
    ./scripts/fetch-sensevoice.sh "$stage"
fi
mkdir -p "$root/"{MacOS,Resources} .build/YaoVox.iconset
cp Info.plist "$root/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle" "$root/Info.plist"
swift scripts/Icon.swift Assets/YaoVox.png .build/YaoVox.iconset
iconutil -c icns .build/YaoVox.iconset -o "$root/Resources/YaoVox.icns"
LOCAL_SIGN_ID="$signer" ./Extras/SenseVoice/install.sh "${dest:A}" "${stage:A}"
if [[ -n "${YAO_SKY_STAGE:-}" ]]; then
    cmp Extras/OpenSkydive/LICENSE.txt "$YAO_SKY_STAGE/scoped/LICENSE"
    cp "$YAO_SKY_STAGE/openskydive" "$root/Helpers/openskydive"
    cp Extras/OpenSkydive/LICENSE.txt "$root/Resources/OpenSkydive-MIT.txt"
    codesign --force --timestamp=none --sign "$signer" "$root/Helpers/openskydive"
elif [[ -f "$root/Helpers/openskydive" ]]; then
    print -u2 "Choose a new output or supply YAO_SKY_STAGE to include OpenSkydive."
    exit 1
fi
swiftc -swift-version 6 -target arm64-apple-macosx26.0 -parse-as-library -whole-module-optimization Sources/*.swift -o "$root/MacOS/YaoVox"
codesign --force --timestamp=none --sign "$signer" --identifier "$bundle" "$dest"
codesign --verify --deep --strict "$dest"
print "Built $dest"
