# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.1.2] - 2026-12-10

### Fixed (chaos-loop bug hunt)
- Sidebar capacity bars could be dragged (an editable level indicator); now a drawn bar.
- Folders deeper than 1024 characters of path were silently missing from scans.
- Move to Trash now refuses system and account folders (Library, Documents, iCloud Drive, Keychains, …), checks that an item is unchanged since the analysis, and always asks for cached analyses or very large deletions.
- ⌘⌫ no longer acts on a selection you can't see (File Types view, Settings or Quick Look in front).
- Rescanning an ejected drive or moved folder keeps the previous result and explains why, instead of saving an empty analysis.
- Stopped scans and scans with read errors are marked incomplete and never saved or sent to the widget.
- A late cache load can no longer replace a running scan; ⌘O no longer reopens an old cached result.
- Hard-linked files can be moved to the Trash; Collector works with items dropped from Finder.
- Very deep folder trees no longer risk a crash in search, file types, cache or treemap.
- Cache and widget files are written strictly in order; cached analyses of deleted folders are cleaned up; a different drive with the same name is not mixed up.
- "Analyzed x ago" stays current; widget uses the app's units; shares of empty folders show 0 %; singular texts ("1 item").
- After Full Disk Access, folders protected by macOS itself are explained instead of suggesting endless rescans.

## [1.1.1] - 2026-11-30

### Fixed
- The widget didn't appear: the extension crashed at launch because it was linked without the app-extension entry point.

## [1.1.0] - 2026-11-30

### Added
- **Widget** for the desktop and Notification Center in small, medium and large – one widget with four presets (Overview, Free Space, Largest Items, File Types), chosen in Settings › Widget with a live preview of all sizes.
- Free space in the widget refreshes on its own every 15 minutes; the analysis part updates after every scan, cache reload, trash or undo.

## [1.0.0] - 2026-11-30

### Added
- Outline tree with size, share bars, item counts and modification dates; sortable columns.
- Squarified treemap with zoom, hover details and colours by file type.
- Largest files list, file-type breakdown (donut chart) and search across the whole scan.
- Inspector with size on disk vs. logical size, shares, largest contents and quick actions.
- Collector shelf: gather items from anywhere and move them to the Trash in one step.
- Move to Trash with undo (⌘Z); Quick Look (Space); reveal in Finder; drag items to other apps.
- Fast parallel scanner (`getattrlistbulk`), live results while scanning, hardlinks counted once, iCloud-only files never downloaded.
- Scan cache: reopening a location is instant; rescans only on request (⌘R).
- Volume bar explaining analysed, system/snapshot, purgeable and free space.
- Onboarding with Full Disk Access guide, TipKit tour, permission overview in Settings.
- English and German localization.
