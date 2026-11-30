# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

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
