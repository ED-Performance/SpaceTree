#!/bin/zsh
# Copies build/SpaceTree.app to ~/Applications (quits a running copy first).
set -euo pipefail
cd "$(dirname "$0")/.."
# Rebuild when there is no app yet or it is from another version.
BUILT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/SpaceTree.app/Contents/Info.plist 2>/dev/null || true)
[[ "$BUILT" == "$(<VERSION)" ]] || ./scripts/build.sh
osascript -e 'tell application id "app.spacetree.mac" to quit' 2>/dev/null || true
mkdir -p ~/Applications
rm -rf ~/Applications/SpaceTree.app
cp -R build/SpaceTree.app ~/Applications/
echo "Installed ~/Applications/SpaceTree.app"
