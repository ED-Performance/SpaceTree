# Contributing

Thanks for helping! Small, focused pull requests are easiest to review.

```bash
./scripts/test.sh        # unit tests (Swift Testing)
./scripts/build.sh       # builds build/SpaceTree.app (ad-hoc signed without a local signing identity)
./scripts/install.sh     # copies it to ~/Applications
```

- Xcode is not required; the Command Line Tools with the macOS 26 SDK are enough (or Xcode).
- UI text is English in code. German translations live in `Sources/SpaceTree/Resources/de.lproj/Localizable.strings`; add an entry for every new string.
- Keep the app read-only by default: anything that deletes must go through the Trash and support undo.
- Architecture overview: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Releasing (maintainers)

Releases are signed with the self-signed identity "SpaceTree Self-Signed". macOS ties Full Disk Access to that certificate, so **every release must use the same one**.

```bash
./scripts/make-signing-cert.sh        # once, on a new setup
./scripts/backup-signing-key.sh       # right after: one encrypted file + passphrase for your password manager
./scripts/restore-signing-key.sh backup.enc   # on a new Mac or after losing the keychain
./scripts/release.sh                  # bumps nothing: set VERSION and CHANGELOG first; creates a draft release
```

- Keep the backup file and its passphrase in different places. Never commit either.
- **Lost the key?** Create a new one; after that update users re-enable SpaceTree once in Full Disk Access (the app shows a banner for it). Mention it in the release notes.
- **Key leaked?** Stop using it, create a new one, and tell users in the release notes to re-enable Full Disk Access, so the old certificate no longer carries any permission.
