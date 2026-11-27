# TODO – Layoutmodell statt geratener Spalten (freie Breiten, Kanten per Maus ziehen)

## Context
Stapelwart rechnet in Zwölfteln und errät die Spaltenzugehörigkeit jedes Fensters bei jedem Aufruf aus seiner Lage (`incol`/`colof` in `Sources/StapelwartCore/Layout.swift`, 30 px Toleranz, Stapelreihenfolge nach y). Das trägt nur, weil Zwölftel-Grenzen ≥ 320 px auseinanderliegen.

Ziel: freie Spaltenbreiten auf den Pixel und Kanten per Maus ziehen, wobei Geschwister und Nachbarspalte mitziehen. Mit Raten geht das nicht:
- Bei freien Breiten werden die Grenzen mehrdeutig.
- Abweichungen durch Mindestbreiten, Ghostty-Zeichenschritte oder langsame Apps werfen Fenster aus der Spalte.
- Ein gezogenes Fenster passt per Definition nicht mehr zu seiner gespeicherten Grenze.

## Ansatz: ausdrückliches Layoutmodell als einzige Wahrheit
**Modell** (neu, `Sources/StapelwartCore/LayoutModel.swift`, Codable), je Space-Schlüssel:
- `bounds: [Double]`: Spaltengrenzen als Anteil der nutzbaren Breite. Extern zwei Werte, z. B. [0.25, 0.75], Laptop einer, z. B. [0.5].
- `columns: [[Slot]]`: je Spalte die Plätze von oben nach unten, jeder Platz = `[WindowID]` von vorn nach hinten. Damit sind alle heutigen Formen einheitlich abgebildet:
  - Stapel: mehrere Plätze
  - aufgelöste Mitte und Laptop „hintereinander“: ein Platz mit mehreren IDs
- `floating: Set<WindowID>` (⌃⌥C)
- Fenster, die nicht im Modell stehen, sind frei. Stapelwart fasst sie nur über Regeln für neue Fenster oder per Taste an.
- Gespeichert in `~/.cache/stapelwart-layout.json`. Beim ersten Start wird `~/.cache/yabai-columns.json` (Zwölftel, `L<id>`, `U<id>`) übernommen.

**Geometrie aus dem Modell:**
- Spaltenrechteck = Grenzen × `Display.frame`
- Platzrechteck = Spaltenrechteck geteilt durch die Zahl der Plätze
- Mindestbreite (`minw` bzw. gelernt) verbreitert innerhalb des Bildschirms, bündig am Rand
- Befehle bleiben pixelgenau (`Grid` mit Pixelraster wie heute in `cg`/`lgrid`)

**Abgleich statt Raten** (Dienst, nach Ereignissen, bei losgelassener Maustaste, ersetzt `restack`, `lapRestack`, `laptopFill`, `vacate`):
1. IDs, die nicht mehr auf diesem Bildschirm sichtbar sind (geschlossen, ausgeblendet, minimiert, Bildschirmwechsel), aus ihren Plätzen entfernen. Leere Plätze und Spalten fallen weg, der Rest füllt auf. Laptop: Wird eine Spalte leer, füllt die andere den Bildschirm wie heute.
2. Jedes Modellfenster mit seinem Soll-Rechteck vergleichen (eigene Verschiebungen über `movedByUs`/`moveGen` ausnehmen):
   - passt → nichts tun
   - nur eine senkrechte Kante weicht ab → **Kante gezogen**: die zugehörige Grenze auf die neue Kante setzen. Begrenzt wird durch Mindestbreiten und eine Mindestspaltenbreite (z. B. 8%). Geschwister und Nachbarspalte werden neu gesetzt.
   - sonst (verschoben) → aus dem Modell nehmen, das Fenster wird frei
3. Das Fenster selbst wird nie gegen das Modell zurückgezwungen. Zeichenschritte und Mindestgrößen stören also nicht.

**Tasten als Operationen auf dem Modell:**
- Bisherige Regeln bleiben: Stapeltasten, Space, ↩ (auflösen/Vollbild), ←/→, A/S, C, U I J K, `to-macbook`/`to-external`, `place`.
- Durchwechseln setzt Grenzen auf feste Anteile: außen ¼/⅓/⅙, Mitte ½/⅓/⅔, Laptop ⅓/½/⅔/¼. Von einer freien Breite aus geht es zum nächstgelegenen Wert in Druckrichtung.
- Ein Fenster, das nicht im Modell steht, wird beim ersten Tastendruck aufgenommen.
- **Erster Start:** Das Modell wird einmalig aus der heutigen Geometrie erschlossen, mit der vorhandenen `colof`-Logik, damit das laufende Layout erhalten bleibt.

## Schritte (je ein Commit, Selbsttest grün)
1. Modelltypen, Geometrie, JSON-Speicher, Migration aus `yabai-columns.json`. Selbsttests: Rechtecke aus Grenzen und Plätzen, Mindestbreite, Migration.
2. Abgleich für Schließen, Ausblenden und Bildschirmwechsel (Modell statt `restack`/`lapRestack`/`laptopFill`). Selbsttests mit den heutigen Szenarien (Spotify-Platz, Stapelhälfte, Laptop füllt).
3. Tasten nacheinander aufs Modell umstellen (Stapeltasten → Mitte/↩ → ←/→, A/S → Laptop, U I J K → C, `to-*`, `place`). Alte Engine-Pfade bleiben, bis alle umgestellt sind, der Dienst schaltet je Aktion um.
4. Kanten per Maus: Kante erkennen, Grenze verschieben, Geschwister und Nachbarn ziehen nach, Durchwechseln von freien Breiten aus.
5. Aufräumen:
   - entfernen: `incol`/`colof`-Toleranzen in der Laufzeitlogik, `fits`/`stacked`/`regrid` nach y, Zwölftel-Zustand
   - aktualisieren: README (Grenzen frei, Kanten ziehbar), Grafik, Memory

## Kritische Dateien
- neu: `Sources/StapelwartCore/LayoutModel.swift`
- Umbau: `Sources/StapelwartCore/Layout.swift` (Engine rechnet auf dem Modell), `Sources/stapelwart/Daemon.swift` (Modell halten, abgleichen, speichern; `runRestack`, `lastLapCols`, `afterAction` gehen darin auf)
- Selbsttests: `Sources/selftest/main.swift`. Die heutigen Szenarien werden zu Modelltests umgeschrieben.

## Verifikation
- Nach jedem Schritt `make test`, `make install` und Log-Kontrolle (`make log`)
- Live-Tests durch den User:
  - Kante extern links, rechts und in der Mitte ziehen
  - Laptop-Grenze ziehen
  - Ghostty und Apps mit Mindestbreite ziehen
  - Fenster schließen, aus- und einblenden, auf den anderen Monitor schieben
  - alle Tasten wie bisher
- Ersatzweg: Bis Schritt 5 lässt sich das alte Verhalten über die noch vorhandenen Engine-Pfade wiederherstellen

## Risiken
- Abgleich verwechselt „gezogen“ mit „verschoben“ bei Apps, die beim Größenändern auch die Position verändern → Schwelle so wählen, dass die feste Kante ±8 px bleiben muss
- Space-/Monitorwechsel: Das Modell gilt je Space. Fenster-IDs, die woanders auftauchen, werden beim Abgleich entfernt.
