import Foundation

/// Platz in einer Spalte: Fenster-IDs von vorn nach hinten. Mehrere IDs = hintereinander auf derselben
/// Fläche (aufgelöste Mitte, Laptop-Spalte mit verdeckten Fenstern); leer = bewusst freie Stapelhälfte.
public typealias Slot = [Int]

/// Spalten eines Bildschirms (je Space): Grenzen als Anteil der nutzbaren Breite, je Spalte die Plätze
/// von oben nach unten. Extern drei Spalten (zwei Grenzen), Laptop zwei (eine Grenze).
public struct ScreenLayout: Codable, Equatable, Sendable {
    public var bounds: [Double]
    public var columns: [[Slot]]

    public init(bounds: [Double], columns: [[Slot]]? = nil) {
        self.bounds = bounds
        self.columns = columns ?? Array(repeating: [], count: bounds.count + 1)
    }

    public static let threeDefault = [0.25, 0.75]
    public static let twoDefault = [0.5]
    public static func three() -> ScreenLayout { ScreenLayout(bounds: threeDefault) }
    public static func two() -> ScreenLayout { ScreenLayout(bounds: twoDefault) }

    public var isTwo: Bool { bounds.count == 1 }
    public var ids: [Int] { columns.flatMap { $0.flatMap { $0 } } }

    public func locate(_ id: Int) -> (col: Int, slot: Int)? {
        for (c, col) in columns.enumerated() {
            if let k = col.firstIndex(where: { $0.contains(id) }) { return (c, k) }
        }
        return nil
    }

    /// linke und rechte Kante von Spalte c als Anteil
    public func span(_ c: Int) -> (lo: Double, hi: Double) {
        let e = [0.0] + bounds + [1.0]
        return (e[c], e[c + 1])
    }

    /// Fenster austragen; ein dadurch leer gewordener Platz fällt weg (bewusst leere Plätze bleiben),
    /// eine Spalte nur aus leeren Plätzen ebenso
    @discardableResult
    public mutating func remove(_ id: Int) -> Bool {
        guard let (c, k) = locate(id) else { return false }
        columns[c][k].removeAll { $0 == id }
        if columns[c][k].isEmpty { columns[c].remove(at: k) }
        if columns[c].allSatisfy(\.isEmpty) { columns[c] = [] }
        return true
    }

    /// Rechteck für Platz k von n in Spalte c auf der nutzbaren Fläche F, pixelgenau.
    /// Mindestbreite: außen bündig am Bildschirmrand, in der Mitte um die Spaltenmitte.
    public func rect(col c: Int, slot k: Int, of n: Int, in F: Rect, minWidth: Double = 0) -> Rect {
        let s = span(c)
        var x0 = (F.x + s.lo * F.w).rounded(), x1 = (F.x + s.hi * F.w).rounded()
        let w = x1 - x0
        if minWidth > w {
            let ew = min(minWidth.rounded(.up), F.w)
            if c == 0 { x0 = F.x }
            else if c == columns.count - 1 { x0 = F.x + F.w - ew }
            else { x0 = min(max(((x0 + x1) / 2 - ew / 2).rounded(), F.x), F.x + F.w - ew) }
            x1 = x0 + ew
        }
        let y0 = (F.y + Double(k) * F.h / Double(n)).rounded(), y1 = (F.y + Double(k + 1) * F.h / Double(n)).rounded()
        return Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }
}

/// Das ganze Layout: je Space-Schlüssel ("<space>" extern, "L<space>" Laptop) ein ScreenLayout.
/// Fenster, die in keinem Layout stehen, sind frei.
public struct LayoutModel: Codable, Equatable, Sendable {
    public var layouts: [String: ScreenLayout]

    public init(layouts: [String: ScreenLayout] = [:]) { self.layouts = layouts }

    public func locate(_ id: Int) -> (key: String, col: Int, slot: Int)? {
        for key in layouts.keys.sorted() {
            if let (c, k) = layouts[key]!.locate(id) { return (key, c, k) }
        }
        return nil
    }

    public func contains(_ id: Int) -> Bool { locate(id) != nil }

    public mutating func remove(_ id: Int) {
        for key in layouts.keys where layouts[key]!.locate(id) != nil { layouts[key]!.remove(id) }
    }

    // MARK: Speicher

    public func encoded() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)) ?? Data("{}".utf8)
    }

    public static func decode(_ data: Data?) -> LayoutModel? {
        guard let data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(LayoutModel.self, from: data)
    }

    /// Übernahme aus dem Zwölftel-Zustand (`yabai-columns.json`): "<space>": [links, rechts],
    /// "L<space>": linke Breite, "U<space>": Mitte aufgelöst. Liefert Grenzen und die Auflöse-Merkung.
    public static func migrate(_ data: Data?) -> (model: LayoutModel, unstacked: Set<String>) {
        guard let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (LayoutModel(), []) }
        var m = LayoutModel(), un = Set<String>()
        for (k, v) in o {
            if k.hasPrefix("U") { un.insert(String(k.dropFirst())); continue }
            if let a = v as? [Int], a.count == 2, !k.hasPrefix("L") {
                m.layouts[k] = ScreenLayout(bounds: [Double(a[0]) / 12, 1 - Double(a[1]) / 12])
            } else if let n = v as? Int, k.hasPrefix("L") {
                m.layouts[k] = ScreenLayout(bounds: [Double(n) / 12])
            }
        }
        return (m, un)
    }
}

/// Was Stapelwart vom Bildschirm sieht (Eingabe des Planers)
public struct Scene: Sendable {
    public var displays: [Display]
    public var spaces: [Space]
    /// sichtbare Fenster, von vorn nach hinten
    public var windows: [Window]
    public var focusID: Int?
    /// UUID des eingebauten Bildschirms ("" = unbekannt → Lage 0,0)
    public var builtinUUID: String
    /// Mindestbreiten je App (px)
    public var minWidths: [String: Double]
    /// Apps, die nie automatisch verwaltet werden (ignore)
    public var ignored: Set<String>
    /// alle existierenden Fenster-IDs (auch ausgeblendete, minimierte, auf anderen Spaces);
    /// nil = unbekannt, dann wird nichts als geschlossen ausgetragen
    public var existing: Set<Int>?

    public init(displays: [Display], spaces: [Space], windows: [Window], focusID: Int?, builtinUUID: String,
                minWidths: [String: Double] = [:], ignored: Set<String> = [], existing: Set<Int>? = nil) {
        self.displays = displays; self.spaces = spaces; self.windows = windows; self.focusID = focusID
        self.builtinUUID = builtinUUID; self.minWidths = minWidths; self.ignored = ignored; self.existing = existing
    }
}
