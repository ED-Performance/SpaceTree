<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="SpaceTree icon">
</p>

<h1 align="center">SpaceTree</h1>

<p align="center">
  Find out where your disk space went – in seconds.<br>
  A native, fast and private disk-space analyzer for macOS, in the spirit of TreeSize and DaisyDisk.
</p>

<p align="center">
  <img src="docs/screenshots/tree.jpg" alt="Tree view with share bars, inspector and the Collector shelf" width="900">
</p>

## Features

- **Four views on one scan:** sortable tree with share bars, zoomable treemap, largest files, and a file-type breakdown – switch with ⌘1–⌘4.
- **Fast:** a parallel `getattrlistbulk` scanner shows results while it is still running. On a typical Mac folder it is 4–6× faster than a plain `readdir`/`lstat` walk.
- **Honest numbers:** shows size on disk *and* logical size, counts hard links once, scans the APFS Data volume to avoid firmlink double counting, and explains why totals differ from Finder (system, snapshots, purgeable space).
- **Clean up safely:** collect items on the **Collector** shelf, move them to the Trash in one step, undo with ⌘Z. Folders like `DerivedData`, `node_modules` or caches are marked as safe to remove.
- **Instant reopen:** finished scans are cached locally, so reopening a disk or folder is immediate. Rescans only happen when you ask (⌘R).
- **Feels at home on macOS 26+:** Liquid Glass, sidebar + inspector layout, Quick Look with Space, drag items to Finder or Mail, keyboard shortcuts everywhere, English and German.
- **Widget:** one widget for the desktop or Notification Center in three sizes, with four presets – overview, free space, largest items or file types. Pick the preset in Settings › Widget.
- **Private:** no network access, no telemetry. iCloud files that are only in the cloud are never downloaded by a scan.

<p align="center">
  <img src="docs/screenshots/treemap.jpg" alt="Treemap: every file as a rectangle, coloured by type" width="440">
  <img src="docs/screenshots/types.jpg" alt="File types: donut chart and breakdown by category" width="440">
</p>

<p align="center">
  <img src="docs/screenshots/onboarding.jpg" alt="Welcome screen on first launch" width="440">
  <img src="docs/screenshots/permissions.jpg" alt="Settings: what each permission is used for" width="330">
</p>

<p align="center">
  <img src="docs/screenshots/widget.jpg" alt="Settings: widget presets with live preview in small, medium and large" width="440">
</p>

<sub>Screenshots show a generated demo folder.</sub>

## Install

1. Download `SpaceTree-x.y.z.dmg` from [Releases](../../releases) and drag SpaceTree to Applications.
2. **First launch:** SpaceTree is open source and not notarized by Apple, so macOS blocks it the first time. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the SpaceTree message. You only do this once per download.
3. **Recommended:** grant **Full Disk Access** when the welcome screen asks for it (Settings → Permissions shows the status any time). Without it macOS hides Mail, Messages, Photos and other apps' data, and totals stay incomplete.

Requires macOS 26 or later on Apple silicon.

**Verify the download** (optional): releases are signed with the project's self-signed certificate.

```bash
codesign -dv --verbose=2 /Applications/SpaceTree.app 2>&1 | grep Authority   # Authority=SpaceTree Self-Signed
shasum -a 256 SpaceTree-*.dmg                                                  # compare with SHA256SUMS.txt
```

Certificate SHA-256: `4F:3C:BB:A4:76:C0:7B:A9:39:C9:C2:93:A3:BC:31:8F:96:18:41:38:74:D0:D0:FF:E0:D6:3C:81:CF:45:50:94`

### Build from source

No Xcode needed – the Command Line Tools with the **macOS 26 SDK** are enough (`xcode-select --install`); Xcode works too. The build and test scripts stop with a message if neither is found.

```bash
git clone https://github.com/ED-Performance/SpaceTree.git
cd SpaceTree
./scripts/test.sh
./scripts/build.sh && ./scripts/install.sh
```

Apps you build yourself are not quarantined, so there is no Gatekeeper prompt.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘O | Analyze a folder (or drop a folder on the window) |
| ⌘R / ⌘. | Rescan / stop scanning |
| ⌘1 – ⌘4 | Tree · Treemap · Largest Files · File Types |
| Double-click | Open a folder (tree and treemap) |
| ⌘[ ⌘] ⌘↑ | Back · Forward · Enclosing folder |
| Space | Quick Look |
| ⌘⌫ / ⌘Z | Move to Trash / undo |
| ⌘L / ⇧⌘L | Add to Collector / show Collector |
| ⌘F | Search |
| ⌥⌘I | Show or hide the inspector |

**Widget:** right-click the desktop › *Edit Widgets…* › search for **SpaceTree**. The widget reads only `~/Library/Application Support/SpaceTree/widget.json`, a short summary the app writes after each analysis.

## Privacy

SpaceTree reads file names, sizes and dates – never file contents – and sends nothing anywhere. Finished scans are stored unencrypted in `~/Library/Caches/app.spacetree.mac/scans` so they open instantly. That cache contains the names, sizes and dates of every scanned file and folder, and other processes running as your user can read it. The widget's summary, `~/Library/Application Support/SpaceTree/widget.json`, holds the names and sizes of the largest top-level folders of the last analysis. **Settings → General → Clear** deletes both; with **Save Analyses** turned off, neither is written. Nothing is deleted unless you move it to the Trash yourself.

## Known limitations

- Not notarized (no paid Apple Developer ID): the first launch needs **Open Anyway** (see above).
- Releases are signed with a stable self-signed certificate, so Full Disk Access should survive updates. If macOS ever asks again after an update, toggle SpaceTree off and on in Full Disk Access.
- Totals of APFS clones are counted per copy, so a scan can exceed the space actually used.
- On exFAT and FAT disks, ⌘Z may refuse to restore an empty file from the Trash (these file systems give empty files no stable file ID). Put it back from the Trash in Finder.
- Network volumes are scanned like local ones and can be slow.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Bugs and ideas are welcome in [Issues](../../issues).

## License

[MIT](LICENSE)
