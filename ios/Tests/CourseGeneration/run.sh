#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/StudyMode.swift" "$tmp/check"; rmdir "$tmp"' EXIT
# Extract the Foundation-only enum without linking the app's iOS dependencies.
sed -n '/^enum StudyMode:/,/^}/p' ../../StudyPal/StudyPack.swift > "$tmp/StudyMode.swift"
swiftc ../../StudyPal/AIService.swift "$tmp/StudyMode.swift" main.swift -o "$tmp/check"
"$tmp/check"
