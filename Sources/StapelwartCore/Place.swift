import Foundation

/// `place <spalte> [top|bottom|N]`: ein Fenster gezielt an einen Platz legen (für Skripte und Assistenten) –
/// idempotent, ohne „nochmal gedrückt“-Semantik der Tasten.
public struct PlaceTarget: Equatable, Sendable {
    public enum Column: String, Sendable, CaseIterable { case left, center, right, macLeft = "mac-left", macRight = "mac-right" }
    public enum Position: Equatable, Sendable { case top, bottom, index(Int), none }
    public var column: Column
    public var position: Position
    public var onMacBook: Bool { column == .macLeft || column == .macRight }
    public init(column: Column, position: Position) { self.column = column; self.position = position }

    /// Wörter nach `place`; nil = nicht lesbar
    public static func parse(_ words: [String]) -> PlaceTarget? {
        guard let first = words.first, let c = Column(rawValue: first.lowercased()), words.count <= 2 else { return nil }
        guard words.count == 2 else { return PlaceTarget(column: c, position: .none) }
        let p: Position
        switch words[1].lowercased() {
        case "top": p = .top
        case "bottom": p = .bottom
        default:
            guard let n = Int(words[1]), n >= 1 else { return nil }
            p = .index(n)
        }
        if c == .macLeft || c == .macRight, case .index(let n) = p, n > 2 { return nil }
        return PlaceTarget(column: c, position: p)
    }

    public static let usage = "place left|center|right [top|bottom|N] | place mac-left|mac-right [top|bottom|1|2]"
}

/// Wo ein Fenster im Layout liegt (für --status --json und --send --wait)
public struct PlaceInfo: Equatable, Sendable {
    public var display: Int
    /// left, center, right, mac-left, mac-right; breit: left+center, center+right
    public var column: String
    /// 1-basiert über die sichtbaren Plätze der Spalte; 0 = breit (über zwei Spalten)
    public var slot: Int
    public var slots: Int
    /// teilt seinen Platz mit anderen Fenstern (aufgelöste Mitte, MacBook-Spalte)
    public var shared: Bool
    /// Soll-Rahmen
    public var frame: Rect?
    public init(display: Int, column: String, slot: Int, slots: Int, shared: Bool, frame: Rect?) {
        self.display = display; self.column = column; self.slot = slot; self.slots = slots; self.shared = shared; self.frame = frame
    }
}

extension Planner {
    /// Fehler, bevor `place` ausgeführt wird (nil = ausführbar)
    public func placeProblem(_ t: PlaceTarget) -> String? {
        if t.onMacBook { return laptopDisplay == nil ? "kein MacBook-Bildschirm" : nil }
        guard isExt else { return "kein externer Bildschirm" }
        return land ? nil : "externer Bildschirm steht hochkant"
    }

    mutating func place(_ f: Window, _ t: PlaceTarget) {
        guard placeProblem(t) == nil else { return }
        if t.onMacBook { placeMac(f, t.column == .macLeft ? 0 : 1, t.position); return }
        let c = t.column == .left ? 0 : t.column == .center ? 1 : 2
        let key = key3, E = ext
        var L = model.layouts[key] ?? .three()
        // gefüllte sichtbare Plätze der Spalte ohne das Fenster selbst – eine aufgelöste Mitte zählt gestapelt
        let snap = self
        let vis: (Int, Int) -> Bool = { $0 != f.id && snap.seen($0, $1) }
        var split = L
        split.columns[c] = split.columns[c].flatMap { $0.count > 1 ? $0.map { [$0] } : [$0] }
        let others = visibleSlots(split, c, E.index, vis).filter { !$0.isEmpty }
        let want: Int
        switch t.position {
        case .top: want = 0
        case .bottom, .none: want = others.count
        case .index(let n): want = min(n - 1, others.count)
        }
        // schon dort (eigener Platz, sichtbar)? nichts tun
        if let loc = L.locate(f.id), L.wideOf(f.id) == nil, loc.col == c, seen(f.id, E.index) {
            let mine = visibleSlots(L, c, E.index, seen).filter { !$0.isEmpty }
            if let k = mine.firstIndex(where: { $0.contains(f.id) }), mine[k] == [f.id], k == want { return }
        }
        model.remove(f.id)
        L = model.layouts[key] ?? .three()
        if !othersVisible(L, E.index, except: f.id) { L.bounds = ScreenLayout.threeDefault }
        L.columns[c] = L.columns[c].flatMap { $0.count > 1 ? $0.map { [$0] } : [$0] }   // aufgelöste Mitte neu stapeln
        // Index in der ganzen Spalte: vor dem want-ten gefüllten sichtbaren Platz, sonst hinter den letzten
        let filled = L.columns[c].indices.filter { i in L.columns[c][i].contains { vis($0, E.index) } }
        if want < filled.count {
            L.columns[c].insert([f.id], at: filled[want])
        } else if let last = filled.last {
            L.columns[c].insert([f.id], at: last + 1)
        } else {
            L.columns[c] = [[f.id]] + L.columns[c].filter { !$0.isEmpty }   // leere Spalte: volle Höhe
        }
        model.layouts[key] = L
        if f.display != E.index { override[f.id] = E.index }
    }

    mutating func placeMac(_ f: Window, _ c: Int, _ pos: PlaceTarget.Position) {
        guard let D = laptopDisplay else { return }
        let key = key2(D.index)
        if f.display != D.index { override[f.id] = D.index }
        guard pos != .none else {
            let was = placing
            placing = true
            laptop(f, D, c)
            placing = was
            return
        }
        let r: Int
        switch pos { case .top: r = 0; case .bottom: r = 1; case .index(let n): r = n - 1; case .none: r = 0 }
        if let L = model.layouts[key], let loc = L.locate(f.id), loc.col == c, L.columns[c].count == 2, L.columns[c][r] == [f.id] { return }
        model.remove(f.id)
        var L = model.layouts[key] ?? .two()
        let others = L.columns[c].flatMap { $0 }
        L.columns[c] = r == 0 ? [[f.id], others] : [others, [f.id]]
        model.layouts[key] = L
    }

    /// Wo Fenster id im Layout liegt (sichtbare Plätze, Soll-Rahmen); nil = frei
    public func placeOf(_ id: Int) -> PlaceInfo? {
        guard let loc = model.locate(id), let L = model.layouts[loc.key], let D = displayOf(key: loc.key) else { return nil }
        let names = L.isTwo ? ["mac-left", "mac-right"] : ["left", "center", "right"]
        let frame = target(of: id)?.frame
        if let w = L.wideOf(id) {
            return PlaceInfo(display: D.index, column: names[w.col] + "+" + names[w.col + w.cols - 1], slot: 0, slots: 0, shared: false, frame: frame)
        }
        let snap = self
        let vs = visibleSlots(L, loc.col, D.index, { i, d in i == id || snap.seen(i, d) })
        let k = vs.firstIndex { $0.contains(id) } ?? loc.slot
        return PlaceInfo(display: D.index, column: names[loc.col], slot: k + 1, slots: vs.count, shared: (vs.indices.contains(k) ? vs[k].count : 1) > 1, frame: frame)
    }
}
