#!/bin/bash
# Developer checks only. No installation, downloads, project generation or CI.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/KokoroVoice-check.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
for file in scripts/*.sh Validation/*.sh; do /bin/bash -n "$file"; done
python3 Validation/CheckSources.py
python3 Validation/timing.py --test
python3 Validation/InstallerTests.py
cc -pthread -O2 -Wall -Wextra -Werror -pedantic -std=c11 \
    -DKV_TEST_STALL -DKV_STALL_NS=200000000 -IRenderCore/include \
    RenderCore/KVRenderCore.c Validation/RenderTests.c -o "$tmp/render"
"$tmp/render"

if [ "$(uname -s)" = Darwin ]; then
    # Use the installed command line tools. MLX is deliberately absent here.
    sdk=$(xcrun --sdk macosx --show-sdk-path)
    swift=(xcrun swiftc -sdk "$sdk" -target arm64-apple-macos15.0 -swift-version 5)
    engine=LocalPackages/kokoro-ios/Sources/KokoroSwift/TTSEngine
    for file in "$engine/KokoroTTS.swift" Tests/*/*.swift; do
        xcrun swiftc -frontend -parse "$file"
    done
    "${swift[@]}" -O -parse-as-library "$engine/DurationAlignment.swift" \
        Validation/AlignmentTests.swift -o "$tmp/alignment"
    "$tmp/alignment"
    "${swift[@]}" -parse-as-library KokoroVoiceExtension/{ReadingPlan,SSMLParser}.swift \
        Validation/ReadingTests.swift -o "$tmp/reading"
    "$tmp/reading"
    "${swift[@]}" -emit-module -parse-as-library -module-name KokoroVoiceShared \
        -emit-module-path "$tmp/KokoroVoiceShared.swiftmodule" Shared/*.swift
    "${swift[@]}" -I "$tmp" -typecheck -parse-as-library -module-name KokoroVoiceExtension \
        -import-objc-header RenderCore/include/KVRenderCore.h KokoroVoiceExtension/*.swift
    "${swift[@]}" -I "$tmp" -typecheck -parse-as-library -D KV_PREFLIGHT -module-name KokoroVoice KokoroVoice/*.swift
    echo 'Mac SDK checks passed without MLX. Full app build and native speech remain unverified.'
else
    echo 'Portable checks passed. Mac SDK and Swift checks require Apple Silicon macOS.'
fi
