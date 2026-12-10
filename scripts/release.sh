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
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  TAG_COMMIT=$(git rev-list -n 1 "$TAG")
  HEAD_COMMIT=$(git rev-parse HEAD)
  [[ "$TAG_COMMIT" == "$HEAD_COMMIT" ]] || {
    echo "Tag $TAG already exists at $TAG_COMMIT (HEAD is $HEAD_COMMIT)." >&2
    echo "Refusing to draft a release for a different commit." >&2
    exit 1
  }
else
  git tag -a "$TAG" -m "SpaceTree $VERSION"
fi
git push origin "refs/tags/$TAG"
gh release create "$TAG" --draft --title "SpaceTree $VERSION" \
  --notes-file <(awk "/^## \\[$VERSION\\]/{f=1;next} /^## \\[/{f=0} f" CHANGELOG.md) \
  "$OUT"/SpaceTree-$VERSION.zip "$OUT"/SpaceTree-$VERSION.dmg "$OUT"/SHA256SUMS.txt
echo "Draft release $TAG created – review and publish it on GitHub."
