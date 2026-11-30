#!/bin/zsh
# Restores the release signing identity from a backup made by backup-signing-key.sh into the
# dedicated signing keychain (asks for the passphrase). Same certificate = users keep their
# Full Disk Access across updates.
#   ./scripts/restore-signing-key.sh backup.p12
set -euo pipefail
P12="${1:?usage: restore-signing-key.sh backup.p12}"
KC="${SPACETREE_KEYCHAIN:-$HOME/Library/Keychains/spacetree-signing.keychain-db}"
CONF="${SPACETREE_CONF:-$HOME/.config/spacetree}"
[[ ! -e "$KC" ]] || { echo "$KC already exists – move it away first." >&2; exit 1; }
if [[ -n "${SPACETREE_P12_PASS:-}" ]]; then PASS=$SPACETREE_P12_PASS; else read -rs "PASS?Backup passphrase: "; echo; fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
openssl pkcs12 -in "$P12" -passin "pass:$PASS" -nodes -out "$TMP/id.pem" 2>/dev/null \
  || { echo "Wrong passphrase or damaged file." >&2; exit 1; }
P12PW=$(openssl rand -hex 16)
openssl pkcs12 -export -legacy -in "$TMP/id.pem" -name "SpaceTree Self-Signed" \
  -passout "pass:$P12PW" -out "$TMP/legacy.p12"

mkdir -p "$CONF"; chmod 700 "$CONF"; umask 077
openssl rand -hex 24 > "$CONF/keychain-password"; KPW=$(<"$CONF/keychain-password")
security create-keychain -p "$KPW" "$KC"
security set-keychain-settings "$KC"
security unlock-keychain -p "$KPW" "$KC"
security import "$TMP/legacy.p12" -k "$KC" -P "$P12PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KPW" "$KC" >/dev/null
echo "Restored signing identity into $KC"
security find-identity -p codesigning "$KC" | grep "SpaceTree Self-Signed"
