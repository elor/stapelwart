import Foundation

/// Ein Fenster an ein Rechteck setzen (globale Koordinaten, Ursprung oben links)
public struct Move: Equatable, Sendable, CustomStringConvertible {
    public var id: Int
    public var display: Int
    public var frame: Rect
    public init(_ id: Int, _ display: Int, _ frame: Rect) { self.id = id; self.display = display; self.frame = frame }
    public var description: String {
        "\(id) → \(Int(frame.x)),\(Int(frame.y)) \(Int(frame.w))×\(Int(frame.h)) (Bildschirm \(display))"
    }
}

public struct Outcome: Equatable, Sendable {
    public var moves: [Move] = []
    public var model: LayoutModel
    /// Begründungen fürs Log (Kante gezogen, Fenster frei, Laptop füllt …)
    public var notes: [String] = []
    public init(moves: [Move] = [], model: LayoutModel, notes: [String] = []) {
        self.moves = moves; self.model = model; self.notes = notes
    }
}

/// Rechnet auf dem Layoutmodell: Tasten und Ereignisse ändern das Modell, die Fensterrahmen folgen daraus.
/// Fenster werden nie aus ihrer Lage erraten – nur beim ersten Start (`adoptExisting`) und für neue
/// Fenster, die schon an einem Spaltenplatz erscheinen.
public struct Planner {
    public let scene: Scene
    public var model: LayoutModel
    /// automatisches Platzieren (place <App> <Aktion>): nur einsortieren, nie Breiten durchwechseln
    public var placing = false

    /// Bildschirm nach der Aktion für Fenster, die die Aktion auf einen anderen Bildschirm holt
    var override: [Int: Int] = [:]
    /// Rahmen außerhalb des Modells (Vollbild, Viertel, schwebend, Laptop füllt)
    var free: [Move] = []
    var notes: [String] = []

    let eps = 0.01
    /// Spalten werden nie schmaler als dieser Anteil
    public static let minColumn = 0.08

    public init(_ scene: Scene, _ model: LayoutModel) { self.scene = scene; self.model = model }

    // MARK: Grundgrößen

    func isBuiltin(_ d: Display) -> Bool {
        scene.builtinUUID.isEmpty ? (d.frame.x == 0 && d.frame.y <= 50) : d.uuid == scene.builtinUUID
    }

    func display(_ index: Int) -> Display? { scene.displays.first { $0.index == index } }
    func win(_ id: Int) -> Window? { scene.windows.first { $0.id == id } }
    var fw: Window? { scene.focusID.flatMap(win) }

    /// Zielbildschirm der Spaltentasten: erster nicht eingebauter, sonst der des Fokus
    var ext: Display {
        if let d = scene.displays.first(where: { !isBuiltin($0) }) { return d }
        if let f = fw, let d = display(f.display) { return d }
        return scene.displays[0]
    }
    var isExt: Bool { !isBuiltin(ext) }
    var land: Bool { ext.frame.w >= ext.frame.h }
    var laptopDisplay: Display? { scene.displays.first { isBuiltin($0) } }

    func spaceKey(_ displayIndex: Int) -> String {
        String(scene.spaces.first { $0.display == displayIndex && $0.visible }?.id ?? 0)
    }
    var key3: String { spaceKey(ext.index) }
    func key2(_ displayIndex: Int) -> String { "L" + spaceKey(displayIndex) }

    /// Bildschirm zu einem Layout-Schlüssel, nur für gerade sichtbare Spaces
    func displayOf(key: String) -> Display? {
        let raw = key.hasPrefix("L") ? String(key.dropFirst()) : key
        guard let sid = UInt64(raw), let sp = scene.spaces.first(where: { $0.id == sid && $0.visible }) else { return nil }
        return display(sp.display)
    }

    /// Schlüssel aller sichtbaren Layouts (je Bildschirm drei- und zweispaltig)
    var visibleKeys: [String] { scene.displays.flatMap { [spaceKey($0.index), key2($0.index)] } }

    func minw(_ id: Int) -> Double { win(id).flatMap { scene.minWidths[$0.app] } ?? 0 }

    func eligible(_ w: Window) -> Bool { w.visible && w.standard && w.closable && !scene.ignored.contains(w.app) }

    /// sichtbar auf Bildschirm d, so wie die Szene es zeigt
    func seen(_ id: Int, _ d: Int) -> Bool {
        guard let w = win(id) else { return false }
        return w.visible && !w.nativeFullscreen && w.display == d
    }

