import Foundation

/// Ziehen mit der Maus als reine Zustandsmaschine – an einer Kante (Größe, `edge`) oder an der Titelleiste (Lage,
/// `move`). Der Dienst liefert in jedem Takt den frischen Rahmen des gezogenen Fensters und den Zeiger und setzt um,
/// was zurückkommt (Nachbarn nachziehen, Platzhalter, Zielgröße); der Simulator im Selbsttest tut dasselbe.
public struct Drag {
    public enum Kind: Equatable, Sendable { case edge, move }

    public var id: Int
    public var kind: Kind
    /// Szene vom Beginn des Ziehens; Rahmen des gezogenen und der nachgezogenen Fenster werden fortgeschrieben
    public var scene: Scene
    /// Modell der zuletzt gezeigten Vorschau (Titelleiste)
    public var shown: LayoutModel?
    /// Größe beim Start (zurück, wenn unter dem Zeiger kein Spaltenlayout ist)
    public var startSize: (w: Double, h: Double)
    /// zuletzt selbst verlangte Größe des gezogenen Fensters; ab dann ist jede Größe unsere (macOS begrenzt am Rand)
    public var setSize: (w: Double, h: Double)?
    public var steps = 0
    /// von einer Vorschau bewegte Fenster – beim Ablegen gegen ihr Soll geprüft (eine Vorschau läuft ohne
    /// Nachkontrolle; verschluckt eine App sie, z. B. Ghostty, korrigiert sonst niemand)
    public var previewed: Set<Int> = []
    /// Escape gedrückt: keine Ablagezonen mehr, das Fenster wird frei abgelegt
    public private(set) var floating = false
    /// freies Fenster: wird beim Ablegen in eine Spalte aufgenommen
    public private(set) var adopt = false

    /// Ergebnis eines Takts
    public struct Step {
        /// Nachbarn sofort setzen (Vorschau; nie das gezogene Fenster selbst)
        public var live: [Move] = []
        /// Platzhalter: wo das Fenster beim Loslassen landen würde (nil = ausblenden)
        public var placeholder: Rect?
        /// Ziehen hat sich als Größenänderung herausgestellt: abgebrochen, `live` nimmt die Vorschau zurück
        public var cancelled = false
    }

    init(id: Int, kind: Kind, scene: Scene, size: (Double, Double)) {
        self.id = id; self.kind = kind; self.scene = scene; self.startSize = size
    }

    /// Kante gezogen (Größe ändert sich bei gedrückter Maus): Vorschau für Geschwister und Nachbarn
    public static func edge(_ id: Int, scene: Scene) -> Drag? {
        guard let w = scene.windows.first(where: { $0.id == id }) else { return nil }
        return Drag(id: id, kind: .edge, scene: scene, size: (w.frame.w, w.frame.h))
    }

    /// Titelleiste gezogen (Lage ändert sich bei gedrückter Maus). nil = kein Verschieben: weder im Modell noch ein
    /// einsortierbares freies Fenster (Dialog, Kopierfenster, ignorierte App, Vollbild), oder die Größe weicht von
    /// der Basis ab (eine links/oben gezogene Kante verschiebt das Fenster auch)
    public static func move(_ id: Int, scene: Scene, model: LayoutModel, baseline: Rect?) -> Drag? {
        let adopt = !model.contains(id)
        guard !adopt || Planner(scene, model).adoptable(id), let w = scene.windows.first(where: { $0.id == id }), let b = baseline,
              abs(w.frame.w - b.w) <= Tol.atTarget, abs(w.frame.h - b.h) <= Tol.atTarget else { return nil }
        var d = Drag(id: id, kind: .move, scene: scene, size: (w.frame.w, w.frame.h))
        d.adopt = adopt
        return d
    }

    func frame(_ id: Int) -> Rect? { scene.windows.first { $0.id == id }?.frame }

    mutating func setFrame(_ id: Int, _ r: Rect, display: Int? = nil) {
        guard let i = scene.windows.firstIndex(where: { $0.id == id }) else { return }
        scene.windows[i].frame = r
        if let d = display { scene.windows[i].display = d }
    }

