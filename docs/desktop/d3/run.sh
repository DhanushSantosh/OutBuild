#!/bin/sh
set -eu
cd "$(dirname "$0")"
src=../../../apps/desktop/macos/Sources/OutBuildDesktop
dir=$(mktemp -d)
swiftc -target arm64-apple-macosx26.0 Study.swift "$src/Theme/OutBuildTheme.swift" "$src/Components/OutwardFrameMark.swift" -o "$dir/Study"
exec "$dir/Study"
