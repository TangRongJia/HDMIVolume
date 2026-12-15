#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build="$(mktemp -d "$TMPDIR/HDMI-build.XXXXXXXX")"
trap 'rm -rf -- "$build"' EXIT
flags=(-O2 -fobjc-arc -mmacosx-version-min=14.2 -Wall -Wextra -Wno-unused-parameter -framework Cocoa -framework CoreAudio)
clang "$flags[@]" Audio.m Tests.m -o "$build/tests"
"$build/tests"
clang "$flags[@]" Icon.m -o "$build/icon"
app="$build/HDMI 音量.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
(
    cd "$app/Contents/Resources"
    "$build/icon"
)
clang "$flags[@]" Audio.m Menu.m -o "$app/Contents/MacOS/HDMIVolume"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
mkdir -p build
ditto "$app" "build/HDMI 音量.app"
codesign --verify --strict --deep "build/HDMI 音量.app"
du -sh "build/HDMI 音量.app"
