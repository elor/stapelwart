import AppKit
import StapelwartCore

/// Fernbedienung für Skripte und Assistenten: `stapelwart --status --json` und `stapelwart --send … --wait`.
/// Der Aufrufer schickt eine verteilte Mitteilung, der Dienst schreibt die Antwort in eine Datei unter ~/.cache.
extension Daemon {
    static func shortTitle(_ t: String) -> String { t.count > 80 ? String(t.prefix(79)) + "…" : t }

    func rectJSON(_ r: Rect) -> [String: Any] { ["x": Int(r.x), "y": Int(r.y), "w": Int(r.w), "h": Int(r.h)] }

    func placeJSON(_ p: PlaceInfo?) -> Any {
        guard let p else { return NSNull() }
        var o: [String: Any] = ["display": p.display, "column": p.column, "slot": p.slot, "slots": p.slots, "shared": p.shared]
        if let f = p.frame { o["frame"] = rectJSON(f) }
        return o
    }

    func windowJSON(_ w: LiveWindow, _ p: Planner, focus: Int?) -> [String: Any] {
        ["id": w.model.id, "app": w.model.app, "title": w.title, "display": w.model.display, "frame": rectJSON(w.model.frame),
         "focused": w.model.id == focus, "place": placeJSON(p.placeOf(w.model.id))]
    }

    /// Sicht des Dienstes als JSON: Bildschirme mit Spalten und Plätzen (sichtbare Fenster von oben nach unten),
    /// alle sichtbaren Fenster mit Titel und Platz (null = frei)
    func statusJSON() -> Data {
        let snap = System.snapshot()
        let p = planner(snap)
        let visible = Set(snap.windows.map(\.model.id))
        var displays: [[String: Any]] = []
        for d in snap.allDisplays {
            var o: [String: Any] = ["index": d.index, "name": d.name, "uuid": d.uuid, "builtin": d.uuid == snap.builtinUUID,
                                    "excluded": snap.excluded.contains(d.index), "frame": rectJSON(d.frame)]
            if d.inches > 0 { o["inches"] = (d.inches * 10).rounded() / 10 }
            if snap.excluded.contains(d.index) { displays.append(o); continue }
            let sk = snap.spaces.first { $0.display == d.index }?.layoutKey ?? "0"
            let builtin = d.uuid == snap.builtinUUID
            if let L = model.layouts[builtin ? "L" + sk : sk] ?? (builtin ? model.layouts[sk] : nil) {
                let names = L.isTwo ? ["mac-left", "mac-right"] : ["left", "center", "right"]
                let edges = [0.0] + L.bounds + [1.0]
                var cols: [[String: Any]] = []
                for (c, col) in L.columns.enumerated() {
                    let vis = col.compactMap { slot -> Slot? in slot.isEmpty ? slot : (slot.contains { visible.contains($0) } ? slot.filter { visible.contains($0) } : nil) }
                    let rows = L.rowEdges(vis)
                    let slots: [[String: Any]] = vis.enumerated().map { k, s in
                        ["windows": s, "free": s.isEmpty, "height": ((rows[k + 1] - rows[k]) * 1000).rounded() / 1000]
                    }
                    cols.append(["name": names[c], "x": (edges[c] * 1000).rounded() / 1000,
                                 "width": ((edges[c + 1] - edges[c]) * 1000).rounded() / 1000, "slots": slots,
                                 "hidden": col.flatMap { $0 }.filter { !visible.contains($0) }])
                }
                o["layout"] = ["columns": cols, "wide": (L.wide ?? []).map { ["id": $0.id, "column": names[$0.col] + "+" + names[$0.col + $0.cols - 1]] }]
            }
            displays.append(o)
        }
        let windows = snap.windows.filter { $0.model.standard || model.contains($0.model.id) }.map { windowJSON($0, p, focus: snap.focusID) }
        let all: [String: Any] = ["focus": snap.focusID.map { $0 as Any } ?? NSNull(), "displays": displays, "windows": windows]
        return (try? JSONSerialization.data(withJSONObject: all, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// `--send`: Aktion prüfen, ausführen, auf Wunsch fokussieren; mit token das Ergebnis (neuer Platz) oder den
    /// Grund des Scheiterns in ~/.cache/stapelwart-send-<token>.json
    func remoteSend(action: String, window: Int?, focus: Bool, token: String?) {
        func reply(_ o: [String: Any]) {
            guard let token else { return }
            let url = home.appendingPathComponent(".cache/stapelwart-send-\(token).json")
            try? (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]))?.write(to: url)
        }
        func fail(_ why: String) { log("send \(action) \(window.map(String.init) ?? "") ✗ \(why)"); reply(["ok": false, "error": why]) }
        let words = action.split(separator: " ").map(String.init)
        guard let verb = words.first else { return fail("keine Aktion") }
        let snap = System.snapshot()
        if verb == "place" {
            guard let t = PlaceTarget.parse(Array(words.dropFirst())) else { return fail("unbekannter Platz – \(PlaceTarget.usage)") }
            if let why = planner(snap).placeProblem(t) { return fail(why) }
        } else if !Planner.actions.contains(verb) || words.count > 1 || verb == "restack" || verb == "new" {
            return fail("unbekannte Aktion \(action)")
        }
        guard let id = window ?? snap.focusID else { return fail("kein Fenster angegeben und keins fokussiert") }
        guard let w = snap.live(id) else { return fail("Fenster \(id) nicht sichtbar (geschlossen, ausgeblendet oder auf einem anderen Space)") }
        if config.ignore.contains(w.model.app) { return fail("\(w.model.app) steht in ignore") }
        run(action, focus: id)
        if focus { System.focus(w) }
        guard token != nil else { return }
        // nach der Nachkontrolle (Apps setzen Rahmen verzögert) den neuen Platz melden
        DispatchQueue.main.asyncAfter(deadline: .now() + Session.verifyDelay + 0.2) {
            let s = System.snapshot()
            guard let lw = s.live(id) else { return reply(["ok": true, "action": action, "window": ["id": id, "visible": false]]) }
            reply(["ok": true, "action": action, "window": self.windowJSON(lw, self.planner(s), focus: s.focusID)])
        }
    }
}
