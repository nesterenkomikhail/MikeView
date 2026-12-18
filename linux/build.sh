#!/usr/bin/env bash
# Build the installed and portable versions from the same files.
set -euo pipefail
cd "$(dirname "$0")"
version=1.0
arch=$(dpkg --print-architecture)
case "$arch" in amd64|arm64) ;; *) echo "Untested CPU: $arch" >&2; exit 1 ;; esac
export PYTHONDONTWRITEBYTECODE=1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
out="$PWD/out"
stage="$work/package"
bundle="$work/MikeView"
app="$stage/usr/lib/mikeview"
mkdir -p "$app" "$stage/usr/bin" "$stage/DEBIAN" "$bundle" "$out"
cc -std=gnu11 -O2 -Wall -Wextra -Werror ../macOS/Core.c ../macOS/Tests.c -lm -o "$work/check"
"$work/check"
cc -std=gnu11 -O2 -Wall -Wextra -Werror -fPIC -shared -fstack-protector-strong \
  -D_FORTIFY_SOURCE=2 -Wl,-z,relro,-z,now -I../macOS engine.c ../macOS/Core.c -lm -o "$app/libmikeview.so"
strip --strip-unneeded "$app/libmikeview.so"
install -m644 engine.py mikeview.py mikeview.png "$app/"
install -Dm644 mikeview.desktop "$stage/usr/share/applications/mikeview.desktop"
install -Dm644 mikeview.png "$stage/usr/share/icons/hicolor/256x256/apps/mikeview.png"
install -Dm644 ../LICENSE.txt "$stage/usr/share/doc/mikeview/copyright"
printf '%s\n' '#!/bin/sh' 'exec /usr/bin/python3 -EsB /usr/lib/mikeview/mikeview.py "$@"' > "$stage/usr/bin/mikeview"
chmod 755 "$stage/usr/bin/mikeview"
cp -a "$app" "$bundle/lib"
cp ../LICENSE.txt "$bundle/"
printf '%s\n' '#!/bin/sh' 'exec /usr/bin/python3 -EsB "$(dirname "$(readlink -f "$0")")/lib/mikeview.py" "$@"' > "$bundle/mikeview"
chmod 755 "$bundle/mikeview"
cat > "$bundle/README.txt" <<'TXT'
MikeView 1.0 for Linux
Run ./mikeview or ./mikeview /path/to/folder from a graphical desktop session.
Ubuntu dependencies: sudo apt install python3 python3-gi python3-cairo gir1.2-gtk-3.0
MikeView does not need administrator privileges. Click a file on the map to
select it in a file manager with org.freedesktop.FileManager1 support.
https://github.com/nesterenkomikhail/MikeView
TXT
"$bundle/mikeview" --version
if command -v desktop-file-validate >/dev/null; then desktop-file-validate mikeview.desktop; fi
if [[ ${1:-} == '--test' ]]; then
    cp test.py "$work/test.py"
    PYTHONPATH="$app" DBUS_SESSION_BUS_ADDRESS="unix:path=$work/test-no-manager" xvfb-run -a /usr/bin/python3 "$work/test.py"
fi
cat > "$stage/DEBIAN/control" <<CONTROL
Package: mikeview
Version: $version
Section: utils
Priority: optional
Architecture: $arch
Maintainer: Mikhail Nesterenko <357514001+nesterenkomikhail@users.noreply.github.com>
Installed-Size: $(du -sk "$stage/usr" | cut -f1)
Depends: libc6 (>= 2.35), python3 (>= 3.10), python3-gi, python3-cairo, gir1.2-gtk-3.0
Homepage: https://github.com/nesterenkomikhail/MikeView
Description: Graphical disk space analyzer
 Explore a drive or folder as a treemap, inspect file sizes and reveal
 files in a compatible desktop file manager. Includes English and Russian.
CONTROL
base="$out/MikeView-$version-linux-$arch"
dpkg-deb --root-owner-group -Zxz --build "$stage" "$base.deb"
tar --owner=0 --group=0 -C "$work" -czf "$base.tar.gz" MikeView
dpkg-deb --info "$base.deb"
sha256sum "$base.deb" "$base.tar.gz"
