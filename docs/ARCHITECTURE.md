# Architecture

SpaceTree is a single SwiftPM executable target (SwiftUI + AppKit, macOS 26+). `scripts/build.sh` wraps the binary into an app bundle; no Xcode project.

| File | Role |
|---|---|
| `Scanner.swift` | Parallel scanner: `getattrlistbulk` with a 256 KB buffer per worker, 8 worker threads on a LIFO job stack, per-directory pending counters that aggregate sizes bottom-up. Hardlinks counted once (sharded `(dev, inode)` set), mount points and automount triggers skipped, iCloud *dataless* folders never opened (`setiopolicy_np` + `SF_DATALESS`). |
| `Node.swift` | Tree model: one final class per file or folder (name, sizes, counts, modification date). Not observable; views re-read via `AppModel.version`. `Node.treeLock` serialises background walks against trash/undo. |
| `AppModel.swift` | `@Observable` main-actor state: scan lifecycle, navigation (back/forward/up), selection, trash with undo, collector, derived lists (largest files, types, search) computed off the main thread. |
| `ScanCache.swift` | Finished scans are stored LZFSE-compressed in `~/Library/Caches/app.spacetree.mac/scans` (newest 8). Opening a location shows the cached result instantly; rescans happen only on request. |
| `TreemapView.swift` | Squarified treemap (Bruls et al.), laid out off the main thread, drawn with `Canvas`. |
| `TreeTableView.swift`, `ListViews.swift` | Outline table, largest files, search results, file-type donut (Swift Charts). |
| `ContentView.swift`, `SidebarView.swift`, `InspectorView.swift` | Window layout: `NavigationSplitView` + `.inspector`, volume bar, path bar, collector shelf. |
| `WidgetSnapshot.swift`, `WidgetViews.swift`, `CategoryStyle.swift` | Shared with the widget extension: the summary file the app writes and the widget's SwiftUI views (also used for the live preview in Settings). |
| `Widgets/` | WidgetKit extension (`SpaceTreeWidgets.appex`), compiled by `scripts/build.sh` with `swiftc` because SwiftPM can't build app extensions. Sandboxed; may read only `~/Library/Application Support/SpaceTree/`. |
| `Onboarding.swift`, `Permissions.swift`, `HoverTip.swift` | First-run sheet, TipKit tour, permission overview, hover hints. |

## Boot volume and firmlinks
On the startup disk SpaceTree scans `/System/Volumes/Data` (where `/Users`, `/Applications`, … really live) instead of `/`, so nothing is counted twice. The difference to the volume's used space is shown as "System, snapshots & no access".

## Threading rules
- Scanning runs on dedicated threads; each top-level subtree is attached to the root on the main thread when it is finished.
- Everything that walks a finished tree in the background takes `Node.treeLock`; trash/undo take it too.
- Never read `@Environment` objects inside `Table` cells; pass values as parameters (cells may be evaluated outside the environment).
