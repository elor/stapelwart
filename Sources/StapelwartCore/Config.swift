import Foundation

/// Konfiguration im skhd-Stil (`~/.config/stapelwart/stapelwartrc`):
///
///     # mods - key : aktion
///     ctrl + alt - 0x23  : tl
///     ctrl + alt - left  : left   # ⌃⌥ ←
///     minw Calendar 680          # Mindestbreite einer App (px)
///     ignore-new Finder          # neue Fenster dieser App nicht einsortieren
///     manage-floating Zoom       # auch schwebende Fenster dieser App verwalten
///     ignore-display inches>=50  # Bildschirm nicht verwalten (siehe DisplayRule)
public struct Hotkey: Equatable, Sendable {
    public var keyCode: UInt32
    public var ctrl = false, alt = false, shift = false, cmd = false
    public var action: String
    public var line: Int
    public init(keyCode: UInt32, ctrl: Bool = false, alt: Bool = false, shift: Bool = false, cmd: Bool = false,
                action: String, line: Int) {
        self.keyCode = keyCode; self.ctrl = ctrl; self.alt = alt; self.shift = shift; self.cmd = cmd
        self.action = action; self.line = line
    }
}

public struct Config: Equatable, Sendable {
    public var hotkeys: [Hotkey] = []
    public var minWidths: [String: Double] = [:]
    public var ignoreNew: Set<String> = []
    /// Standardplatz je App für ihr erstes Fenster: App → Aktion (z. B. Signal → tr)
    public var placements: [String: String] = [:]

    /// Aktion für ein neues Fenster: der place-Platz nur fürs erste Fenster der App (Outlook-Hauptfenster) und nur
    /// mit externem Monitor – die Plätze (tl, tr …) beschreiben dessen Spalten; sonst die allgemeine Regel „new“
    public func placement(for app: String, otherWindowsOpen: Bool, externalScreen: Bool = true) -> String {
        (otherWindowsOpen || !externalScreen ? nil : placements[app]) ?? "new"
    }
    /// Apps, die Stapelwart nie automatisch anfasst (nicht einsortieren, nicht mitzählen, nicht mitziehen)
    public var ignore: Set<String> = []
    /// Apps, deren schwebende Fenster (Ebene 1–3, z. B. Zooms geteilter Bildschirm) wie normale verwaltet werden
    public var manageFloating: Set<String> = []
    /// beim Ziehen an der Titelleiste schon die Zielgröße annehmen (Standard aus, drag-resize on schaltet ein)
    public var dragResize = false
    /// Fokus kehrt nach dem Schließen eines Fensters zum zuletzt fokussierten zurück (focus-return off schaltet ab)
    public var focusReturn = true
    /// Bildschirme, die Stapelwart nicht verwaltet (ignore-display …)
    public var ignoreDisplays: [DisplayRule] = []
    public var errors: [String] = []

    public init() {}

