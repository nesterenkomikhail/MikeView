#!/bin/bash
# Build the universal SwiftUI app with Apple's command line tools.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
out="$PWD/out"
mkdir -p "$out"
export MACOSX_DEPLOYMENT_TARGET=12.0
xcrun swiftc -version
core=(Disk.swift Changes.swift Map.swift)
ui=(Browser.swift MikeView.swift MapView.swift Reports.swift Preview.swift)
flags=(-swift-version 5 -O -whole-module-optimization)
xcrun swiftc -swift-version 5 -O -g -whole-module-optimization "${core[@]}" Checks.swift -o "$work/check"
"$work/check" | tee "$out/checks.txt"
app="$work/MikeView.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp MikeView.icns "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
for cpu in arm64 x86_64; do
    xcrun swiftc "${flags[@]}" -target "$cpu-apple-macosx12.0" -module-name MikeViewMac \
        "${core[@]}" "${ui[@]}" -o "$work/MikeView-$cpu"
done
exe="$app/Contents/MacOS/MikeView"
xcrun lipo -create "$work/MikeView-arm64" "$work/MikeView-x86_64" -output "$exe"
xcrun lipo "$exe" -verify_arch arm64 x86_64
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "${1:-}" == '--test' ]]; then
    export MIKEVIEW_FIXTURE="$work/sample" MIKEVIEW_PREVIEW="$out/smoke.png"
    python3 - <<'PY'
from pathlib import Path
import random, os, subprocess, time
base = Path(os.environ["MIKEVIEW_FIXTURE"])
random.seed(3)
for folder,ext,n,weight in [('Films','mov',12,870), ('Pictures','jpg',50,160),
                          ('Music','m4a',25,150), ('Documents','pdf',32,50),
                          ('Applications','app',15,360), ('Backups','dmg',8,300),
                          ('Code','swift',80,12), ('System','log',8,30)]:
    group=base/folder
    group.mkdir(parents=True)
    for i in range(n):
        file=group/f"Проверка {i}.{ext}"
        if ext == 'app':
            file.mkdir()
            file=file/'Contents'
        file.write_bytes(b'X' * (100+int(1024*weight*random.random()**3)))
(base/'Shortcut').symlink_to(base)
clear = Path(os.environ['MIKEVIEW_PREVIEW'])
clear.unlink(missing_ok=True)
exe = next(base.parent.glob('*.app/Contents/MacOS/MikeView'))
victim=base/'Films'/'Remove during preview.mov'
victim.write_bytes(b'V' * 460000)
with subprocess.Popen([str(exe),'--smoke-test']) as app:
    try:
        until = time.monotonic()+35
        while not clear.exists() and app.poll() is None and time.monotonic()<until:
            time.sleep(0.1)
        if app.poll() is not None:
            raise RuntimeError(f"Preview stopped before removal. Exit code {app.returncode}")
        assert clear.stat().st_size>5000
        victim.unlink()
        code = app.wait(timeout=20)
        if code:
            raise RuntimeError(f"Map check after removal failed. Exit code {code}")
    finally:
        if app.poll() is None:
            app.kill()
PY
fi
mkdir "$work/volume"
mv "$app" "$work/volume/"
ln -s /Applications "$work/volume/Applications"
dmg="$out/MikeView-2.0-beta.1-macOS.dmg"
hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname MikeView -srcfolder "$work/volume" "$dmg"
hdiutil verify "$dmg"
mkdir "$work/attached"
hdiutil attach "$dmg" -mountpoint "$work/attached" -readonly -nobrowse -noautoopen
codesign --verify --strict --verbose=2 "$work/attached/MikeView.app"
hdiutil detach "$work/attached"
(cd "$out" && shasum -a 256 "$(basename "$dmg")" | tee SHA256SUMS.txt)
