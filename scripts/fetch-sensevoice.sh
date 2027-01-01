#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
here="${0:A:h:h}"
stage="${1:-$here/.build/sensevoice}"
mkdir -p "$stage"
cd "$stage"
stage="$PWD"
checks="$here/Extras/SenseVoice/SHA256SUMS"
verify_files() {
    awk -v full="${YAO_BUNDLE_MODEL:-0}" 'full==1 || $2=="c-api.h" || $2~/^runtime\//' "$checks" | shasum -a 256 -c -
}
if verify_files >/dev/null 2>&1; then exit 0; fi
base='https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/2365baeacb507f821a0c8120fcee3d484dba7a07'
archive=sherpa-onnx-v2.0.4-osx-arm64-shared-no-tts-lib.tar.bz2
download() {
    local url="$1" file="$2" digest="$3"
    if [[ -f "$file" ]] && printf '%s  %s\n' "$digest" "$file" | shasum -a 256 -c - >/dev/null 2>&1; then return; fi
    print "Fetching $file"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 --max-time 900 "$url" -o "$file.part"
    printf '%s  %s\n' "$digest" "$file.part" | shasum -a 256 -c -
    mv "$file.part" "$file"
}
download "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v2.0.4/sherpa-onnx/c-api/c-api.h" c-api.h "$(awk '$2=="c-api.h"{print $1}' "$checks")"
download "https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4/$archive" "$archive" '2862e2cbd00c5a94e1a939b48f56b9d15f3a7361535e63deb92937d1928539b5'
mkdir -p runtime/lib
tar -xjf "$archive" -C runtime --strip-components 1
if [[ "${YAO_BUNDLE_MODEL:-0}" == 1 ]]; then
for file in tokens.txt model.int8.onnx; do
    download "$base/$file" "$file" "$(awk -v item="$file" '$2==item{print $1}' "$checks")"
done
fi
verify_files
