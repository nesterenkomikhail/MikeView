#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p out
export MACOSX_DEPLOYMENT_TARGET=12.0
xcrun swiftc -version
xcrun swiftc -O -whole-module-optimization Disk.swift Checks.swift -o "$work/check"
"$work/check" | tee out/checks.txt
