#!/bin/zsh
# Exports the release signing identity as an AES-256 encrypted .p12.
# Run it yourself in Terminal: the passphrase is shown only there. Store the passphrase in your
# password manager and the .p12 somewhere else (e.g. iCloud Drive or a USB stick).
#   ./scripts/backup-signing-key.sh [output.p12]
set -euo pipefail
KC="${SPACETREE_KEYCHAIN:-$HOME/Library/Keychains/spacetree-signing.keychain-db}"
OUT="${1:-$HOME/Documents/SpaceTree-signing-backup.p12}"
[[ -f "$KC" ]] || { echo "No signing keychain found at $KC" >&2; exit 1; }
[[ ! -e "$OUT" ]] || { echo "$OUT already exists – choose another path." >&2; exit 1; }

PWFILE="${SPACETREE_CONF:-$HOME/.config/spacetree}/keychain-password"
security unlock-keychain -p "$(<"$PWFILE")" "$KC"
# macOS always asks before a private key leaves a keychain. The keychain's random password is
# put on the clipboard for that dialog and cleared again afterwards.
pbcopy < "$PWFILE"
echo "macOS will ask for the password of \"$(basename "$KC")\": paste it with ⌘V (it's on the clipboard)."
PASS=$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-28)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
security export -k "$KC" -t identities -f pkcs12 -P "$PASS" -o "$TMP/raw.p12" >/dev/null
printf '' | pbcopy
# Re-wrap with modern AES-256 instead of the legacy cipher `security export` uses.
openssl pkcs12 -legacy -in "$TMP/raw.p12" -passin "pass:$PASS" -nodes -out "$TMP/id.pem" 2>/dev/null
umask 077
openssl pkcs12 -export -in "$TMP/id.pem" -name "SpaceTree Self-Signed" \
  -keypbe AES-256-CBC -certpbe AES-256-CBC -macalg sha256 -passout "pass:$PASS" -out "$OUT"

FP=$(openssl pkcs12 -in "$OUT" -passin "pass:$PASS" -nokeys 2>/dev/null | openssl x509 -noout -fingerprint -sha256)
cat <<MSG

Backup written: $OUT
$FP

PASSPHRASE (shown only now – save it in your password manager, NOT next to the file):

    $PASS

Restore on any Mac:  ./scripts/restore-signing-key.sh "$OUT"
MSG
