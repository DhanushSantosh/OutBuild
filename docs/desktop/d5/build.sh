#!/bin/sh
set -eu
cd "$(dirname "$0")"
base=../../../apps/desktop/macos
src=$base/Sources/OutBuildDesktop
dir=$(mktemp -d)
app="$dir/OutBuild Review.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc Session.swift Check.swift -o "$dir/check"
"$dir/check"
swiftc -warnings-as-errors -target arm64-apple-macosx26.0 Session.swift Review.swift "$src/Theme/OutBuildTheme.swift" "$src/Components/OutwardFrameMark.swift" -o "$app/Contents/MacOS/Review"
cp "$base/Resources/AppIcon.icns" "$app/Contents/Resources/"
logos="$app/Contents/Resources/Agents"
mkdir -p "$logos"
cp ../../../sites/landing/public/agents/*.svg "$logos/"
# Use the local product artwork when available without checking vendor files into Git.
google="/Applications/Antigravity IDE.app/Contents/Resources/app/out/media/antigravity-gradient-logo.svg"
if [ -f "$google" ]; then
    cp "$google" "$logos/antigravity.svg"
fi
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.outbuild.design.review</string>
<key>CFBundleName</key><string>OutBuild Review</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>Review</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign -s - "$app"
codesign --verify --strict "$app"
echo "$app"
