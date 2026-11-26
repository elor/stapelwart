import Foundation

/// Konfiguration im skhd-Stil (`~/.config/stapelwart/stapelwartrc`):
///
///     # mods - key : aktion
///     ctrl + alt - 0x23  : tl
///     ctrl + alt - left  : left
///     minw Calendar 680          # Mindestbreite einer App (px)
///     ignore-new Finder          # neue Fenster dieser App nicht einsortieren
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
    /// Proxy-Animation (Schnappschuss gleitet ins Ziel); ms = 0 → aus
    public struct Animation: Equatable, Sendable {
        public static let easings = ["linear", "ease-in", "ease-out", "ease-in-out"]
        public var ms = 0
        public var easing = "ease-out"
        public var fadeMs = 60
        public var restack = true
        public var ignore: Set<String> = []
        public init() {}
    }

    public var hotkeys: [Hotkey] = []
    public var animation = Animation()
    public var minWidths: [String: Double] = [:]
    public var ignoreNew: Set<String> = []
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
            if words[0].hasPrefix("animate") {
                let val = words.count >= 2 ? words[1...].joined(separator: " ") : ""
                func number(_ maxv: Int) -> Int? {
                    guard let n = Int(val), (0...maxv).contains(n) else {
                        cfg.errors.append("Zeile \(lineNo): \(words[0]) <0–\(maxv)> erwartet"); return nil
                    }
                    return n
                }
                switch words[0] {
                case "animate": if let n = number(1000) { cfg.animation.ms = n }
                case "animate-fade": if let n = number(500) { cfg.animation.fadeMs = n }
                case "animate-easing":
                    if Animation.easings.contains(val) { cfg.animation.easing = val }
                    else { cfg.errors.append("Zeile \(lineNo): animate-easing \(Animation.easings.joined(separator: "|")) erwartet") }
                case "animate-restack":
                    if val == "on" || val == "off" { cfg.animation.restack = val == "on" }
                    else { cfg.errors.append("Zeile \(lineNo): animate-restack on|off erwartet") }
                case "animate-ignore":
                    if val.isEmpty { cfg.errors.append("Zeile \(lineNo): animate-ignore <App> erwartet") }
                    else { cfg.animation.ignore.insert(val) }
                default: cfg.errors.append("Zeile \(lineNo): unbekannte Einstellung „\(words[0])“")
                }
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
            guard Engine.actions.contains(action), action != "restack", action != "new" else {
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
    # stapelwart – Hotkeys im skhd-Format: mods - key : aktion
    # Tastencodes = physische Lage (ANSI): 0x23 P  0x21 [  0x1E ]  0x29 ;  0x27 '  0x2A \\

    # Externer Monitor: Spaltenstapel (oben auflegen / unten drunter; erneut: Breite)
    ctrl + alt - 0x23 : tl
    ctrl + alt - 0x21 : tc
    ctrl + alt - 0x1E : tr
    ctrl + alt - 0x29 : bl
    ctrl + alt - 0x27 : bc
    ctrl + alt - 0x2A : br

    # Mitte / links / rechts
    ctrl + alt - space : center
    ctrl + alt - left  : left
    ctrl + alt - right : right

    # Viertel auf dem Bildschirm des Fensters: U I / J K
    ctrl + alt - 0x20 : q1
    ctrl + alt - 0x22 : q2
    ctrl + alt - 0x26 : q3
    ctrl + alt - 0x28 : q4

    # Sechstel auf dem externen Monitor: U I O / J K L
    ctrl + alt + shift - 0x20 : t1
    ctrl + alt + shift - 0x22 : t2
    ctrl + alt + shift - 0x1F : t3
    ctrl + alt + shift - 0x26 : b1
    ctrl + alt + shift - 0x28 : b2
    ctrl + alt + shift - 0x25 : b3

    # Apps mit Mindestbreite (px) – sitzen bei ⅓ bündig am Rand
    minw Calendar 680

    # neue Fenster dieser Apps nicht automatisch in den Mittelstapel legen
    # ignore-new Finder

    # Animation (Schnappschuss gleitet ins Ziel; braucht Bildschirmaufnahme-Freigabe)
    # animate 160                 # Dauer in ms, 0 = aus
    # animate-easing ease-out     # linear | ease-in | ease-out | ease-in-out
    # animate-fade 60             # Ausblenden am Ende in ms
    # animate-restack on          # auch automatisches Nachrücken animieren
    # animate-ignore Spotify      # Fenster dieser App nie animieren
    """
}
