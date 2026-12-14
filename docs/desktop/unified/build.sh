#!/bin/sh
set -eu
cd "$(dirname "$0")"
base=../../../apps/desktop/macos
src=$base/Sources/OutBuildDesktop
dir=${1:-$(mktemp -d)}
app="$dir/OutBuild Workspace.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc History.swift Check.swift -o "$dir/check"
"$dir/check"
swiftc -warnings-as-errors -target arm64-apple-macosx26.0 ../d5/Session.swift History.swift GlobalUI.swift Workspace.swift "$src/Theme/OutBuildTheme.swift" "$src/Components/OutwardFrameMark.swift" -o "$app/Contents/MacOS/Workspace"
cp "$base/Resources/AppIcon.icns" "$app/Contents/Resources/"
logos="$app/Contents/Resources/Agents"
mkdir -p "$logos"
for provider in claude codex opencode; do
    cp "../../../sites/landing/public/agents/$provider.svg" "$logos/"
done
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.outbuild.design.workspace</string>
<key>CFBundleName</key><string>OutBuild Workspace</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>Workspace</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign -f -s - "$app"
codesign --verify --strict "$app"
echo "$app"
