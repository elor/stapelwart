import Foundation

extension Planner {
    /// Abgleich nach Ereignissen (Fenster zu, ausgeblendet, verschoben, Bildschirmwechsel, Kante gezogen).
    /// - previous: beim letzten Abgleich sichtbare Fenster → Bildschirm
    /// - settling: gerade von Stapelwart gesetzte Fenster (Rahmen noch unterwegs) – nicht bewerten
    /// - baseline: zuletzt bestätigter Rahmen je Fenster; Abweichungen davon sind Nutzeränderungen
    /// - touched: Fenster, für die macOS seit dem letzten Abgleich „verschoben/Größe geändert“ gemeldet hat;
    ///   nur sie können vom Nutzer verändert sein (nil = alle prüfen). Fenster, die beim Space-Wechsel
    ///   hereingleiten, melden nichts und werden so nicht fälschlich frei.
    /// - apps: zuletzt bekannte App je Fenster (aus der Buchführung); geschlossen ist, kommt die Szene nicht mehr
    ///   nach, das Ereignis braucht aber den Namen
    public mutating func reconcile(previous: [Int: Int], settling: Set<Int> = [], baseline: [Int: Rect] = [:],
                                   touched: Set<Int>? = nil, apps: [Int: String] = [:]) -> Outcome {
        let before = model
        let visBefore: (Int, Int) -> Bool = { id, d in previous[id] == d }
        let snap = self   // Kopie: Sichtbarkeit hängt nur an der Szene
        let visNow: (Int, Int) -> Bool = { id, d in snap.seen(id, d) }

        // Soll vor diesem Abgleich (alte Sichtbarkeit) – Ersatz, wenn ein Fenster noch keinen Basisrahmen hat
        var priorTargets: [Int: Rect] = [:]
        for key in visibleKeys { priorTargets.merge(targets(key, visBefore)) { a, _ in a } }

        // 0. Tab-Wechsel: native Tabs sind je ein eigenes Fenster, sichtbar ist nur das gewählte. Verschwindet ein
        //    Modellfenster und taucht an genau seiner Stelle ein neues derselben App auf, übernimmt es dessen Platz –
        //    sonst gälte die Spalte als leer (Laptop: die andere füllte den Bildschirm)
        for key in visibleKeys {
            guard let D = displayOf(key: key), model.layouts[key] != nil else { continue }
            for id in model.layouts[key]!.ids where previous[id] == D.index && !seen(id, D.index) {
                guard let ref = baseline[id] ?? priorTargets[id], let app = win(id)?.app ?? scene.windows.first(where: {
                    previous[$0.id] == nil && eligible($0) && !model.contains($0.id) && $0.display == D.index && sameFrame($0.frame, ref)
                })?.app else { continue }
                guard let tab = scene.windows.first(where: {
                    $0.app == app && previous[$0.id] == nil && eligible($0) && !$0.nativeFullscreen && !model.contains($0.id)
                        && $0.display == D.index && sameFrame($0.frame, ref)
                }) else { continue }
                model.layouts[key]!.replace(id, with: tab.id)
                notes.append("\(id) \(app): Tab gewechselt → \(tab.id) übernimmt den Platz")
                events.append(.tabSwitched(from: id, to: tab.id, app: app))
            }
        }

        if let ex = scene.existing { for id in (model.places ?? [:]).keys.compactMap(Int.init) where !ex.contains(id) { model.forgetPlace(id) } }

        migrateSpaceKeys()

        // 1. Austragen: geschlossen, oder sichtbar auf einem anderen Bildschirm/Space als sein Layout
        //    (nicht, wenn der Bildschirm des Layouts abgesteckt ist: macOS hat seine Fenster nur geparkt; nicht,
        //    solange ein Vollbild-Space den Schreibtisch verdeckt: beim Wechsel sind seine Fenster noch zu sehen)
        for key in model.layouts.keys.sorted() {
            let D = displayOf(key: key)
            let covered = coveredByFullscreen(key)
            for id in model.layouts[key]!.ids {
                if let ex = scene.existing, !ex.contains(id) {
                    model.layouts[key]!.remove(id)
                    events.append(.closed(id: id, app: win(id)?.app ?? apps[id] ?? "?"))
                } else if let w = win(id), w.visible, !detached(key), !covered, !showsFullscreen(w.display), D == nil || w.display != D!.index || w.nativeFullscreen {
                    model.layouts[key]!.remove(id)
                    notes.append("\(id) \(w.app): anderer Bildschirm/Space → aus der Spalte")
                }
            }
        }

        // 2. Nutzeränderungen: verschoben → frei; eine senkrechte Kante gezogen → Grenze folgt
        var toFree: [(String, Int, String)] = []
        for key in visibleKeys {
            guard let D = displayOf(key: key), model.layouts[key] != nil else { continue }
            for id in model.layouts[key]!.ids {
                guard touched?.contains(id) ?? true,
                      let w = win(id), seen(id, D.index), previous[id] == D.index, !settling.contains(id),
                      let base = baseline[id] ?? priorTargets[id] else { continue }
                if !userEdges(key, id, D, w.frame, base) { toFree.append((key, id, w.app)) }
            }
        }

        // ein Fenster verschoben: frei. Mehrere auf einmal kann kein Mensch – das war das System (Space-Wechsel,
        // Bildschirm umgesteckt): nichts freigeben
        if toFree.count == 1, let (key, id, app) = toFree.first {
            model.layouts[key]!.remove(id)
            notes.append("\(id) \(app): verschoben → frei")
            events.append(.moved(id: id, app: app))
        } else if toFree.count > 1 {
            notes.append("\(toFree.count) Fenster gleichzeitig verschoben (\(toFree.map(\.2).joined(separator: ", "))) – System, nicht freigegeben")
            events.append(.systemShift(count: toFree.count))
        }

        // 3. Laptop: Spalte durch Weggang leer → die andere füllt den Bildschirm
        laptopFill(before, visBefore, visNow)

        // 4. taucht ein ausgeblendetes Fenster neben einer freien Hälfte wieder auf, verschwindet sie
        closeFreeHalves(visNow)

        var moves = relayout(from: before, visBefore, visNow)
        moves += free
        return Outcome(moves: moves, model: model, notes: notes, cleared: cleared, events: events)
    }

