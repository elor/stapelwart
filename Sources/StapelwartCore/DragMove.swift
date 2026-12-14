import Foundation

extension Planner {
    /// Spaltenfenster id wird an der Titelleiste gezogen, Zeiger bei (x, y): das Modell so umbauen, als wäre es
    /// dort abgelegt, und die übrigen Fenster nachziehen.
    /// - shown: Modell der zuletzt gezeigten Vorschau (nil = noch keine) – nur was sich dagegen ändert, wird bewegt
    /// - drop: false = Vorschau während des Ziehens (das gezogene Fenster selbst nie bewegen);
    ///   true = losgelassen (das Fenster rastet an seinem Platz ein)
    /// - placed: false = unter dem Zeiger liegt kein Spaltenlayout – das Modell bleibt, der Abgleich gibt
    ///   das Fenster frei
    /// - float: Escape beim Ziehen – keine Ablagezonen, das Fenster verlässt seine Spalte, die schließt ihre Lücke
    /// - adopt: auch ein freies Fenster einsortieren (eines, das per Escape frei wurde, bekommt beim nächsten Ziehen
    ///   wieder Ablagezonen)
    /// nil = Fenster nicht im Modell (freie Fenster bleiben beim Ziehen frei).
    public mutating func dragMove(_ id: Int, x: Double, y: Double, shown: LayoutModel? = nil,
                                  drop: Bool, float: Bool = false, adopt: Bool = false) -> (outcome: Outcome, placed: Bool)? {
        guard model.contains(id) || (adopt && !float), win(id) != nil else { return nil }
        let base = model
        let snap = self
        // vorher stand das gezogene Fenster dort, wo das Modell es führt – auch wenn es jetzt schon über einem
        // anderen Bildschirm hängt; sonst schließt die alte Spalte ihre Lücke nicht
        func visible(in m: LayoutModel) -> (Int, Int) -> Bool {
            let home = m.locate(id).flatMap { snap.displayOf(key: $0.key)?.index }
            return { i, d in i == id && home != nil ? d == home : snap.seen(i, d) }
        }
        // verglichen wird mit der zuletzt gezeigten Vorschau, sonst mit dem Stand vor dem Ziehen – jeweils mit dem
        // gezogenen Fenster dort, wo das verglichene Modell es führt
        let visBefore = visible(in: base), visShown = visible(in: shown ?? base)
        if float {
            model.remove(id)
            notes.append("\(id): Escape beim Ziehen → frei")
        }
        let placed = float ? false : dropInto(id, x, y)
        if placed {
            let dropped = self
            closeFreeHalves { dropped.after($0, $1) }
            resetChangedHeights(from: base)
        }
        let after = self
        let visAfter: (Int, Int) -> Bool = { after.after($0, $1) }
        if placed { laptopFill(base, visBefore, visAfter) }
        var moves = relayout(from: shown ?? base, visShown, visAfter)
        // losgelassen: auch gegen den Stand vor dem Ziehen prüfen, falls eine Vorschau nicht ankam
        if drop, shown != nil { moves += relayout(from: base, visBefore, visAfter) }
        moves += free
        var seenIDs = Set<Int>()
        moves = moves.reversed().filter { $0.id != id && seenIDs.insert($0.id).inserted }.reversed()
        if drop, placed, let loc = model.locate(id), let D = displayOf(key: loc.key), let r = targets(loc.key, visAfter)[id] {
            moves.insert(Move(id, D.index, r), at: 0)
        }
        return (Outcome(moves: moves, model: model, notes: notes), placed)
    }

    /// Wo das gezogene Fenster landen würde, wenn es jetzt am Punkt abgelegt wird (für Platzhalter und Zielgröße
    /// beim Ziehen); nil = dort ist kein Spaltenlayout
    public func dropTarget(_ id: Int, x: Double, y: Double, adopt: Bool = false) -> Move? {
        var p = self
        let base = p.model
        guard base.contains(id) || adopt, p.dropInto(id, x, y), let loc = p.model.locate(id), let D = p.displayOf(key: loc.key) else { return nil }
        p.resetChangedHeights(from: base)
        let q = p
        return q.targets(loc.key, { q.after($0, $1) })[id].map { Move(id, D.index, $0) }
    }

    /// Vorschau `shown` zurücknehmen: alle Fenster wieder dorthin, wo das Modell sie führt
    public func restore(from shown: LayoutModel, _ vis: (Int, Int) -> Bool) -> [Move] {
        relayout(from: shown, vis, vis)
    }

