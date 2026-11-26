# stapelwart

> **Sta·pel·wart**, *der* · [ˈʃtaːpl̩ˌvaʁt] · *Substantiv, maskulin* · Genitiv *des Stapelwarts* · Plural *die Stapelwarte*
>
> **Herkunft:** zusammengesetzt aus *Stapel* (mittelniederdeutsch *stapel* „Haufen, Stütze“) und *-wart* (althochdeutsch *wart* „Wächter, Hüter“, wie in *Torwart*, *Hauswart*).
>
> **Bedeutung:**
> 1. *(scherzhaft)* jemand, der über Stapel wacht und für Ordnung in ihnen sorgt
> 2. *(EDV)* Programm für macOS, das Fenster in Spalten stapelt und Lücken schließt, sobald ein Fenster geht
>
> **Beispiel:** „Kaum war das Fenster zu, hatte der Stapelwart die Lücke schon geschlossen.“

Schlanker Fenstermanager für macOS: Spaltenstapel auf dem externen Monitor, zwei Spalten auf dem Laptop, Hotkeys im skhd-Format. Ersetzt yabai + skhd in einem einzigen Hintergrundprozess, ohne Polling.

## Installation

```sh
scripts/make-cert.sh   # einmalig: Codesigning-Zertifikat „Stapelwart lokal“ (stabile Signatur)
scripts/install.sh     # bauen → ~/Applications/Stapelwart.app, signieren, LaunchAgent anlegen
scripts/switch.sh      # skhd + yabai stoppen, Stapelwart starten
```

Danach unter Systemeinstellungen › Datenschutz & Sicherheit › Bedienungshilfen **Stapelwart** erlauben.
Rückweg: `scripts/rollback.sh` startet yabai und skhd wieder.

## Konfiguration

`~/.config/stapelwart/stapelwartrc`, wird beim ersten Start angelegt und bei Änderungen sofort neu eingelesen. Vorlage: [`stapelwartrc.example`](stapelwartrc.example).

```
# mods - key : aktion        (mods: ctrl alt shift cmd; key: Tastencode 0x.. oder Name)
ctrl + alt - 0x23  : tl
ctrl + alt - left  : left
minw Calendar 680            # Mindestbreite einer App in px
ignore-new Finder            # neue Fenster nicht automatisch einsortieren
```

## Aktionen

| Aktion | Wirkung |
|---|---|
| `tl tc tr` / `bl bc br` | externer Monitor: oben auf den Spaltenstapel legen bzw. unten drunter; erneut → Spaltenbreite ¼↔⅓ (Mitte ½↔⅓) |
| `center` | in den Mittelstapel (unten), sonst frei zentriert ½ → ⅓ → ⅔ |
| `left` `right` | extern: in die Seitenspalte; Laptop: zwei Spalten, ⅔ → ⅓ → ½, Gegenseite zieht mit |
| `q1`–`q4` | Viertel auf dem Bildschirm des Fensters |
| `t1 t2 t3` / `b1 b2 b3` | Sechstel auf dem externen Monitor |

Automatisch, ohne Taste:
- geschlossene oder ausgeblendete Fenster → die übrigen der Spalte rücken nach
- verschobene Fenster (Maus, Raycast) → die alte Spalte rückt nach
- neue Fenster auf dem externen Monitor → unten in den Mittelstapel

## Diagnose

- `~/.cache/stapelwart.log`: Tasten, Ereignisse, Befehle
- `stapelwart --dump`: Bildschirme, Spaces, Fenster, Fokus
- `stapelwart --simulate DIR AKTION`: Trockenlauf
- `swift run selftest`, `scripts/parity.sh`: Tests

## Grenzen

Nutzt private macOS-Schnittstellen (SkyLight-Fensterereignisse, `_AXUIElementGetWindow`, Space-IDs), die nach macOS-Updates brechen können. Mindestgrößen und langsames Umsetzen einzelner Apps bleiben deren Eigenheit.
