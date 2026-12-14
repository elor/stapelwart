import Foundation

/// Stufe 3 des Event-Refactors (siehe docs/REFACTORING.md): die Ereignis-Ableitung aus dem Abgleich
/// als reine Funktion – `classify` liest Modell, Szene und Buchführung und erzeugt dieselben Ereignisse,
/// die `Planner.reconcile` bisher nebenbei an seinen Mutationsstellen anhängte. `reconcile` bleibt für die
/// Modelländerungen zuständig; `classify` ist das reine Gegenstück, das sich ohne Daemon testen und
/// schließlich zum Reducer (Modell × Ereignis → Modell) erweitern lässt.
///
/// Die decisions (= die Bedingungen, unter denen ein Ereignis entsteht) sind hier noch einmal nachgestellt –
/// bewusst spiegelbildlich zu `reconcile`. Der Selbsttest vergleicht `classify` über alle Zufalls-Seeds mit
/// den von `reconcile`-emittierten Ereignissen (SELTEST_CHECK_CLASSIFY), das Characterization-Harness
/// (SELFTEST_DUMP_EVENTS) vergleicht die Log-Folge vor und nach dem Zuschalten.
extension Planner {

    /// reine Klassifikation eines angepassten Rahmens gegen die Basis: verschoben (beide senkrechten Kanten
    /// anders) oder eine Kante gezogen (genau eine senkrechte bzw. waagerechte). Spiegelt `userEdges`.
    func userEdgeDrags(_ a: Rect, _ base: Rect) -> (move: Bool, vLeft: Bool?, hTop: Bool?) {
        let tol = Tol.edgeDragged
        let dl = abs(a.x - base.x), dr = abs(a.x + a.w - base.x - base.w)
        let dt = abs(a.y - base.y), db = abs(a.y + a.h - base.y - base.h)
        let move = dl > tol && dr > tol
        let vLeft: Bool? = (dl > tol) != (dr > tol) ? (dl > tol) : nil
        let hTop: Bool? = (dt > tol) != (db > tol) ? (dt > tol) : nil
        return (move, vLeft, hTop)
    }

    /// reine Spiegelbild-Ableitung der Ereignisse eines Abgleichs (Schritte 0–2 von `reconcile`), ohne Mutation.
    /// - Previous/Baseline/Touched/Settling/Apps: dieselben Buchführungswerte, die `reconcile` erhält.
    /// Reihenfolge wie im Log: Tab-Wechsel, geschlossen, Kantenzüge, dann verschoben/systemShift.
    public func classify(previous: [Int: Int], settling: Set<Int> = [], baseline: [Int: Rect] = [:],
                         touched: Set<Int>? = nil, apps: [Int: String] = [:]) -> [Event] {
        var events: [Event] = []
        let visBefore: (Int, Int) -> Bool = { id, d in previous[id] == d }
        var priorTargets: [Int: Rect] = [:]
        for key in visibleKeys { priorTargets.merge(targets(key, visBefore)) { a, _ in a } }

        // Schritt 0 – Tab-Wechsel: verschwindet ein Modellfenster und taucht an genau seiner Stelle ein neues
        // derselben App auf, übernimmt es dessen Platz. Ein bereits übernommener Tab wird nicht erneut vergeben
        // (in `reconcile` verhindert das `!model.contains`, weil replace das neue Fenster ins Modell legt).
        var tabFroms = Set<Int>(), consumedTabs = Set<Int>()
        for key in visibleKeys {
            guard let D = displayOf(key: key), model.layouts[key] != nil else { continue }
            for id in model.layouts[key]!.ids where previous[id] == D.index && !seen(id, D.index) {
                guard let ref = baseline[id] ?? priorTargets[id],
                      let app = win(id)?.app ?? scene.windows.first(where: {
                          previous[$0.id] == nil && eligible($0) && !model.contains($0.id) && $0.display == D.index && sameFrame($0.frame, ref)
                      })?.app else { continue }
                guard let tab = scene.windows.first(where: {
                    $0.app == app && previous[$0.id] == nil && eligible($0) && !$0.nativeFullscreen && !model.contains($0.id)
                        && !consumedTabs.contains($0.id) && $0.display == D.index && sameFrame($0.frame, ref)
                }) else { continue }
                events.append(.tabSwitched(from: id, to: tab.id, app: app))
                tabFroms.insert(id); consumedTabs.insert(tab.id)
            }
        }

        // Schritt 1 – Austragen: geschlossen ist, was nicht mehr in der Szene steht. Tab-Quellen überspringen
        // (sie wurden in Schritt 0 ersetzt, in `reconcile` sind sie bis hier schon aus dem Layout).
        if let ex = scene.existing {
            for key in model.layouts.keys.sorted() {
                for id in model.layouts[key]!.ids where !ex.contains(id) && !tabFroms.contains(id) {
                    events.append(.closed(id: id, app: win(id)?.app ?? apps[id] ?? "?"))
                }
            }
        }

        // Schritt 2 – Nutzeränderungen: genau eins verschoben → frei (Ereignis nach dem Loop), mehrere → System.
        // Eine Kante gezogen → Kantengrenze folgt (Ereignis je Kante, in Loop-Reihenfolge, senkrecht vor waagerecht).
        var toFree: [(String, Int, String)] = []
        var edgeDrags: [Event] = []
        for key in visibleKeys {
            guard let D = displayOf(key: key), model.layouts[key] != nil else { continue }
            for id in model.layouts[key]!.ids {
                guard touched?.contains(id) ?? true,
                      let w = win(id), seen(id, D.index), previous[id] == D.index, !settling.contains(id),
                      let base = baseline[id] ?? priorTargets[id] else { continue }
                let drags = userEdgeDrags(w.frame, base)
                if drags.move { toFree.append((key, id, w.app)); continue }
                if let left = drags.vLeft,
                   columnBoundary(key, id, D, left: left, to: left ? w.frame.x : w.frame.x + w.frame.w) != nil {
                    edgeDrags.append(.edgeDragged(id: id, app: w.app))
                }
                if let top = drags.hTop,
                   rowBoundary(key, id, D, top: top, to: top ? w.frame.y : w.frame.y + w.frame.h) != nil {
                    edgeDrags.append(.edgeDragged(id: id, app: w.app))
                }
            }
        }
        events.append(contentsOf: edgeDrags)
        if toFree.count == 1, let (_, id, app) = toFree.first { events.append(.moved(id: id, app: app)) }
        else if toFree.count > 1 { events.append(.systemShift(count: toFree.count)) }
        return events
    }

