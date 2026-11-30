# SpaceTree – Release-Plan v1.0 (GitHub only, Weg A ohne Apple Developer ID)

Ziel: öffentliches GitHub-Repo mit einer App, die sich wie eine Apple-App anfühlt, sauberem Code, englischer Oberfläche (Deutsch als zweite Sprache) und reproduzierbarem Build. Vertrieb nur über GitHub Releases.

## 1. Code-Cleanup (Funde aus Fable-Reviews)
- Ladezustand beim Öffnen aus dem Cache statt Leerzustand.
- Treemap: Layout im Hintergrund (abbrechbar), Resize entprellen, quadratisches `row + [x]` entfernen; Hover-Redraw billiger (Ablage als `Set<String>`, Auswahl/Hover nicht per Pfadsuche).
- Cache: Baum unter dem Lock nur serialisieren; Komprimieren und Schreiben außerhalb.
- Hintergrund-Walks (Suche, Größte Dateien, Dateitypen) brechen bei `Task.isCancelled` ab.
- `VolumeInfo.all()` nicht auf dem Main-Thread (hängende Netzlaufwerke).
- Sidebar: 1-s-Timing-Hack ersetzen (Sidebar-Auswahl nur noch durch Nutzerinteraktion auswerten); Abschnitt „Zuletzt“ aus dem Cache statt „Ausgewählt“.
- „Neu analysieren“-Button wird nicht mehr still zu „Ordner wählen“.
- Debug-Reste entfernen, Warnungen auf null.

## 2. Englisch als Hauptsprache
- Alle UI-Texte im Code auf Englisch; `de.lproj/Localizable.strings` mit deutschen Übersetzungen, `en` als Entwicklungssprache.
- `Text("…")`-Literale werden automatisch lokalisiert; reine `String`-Werte über `String(localized:)`.
- `Category`: interne ID statt deutschem rawValue, Anzeigename lokalisiert.
- bundle-Script kopiert `*.lproj` nach `Contents/Resources`; `CFBundleDevelopmentRegion = en`, `CFBundleLocalizations = [en, de]`.

## 3. Signierung (Weg A)
- Selbst signiertes Code-Signing-Zertifikat „SpaceTree Self-Signed“ in einem **eigenen Schlüsselbund** (`~/Library/Keychains/spacetree-signing.keychain-db`). Den Login-Schlüsselbund fassen wir nicht an, es gibt keine Passwortabfragen. Das Passwort liegt nur lokal in `~/.config/spacetree/` (chmod 600), nie im Repo.
- Stabile Designated Requirement (Bundle-ID + Zertifikat). Damit sollte der Festplattenvollzugriff Updates überleben; das prüfen wir mit einem echten Update.
- Hardened Runtime aktiv; keine Entitlements nötig (keine Sandbox, kein Netzwerk).
- Fallback: Ohne Zertifikat signiert das Script ad hoc (z. B. in CI und bei Fremd-Builds).

## 4. Build & Release
- `scripts/build.sh`: SDK automatisch wählen (Xcode/SDK 27, falls vorhanden, sonst CLT + SDK 26.5); Ausgabe `build/SpaceTree.app`; Version aus der Datei `VERSION`.
- `scripts/install.sh`: nach `~/Applications` kopieren (vom Build getrennt).
- `scripts/make-signing-cert.sh`: einmalig das Zertifikat erzeugen.
- `scripts/release.sh`: Build → Signieren → ZIP + DMG (hdiutil) → SHA256 → Entwurf eines GitHub-Release (`gh`). Veröffentlichen nur nach Freigabe.
- GitHub Actions (`.github/workflows/ci.yml`): auf dem macOS-Runner bauen und testen (`swift build`, `swift test`); bei jedem Tag ein unsigniertes Artefakt als Prüf-Build.
- `Package.swift`/Plist: Mindestversion einheitlich **macOS 26** (Liquid Glass).

## 5. Tests
- Swift Testing (`swift test`): Squarified-Layout (Flächen erhalten, keine Überlappung), Cache-Roundtrip (Baum identisch), Scanner auf einem temporären Ordner (Summen, Hardlinks einmal, Paket-Erkennung), Node detach/attach (Summen konsistent).

## 6. Repo & Doku
- `git init` (lokal), `.gitignore` (`.build/`, `build/`, `*.dmg`, `*.zip`), LICENSE **MIT**.
- README.md auf Englisch: Screenshots (Baum, Treemap, Dateitypen, Onboarding), Features, Installation inkl. „Dennoch öffnen“, aus dem Quellcode bauen, Datenschutz (keine Netzwerkzugriffe; Cache-Inhalt), Tastenkürzel, Roadmap.
- CHANGELOG.md (Keep a Changelog, 1.0.0), docs/ARCHITECTURE.md (englisch), deutsche Planungsdokumente nach `docs/de/`.
- Namenskollision „SpaceTree“ auf GitHub prüfen.
- **Nicht ohne Freigabe:** Repo auf GitHub anlegen, pushen, Release veröffentlichen.

## Reihenfolge
1 Cleanup → 2 Englisch → 5 Tests → 3+4 Signierung/Scripts/CI → 6 Doku + Screenshots → Abschlussprüfung (Build, Tests, Neustart der App, FDA-Persistenz über zwei Builds).
