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
    /// Layouts, die absichtlich geleert wurden (Laptop füllt den Bildschirm) – kein Fall für die Wiederherstellung
    public var cleared: Set<String> = []
    /// Klassifizierte Absichten dieses Laufs (fürs strukturierte Log – Stufe 1 des Event-Refactors)
    public var events: [Event] = []
    public init(moves: [Move] = [], model: LayoutModel, notes: [String] = [], cleared: Set<String> = [], events: [Event] = []) {
        self.moves = moves; self.model = model; self.notes = notes; self.cleared = cleared; self.events = events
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
    /// zuvor fokussiertes Fenster (für `swap`)
    public var partner: Int?

    /// Bildschirm nach der Aktion für Fenster, die die Aktion auf einen anderen Bildschirm holt
    var override: [Int: Int] = [:]
    /// Rahmen außerhalb des Modells (Vollbild, Viertel, schwebend, Laptop füllt)
    var free: [Move] = []
    var notes: [String] = []
    /// klassifizierte Absichten dieses Laufs (parallel zu notes, fürs strukturierte Log)
    var events: [Event] = []
    /// absichtlich geleerte Layouts (Laptop füllt)
    var cleared: Set<String> = []

    /// Toleranz im Anteil-Bereich: Breiten-Stufen (¼, ⅓ …) zählen als „schon auf dieser Breite“ –
    /// das Pendant zu Tol.atTarget, gemessen an Anteilen statt Pixeln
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
        scene.spaces.first { $0.display == displayIndex && $0.visible }?.layoutKey ?? "0"
    }
    var key3: String { spaceKey(ext.index) }
    func key2(_ displayIndex: Int) -> String { "L" + spaceKey(displayIndex) }

    /// Bildschirm zu einem Layout-Schlüssel, nur für gerade sichtbare Spaces
    func displayOf(key: String) -> Display? {
        let raw = key.hasPrefix("L") ? String(key.dropFirst()) : key
        guard let sp = scene.spaces.first(where: { $0.layoutKey == raw && $0.visible }) else { return nil }
        return display(sp.display)
    }

    /// Layout gehört zu einem Bildschirm, der gerade gar nicht angeschlossen ist (stabiler Schlüssel mit UUID)
    /// Bildschirm d zeigt gerade ein Vollbild-Space (oder wechselt dorthin)
    func showsFullscreen(_ d: Int) -> Bool { scene.spaces.contains { $0.display == d && $0.visible && $0.fullscreen } }

    /// der Bildschirm eines Layout-Schlüssels zeigt gerade ein Vollbild-Space: sein Schreibtisch ist nur verdeckt
    func coveredByFullscreen(_ key: String) -> Bool {
        let raw = key.hasPrefix("L") ? String(key.dropFirst()) : key
        guard let hash = raw.firstIndex(of: "#") else { return false }
        let uuid = String(raw[..<hash])
        return scene.displays.first { $0.uuid == uuid }.map { showsFullscreen($0.index) } ?? false
    }

    func detached(_ key: String) -> Bool {
        let raw = key.hasPrefix("L") ? String(key.dropFirst()) : key
        guard let hash = raw.firstIndex(of: "#") else { return false }
        let uuid = String(raw[..<hash])
        return !scene.displays.contains { $0.uuid == uuid }
    }

    /// Layouts unter alter Space-ID auf den stabilen Schlüssel umbenennen (einmalig nach dem Umstieg)
    public mutating func migrateSpaceKeys() {
        for sp in scene.spaces {
            guard let k = sp.key else { continue }
            for prefix in ["", "L"] where model.layouts[prefix + k] == nil {
                if let L = model.layouts.removeValue(forKey: prefix + String(sp.id)) {
                    model.layouts[prefix + k] = L
                    notes.append("Layout \(prefix)\(sp.id) heißt jetzt \(prefix)\(k)")
                }
            }
        }
        // leere Layouts unter alten Space-IDs (von früheren Verbindungen des Monitors) wegräumen
        guard scene.spaces.contains(where: { $0.key != nil }) else { return }
        for key in model.layouts.keys where key.drop(while: { $0 == "L" }).allSatisfy(\.isNumber) && model.layouts[key]!.ids.isEmpty {
            model.layouts.removeValue(forKey: key)
        }
    }

    /// Schlüssel aller sichtbaren Layouts (je Bildschirm drei- und zweispaltig)
    var visibleKeys: [String] { scene.displays.flatMap { [spaceKey($0.index), key2($0.index)] } }

    func minw(_ id: Int) -> Double { scene.windowMinWidths[id] ?? win(id).flatMap { scene.minWidths[$0.app] } ?? 0 }

    /// freies Fenster, das beim Ziehen Ablagezonen bekommt: wie beim automatischen Einsortieren (Standardfenster,
    /// Größe änderbar, nicht ignoriert, kein natives Vollbild)
    public func adoptable(_ id: Int) -> Bool {
        guard let w = win(id) else { return false }
        return eligible(w) && w.resizable && !w.nativeFullscreen
    }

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
        for (id, r) in wideRects(L, D, vis) { out[id] = r }
        return out
    }

    /// breite Fenster: volle Höhe über ihre Spalten
    func wideRects(_ L: ScreenLayout, _ D: Display, _ vis: (Int, Int) -> Bool) -> [Int: Rect] {
        var out: [Int: Rect] = [:]
        for w in L.wide ?? [] where vis(w.id, D.index) {
            out[w.id] = L.rect(col: w.col, rows: [0, 1], slot: 0, in: D.frame, minWidth: minw(w.id), cols: w.cols)
        }
        return out
    }

    /// Soll-Rahmen eines Modellfensters (z. B. nach gelernter Mindestbreite neu setzen)
    public func target(of id: Int) -> Move? {
        guard let loc = model.locate(id), let D = displayOf(key: loc.key) else { return nil }
        let snap = self
        return targets(loc.key, { snap.seen($0, $1) })[id].map { Move(id, D.index, $0) }
    }

    /// Spalten, deren Belegung sich gegenüber `before` geändert hat (Fenster dazu, weg, umsortiert), teilen
    /// ihre Höhe wieder gleich – nach Tasten und nach dem Ablegen eines gezogenen Fensters
    /// Eine freie Hälfte gibt es nur neben genau einem sichtbaren Fenster: stehen zwei oder mehr in der Spalte
    /// (dazugelegt, wieder eingeblendet, abgelegt), verschwindet sie und die Fenster teilen die Höhe
    mutating func closeFreeHalves(_ vis: (Int, Int) -> Bool) {
        for key in visibleKeys {
            guard let D = displayOf(key: key), let L = model.layouts[key] else { continue }
            for c in L.columns.indices where L.columns[c].contains(where: \.isEmpty)
                && visibleSlots(L, c, D.index, vis).filter({ !$0.isEmpty }).count > 1 {
                model.layouts[key]!.columns[c] = L.columns[c].filter { !$0.isEmpty }
            }
        }
    }

    mutating func resetChangedHeights(from before: LayoutModel) {
        for key in model.layouts.keys {
            guard let L0 = before.layouts[key], L0.columns.count == model.layouts[key]!.columns.count else { continue }
            for c in L0.columns.indices where L0.columns[c] != model.layouts[key]!.columns[c] {
                model.layouts[key]!.resetHeights(c)
            }
        }
    }

    /// Tasten setzen feste Anteile (¼, ⅓ …) ohne Blick auf eine gezogene Nachbargrenze: wird dadurch eine Spalte
    /// schmaler als `minColumn`, gibt die nicht gesetzte Grenze nach (die gesetzte bleibt, soweit möglich)
    mutating func keepColumnsWide(from before: LayoutModel) {
        for key in model.layouts.keys {
            guard let b0 = before.layouts[key]?.bounds, let b1 = model.layouts[key]?.bounds, b0.count == b1.count, b0 != b1,
                  let k = b1.indices.first(where: { b1[$0] != b0[$0] }) else { continue }
            model.layouts[key]!.bounds = Planner.spread(b1, keep: k)
        }
    }

    /// Grenzen so verschieben, dass jede Spalte mindestens `minColumn` breit ist; Grenze k bleibt, wenn es geht
    public static func spread(_ b: [Double], keep k: Int) -> [Double] {
        var b = b
        let m = minColumn, n = b.count
        for i in stride(from: k - 1, through: 0, by: -1) { b[i] = min(b[i], b[i + 1] - m) }
        for i in (k + 1)..<max(n, k + 1) { b[i] = max(b[i], b[i - 1] + m) }
        b[0] = max(b[0], m)
        for i in 1..<max(n, 1) { b[i] = max(b[i], b[i - 1] + m) }
        b[n - 1] = min(b[n - 1], 1 - m)
        for i in stride(from: n - 2, through: 0, by: -1) { b[i] = min(b[i], b[i + 1] - m) }
        return b
    }

    /// Gleich bis auf Rundung: jede Größe weicht um höchstens einen Pixel ab. Zwei gültige
    /// Rundungen derselben Exaktgeometrie streuen höchstens so weit (floor/round/ceil), und AX
    /// meldet ganze Punkte – ein Rahmen, der hierher passt, steht an seinem Soll.
    public static func near(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1 && abs(a.w - b.w) <= 1 && abs(a.h - b.h) <= 1
    }

    /// Gleich mit benannter Toleranz – für Vergleiche, die eine andere Entscheidung beantworten
    /// (z. B. Tol.samePlace). Der Soll-Vergleich von Rechtecken heißt `near` und kennt die Rundung.
    static func close(_ a: Rect, _ b: Rect, _ tol: Double) -> Bool {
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
                        if let w = win(id), override[id] == nil, Planner.near(w.frame, r) { continue }
                        out.append(Move(id, D.index, r))
                    }
                }
            }
            let w1 = wideRects(L1, D, visAfter)
            if force || L0.map({ wideRects($0, D, visBefore) }) != w1 {
                for (id, r) in w1.sorted(by: { $0.key < $1.key }) where !freeIDs.contains(id) {
                    if let w = win(id), override[id] == nil, Planner.near(w.frame, r) { continue }
                    out.append(Move(id, D.index, r))
                }
            }
        }
        return out
    }

    // MARK: Modell aus der Geometrie erschließen (erster Start, verlorenes Modell)

    /// Einmalig beim ersten Start (oder wenn das gespeicherte Modell fehlt/unlesbar ist): Grenzen aus dem alten
    /// Zwölftel-Zustand bzw. den Fensterkanten, Spaltenzugehörigkeit aus der Lage
    public mutating func adoptExisting(legacy: Data?) {
        let (m, unstacked) = LayoutModel.migrate(legacy)
        model = m
        for key in recoverableKeys { recover(key, stackCenter: !unstacked.contains(key)) }
    }

    /// Layouts mit mindestens einem sichtbaren Fenster – nach der Szene oder, mit `previous`, nach der
    /// Sichtbarkeit beim letzten Abgleich
    public func occupiedLayouts(previous: [Int: Int]? = nil) -> Set<String> {
        Set(recoverableKeys.filter { key in
            guard let D = displayOf(key: key), let L = model.layouts[key] else { return false }
            return L.ids.contains { id in previous.map { $0[id] == D.index } ?? seen(id, D.index) }
        })
    }

    /// Layouts, die Stapelwart auf den sichtbaren Bildschirmen führt: Laptop zweispaltig, extern dreispaltig
    var recoverableKeys: [String] {
        scene.displays.filter(isBuiltin).map { key2($0.index) } + (land && isExt ? [key3] : [])
    }

    /// Sicherheitsnetz: steht auf einem sichtbaren Bildschirm kein Fenster mehr im Modell, liegen dort aber Fenster
    /// genau an Spaltenplätzen (Modell verloren, Neustart mit neuen Fenster-IDs, fälschlich freigegeben), wird das
    /// Modell nach bestem Wissen aus diesen Fenstern wiederhergestellt
    /// - only: nur diese Layouts (nach einem Abgleich: die gerade alle sichtbaren Fenster verloren haben);
    ///   nil = alle (Start des Dienstes). Sonst würde jedes freie Fenster, das zufällig bündig am Rand liegt
    ///   (macOS-Kacheln), in eine Spalte geholt.
    public mutating func recoverLost(only: Set<String>? = nil) -> Outcome {
        let before = model
        for key in recoverableKeys where only?.contains(key) ?? true {
            guard let D = displayOf(key: key) else { continue }
            if let L = model.layouts[key], L.ids.contains(where: { seen($0, D.index) }) { continue }
            if recover(key, stackCenter: true) {
                notes.append("modell wiederhergestellt aus den Fensterlagen: \(key)")
            }
        }
        let snap = self
        let vis: (Int, Int) -> Bool = { snap.seen($0, $1) }
        return Outcome(moves: model == before ? [] : relayout(from: before, vis, vis), model: model, notes: notes)
    }

    /// Fenster liegt in Spalte c von L auf D: x deckt sich mit der Spalte, die Breite weicht um höchstens
    /// einen 24stel Bildschirm ab (breiter gehört die nächste Spalte oder spannt über zwei). Übernahme und
    /// Erschließen aus der Geometrie.
    func matchesColumn(_ frame: Rect, _ L: ScreenLayout, _ D: Display, _ c: Int, minWidth: Double) -> Bool {
        let e = L.rect(col: c, slot: 0, of: 1, in: D.frame, minWidth: minWidth)
        return abs(frame.x - e.x) < Tol.inColumn && frame.w - e.w > -Tol.inColumn && frame.w - e.w < D.frame.w / 24
    }

    /// Layout `key` aus freien Fenstern erschließen: Grenzen aus den Kanten der Fenster am linken/rechten Rand
    /// (sonst gespeichert bzw. Standard), Spalte aus der Lage (Toleranz `Tol.inColumn`), Plätze von oben nach
    /// unten, gleich liegende Fenster teilen einen Platz, Höhen wie vorgefunden. true = mindestens ein Fenster
    /// aufgenommen.
    @discardableResult
    mutating func recover(_ key: String, stackCenter: Bool) -> Bool {
        guard let D = displayOf(key: key) else { return false }
        let F = D.frame, tol = Tol.inColumn, m = Planner.minColumn
        var L = model.layouts[key] ?? (key.hasPrefix("L") ? .two() : .three())
        let free = scene.windows.filter {
            eligible($0) && $0.resizable && !$0.nativeFullscreen && $0.display == D.index && !model.contains($0.id)
                && $0.frame.h > 0.2 * F.h
        }
        // Grenzen aus Fensterkanten; Fenster mit Mindestbreite verraten ihre Spalte nicht
        func median(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.sorted()[a.count / 2] }
        let maxW = L.isTwo ? 0.9 : 0.5
        let plain = free.filter { $0.frame.w < maxW * F.w && !(minw($0.id) > 0 && $0.frame.w <= minw($0.id) + Tol.atTarget) }
        let atLeft = plain.filter { abs($0.frame.x - F.x) < tol }.map { ($0.frame.x + $0.frame.w - F.x) / F.w }
        let atRight = plain.filter { abs($0.frame.x + $0.frame.w - F.x - F.w) < tol }.map { ($0.frame.x - F.x) / F.w }
        var b = L.bounds
        if L.isTwo {
            if let v = median(atLeft) ?? median(atRight) { b = [v] }
        } else {
            if let v = median(atLeft) { b[0] = v }
            if let v = median(atRight) { b[1] = v }
        }
        if b.first! >= m && b.last! <= 1 - m && zip(b, b.dropFirst()).allSatisfy({ $1 - $0 >= m }) { L.bounds = b }

        var taken = Set<Int>(), cols = L.columns.map { _ in [Slot]() }, heights = [[Double]](repeating: [], count: L.columns.count)
        for c in L.columns.indices {
            var ws = free.filter { w in
                guard !taken.contains(w.id) else { return false }
                return matchesColumn(w.frame, L, D, c, minWidth: minw(w.id))
            }
            ws.sort { $0.frame.y < $1.frame.y }
            var last: Rect?
            for w in ws {
                if let l = last, abs(l.y - w.frame.y) < tol, abs(l.h - w.frame.h) < tol { cols[c][cols[c].count - 1].append(w.id) }
                else { cols[c].append([w.id]); heights[c].append(w.frame.h) }
                last = w.frame
                taken.insert(w.id)
            }
            // nicht aufgelöste Mitte: hintereinander liegende Fenster wieder einzeln stapeln
            if !L.isTwo && c == 1 && stackCenter && cols[c].contains(where: { $0.count > 1 }) {
                cols[c] = cols[c].flatMap { $0.map { [$0] } }
                heights[c] = []
            }
        }
        guard !taken.isEmpty else { return false }
        L.columns = cols
        L.weights = nil
        for c in L.columns.indices where L.columns[c].count > 1 && heights[c].count == L.columns[c].count {
            let t = heights[c].reduce(0, +)
            if heights[c].contains(where: { abs($0 - t / Double(heights[c].count)) > tol }) {
                L.setHeights(L.columns[c], heights[c].map { $0 / t })
            }
        }
        model.layouts[key] = L
        return true
    }
}
