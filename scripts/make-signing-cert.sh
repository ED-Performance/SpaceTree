#!/bin/zsh
# One-time setup: creates a self-signed code-signing identity "SpaceTree Self-Signed" in a
# dedicated keychain, so every build is signed with the same certificate. macOS then keeps
# privacy permissions (Full Disk Access) across updates. Your login keychain is not touched.
#
# Files created (never commit them):
#   ~/Library/Keychains/spacetree-signing.keychain-db   keychain holding the identity
#   ~/.config/spacetree/keychain-password                 random password for that keychain (0600)
set -euo pipefail

NAME="SpaceTree Self-Signed"
KC="$HOME/Library/Keychains/spacetree-signing.keychain-db"
CONF="$HOME/.config/spacetree"
PWFILE="$CONF/keychain-password"

if [[ -f "$KC" ]]; then
  echo "Signing keychain already exists: $KC"
  echo "Delete it first if you really want a new certificate (existing users would lose permissions)."
  exit 0
fi

mkdir -p "$CONF"; chmod 700 "$CONF"
umask 077
openssl rand -hex 24 > "$PWFILE"
PW=$(<"$PWFILE")

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
P12PW=$(openssl rand -hex 16)
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/id.p12" -passout "pass:$P12PW"

security create-keychain -p "$PW" "$KC"
security set-keychain-settings "$KC"                 # no auto-lock timeout
security unlock-keychain -p "$PW" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$P12PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KC" >/dev/null

echo "Created signing identity \"$NAME\" in $KC"
openssl x509 -in "$TMP/cert.pem" -noout -fingerprint -sha256
