import Foundation

/// Platz in einer Spalte: Fenster-IDs von vorn nach hinten. Mehrere IDs = hintereinander auf derselben
/// Fläche (aufgelöste Mitte, Laptop-Spalte mit verdeckten Fenstern); leer = bewusst freie Stapelhälfte.
public typealias Slot = [Int]

/// Spalten eines Bildschirms (je Space): Grenzen als Anteil der nutzbaren Breite, je Spalte die Plätze
/// von oben nach unten. Extern drei Spalten (zwei Grenzen), Laptop zwei (eine Grenze).
public struct ScreenLayout: Codable, Equatable, Sendable {
    public var bounds: [Double]
    public var columns: [[Slot]]
    /// Höhenanteile je Fenster-ID (Platzgewicht = Gewicht seiner ersten ID, Standard 1);
    /// gesetzt durch senkrechtes Kantenziehen, sonst teilen sich die Plätze die Höhe gleich
    public var weights: [String: Double]?
    /// breite Fenster über mehrere Spalten (⌃⌥⇧A/S), volle Höhe, vor den Fenstern der überdeckten Spalten
    public var wide: [Wide]?

    public struct Wide: Codable, Equatable, Sendable {
        public var id: Int, col: Int, cols: Int
        public init(id: Int, col: Int, cols: Int) { self.id = id; self.col = col; self.cols = cols }
    }

    public init(bounds: [Double], columns: [[Slot]]? = nil) {
        self.bounds = bounds
        self.columns = columns ?? Array(repeating: [], count: bounds.count + 1)
    }

    public static let threeDefault = [0.25, 0.75]
    public static let twoDefault = [0.5]
    public static func three() -> ScreenLayout { ScreenLayout(bounds: threeDefault) }
    public static func two() -> ScreenLayout { ScreenLayout(bounds: twoDefault) }

    public var isTwo: Bool { bounds.count == 1 }
    public var ids: [Int] { columns.flatMap { $0.flatMap { $0 } } + (wide ?? []).map(\.id) }

    /// Spalte und Platz; breite Fenster: erste überdeckte Spalte, Platz -1
    public func locate(_ id: Int) -> (col: Int, slot: Int)? {
        for (c, col) in columns.enumerated() {
            if let k = col.firstIndex(where: { $0.contains(id) }) { return (c, k) }
        }
        if let w = wideOf(id) { return (w.col, -1) }
        return nil
    }

    public func wideOf(_ id: Int) -> Wide? { wide?.first { $0.id == id } }

    /// linke und rechte Kante von Spalte c als Anteil
    public func span(_ c: Int) -> (lo: Double, hi: Double) {
        let e = [0.0] + bounds + [1.0]
        return (e[c], e[c + 1])
    }

    /// Fenster old durch new ersetzen: gleicher Platz, gleiches Höhengewicht, gleiche Überbreite (Tab-Wechsel)
    public mutating func replace(_ old: Int, with new: Int) {
        for c in columns.indices { for k in columns[c].indices { columns[c][k] = columns[c][k].map { $0 == old ? new : $0 } } }
        if wide != nil { for i in wide!.indices where wide![i].id == old { wide![i].id = new } }
        if let g = weights?.removeValue(forKey: String(old)) { weights![String(new)] = g }
    }

    /// Fenster austragen; ein dadurch leer gewordener Platz fällt weg (bewusst leere Plätze bleiben),
    /// eine Spalte nur aus leeren Plätzen ebenso
    @discardableResult
    public mutating func remove(_ id: Int) -> Bool {
        if wideOf(id) != nil {
            wide!.removeAll { $0.id == id }
            if wide!.isEmpty { wide = nil }
            return true
        }
        guard let (c, k) = locate(id) else { return false }
        columns[c][k].removeAll { $0 == id }
        if columns[c][k].isEmpty { columns[c].remove(at: k) }
        if columns[c].allSatisfy(\.isEmpty) { columns[c] = [] }
        weights?.removeValue(forKey: String(id))
        if weights?.isEmpty == true { weights = nil }
        return true
    }

