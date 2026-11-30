# SpaceTree – TreeSize für macOS (Konzept v1)

Native SwiftUI-App, macOS 27 (Liquid Glass), gebaut mit SwiftPM (nur Command Line Tools, kein Xcode), .app-Bundle per Script.

## Ziel
"Wo ist mein Speicher hin?" in < 10 Sekunden beantworten und direkt aufräumen können – mit dem Gefühl einer Apple-First-Party-App.

## UI (macOS 27 Look)
- **NavigationSplitView, 3 Spalten**: Sidebar | Hauptbereich | Inspector (`.inspector`, ein-/ausblendbar)
- **Sidebar** (Glass-Sidebar, Standard): 
  - *Volumes*: Name, SF-Symbol (internal/external/network), kleiner Füllbalken + "x GB frei"
  - *Orte*: Home, Schreibtisch, Downloads, Dokumente, Programme, Library, ~/Developer
  - *Zuletzt gescannt*
  - "Ordner wählen…" + Drag & Drop eines Ordners aufs Fenster
- **Toolbar** (unified, Glass): Zurück/Vor, Breadcrumb-Pfad, Scan/Stopp, Ansicht-Picker (Baum · Größte Dateien · Dateitypen · Treemap), Suchfeld (`.searchable`), Inspector-Toggle
- **Hauptbereich – Baum**: `Table` mit Hierarchie (OutlineGroup-artige Disclosure), Spalten: Name (Icon via NSWorkspace), Größe, Anteil (Inline-Balken in Akzentfarbe, % vom Parent), Dateien, Ordner, Geändert. Sortierbar, Mehrfachauswahl, Doppelklick = hineinzoomen
- **Größte Dateien**: Top 200 Dateien flach, mit Pfad
- **Dateitypen**: Swift Charts Donut (SectorMark) nach Kategorie (Video, Bilder, Audio, Archive, Apps, Code, Dokumente, System/Caches, Sonstige) + Tabelle nach Endung
- **Treemap**: squarified, Canvas, nach Typkategorie eingefärbt, Hover = Tooltip, Klick = auswählen, Doppelklick = hineinzoomen
- **Inspector**: großes Icon, Name, Pfad, Größe (auf Disk / logisch), Anteil an Volume, Datei-/Ordnerzahl, Datum, Mini-Donut der Unterordner, Aktionen
- **Scan-Status**: Glass-Kapsel unten mit Live-Zähler (Dateien, Bytes, aktueller Pfad), Abbrechen
- **Leerzustand**: ContentUnavailableView "Wähle ein Volume oder einen Ordner"
- **Full-Disk-Access-Banner**, wenn Zugriffe verweigert werden, mit Button zu Systemeinstellungen

## Funktionen
- Schneller paralleler Scan (TaskGroup pro Top-Level-Ordner), `totalFileAllocatedSize` (echte Belegung) bzw. `fileSize` (logisch)
- Hardlinks nur einmal zählen (inode), Symlinks nicht folgen, andere Volumes standardmäßig nicht queren, Packages (.app, .photoslibrary) als Einheit mit aufklappbarem Inhalt
- Abbrechbar, Live-Fortschritt, Teil-Rescan eines Unterordners
- Aktionen: Im Finder zeigen, Quick Look (Leertaste), In den Papierkorb (⌘⌫, mit Bestätigung, Baum wird ohne Rescan aktualisiert), Pfad kopieren, Öffnen, Terminal hier
- Export CSV
- Kontextmenü mit allen Aktionen
- Tastatur: ⌘O Ordner, ⌘R Rescan, ⌘1–4 Ansichten, ⌥⌘I Inspector, Leertaste Quick Look

## Einstellungen (Settings-Scene, Tabs)
- *Allgemein*: Größenmodus (Auf Disk / Logisch), Einheiten (Dezimal 1000 wie Finder / Binär 1024), versteckte Dateien zeigen, andere Volumes queren, Bestätigung vor Papierkorb
- *Darstellung*: Balkenfarbe (Akzent / nach Typ), Treemap-Farbschema, Zeilendichte
- *Ausschlüsse*: Pfadliste (z. B. /System/Volumes/Data-Doppelungen, Time-Machine-Snapshots)

## Bewusst NICHT in v1
Duplikat-Finder, Scan-Historie/Vergleich, geplante Scans, Netzwerk-Shares-Tuning, Sandbox/App-Store.
