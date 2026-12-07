#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 <output-directory>" >&2
    exit 2
fi
if [ "$(uname -s)" != Darwin ]; then
    echo "Build the macOS preview on a Mac with Xcode installed." >&2
    exit 2
fi
package=$(CDPATH='' cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
output=$(CDPATH='' cd "$1" && pwd)
bundle="$output/OutBuild.app"
archive="$output/OutBuild-macOS-$(uname -m).zip"
if [ -e "$bundle" ] || [ -e "$archive" ]; then
    echo "Choose a directory with no existing OutBuild preview." >&2
    exit 1
fi

swift build --package-path "$package" -c release
products=$(swift build --package-path "$package" -c release --show-bin-path)
mkdir -p "$bundle/Contents/MacOS"
install -m 0755 "$products/OutBuildDesktop" "$bundle/Contents/MacOS/OutBuildDesktop"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>dev.outbuild.desktop</string>
    <key>CFBundleName</key><string>OutBuild</string>
    <key>CFBundleExecutable</key><string>OutBuildDesktop</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$bundle/Contents/Info.plist"
codesign --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto -c -k --keepParent "$bundle" "$archive"
printf '%s\n' "$archive"