    /// sichtbar auf d nach der laufenden Aktion (geholte Fenster zählen auf ihrem Zielbildschirm)
    func after(_ id: Int, _ d: Int) -> Bool {
        if let o = override[id] { return o == d && win(id) != nil }
        return seen(id, d)
    }

    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < eps }

    // MARK: Geometrie aus dem Modell

    /// Plätze von Spalte c mit nur den sichtbaren IDs; Plätze nur aus unsichtbaren fallen weg,
    /// bewusst leere Plätze bleiben
    func visibleSlots(_ L: ScreenLayout, _ c: Int, _ d: Int, _ vis: (Int, Int) -> Bool) -> [Slot] {
        let vs: [Slot] = L.columns[c].compactMap { slot in
            if slot.isEmpty { return slot }
            let v = slot.filter { vis($0, d) }
            return v.isEmpty ? nil : v
        }
        return vs.allSatisfy(\.isEmpty) ? [] : vs
    }

    func occupied(_ L: ScreenLayout, _ c: Int, _ d: Int, _ vis: (Int, Int) -> Bool) -> Bool {
        L.columns[c].contains { $0.contains { vis($0, d) } }
    }

    struct ColSig: Equatable { var x0, x1: Double; var slots: [Slot]; var rows: [Double] }

    func colSig(_ L: ScreenLayout, _ c: Int, _ D: Display, _ vis: (Int, Int) -> Bool) -> ColSig {
        let r = L.rect(col: c, slot: 0, of: 1, in: D.frame)
        let vs = visibleSlots(L, c, D.index, vis)
        // Zeilengrenzen auf ganze Pixel, damit Rundungsrauschen nicht als Änderung zählt
        let rows = L.rowEdges(vs).map { ($0 * D.frame.h).rounded() }
        return ColSig(x0: r.x, x1: r.x + r.w, slots: vs, rows: rows)
    }

    /// Soll-Rechtecke aller sichtbaren Fenster eines Layouts
    func targets(_ key: String, _ vis: (Int, Int) -> Bool) -> [Int: Rect] {
        guard let L = model.layouts[key], let D = displayOf(key: key) else { return [:] }
        var out: [Int: Rect] = [:]
        for c in L.columns.indices {
            let vs = visibleSlots(L, c, D.index, vis), rows = L.rowEdges(vs)
            for (k, slot) in vs.enumerated() {
                for id in slot { out[id] = L.rect(col: c, rows: rows, slot: k, in: D.frame, minWidth: minw(id)) }
            }
        }
        return out
    }

    /// Soll-Rahmen eines Modellfensters (z. B. nach gelernter Mindestbreite neu setzen)
    public func target(of id: Int) -> Move? {
        guard let loc = model.locate(id), let D = displayOf(key: loc.key) else { return nil }
        let snap = self
        return targets(loc.key, { snap.seen($0, $1) })[id].map { Move(id, D.index, $0) }
    }

    static func close(_ a: Rect, _ b: Rect, _ tol: Double = 2) -> Bool {
        abs(a.x - b.x) <= tol && abs(a.y - b.y) <= tol && abs(a.w - b.w) <= tol && abs(a.h - b.h) <= tol
    }

    /// Verschiebungen für alle Spalten, deren Lage oder sichtbare Belegung sich gegenüber `before` geändert
    /// hat (force: alle Spalten). Fenster unveränderter Spalten werden nie zurückgezwungen.
    func relayout(from before: LayoutModel, _ visBefore: (Int, Int) -> Bool, _ visAfter: (Int, Int) -> Bool,
                  force: Bool = false) -> [Move] {
        let freeIDs = Set(free.map(\.id))
        var out: [Move] = []
        for key in visibleKeys {
            guard let L1 = model.layouts[key], let D = displayOf(key: key) else { continue }
            let L0 = before.layouts[key]
            for c in L1.columns.indices {
                let s1 = colSig(L1, c, D, visAfter)
                if !force, let L0, L0.columns.count == L1.columns.count, colSig(L0, c, D, visBefore) == s1 { continue }
                let rows = L1.rowEdges(s1.slots)
                for (k, slot) in s1.slots.enumerated() {
                    for id in slot where !freeIDs.contains(id) {
                        let r = L1.rect(col: c, rows: rows, slot: k, in: D.frame, minWidth: minw(id))
                        if let w = win(id), override[id] == nil, Planner.close(w.frame, r) { continue }
                        out.append(Move(id, D.index, r))
                    }
                }
            }
        }
        return out
    }

    // MARK: Erster Start: Modell aus der heutigen Geometrie erschließen

    /// Einmalig beim ersten Start: Grenzen aus dem alten Zwölftel-Zustand, Spaltenzugehörigkeit aus der Lage
    /// (30 px Toleranz wie früher), Reihenfolge von oben nach unten; gleich liegende Fenster teilen einen Platz.
    public mutating func adoptExisting(legacy: Data?) {
        let (m, unstacked) = LayoutModel.migrate(legacy)
        model = m
        var taken = Set<Int>()
        func infer(_ key: String, _ D: Display, _ fresh: ScreenLayout) {
            var L = model.layouts[key] ?? fresh
            let F = D.frame, tol = 30.0
            L.columns = L.columns.map { _ in [] }
            for c in L.columns.indices {
                var ws = scene.windows.filter { w in
                    guard !taken.contains(w.id), eligible(w), !w.nativeFullscreen, w.display == D.index else { return false }
                    let e = L.rect(col: c, slot: 0, of: 1, in: F, minWidth: minw(w.id))
                    return abs(w.frame.x - e.x) < tol && w.frame.w - e.w > -tol && w.frame.w - e.w < F.w / 24
                }
                ws.sort { $0.frame.y < $1.frame.y }
                var slots: [Slot] = [], last: Rect?
                for w in ws {
                    if let l = last, abs(l.y - w.frame.y) < tol, abs(l.h - w.frame.h) < tol { slots[slots.count - 1].append(w.id) }
                    else { slots.append([w.id]) }
                    last = w.frame
                    taken.insert(w.id)
                }
                // nicht aufgelöste Mitte: hintereinander liegende Fenster wieder einzeln stapeln
                if !L.isTwo && c == 1 && !unstacked.contains(key) { slots = slots.flatMap { $0.map { [$0] } } }
                L.columns[c] = slots
            }
            if !L.ids.isEmpty || model.layouts[key] != nil { model.layouts[key] = L }
        }
        for D in scene.displays where isBuiltin(D) { infer(key2(D.index), D, .two()) }
        if land && isExt { infer(key3, ext, .three()) }
    }
}