    /// Tastennamen → macOS-Tastencodes (ANSI, physische Lage)
    public static let keyNames: [String: UInt32] = {
        var m: [String: UInt32] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
            "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
            "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19,
            "7": 0x1A, "8": 0x1C, "0": 0x1D, "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25,
            "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E,
            "return": 0x24, "tab": 0x30, "space": 0x31, "backspace": 0x33, "escape": 0x35,
            "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
            "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79, "delete": 0x75,
        ]
        let f: [UInt32] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (i, code) in f.enumerated() { m["f\(i + 1)"] = code }
        return m
    }()

    public static func parse(_ text: String) -> Config {
        var cfg = Config()
        for (n, raw) in text.components(separatedBy: .newlines).enumerated() {
            let lineNo = n + 1
            var line = raw
            if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]) }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if words[0] == "minw" {
                guard words.count >= 3, let px = Double(words.last!) else {
                    cfg.errors.append("Zeile \(lineNo): minw <App> <px> erwartet"); continue
                }
                cfg.minWidths[words[1..<(words.count - 1)].joined(separator: " ")] = px
                continue
            }
            if words[0] == "place" {
                guard words.count >= 3, let act = words.last,
                      Planner.actions.contains(act), act != "restack", act != "new" else {
                    cfg.errors.append("Zeile \(lineNo): place <App> <Aktion> erwartet"); continue
                }
                cfg.placements[words[1..<(words.count - 1)].joined(separator: " ")] = act
                continue
            }
            if words[0] == "ignore" {
                guard words.count >= 2 else { cfg.errors.append("Zeile \(lineNo): ignore <App> erwartet"); continue }
                cfg.ignore.insert(words[1...].joined(separator: " "))
                continue
            }
            if words[0] == "manage-floating" {
                guard words.count >= 2 else { cfg.errors.append("Zeile \(lineNo): manage-floating <App> erwartet"); continue }
                cfg.manageFloating.insert(words[1...].joined(separator: " "))
                continue
            }
            if words[0] == "focus-return" {
                guard words.count == 2, ["on", "off"].contains(words[1]) else {
                    cfg.errors.append("Zeile \(lineNo): focus-return on|off erwartet"); continue
                }
                cfg.focusReturn = words[1] == "on"
                continue
            }
            if words[0] == "drag-resize" {
                guard words.count == 2, ["on", "off"].contains(words[1]) else {
                    cfg.errors.append("Zeile \(lineNo): drag-resize on|off erwartet"); continue
                }
                cfg.dragResize = words[1] == "on"
                continue
            }
            if words[0] == "ignore-display" {
                guard let r = DisplayRule.parse(Array(words.dropFirst())) else {
                    cfg.errors.append("Zeile \(lineNo): ignore-display airplay | inches>=N | dpi<N | name <Text> | uuid <UUID> erwartet"); continue
                }
                cfg.ignoreDisplays.append(r)
                continue
            }
            if words[0] == "ignore-new" {
                guard words.count >= 2 else { cfg.errors.append("Zeile \(lineNo): ignore-new <App> erwartet"); continue }
                cfg.ignoreNew.insert(words[1...].joined(separator: " "))
                continue
            }

            // Hotkey: [mods -] key : aktion
            guard let colon = line.lastIndex(of: ":") else {
                cfg.errors.append("Zeile \(lineNo): „:“ fehlt"); continue
            }
            let lhs = line[..<colon].trimmingCharacters(in: .whitespaces)
            let action = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard Planner.actions.contains(action), action != "restack", action != "new" else {
                cfg.errors.append("Zeile \(lineNo): unbekannte Aktion „\(action)“"); continue
            }
            var modsPart = "", keyPart = lhs
            if let dash = lhs.range(of: " - ", options: .backwards) {
                modsPart = String(lhs[..<dash.lowerBound]); keyPart = String(lhs[dash.upperBound...])
            }
            keyPart = keyPart.trimmingCharacters(in: .whitespaces).lowercased()
            let code: UInt32?
            if keyPart.hasPrefix("0x") { code = UInt32(keyPart.dropFirst(2), radix: 16) } else { code = keyNames[keyPart] }
            guard let keyCode = code else { cfg.errors.append("Zeile \(lineNo): unbekannte Taste „\(keyPart)“"); continue }
            var hk = Hotkey(keyCode: keyCode, action: action, line: lineNo)
            var bad = false
            for m in modsPart.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !m.isEmpty {
                switch m {
                case "ctrl": hk.ctrl = true
                case "alt", "opt", "option": hk.alt = true
                case "shift": hk.shift = true
                case "cmd": hk.cmd = true
                default: cfg.errors.append("Zeile \(lineNo): unbekannter Modifier „\(m)“"); bad = true
                }
            }
            if !bad { cfg.hotkeys.append(hk) }
        }
        return cfg
    }

    /// Startbelegung = bisherige skhdrc
    public static let defaultText = """
    # stapelwart – hotkeys in skhd syntax: mods - key : action
    # keycodes = physical key position; comments: US key / German key

    # external monitor: column stacks (top / bottom; pressed again: column width)
    ctrl + alt - 0x23 : tl      # ⌃⌥ P
    ctrl + alt - 0x21 : tc      # ⌃⌥ [ / Ü
    ctrl + alt - 0x1E : tr      # ⌃⌥ ] / +
    ctrl + alt - 0x29 : bl      # ⌃⌥ ; / Ö
    ctrl + alt - 0x27 : bc      # ⌃⌥ ' / Ä
    ctrl + alt - 0x2A : br      # ⌃⌥ \\ / #

    # center / left / right / maximize / fourths
    ctrl + alt - space : center # ⌃⌥ Space
    ctrl + alt - left  : left   # ⌃⌥ ←
    ctrl + alt - right : right  # ⌃⌥ →
    ctrl + alt - return : maximize  # ⌃⌥ ↩ (center stack: unstack; again: full screen)
    ctrl + alt - a     : first-fourth  # ⌃⌥ A (left column: ⅙ external, ¼ MacBook)
    ctrl + alt - s     : last-fourth   # ⌃⌥ S (right column: ⅙ external, ¼ MacBook)
    ctrl + alt - c     : float-center  # ⌃⌥ C (center on this screen, window floats)
    ctrl + alt - f     : fullscreen    # ⌃⌥ F (native full screen, like the green button; again: back)

    # wide: one window across two columns, its inner edge resizes against the remaining column
    ctrl + alt + shift - a : wide-left   # ⌃⌥⇧ A (left + center column)
    ctrl + alt + shift - s : wide-right  # ⌃⌥⇧ S (center + right column)

    # move within the stack (swap with the window above / below)
    ctrl + alt - up    : move-up     # ⌃⌥ ↑
    ctrl + alt - down  : move-down   # ⌃⌥ ↓
    ctrl + alt - tab   : swap        # ⌃⌥ Tab (swap places with the previously focused window)

    # focus the next window in that direction (also on the other screen)
    ctrl + cmd - left  : focus-left   # ⌃⌘ ←
    ctrl + cmd - right : focus-right  # ⌃⌘ →
    ctrl + cmd - up    : focus-up     # ⌃⌘ ↑
    ctrl + cmd - down  : focus-down   # ⌃⌘ ↓
    ctrl + cmd - f     : fullscreen   # ⌃⌘ F (macOS's full-screen shortcut, now for every app, also Zoom)

    # move to the other screen (two keys each, for either hand)
    ctrl + alt - 1     : to-macbook    # ⌃⌥ 1 (free column, else maximized)
    ctrl + alt - 9     : to-macbook    # ⌃⌥ 9
    ctrl + alt - 2     : to-external   # ⌃⌥ 2 (bottom of the center stack)
    ctrl + alt - 0     : to-external   # ⌃⌥ 0

    # quarters on the window's screen
    ctrl + alt - 0x20 : q1      # ⌃⌥ U
    ctrl + alt - 0x22 : q2      # ⌃⌥ I
    ctrl + alt - 0x26 : q3      # ⌃⌥ J
    ctrl + alt - 0x28 : q4      # ⌃⌥ K

    # apps with a minimum width (px) – sit flush with the screen edge at ⅓
    minw Calendar 680

    # don't put new windows of these apps into the center stack automatically
    # ignore-new Finder

    # default place for an app's first window on the external monitor (any action); further windows and
    # windows on the MacBook alone follow the general rule
    # place Signal tr
    # place Microsoft Outlook tl

    # never manage these apps' windows automatically (hotkeys still work)
    ignore System Settings

    # also manage these apps' floating windows (always on top, e.g. Zoom's shared screen)
    # manage-floating Zoom

    # dragging a window by its title bar: take the size of its target slot already while dragging (default off)
    # drag-resize on

    # closing the focused window returns focus to the previously focused one, unless macOS focused another (default on)
    # focus-return off

    # screens Stapelwart leaves alone (TVs, projectors, AirPlay); all conditions of a line must hold.
    # Conditions: airplay | inches>=N | inches<N | dpi>=N | dpi<N | name <text> | uuid <UUID>
    # (names, sizes and UUIDs: `make status` or `stapelwart --dump`)
    # ignore-display airplay
    # ignore-display inches>=50
    """
}
