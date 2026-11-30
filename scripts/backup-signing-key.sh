#!/bin/zsh
# Backs up the release signing keychain (+ its random password) into ONE AES-256 encrypted file.
# No macOS dialog involved. Run it yourself in Terminal: the passphrase is shown only there.
# Store the passphrase in your password manager and the file somewhere else (iCloud Drive, USB stick).
#   ./scripts/backup-signing-key.sh [output-file]
set -euo pipefail
KC="${SPACETREE_KEYCHAIN:-$HOME/Library/Keychains/spacetree-signing.keychain-db}"
CONF="${SPACETREE_CONF:-$HOME/.config/spacetree}"
OUT="${1:-$HOME/Documents/SpaceTree-signing-backup.enc}"
[[ -f "$KC" && -f "$CONF/keychain-password" ]] || { echo "No signing keychain found." >&2; exit 1; }
[[ ! -e "$OUT" ]] || { echo "$OUT already exists – delete it or choose another path." >&2; exit 1; }

PASS=$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-28)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cp "$KC" "$TMP/signing.keychain-db"; cp "$CONF/keychain-password" "$TMP/keychain-password"
umask 077
tar -C "$TMP" -cf - signing.keychain-db keychain-password \
  | openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -pass "pass:$PASS" -out "$OUT"
# Prove the backup decrypts before telling you it's fine.
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "pass:$PASS" -in "$OUT" | tar -tf - | grep -q keychain-password

cat <<MSG

✅ Backup written: $OUT

PASSPHRASE (shown only now – save it in your password manager, NOT next to the file):

    $PASS

Restore on any Mac:  ./scripts/restore-signing-key.sh "$OUT"
MSG
