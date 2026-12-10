#!/bin/zsh
# Builds, packages (zip + dmg + sha256) and creates a DRAFT GitHub release for v$(VERSION).
# Publishing the draft stays a manual click on GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(<VERSION); TAG="v$VERSION"
# Leaf certificate hash of "SpaceTree Self-Signed": a release signed with anything else would
# make users lose their privacy permissions (Full Disk Access) on update.
LEAF_HASH=3437119768be912362f11c5b77bed176b5549d89

fail() { echo "$*" >&2; exit 1; }

# Preconditions, all before building: clean main, identical to origin/main, tag not elsewhere.
[[ -z "$(git status --porcelain)" ]] || fail "Working tree not clean."
[[ "$(git symbolic-ref --short -q HEAD || true)" == main ]] || fail "Not on branch main."
git fetch origin
HEAD_COMMIT=$(git rev-parse HEAD)
[[ "$HEAD_COMMIT" == "$(git rev-parse origin/main)" ]] || fail "HEAD is not origin/main (push or pull first)."
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  TAG_COMMIT=$(git rev-list -n 1 "$TAG")
  [[ "$TAG_COMMIT" == "$HEAD_COMMIT" ]] || {
    echo "Tag $TAG already exists at $TAG_COMMIT (HEAD is $HEAD_COMMIT)." >&2
    fail "Refusing to draft a release for a different commit."
  }
  TAG_EXISTS=1
else
  TAG_EXISTS=0
fi

./scripts/build.sh

# Never ship an ad-hoc or foreign signature.
APP=build/SpaceTree.app
# Capture first: with pipefail, grep -q closing the pipe early makes codesign fail with SIGPIPE.
SIGINFO=$(codesign -dv --verbose=2 "$APP" 2>&1); REQ=$(codesign -d -r- "$APP" 2>&1)
grep -qx "Authority=SpaceTree Self-Signed" <<< "$SIGINFO" \
  || fail "$APP is not signed with \"SpaceTree Self-Signed\" (run make-signing-cert.sh / restore-signing-key.sh)."
grep -qi "$LEAF_HASH" <<< "$REQ" \
  || fail "$APP's designated requirement doesn't pin the SpaceTree certificate ($LEAF_HASH)."

OUT=build/release; rm -rf "$OUT"; mkdir -p "$OUT"
ditto -c -k --keepParent "$APP" "$OUT/SpaceTree-$VERSION.zip"
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "SpaceTree $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$OUT/SpaceTree-$VERSION.dmg" >/dev/null
(cd "$OUT" && shasum -a 256 SpaceTree-$VERSION.zip SpaceTree-$VERSION.dmg > SHA256SUMS.txt)
(( TAG_EXISTS )) || git tag -a "$TAG" -m "SpaceTree $VERSION"
git push origin "refs/tags/$TAG"
gh release create "$TAG" --draft --title "SpaceTree $VERSION" \
  --notes-file <(awk "/^## \\[$VERSION\\]/{f=1;next} /^## \\[/{f=0} f" CHANGELOG.md) \
  "$OUT"/SpaceTree-$VERSION.zip "$OUT"/SpaceTree-$VERSION.dmg "$OUT"/SHA256SUMS.txt
echo "Draft release $TAG created – review and publish it on GitHub."
