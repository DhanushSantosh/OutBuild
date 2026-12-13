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

sdk_version=$(xcrun --show-sdk-version 2>/dev/null || echo 15.0)
swift build --package-path "$package" -c release \
    -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$sdk_version"
products=$(swift build --package-path "$package" -c release --show-bin-path)
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/Resources/Agents"
for provider in claude codex opencode; do
    install -m 0644 "$package/../../../sites/landing/public/agents/$provider.svg" "$bundle/Contents/Resources/Agents/"
done
install -m 0755 "$products/OutBuildDesktop" "$bundle/Contents/MacOS/OutBuildDesktop"
if command -v xcrun >/dev/null 2>&1; then
    xcrun vtool -set-build-version macos 15.0 "$sdk_version" \
        -replace -output "$bundle/Contents/MacOS/OutBuildDesktop" \
        "$bundle/Contents/MacOS/OutBuildDesktop" >/dev/null 2>&1 || true
fi

if [ -f "$package/Resources/AppIcon.icns" ]; then
    install -m 0644 "$package/Resources/AppIcon.icns" "$bundle/Contents/Resources/OutBuild.icns"
fi

# Icon Composer needs the macOS 26 asset runtime. The classic icon remains
# available when the preview is packaged on Sequoia.
macos_version=$(sw_vers -productVersion)
if [ "${macos_version%%.*}" -ge 26 ] && [ -d "$package/Resources/OutBuild.icon" ]; then
    xcrun actool "$package/Resources/OutBuild.icon" \
        --compile "$bundle/Contents/Resources" \
        --app-icon OutBuild \
        --enable-on-demand-resources NO \
        --development-region en \
        --target-device mac \
        --minimum-deployment-target 15.0 \
        --platform macosx \
        --output-partial-info-plist "$output/icon-info.plist" >/dev/null
    rm -f "$output/icon-info.plist"
fi

cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>dev.outbuild.desktop</string>
    <key>CFBundleName</key><string>OutBuild</string>
    <key>CFBundleDisplayName</key><string>OutBuild</string>
    <key>CFBundleExecutable</key><string>OutBuildDesktop</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.4.0</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>CFBundleIconFile</key><string>OutBuild</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSAppleEventsUsageDescription</key><string>OutBuild opens Terminal for interactive commands and signing.</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
if [ -f "$bundle/Contents/Resources/Assets.car" ]; then
    plutil -insert CFBundleIconName -string OutBuild "$bundle/Contents/Info.plist"
fi
plutil -lint "$bundle/Contents/Info.plist"
codesign --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto -c -k --keepParent "$bundle" "$archive"
printf '%s\n' "$archive"
