#!/bin/zsh
set -eu
root="$1/Contents"
stage="$2"
here="$(cd "$(dirname "$0")" && pwd)"
cd "$stage"
awk -v full="${YAO_BUNDLE_MODEL:-0}" 'full==1 || $2=="c-api.h" || $2~/^runtime\//' "$here/SHA256SUMS" | shasum -a 256 -c -
mkdir -p "$root/"{Resources,Helpers}
if [[ "${YAO_BUNDLE_MODEL:-0}" == 1 ]]; then
cp -c model.int8.onnx "$root/Resources/SenseVoiceSmall.int8.onnx" || cp model.int8.onnx "$root/Resources/SenseVoiceSmall.int8.onnx"
cp tokens.txt "$root/Resources/SenseVoiceSmall.tokens.txt"
fi
cp "$here/"*.txt "$root/Resources/"
cp runtime/lib/{libonnxruntime,libsherpa-onnx-c-api}.dylib "$root/Helpers/"
xcrun clang -arch arm64 -mmacosx-version-min=26.0 -std=c11 -O2 -Wall -Wextra -Werror -I. "$here/recognize.c" -Lruntime/lib -lsherpa-onnx-c-api -Wl,-rpath,@executable_path -o "$root/Helpers/sensevoice"
for worker in libonnxruntime.dylib libsherpa-onnx-c-api.dylib sensevoice; do
    codesign --force --timestamp=none --sign "${LOCAL_SIGN_ID:--}" "$root/Helpers/$worker"
done