    /// Ein Takt bei gedrückter Maus.
    /// - frame: frischer Rahmen des gezogenen Fensters (nil = nicht lesbar, dann bleibt der letzte)
    /// - dragResize: schon beim Ziehen die Zielgröße annehmen
    /// - resize: setzt die Größe des gezogenen Fensters (Lage bleibt) und liefert, was macOS daraus gemacht hat
    public mutating func tick(frame f: Rect?, pointer: (x: Double, y: Double), model: LayoutModel, baseline: Rect?,
                              dragResize: Bool = false, resize: (Rect) -> Rect? = { _ in nil }) -> Step {
        var step = Step()
        switch kind {
        case .edge:
            if let f { setFrame(id, f) }
            var p = Planner(scene, model)
            if let o = p.dragPreview(id, baseline: baseline) {
                step.live = o.moves
                previewed.formUnion(o.moves.map(\.id))
                for m in o.moves { setFrame(m.id, m.frame) }
            }
            steps += 1
        case .move:
            if floating { if let f { setFrame(id, f) }; return step }
            if let f, let o = frame(id) {
                // doch eine Größenänderung? Nur prüfen, solange Stapelwart selbst noch keine Größe gesetzt hat
                if setSize == nil && (abs(f.w - o.w) > Tol.atTarget || abs(f.h - o.h) > Tol.atTarget) {
                    step.cancelled = true
                    if let shown {
                        let snap = scene
                        let vis: (Int, Int) -> Bool = { id, d in snap.windows.contains { $0.id == id && $0.display == d } }
                        step.live = Planner(scene, model).restore(from: shown, vis).filter { $0.id != id }
                    }
                    return step
                }
                setFrame(id, f)
            }
            let target = Planner(scene, model).dropTarget(id, x: pointer.x, y: pointer.y, adopt: adopt)
            step.placeholder = target?.frame
            if dragResize, let cur = frame(id) {
                let want = target.map { ($0.frame.w, $0.frame.h) } ?? startSize
                let asked = setSize ?? (cur.w, cur.h)
                if abs(asked.0 - want.0) > Tol.atTarget || abs(asked.1 - want.1) > Tol.atTarget {
                    // nur die Größe – die Lage bestimmt weiter die Maus; was macOS daraus macht, gilt als unser Ergebnis
                    setSize = want
                    if let got = resize(Rect(x: cur.x, y: cur.y, w: want.0, h: want.1)) { setFrame(id, got) }
                }
            }
            var p = Planner(scene, model)
            if let (o, _) = p.dragMove(id, x: pointer.x, y: pointer.y, shown: shown, drop: false, adopt: adopt), o.model != (shown ?? model) {
                step.live = o.moves
                previewed.formUnion(o.moves.map(\.id))
                for m in o.moves { setFrame(m.id, m.frame) }
                shown = o.model
                steps += 1
            }
        }
        return step
    }

    /// Escape beim Ziehen an der Titelleiste: Ablagezonen aus, Platzhalter weg; die Spalte schließt sofort ihre
    /// Lücke, eine beim Ziehen angenommene Zielgröße geht auf die Startgröße zurück. Beim Loslassen bleibt das
    /// Fenster frei, wo es ist.
    public mutating func escape(model: LayoutModel, resize: (Rect) -> Rect? = { _ in nil }) -> Step {
        var step = Step()
        guard kind == .move, !floating else { return step }
        floating = true
        if setSize != nil, let cur = frame(id) {
            setSize = startSize
            if let got = resize(Rect(x: cur.x, y: cur.y, w: startSize.w, h: startSize.h)) { setFrame(id, got) }
        }
        if adopt {   // war frei: nur die Vorschau zurücknehmen
            if let shown {
                let snap = scene
                let vis: (Int, Int) -> Bool = { i, d in snap.windows.contains { $0.id == i && $0.display == d } }
                step.live = Planner(scene, model).restore(from: shown, vis).filter { $0.id != id }
                for m in step.live { setFrame(m.id, m.frame) }
                self.shown = model
            }
            return step
        }
        var p = Planner(scene, model)
        if let (o, _) = p.dragMove(id, x: 0, y: 0, shown: shown, drop: false, float: true) {
            step.live = o.moves
            previewed.formUnion(o.moves.map(\.id))
            for m in o.moves { setFrame(m.id, m.frame) }
            shown = o.model
            steps += 1
        }
        return step
    }

    /// Nach dem Ende eines Kantenzugs (nach dem Abgleich): von der Vorschau bewegte Fenster, die nicht an ihrem
    /// Soll stehen, regulär setzen – etwa wenn der Zug am Ende doch nicht als Kantenzug galt
    public func settle(scene: Scene, model: LayoutModel) -> [Move] {
        let q = Planner(scene, model)
        return previewed.subtracting([id]).sorted().compactMap { i in
            guard let m = q.target(of: i), let w = scene.windows.first(where: { $0.id == i }), !Planner.near(w.frame, m.frame) else { return nil }
            return m
        }
    }

    /// Losgelassen (Titelleiste): das Fenster dort einsortieren, wo der Zeiger steht. `scene` = frische Szene.
    public func drop(scene: Scene, model: LayoutModel, pointer: (x: Double, y: Double)) -> (outcome: Outcome, placed: Bool)? {
        guard kind == .move else { return nil }
        var p = Planner(scene, model)
        guard var (o, placed) = p.dragMove(id, x: pointer.x, y: pointer.y, shown: shown, drop: true, float: floating, adopt: adopt) else { return nil }
        // was eine Vorschau bewegt hat und nicht an seinem endgültigen Soll steht, regulär setzen (mit Nachkontrolle)
        let q = Planner(scene, o.model), have = Set(o.moves.map(\.id))
        for i in previewed.subtracting(have).subtracting([id]).sorted() {
            if let m = q.target(of: i), let w = scene.windows.first(where: { $0.id == i }), !Planner.near(w.frame, m.frame) {
                o.moves.append(m)
            }
        }
        return (o, placed)
    }
}
