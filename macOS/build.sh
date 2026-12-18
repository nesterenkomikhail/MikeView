#!/bin/bash
# Build a universal macOS 12+ app and a read-only disk image with Apple's command line tools.
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/out"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/MikeView.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp MikeView.icns "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
xcrun clang -O2 -std=gnu11 -Wall -Wextra -Werror Core.c Tests.c -o "$work/tests"
"$work/tests"
xcrun clang -O2 -Wall -std=gnu11 -fobjc-arc -fblocks -mmacosx-version-min=12.0 \
    -arch arm64 -arch x86_64 MikeView.m Core.c -framework Cocoa -framework QuartzCore \
    -o "$app/Contents/MacOS/MikeView"
xcrun lipo -archs "$app/Contents/MacOS/MikeView"
xcrun lipo "$app/Contents/MacOS/MikeView" -verify_arch arm64 x86_64
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "${1:-}" == '--test' ]]; then
    export MIKEVIEW_FIXTURE="$work/sample" MIKEVIEW_PREVIEW="$out/smoke.png"
    mkdir -p "$MIKEVIEW_FIXTURE"
    python3 - <<'PY'
from pathlib import Path
import os, random
base=Path(os.environ['MIKEVIEW_FIXTURE'])
random.seed(71)
for name, suffix, size, count in [
    ('Movies','mov',13500,55),('Pictures','heic',4900,80),('Applications','app',8500,34),
    ('Archive','zip',8300,11),('Music','m4a',730,155),('Documents','pdf',460,92),
    ('Library','dylib',240,195),('Developer','swift',150,86),('System','log',500,70)]:
    folder=base/name
    folder.mkdir()
    for i in range(count):
        file=folder/f'Пример, file {i}.{suffix}'
        if suffix=='app':
            file.mkdir()
            file=file/'Contents'
        with file.open('wb') as f:
            f.truncate(1+int(1024*size*random.random()**3))
(base/'skip').symlink_to(base)
PY
    "$app/Contents/MacOS/MikeView" --smoke-test
fi
mkdir "$work/volume"
mv "$app" "$work/volume/"
ln -s /Applications "$work/volume/Applications"
dmg="$out/MikeView-1.1-macOS.dmg"
hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname MikeView -srcfolder "$work/volume" "$dmg"
hdiutil verify "$dmg"
mkdir "$work/attached"
hdiutil attach "$dmg" -mountpoint "$work/attached" -readonly -nobrowse -noautoopen
codesign --verify --strict --verbose=2 "$work/attached/MikeView.app"
hdiutil detach "$work/attached"
shasum -a 256 "$dmg"
