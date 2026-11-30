# SpaceTree

TreeSize für macOS 27: native SwiftUI-App mit Liquid Glass, Baum, Treemap, größten Dateien und Dateitypen.

## Installieren / aktualisieren
```bash
./scripts/bundle.sh        # baut, signiert ad-hoc, installiert nach ~/Applications/SpaceTree.app
```
Direkt scannen: `open ~/Applications/SpaceTree.app --args --scan ~/Library --mode treemap` (`tree|treemap|largest|types`).

## Bedienung
| | |
|---|---|
| ⌘O | Ordner analysieren (oder Ordner ins Fenster ziehen) |
| ⌘R / ⌘. | Erneut scannen / Scan stoppen |
| ⌘1–4 | Baum · Treemap · Größte Dateien · Dateitypen |
| Doppelklick | in Ordner hineinzoomen (Treemap und Baum) |
| ⌘[ ⌘] ⌘↑ | Zurück · Vorwärts · Übergeordneter Ordner |
| Leertaste / ⌘Y | Übersicht (Quick Look) |
| ⌘⌫, dann ⌘Z | In den Papierkorb, Widerrufen |
| ⌥⌘I | Inspector ein/aus |
| ⌘L / ⇧⌘L | Zur Ablage hinzufügen / Ablage zeigen |
| ⌘F | Suchen |

## Technik (Kurzfassung)
- Scan: `getattrlistbulk` (256 KB Puffer) mit 8 Worker-Threads. Gegenüber v1 mit `readdir` + `fstatat` 4–6× schneller, gleiche Summen. Top-Level-Ordner hängen sich live in den Baum ein. Benchmark-Harness: siehe Scratchpad-Notiz in ROADMAP.
- Cache: `~/Library/Caches/app.spacetree.mac/scans` (LZFSE, letzte 8 Analysen). Öffnen zeigt sofort den letzten Stand, neu gescannt wird nur mit ⌘R.
- Boot-Volume: gescannt wird `/System/Volumes/Data` (Firmlinks, keine Doppelzählung). Der Rest („System, Snapshots & ohne Zugriff“) ergibt sich aus der Volume-Belegung.
- Hardlinks zählen einmal. iCloud-Dateien, die nur in der Cloud liegen, werden nie heruntergeladen (`setiopolicy_np` + `SF_DATALESS`).
- Build gegen SDK 26.5: Die Command Line Tools haben kein SwiftUI-Makro-Plugin für SDK 27. Mit installiertem Xcode ginge auch SDK 27.
- Ad-hoc-Signatur: Nach jedem Neubau muss der Festplattenvollzugriff erneut erteilt werden. Dauerhaft hilft nur ein stabiles Signierzertifikat.

Konzept und Fable-Review: [KONZEPT.md](KONZEPT.md)
