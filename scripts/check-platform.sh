#!/usr/bin/env bash
# Check the build host, and, when given a .app, the product macOS actually launches.
set -euo pipefail

if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
  echo 'Havus requires Apple silicon. Run the build in a native arm64 terminal.' >&2
  exit 1
fi
os=$(sw_vers -productVersion)
if [[ ${os%%.*} -lt 26 ]]; then
  echo "Havus requires macOS 26 or later (found $os)." >&2
  exit 1
fi
if [[ $# == 0 ]]; then
  echo "Build host: macOS $os, arm64"
  exit 0
fi

binary="$1/Contents/MacOS/Havus"
archs=$(lipo -archs "$binary")
if [[ "$archs" != arm64 ]]; then
  echo "Expected only arm64, found: $archs" >&2
  exit 1
fi
plist_min=$(plutil -extract LSMinimumSystemVersion raw -o - "$1/Contents/Info.plist")
binary_min=$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" { print $2 }')
for minimum in "$plist_min" "$binary_min"; do
  if [[ ! "$minimum" =~ ^26\.0(\.0)?$ ]]; then
    echo "Expected macOS 26.0 in Info.plist and Mach-O, found: $plist_min and $binary_min" >&2
    exit 1
  fi
done
echo "Verified Havus.app: $archs only, minimum macOS $binary_min"