    /// Vorschau während des Ziehens (Maustaste gedrückt): weicht von Fenster id genau eine senkrechte Kante
    /// vom Basisrahmen ab, Grenze vorläufig setzen und Geschwister/Nachbarn nachziehen – das gezogene Fenster
    /// selbst nie. nil = kein Kantenziehen (verschoben, nicht im Modell, Kante am Bildschirmrand).
    /// Übernommen wird erst beim Abgleich nach dem Loslassen.
    public mutating func dragPreview(_ id: Int, baseline: Rect?) -> Outcome? {
        guard let loc = model.locate(id), let D = displayOf(key: loc.key), let w = win(id), seen(id, D.index) else { return nil }
        let snap = self
        let vis: (Int, Int) -> Bool = { snap.seen($0, $1) }
        guard let base = baseline ?? targets(loc.key, vis)[id] else { return nil }
        let before = model
        guard userEdges(loc.key, id, D, w.frame, base), model != before else { return nil }
        return Outcome(moves: relayout(from: before, vis, vis).filter { $0.id != id }, model: model)
    }

    /// gleiche Lage und Größe: das eine Fenster ist der Tab des anderen (Toleranz `Tol.samePlace`)
    func sameFrame(_ a: Rect, _ b: Rect) -> Bool {
        max(abs(a.x - b.x), abs(a.y - b.y), abs(a.w - b.w), abs(a.h - b.h)) <= Tol.samePlace
    }

    /// Rahmen a gegenüber Basis base: je eine gezogene senkrechte Kante verschiebt die Spaltengrenze, je eine
    /// gezogene waagrechte Kante die Grenze zum Nachbarplatz (Ecke: beides). false = verschoben (beide
    /// senkrechten Kanten anders) – der Aufrufer gibt das Fenster frei.
    mutating func userEdges(_ key: String, _ id: Int, _ D: Display, _ a: Rect, _ base: Rect) -> Bool {
        let tol = Tol.edgeDragged
        let dl = abs(a.x - base.x), dr = abs(a.x + a.w - base.x - base.w)
        let dt = abs(a.y - base.y), db = abs(a.y + a.h - base.y - base.h)
        if dl > tol && dr > tol { return false }
        if (dl > tol) != (dr > tol) { dragEdge(key, id, D, left: dl > tol, to: dl > tol ? a.x : a.x + a.w) }
        if (dt > tol) != (db > tol) { dragRow(key, id, D, top: dt > tol, to: dt > tol ? a.y : a.y + a.h) }
        return true
    }

    /// Mindesthöhe eines Platzes als Anteil der Bildschirmhöhe
    public static let minRow = ScreenLayout.minRow

