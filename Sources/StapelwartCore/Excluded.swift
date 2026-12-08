import Foundation

extension Planner {
    /// Neues Fenster auf einem ausgeschlossenen Bildschirm (`ignore-display`, fehlt in `scene.displays`): auf den
    /// verwalteten Bildschirm holen – extern vor Laptop – und dort wie ein neues Fenster einsortieren. Bleibt es
    /// nach der Regel frei (Laptop allein), landet es mittig auf dem Zielbildschirm. nil = liegt nicht auf einem
    /// ausgeschlossenen Bildschirm oder es gibt keinen verwalteten.
    public static func rescue(_ id: Int, scene: Scene, model: LayoutModel, action: String = "new") -> Outcome? {
        guard let i = scene.windows.firstIndex(where: { $0.id == id }),
              !scene.displays.contains(where: { $0.index == scene.windows[i].display }),
              let D = scene.displays.first(where: { !scene.builtinUUID.isEmpty && $0.uuid != scene.builtinUUID }) ?? scene.displays.first
        else { return nil }
        var s = scene
        let f = s.windows[i].frame, F = D.frame
        let w = min(f.w, F.w * 0.9).rounded(), h = min(f.h, F.h * 0.9).rounded()
        let r = Rect(x: (F.x + (F.w - w) / 2).rounded(), y: (F.y + (F.h - h) / 2).rounded(), w: w, h: h)
        s.windows[i].display = D.index
        s.windows[i].frame = r
        s.focusID = id
        var p = Planner(s, model)
        p.placing = action != "new"
        var o = p.decide(action)
        if !o.moves.contains(where: { $0.id == id }) { o.moves.insert(Move(id, D.index, r), at: 0) }
        o.notes.append("\(id): auf ausgeschlossenem Bildschirm erschienen → Bildschirm \(D.index)")
        return o
    }
}