    /// Gewicht eines Platzes: das seiner ersten gewichteten ID, sonst 1
    public func weight(_ slot: Slot) -> Double {
        slot.lazy.compactMap { self.weights?[String($0)] }.first ?? 1
    }

    /// waagrechte Grenzen der gegebenen (sichtbaren) Plätze als Anteile 0 … 1, n + 1 Werte
    public func rowEdges(_ slots: [Slot]) -> [Double] {
        let w = slots.map(weight), t = w.reduce(0, +)
        guard t > 0 else { return [0.0] + w.map { _ in 0 } }
        // jede Zeile mindestens minRow hoch: Gewichte gelten für die Spalte, wie sie gezogen wurde – kommt ein
        // ausgeblendetes Fenster zurück, würde eine schmal gezogene Zeile sonst noch schmaler
        let m = min(Self.minRow, 1 / Double(w.count))
        var f = w.map { $0 / t }, fixed = Set<Int>()
        while let i = f.indices.first(where: { !fixed.contains($0) && f[$0] < m - 1e-9 }) {
            fixed.insert(i)
            let rest = f.indices.filter { !fixed.contains($0) }, restW = rest.map { w[$0] }.reduce(0, +)
            let left = 1 - Double(fixed.count) * m
            for k in fixed { f[k] = m }
            for k in rest { f[k] = restW > 0 ? w[k] / restW * left : left / Double(rest.count) }
        }
        var e = [0.0], acc = 0.0
        for x in f { acc += x; e.append(acc) }
        e[e.count - 1] = 1
        return e
    }
    /// Zeilen werden nie niedriger als dieser Anteil der Spaltenhöhe
    public static let minRow = 0.08

    /// Gewichte der Plätze so setzen, dass sie die Höhenanteile `fractions` bekommen; die Summe der
    /// Gewichte bleibt, damit unsichtbare Plätze (ausgeblendete Fenster) im Verhältnis bleiben
    public mutating func setHeights(_ slots: [Slot], _ fractions: [Double]) {
        let total = slots.map(weight).reduce(0, +)
        var w = weights ?? [:]
        for (slot, f) in zip(slots, fractions) { for id in slot { w[String(id)] = f * total } }
        weights = w.isEmpty ? nil : w
    }

    /// Gewichte aller Fenster in Spalte c vergessen (wieder gleich hoch)
    public mutating func resetHeights(_ c: Int) {
        for id in columns[c].flatMap({ $0 }) { weights?.removeValue(forKey: String(id)) }
        if weights?.isEmpty == true { weights = nil }
    }

    /// Rechteck für Platz k von n in Spalte c auf der nutzbaren Fläche F, pixelgenau.
    /// Mindestbreite: außen bündig am Bildschirmrand, in der Mitte um die Spaltenmitte.
    public func rect(col c: Int, slot k: Int, of n: Int, in F: Rect, minWidth: Double = 0) -> Rect {
        rect(col: c, rows: (0...n).map { Double($0) / Double(n) }, slot: k, in: F, minWidth: minWidth)
    }

    /// wie oben, Platz k zwischen den waagrechten Grenzen rows[k] … rows[k + 1] (Anteile)
    public func rect(col c: Int, rows: [Double], slot k: Int, in F: Rect, minWidth: Double = 0, cols: Int = 1) -> Rect {
        let s = (lo: span(c).lo, hi: span(c + cols - 1).hi)
        var x0 = (F.x + s.lo * F.w).rounded(), x1 = (F.x + s.hi * F.w).rounded()
        let w = x1 - x0
        if minWidth > w {
            let ew = min(minWidth.rounded(.up), F.w)
            if c == 0 { x0 = F.x }
            else if c + cols - 1 == columns.count - 1 { x0 = F.x + F.w - ew }
            else { x0 = min(max(((x0 + x1) / 2 - ew / 2).rounded(), F.x), F.x + F.w - ew) }
            x1 = x0 + ew
        }
        let y0 = (F.y + rows[k] * F.h).rounded(), y1 = (F.y + rows[k + 1] * F.h).rounded()
        return Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }
}

