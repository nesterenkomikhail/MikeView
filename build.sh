#!/bin/sh
# Cross-build for Windows x64 on Linux with GNU ld (i386pep).
# Usage: sh build.sh
# To reproduce the release, use the toolchain and SOURCE_DATE_EPOCH in README.md.
set -eu
cd "$(dirname "$0")"
export LC_ALL=C
export PYTHONUTF8=1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp MikeView.c "$work/"
(
cd "$work"
compile_app(){
 gcc -Os -Wall -fshort-wchar -mabi=ms -mno-red-zone -fno-stack-protector -ffreestanding -fno-builtin -fno-ident -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-pic -fno-pie -fno-strict-aliasing -Wa,-mrelax-relocations=no \
     -fpie -fno-jump-tables -fno-merge-constants -maccumulate-outgoing-args -fstack-usage -mno-stack-arg-probe \
     -fno-math-errno -Wextra -Wno-unused-parameter -std=c11 -DMV_ICON_RVA="$1" -c MikeView.c -o MikeView.o
}
link_app(){
 ld -mi386pep --entry start --subsystem windows:6.02 --major-os-version 6 --minor-os-version 2 --stack 8388608,65536 --high-entropy-va --dynamicbase --nxcompat --enable-reloc-section -s -o "$1" MikeView.o MikeView.def
}
compile_app 0
python3 - <<'PY'
import re,subprocess
calls=re.findall(r'^API\((\w+),[^,]+,(\w+),',open('MikeView.c').read(),re.M)
imports={s.split()[-1] for s in subprocess.check_output(['nm','-u','MikeView.o'],text=True).splitlines() if s.strip()}
assert imports<=set(f for _,f in calls),imports-set(f for _,f in calls)
with open('MikeView.def','w') as f:
 print('IMPORTS',file=f)
 for lib,call in calls:
  if call in imports:print(lib+'.'+call,file=f)
PY
# The embedded Windows icon directory needs the final address of the resource section.
link_app provisional.exe
resource_rva(){ objdump -p "$1" | awk '/^Entry 2 /{print "0x"$3}'; }
rva=$(resource_rva provisional.exe)
test -n "$rva"
compile_app "$rva"
link_app MikeView-0.5.exe
test "$rva" = "$(resource_rva MikeView-0.5.exe)"
)
cp "$work/MikeView-0.5.exe" MikeView-0.5.exe
sha256sum MikeView-0.5.exe
