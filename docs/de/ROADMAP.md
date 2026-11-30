# SpaceTree – Roadmap v1.1+ (Entwurf zur Prüfung)

Basis: Recherche zu DaisyDisk, GrandPerspective, OmniDiskSweeper, CleanMyMac Space Lens, TreeSize, WizTree, dumac, dua.

## Bereits in v1.1 eingebaut
- Scan-Cache: Ergebnis wird komprimiert gespeichert; Sidebar-Klick und App-Start öffnen es sofort („Stand vor …“). Neu gescannt wird nur mit „Neu analysieren“ (⌘R) oder wenn noch nichts im Cache liegt.
- Einstellungen › Berechtigungen: Status, Zweck, „Genutzt von“, Button zu den Systemeinstellungen; Block „Nicht benötigt“.
- Ablage (⌘L, ⇧⌘L): gesammelte Objekte mit Summe, alles in einem Schritt in den Papierkorb, nur mit Bestätigung.
- Popover „Warum weicht das vom Finder ab?“ samt Zahl der lokalen Snapshots; Zugriffsstatus wird bei jedem App-Wechsel geprüft (grüner Banner mit „Erneut scannen“).
- ⌘F für die Suche, Dateien aus der App per Drag in Finder/Mail, Mitteilung, wenn ein langer Scan im Hintergrund fertig ist.
- UI-Updates während des Scans gebündelt (10 Hz statt bei jedem Unterordner).
- Willkommens-Sheet in 3 Schritten: Features → Festplattenvollzugriff mit Live-Erkennung und App-Icon zum Hineinziehen → Startziel wählen
- TipKit-Tour (Ansichten → Hineinzoomen → Inspector) und Inline-Tipp „Grüne Funken“; Hilfe-Menü: Einführung / Tipps erneut zeigen

## Kandidaten (Aufwand S/M/L)
1. **Ablage („Collector“)**: Objekte per Drag oder ⌘L sammeln, Summe sehen, gesammelt in den Papierkorb, ⌘Z. DaisyDisks meistgelobtes Feature. (M)
2. **Schnellerer Scanner**: `getattrlistbulk` mit 128-KB-Puffer statt `readdir` + `fstatat` je Datei; Worker-Pool statt verschachteltem `concurrentPerform`; Inode-Set in Shards. dumac-Benchmark: rund 2,5× schneller als diskus, 6× schneller als du. (M)
3. **„Warum weicht das vom Finder ab?“**: Popover am Volume-Balken mit Erklärung zu löschbarem Speicher, lokalen Snapshots (`tmutil listlocalsnapshots`), APFS-Klonen und nicht lesbaren Ordnern. (S)
4. **Zugriff live nachprüfen**: beim Aktivieren der App; Banner verschwindet, „Erneut scannen“ wird angeboten. Fallback-Anleitung, da der Deep-Link ab macOS 27.3 nur noch „Datenschutz & Sicherheit“ öffnet. (S)
5. **Filter**: älter als X, größer als Y, Typ/Endung – gilt für Baum, Treemap und Größte Dateien. (M)
6. **Drag aus der App in Finder/Mail**, Pfeiltasten-Navigation in der Treemap, ⌘F für die Suche. (S)
7. **Scan-Cache**: Baum auf Disk speichern, sofort wieder öffnen, FSEvents-Delta-Rescan. (L)
8. **Scans vergleichen**: „Was ist seit letzter Woche gewachsen?“ (setzt 7 voraus). (L)
9. **Duplikat-Finder**: Größe → Teil-Hash → Voll-Hash; Hardlinks und Klone überspringen. (L)
10. **Aufräum-Vorschläge**: bekannte Caches (Xcode, Simulatoren, Docker, brew, npm) mit Sicherheitsstufe. (M)
11. **Menüleisten-Extra**: freier Speicher, Warnung bei < 10 %. (M)
12. **Lokale Snapshots** auflisten und löschen. (M, braucht Admin-Rechte)

## Vorschlag für diese Runde
1, 2, 3, 4, 6

## GitHub-Release (Fable-Check, 30.11.2026)
**Blocker**
1. Signierung: Ohne Developer ID (99 $/Jahr) + Notarisierung sperrt Gatekeeper Downloads (seit macOS 15 kein Rechtsklick-Öffnen mehr), und der Festplattenvollzugriff fällt bei jedem Update weg. `notarytool` ist lokal vorhanden.
2. Build portabel machen: SDK-Pfad nicht fest verdrahten; Build, Paketierung und Installation trennen; Mindestversion vereinheitlichen (README sagt 27, Plist sagt 26).
3. `git init`, LICENSE (MIT), `.gitignore`, Namenskollision „SpaceTree“ prüfen.
4. Englisch als Hauptsprache: `en.lproj`/`de.lproj` mit `Localizable.strings` per bundle.sh kopieren (geht ohne Xcode); `String(localized:)`; `Category` nicht mehr über den deutschen rawValue anzeigen.
5. README auf Englisch mit Screenshot/GIF, Installations- und Gatekeeper-Anleitung, Datenschutz („keine Netzwerkzugriffe; der Cache speichert die Dateiliste unverschlüsselt“).

**Nice-to-have**: GitHub Actions auf macOS-Runner (echtes SDK 27, DMG bei Tag), CHANGELOG + SemVer, eigener Homebrew-Tap, Tests (Treemap-Layout, Cache-Roundtrip, Scanner). Sparkle erst mit Developer ID.

**Features, die herausstechen**: 1) „Was ist gewachsen?“ – Scans vergleichen + Treemap-Delta-Färbung, 2) Filter (Alter/Größe/Typ), 3) Treemap per Tastatur + VoiceOver, 4) Aufräum-Vorschläge mit Sicherheitsstufe → Ablage, 5) Menüleisten-Extra.

**UX-Polish**: Ladezustand statt leerer Seite beim Cache-Laden; Auswahl zwischen Treemap und Baum synchronisieren + Zoom-Animation; Sidebar „Zuletzt“ aus dem Cache statt Timing-Hack; `UndoManager` + anpassbare Toolbar; weniger gestapelte Leisten, Systemstile statt handgefärbter Boxen.

**Reaktionszeit**: Treemap-Layout im Hintergrund + Resize entprellen; Hover-Redraw billiger (Set statt Pfad-Suche); Cache-Komprimierung außerhalb des Locks, Papierkorb nicht auf dem Main-Thread; Suche/Größte Dateien abbrechbar; `VolumeInfo.all()` nicht auf Main (Netzlaufwerke).
