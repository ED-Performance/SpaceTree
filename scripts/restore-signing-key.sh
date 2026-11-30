#!/bin/zsh
# Restores the release signing keychain from a backup made by backup-signing-key.sh.
# Same certificate = users keep their Full Disk Access across updates.
#   ./scripts/restore-signing-key.sh backup.enc
set -euo pipefail
IN="${1:?usage: restore-signing-key.sh backup.enc}"
KC="${SPACETREE_KEYCHAIN:-$HOME/Library/Keychains/spacetree-signing.keychain-db}"
CONF="${SPACETREE_CONF:-$HOME/.config/spacetree}"
[[ ! -e "$KC" ]] || { echo "$KC already exists – move it away first." >&2; exit 1; }
if [[ -n "${SPACETREE_BACKUP_PASS:-}" ]]; then PASS=$SPACETREE_BACKUP_PASS; else read -rs "PASS?Backup passphrase: "; echo; fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "pass:$PASS" -in "$IN" 2>/dev/null | tar -C "$TMP" -xf - 2>/dev/null \
  || { echo "Wrong passphrase or damaged file." >&2; exit 1; }
mkdir -p "$CONF" "$(dirname "$KC")"; chmod 700 "$CONF"
install -m 600 "$TMP/keychain-password" "$CONF/keychain-password"
install -m 600 "$TMP/signing.keychain-db" "$KC"
security unlock-keychain -p "$(<"$CONF/keychain-password")" "$KC"
echo "Restored $KC"
security find-identity -p codesigning "$KC" | grep "SpaceTree Self-Signed"