    /// obere (top) oder untere Kante von Fenster id auf y gezogen: Grenze zum Nachbarplatz in der Spalte
    /// setzen, nur diese beiden Plätze ändern ihre Höhe. Kanten am Bildschirmrand zählen nicht.
    mutating func dragRow(_ key: String, _ id: Int, _ D: Display, top: Bool, to y: Double) {
        guard var L = model.layouts[key], let c = L.locate(id)?.col else { return }
        let vs = visibleSlots(L, c, D.index, seen)
        guard let k = vs.firstIndex(where: { $0.contains(id) }), !vs.contains(where: \.isEmpty) else { return }
        let j = top ? k : k + 1
        guard j > 0, j < vs.count else { return }
        let F = D.frame, m = Planner.minRow
        var e = L.rowEdges(vs)
        let v = min(max((y - F.y) / F.h, e[j - 1] + m), e[j + 1] - m)
        guard abs(v - e[j]) * F.h >= Tol.minChange else { return }
        events.append(.edgeDragged(id: id, app: win(id)?.app ?? ""))
        notes.append("\(id) \(win(id)?.app ?? ""): Kante gezogen → Zeile \(j) \(String(format: "%.3f", e[j])) → \(String(format: "%.3f", v))")
        e[j] = v
        // ganze Plätze (inkl. unsichtbarer IDs) gewichten, damit das Gewicht am Platz hängt
        let full = vs.map { v in L.columns[c].first { $0.contains(v[0]) } ?? v }
        L.setHeights(full, (0..<vs.count).map { e[$0 + 1] - e[$0] })
        model.layouts[key] = L
    }

    /// Kante von Fenster id auf x gezogen (left: linke Kante): zugehörige Spaltengrenze setzen
    /// Grenzen bleiben mindestens `minColumn` (bzw. die Mindestbreite der Spaltenfenster) voneinander und vom Rand entfernt; Kanten am Bildschirmrand
    /// (ganz links, ganz rechts) gehören zu keiner Grenze und werden nicht übernommen
    mutating func dragEdge(_ key: String, _ id: Int, _ D: Display, left: Bool, to x: Double) {
        guard var L = model.layouts[key], let c = L.locate(id)?.col else { return }
        let n = L.wideOf(id)?.cols ?? 1   // breites Fenster: rechte Kante gehört zur Grenze hinter seiner letzten Spalte
        let bi = left ? c - 1 : c + n - 1
        guard bi >= 0, bi < L.bounds.count else { return }
        let F = D.frame
        // jede Spalte mindestens minColumn breit und so breit wie ihr breitestes Mindestbreiten-Fenster –
        // außer dem gezogenen selbst: wie schmal es geht, zeigt der Nutzer gerade
        func need(_ c: Int) -> Double {
            let ws = L.columns[c].flatMap { $0 }.filter { $0 != id && seen($0, D.index) }.map { minw($0) }
            return max(Planner.minColumn, (ws.max() ?? 0) / F.w)
        }
        let lo = (bi == 0 ? 0 : L.bounds[bi - 1]) + need(bi)
        let hi = (bi == L.bounds.count - 1 ? 1 : L.bounds[bi + 1]) - need(bi + 1)
        guard lo <= hi else { return }
        let v = min(max((x - F.x) / F.w, lo), hi)
        guard abs(v - L.bounds[bi]) * F.w >= Tol.minChange else { return }
        events.append(.edgeDragged(id: id, app: win(id)?.app ?? ""))
        notes.append("\(id) \(win(id)?.app ?? ""): Kante gezogen → Grenze \(bi + 1) \(String(format: "%.3f", L.bounds[bi])) → \(String(format: "%.3f", v))")
        L.bounds[bi] = v
        model.layouts[key] = L
    }

    /// Laptop wie ein Tiling-Fenstermanager: hat eine Spalte alle Fenster verloren (geschlossen,
    /// ausgeblendet, minimiert, auf einen anderen Bildschirm), nehmen die Fenster der anderen Spalte die
    /// volle Breite ein (ein Stapel bleibt übereinander) und sind danach frei
    mutating func laptopFill(_ before: LayoutModel, _ visBefore: (Int, Int) -> Bool, _ visAfter: (Int, Int) -> Bool) {
        for D in scene.displays where isBuiltin(D) {
            let key = key2(D.index)
            guard let L0 = before.layouts[key], let L1 = model.layouts[key], L1.isTwo else { continue }
            for c in 0..<2 {
                let prev = L0.columns[c].flatMap { $0 }.filter { visBefore($0, D.index) }
                guard !prev.isEmpty, prev.allSatisfy({ !visAfter($0, D.index) }),
                      !occupied(L1, c, D.index, visAfter), occupied(L1, 1 - c, D.index, visAfter) else { continue }
                let vs = visibleSlots(L1, 1 - c, D.index, visAfter), rows = L1.rowEdges(vs)
                let G = D.frame
                for (k, slot) in vs.enumerated() {
                    let r = L1.rect(col: 0, rows: rows, slot: k, in: G)
                    for id in slot { free.append(Move(id, D.index, Rect(x: G.x, y: r.y, w: G.w, h: r.h))) }
                }
                model.layouts[key] = ScreenLayout(bounds: L1.bounds)
                cleared.insert(key)
                notes.append("Laptop: Spalte \(c == 0 ? "links" : "rechts") leer → andere Spalte füllt den Bildschirm")
                break
            }
        }
    }
}
