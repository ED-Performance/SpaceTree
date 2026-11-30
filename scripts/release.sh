#!/bin/zsh
# Builds, packages (zip + dmg + sha256) and creates a DRAFT GitHub release for v$(VERSION).
# Publishing the draft stays a manual click on GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(<VERSION); TAG="v$VERSION"
[[ -z "$(git status --porcelain)" ]] || { echo "Working tree not clean." >&2; exit 1; }
./scripts/build.sh
OUT=build/release; rm -rf "$OUT"; mkdir -p "$OUT"
ditto -c -k --keepParent build/SpaceTree.app "$OUT/SpaceTree-$VERSION.zip"
STAGE=$(mktemp -d); cp -R build/SpaceTree.app "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "SpaceTree $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$OUT/SpaceTree-$VERSION.dmg" >/dev/null 2>&1
(cd "$OUT" && shasum -a 256 SpaceTree-$VERSION.zip SpaceTree-$VERSION.dmg > SHA256SUMS.txt)
git tag -a "$TAG" -m "SpaceTree $VERSION" 2>/dev/null || true
git push origin "$TAG"
gh release create "$TAG" --draft --title "SpaceTree $VERSION" \
  --notes-file <(awk "/^## \\[$VERSION\\]/{f=1;next} /^## \\[/{f=0} f" CHANGELOG.md) \
  "$OUT"/SpaceTree-$VERSION.zip "$OUT"/SpaceTree-$VERSION.dmg "$OUT"/SHA256SUMS.txt
echo "Draft release $TAG created – review and publish it on GitHub."