    /// Vorschlag der Spaltengrenze, wenn Fenster id seine Kante auf x zieht; nil = keine Änderung
    /// (Kante am Bildschirmrand, Nachbarschaft zu eng, Änderung unter `Tol.minChange`). Spiegelt `dragEdge`.
    func columnBoundary(_ key: String, _ id: Int, _ D: Display, left: Bool, to x: Double) -> (bi: Int, v: Double)? {
        guard let L = model.layouts[key], let c = L.locate(id)?.col else { return nil }
        let n = L.wideOf(id)?.cols ?? 1   // breites Fenster: rechte Kante gehört zur Grenze hinter seiner letzten Spalte
        let bi = left ? c - 1 : c + n - 1
        guard bi >= 0, bi < L.bounds.count else { return nil }
        let F = D.frame
        func need(_ c: Int) -> Double {
            let ws = L.columns[c].flatMap { $0 }.filter { $0 != id && seen($0, D.index) }.map { minw($0) }
            return max(Planner.minColumn, (ws.max() ?? 0) / F.w)
        }
        let lo = (bi == 0 ? 0 : L.bounds[bi - 1]) + need(bi)
        let hi = (bi == L.bounds.count - 1 ? 1 : L.bounds[bi + 1]) - need(bi + 1)
        guard lo <= hi else { return nil }
        let v = min(max((x - F.x) / F.w, lo), hi)
        guard abs(v - L.bounds[bi]) * F.w >= Tol.minChange else { return nil }
        return (bi, v)
    }

    /// Vorschlag der Zeilengrenze, wenn Fenster id seine Kante auf y zieht; nil = keine Änderung. Spiegelt `dragRow`.
    func rowBoundary(_ key: String, _ id: Int, _ D: Display, top: Bool, to y: Double) -> (j: Int, v: Double, slots: [Slot], col: Int)? {
        guard let L = model.layouts[key], let c = L.locate(id)?.col else { return nil }
        let vs = visibleSlots(L, c, D.index, seen)
        guard let k = vs.firstIndex(where: { $0.contains(id) }), !vs.contains(where: \.isEmpty) else { return nil }
        let j = top ? k : k + 1
        guard j > 0, j < vs.count else { return nil }
        let F = D.frame, m = Planner.minRow
        let e = L.rowEdges(vs)
        let v = min(max((y - F.y) / F.h, e[j - 1] + m), e[j + 1] - m)
        guard abs(v - e[j]) * F.h >= Tol.minChange else { return nil }
        return (j, v, vs, c)
    }
}