    /// Bildschirm unter dem Punkt, sonst der nächstgelegene (Zeiger in der Menüleiste, im Dock)
    func displayAt(_ x: Double, _ y: Double) -> Display? {
        func dist(_ F: Rect) -> Double {
            let dx = max(F.x - x, 0, x - F.x - F.w), dy = max(F.y - y, 0, y - F.y - F.h)
            return dx + dy
        }
        return scene.displays.min { dist($0.frame) < dist($1.frame) }
    }

    /// Fenster id in die Spalte unter dem Punkt einsortieren:
    /// - freier Platz unter dem Zeiger → den füllen
    /// - Fläche mit mehreren Fenstern (aufgelöste Mitte) oder Laptop-Spalte mit einer Fläche → vorn dazu
    /// - sonst: obere Hälfte eines Fensters → darüber, untere → darunter
    /// - Laptop, das Fenster war allein in seiner Spalte → die Spalten tauschen, Breiten wandern mit
    /// false = kein Spaltenlayout unter dem Punkt.
    mutating func dropInto(_ id: Int, _ x: Double, _ y: Double) -> Bool {
        guard let D = displayAt(x, y) else { return false }
        let builtin = isBuiltin(D)
        guard builtin || (isExt && land && D.index == ext.index) else { return false }
        let key = builtin ? key2(D.index) : key3
        var L = model.layouts[key] ?? (builtin ? .two() : .three())
        let F = D.frame
        let fx = (x - F.x) / F.w
        let c = L.bounds.filter { fx >= $0 }.count
        let snap = self
        let vis: (Int, Int) -> Bool = { $0 != id && snap.seen($0, $1) }
        let src = model.locate(id)
        let inColumn = src?.key == key && L.wideOf(id) == nil ? src : nil   // als Spaltenfenster in diesem Layout
        let same = inColumn?.col == c

        // Laptop: allein in der Spalte auf die andere Seite gezogen → Spalten tauschen
        if L.isTwo, let s = inColumn, s.col != c, !occupied(L, s.col, D.index, vis) {
            L.columns.swapAt(0, 1)
            L.bounds = [1 - L.bounds[0]]
            model.layouts[key] = L
            return true
        }

        var ownShared: Int?          // eigener Platz, den es mit anderen sichtbaren Fenstern teilte (gleiche Spalte)
        if same, let k = inColumn?.slot {
            L.columns[c][k].removeAll { $0 == id }
            if L.columns[c][k].contains(where: { vis($0, D.index) }) { ownShared = k }
            // eigene Lücke ist kein freier Platz – außer die Spalte hielt eine freie Hälfte: dann bleibt sie eine,
            // das Fenster wechselt nur die Hälfte
            else if L.columns[c][k].isEmpty, L.columns[c].contains(where: { !$0.isEmpty }) { L.columns[c].remove(at: k) }
        } else {
            model.layouts[key] = L
            model.remove(id)
            L = model.layouts[key]!
        }

        // sichtbare Plätze der Zielspalte mit ihrem Index in der ganzen Spalte
        var entries: [(i: Int, slot: Slot)] = []
        for (i, s) in L.columns[c].enumerated() {
            if s.isEmpty { entries.append((i, s)); continue }
            let v = s.filter { vis($0, D.index) }
            if !v.isEmpty { entries.append((i, v)) }
        }
        if entries.isEmpty {
            L.columns[c].insert([id], at: 0)
        } else {
            let rows = L.rowEdges(entries.map(\.slot))
            let fy = min(max((y - F.y) / F.h, 0), 1)
            let j = entries.indices.last { rows[$0] <= fy } ?? 0
            let (i, slot) = entries[j]
            if slot.isEmpty || i == ownShared || slot.count > 1 || (L.isTwo && entries.count == 1) {
                L.columns[c][i].insert(id, at: 0)
            } else {
                // der Bereich unter dem Zeiger nach dem Einsortieren: n + 1 gleich hohe Plätze (freie Hälften
                // gelten nur, solange niemand einzieht)
                let filled = entries.filter { !$0.slot.isEmpty }
                let k = min(Int(fy * Double(filled.count + 1)), filled.count)
                L.columns[c].insert([id], at: k < filled.count ? filled[k].i : filled[filled.count - 1].i + 1)
                L.columns[c].removeAll(where: \.isEmpty)
            }
        }
        model.layouts[key] = L
        if win(id)?.display != D.index { override[id] = D.index }
        return true
    }
}
