# Contributing

Thanks for helping! Small, focused pull requests are easiest to review.

```bash
./scripts/test.sh        # unit tests (Swift Testing)
./scripts/build.sh       # builds build/SpaceTree.app (ad-hoc signed without a local signing identity)
./scripts/install.sh     # copies it to ~/Applications
```

- Xcode is not required; the Command Line Tools are enough.
- UI text is English in code. German translations live in `Sources/SpaceTree/Resources/de.lproj/Localizable.strings`; add an entry for every new string.
- Keep the app read-only by default: anything that deletes must go through the Trash and support undo.
- Architecture overview: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