/// Das ganze Layout: je Space-Schlüssel ("<space>" extern, "L<space>" Laptop) ein ScreenLayout.
/// Fenster, die in keinem Layout stehen, sind frei.
public struct LayoutModel: Codable, Equatable, Sendable {
    public var layouts: [String: ScreenLayout]
    /// Fenster, die per ↩ (Vollbild) oder ⌃⌥1/2 (anderer Bildschirm) ihren Platz verlassen haben: wo sie vorher
    /// standen – der Weg zurück per Taste stellt ihn wieder her
    public var places: [String: Place]?

    public struct Place: Codable, Equatable, Sendable {
        public var key: String, col: Int, slot: Int
        /// teilte die Fläche mit anderen (aufgelöste Mitte, MacBook-Spalte)
        public var shared: Bool
        public init(key: String, col: Int, slot: Int, shared: Bool) { self.key = key; self.col = col; self.slot = slot; self.shared = shared }
    }

    public init(layouts: [String: ScreenLayout] = [:]) { self.layouts = layouts }

    /// zwei Fenster tauschen ihre Plätze (Spalte, Platz, Breite, Höhe) – auch über Layouts hinweg; steht nur eins
    /// im Modell, nimmt das andere seinen Platz ein
    public mutating func swap(_ a: Int, _ b: Int) {
        for k in layouts.keys {
            layouts[k]!.replace(a, with: -1)
            layouts[k]!.replace(b, with: a)
            layouts[k]!.replace(-1, with: b)
        }
    }

    public func locate(_ id: Int) -> (key: String, col: Int, slot: Int)? {
        for key in layouts.keys.sorted() {
            if let (c, k) = layouts[key]!.locate(id) { return (key, c, k) }
        }
        return nil
    }

    public func contains(_ id: Int) -> Bool { locate(id) != nil }

    public mutating func remove(_ id: Int) {
        for key in layouts.keys where layouts[key]!.locate(id) != nil { layouts[key]!.remove(id) }
        forgetPlace(id)
    }

    public mutating func forgetPlace(_ id: Int) {
        places?.removeValue(forKey: String(id))
        if places?.isEmpty == true { places = nil }
    }

    /// aktueller Platz eines Fensters in einer Spalte (nicht für breite Fenster)
    public func place(of id: Int) -> Place? {
        guard let (key, c, k) = locate(id), k >= 0, let L = layouts[key] else { return nil }
        return Place(key: key, col: c, slot: k, shared: L.columns[c][k].count > 1)
    }

    public mutating func setPlace(_ id: Int, _ p: Place?) {
        guard let p else { return }
        var m = places ?? [:]
        m[String(id)] = p
        places = m
    }

    /// Platz eines Fensters merken, bevor es per Taste das Layout verlässt
    public mutating func remember(_ id: Int) { setPlace(id, place(of: id)) }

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
    /// Mindestbreite einzelner Fenster, überstimmt die der App (von Hand schmaler gezogen, z. B. Finder ohne Sidebar)
    public var windowMinWidths: [Int: Double] = [:]

    public init(displays: [Display], spaces: [Space], windows: [Window], focusID: Int?, builtinUUID: String,
                minWidths: [String: Double] = [:], ignored: Set<String> = [], existing: Set<Int>? = nil,
                windowMinWidths: [Int: Double] = [:]) {
        self.windowMinWidths = windowMinWidths
        self.displays = displays; self.spaces = spaces; self.windows = windows; self.focusID = focusID
        self.builtinUUID = builtinUUID; self.minWidths = minWidths; self.ignored = ignored; self.existing = existing
    }
}
