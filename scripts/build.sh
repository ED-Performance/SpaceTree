#!/bin/zsh
# Builds build/SpaceTree.app (release). No Xcode required.
#   SIGN=adhoc ./scripts/build.sh   force ad-hoc signing (CI, contributors)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(<VERSION)
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)

# SDK: releases are pinned to macOS 26.x (Liquid Glass behaviour depends on the linked SDK).
# The Command Line Tools' SDK 27 also lacks the SwiftUI macro plugin. With Xcode selected
# (e.g. CI) its default SDK is used; with only the Command Line Tools a 26.x SDK is required.
SDK=$(print -l /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk(N) | sort -V | tail -1)
if [[ -n "$SDK" ]]; then
  export SDKROOT="$SDK"
elif [[ "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
  echo "No macOS 26 SDK found: install the Command Line Tools with the macOS 26 SDK, or Xcode." >&2
  exit 1
fi

swift build -c release --arch arm64
APP=build/SpaceTree.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/SpaceTree "$APP/Contents/MacOS/SpaceTree"
cp -R Sources/SpaceTree/Resources/*.lproj "$APP/Contents/Resources/" 2>/dev/null || true

[[ -f build/AppIcon.icns ]] || {
  T=$(mktemp -d); swift scripts/make_icon.swift "$T/icon.png"; mkdir "$T/AppIcon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$T/AppIcon.iconset" -o build/AppIcon.icns
}
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Widget extension (WidgetKit). Built with swiftc directly: SwiftPM can't produce .appex bundles.
WIDGET="$APP/Contents/PlugIns/SpaceTreeWidgets.appex"
mkdir -p "$WIDGET/Contents/MacOS" "$WIDGET/Contents/Resources"
xcrun swiftc -sdk "${SDKROOT:-$(xcrun --show-sdk-path)}" -target arm64-apple-macos26.0 \
  -parse-as-library -application-extension -swift-version 5 -O -module-name SpaceTreeWidgets \
  Widgets/SpaceTreeWidget.swift Sources/SpaceTree/WidgetSnapshot.swift \
  Sources/SpaceTree/WidgetViews.swift Sources/SpaceTree/CategoryStyle.swift \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$WIDGET/Contents/MacOS/SpaceTreeWidgets"   # entry point Xcode uses for app extensions
cp -R Sources/SpaceTree/Resources/*.lproj "$WIDGET/Contents/Resources/"
cat > "$WIDGET/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SpaceTreeWidgets</string>
  <key>CFBundleDisplayName</key><string>SpaceTree</string>
  <key>CFBundleIdentifier</key><string>app.spacetree.mac.widgets</string>
  <key>CFBundleExecutable</key><string>SpaceTreeWidgets</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
  </dict>
</dict></plist>
PLIST

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SpaceTree</string>
  <key>CFBundleDisplayName</key><string>SpaceTree</string>
  <key>CFBundleIdentifier</key><string>app.spacetree.mac</string>
  <key>CFBundleExecutable</key><string>SpaceTree</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
PLIST

# Signing: the self-signed identity from make-signing-cert.sh keeps privacy permissions stable
# across updates; without it (CI, contributors) fall back to ad-hoc.
KC="$HOME/Library/Keychains/spacetree-signing.keychain-db"
if [[ "${SIGN:-auto}" != adhoc && -f "$KC" && -f "$HOME/.config/spacetree/keychain-password" ]]; then
  # Note: -p puts the password in argv (briefly visible to `ps` for this user); `security` has no
  # stdin option. Acceptable for a keychain that only holds this self-signed identity.
  security unlock-keychain -p "$(<"$HOME/.config/spacetree/keychain-password")" "$KC"
  ID=$(security find-identity -p codesigning "$KC" | awk '/SpaceTree Self-Signed/ {print $2; exit}')
  codesign --force --options runtime --timestamp=none --keychain "$KC" --sign "$ID" \
    --entitlements Widgets/Widgets.entitlements "$WIDGET"
  codesign --force --options runtime --timestamp=none --keychain "$KC" --sign "$ID" \
    --identifier app.spacetree.mac "$APP"
  echo "Signed with SpaceTree Self-Signed"
else
  codesign --force --sign - --entitlements Widgets/Widgets.entitlements "$WIDGET"
  codesign --force --sign - --identifier app.spacetree.mac "$APP"
  echo "Signed ad-hoc"
fi
codesign --verify --strict --deep "$APP"
echo "Built $APP ($VERSION)"
