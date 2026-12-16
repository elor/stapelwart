import Foundation
import StapelwartCore

struct PlannerTests {
    let laptop = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 0, y: 0, w: 1710, h: 1112))
    let ext = Display(index: 2, uuid: "EXT", frame: Rect(x: 1710, y: 0, w: 2560, h: 1440))
    var spaces: [Space] { [Space(id: 11, display: 2, visible: true), Space(id: 10, display: 1, visible: true)] }

    func w(_ id: Int, _ d: Int, _ x: Double, _ y: Double, _ wd: Double, _ h: Double, app: String = "A", standard: Bool = true) -> Window {
        Window(id: id, app: app, display: d, frame: Rect(x: x, y: y, w: wd, h: h), standard: standard)
    }
    func ext3(_ b: [Double], _ cols: [[Slot]]) -> LayoutModel {
        LayoutModel(layouts: ["11": ScreenLayout(bounds: b, columns: cols)])
    }
    func ext3(_ cols: [[Slot]]) -> LayoutModel { ext3([0.25, 0.75], cols) }
    func run(_ ws: [Window], _ m: LayoutModel, focus: Int, _ a: String, placing: Bool = false,
             ignored: Set<String> = [], minw: [String: Double] = [:]) -> Outcome {
        var p = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: focus, builtinUUID: "BUILTIN",
                              minWidths: minw, ignored: ignored), m)
        p.placing = placing
        return p.decide(a)
    }
    // Spaltenrechtecke extern bei ¼|½|¼
    let left = Rect(x: 1710, y: 0, w: 640, h: 1440), mid = Rect(x: 2350, y: 0, w: 1280, h: 1440)
    let right = Rect(x: 3630, y: 0, w: 640, h: 1440)
    func top(_ r: Rect) -> Rect { Rect(x: r.x, y: 0, w: r.w, h: 720) }
    func bottom(_ r: Rect) -> Rect { Rect(x: r.x, y: 720, w: r.w, h: 720) }
    let lhalf = Rect(x: 0, y: 0, w: 855, h: 1112), rhalf = Rect(x: 855, y: 0, w: 855, h: 1112)

    func testNewWindows() {
        // neues Fenster → unten in den Mittelstapel
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(9, 2, 2000, 300, 900, 700)]
        let o = run(ws, ext3([[], [[4]], []]), focus: 9, "new")
        expect(o.moves == [Move(9, 2, bottom(mid)), Move(4, 2, top(mid))])
        expect(o.model.layouts["11"]?.columns[1] == [[4], [9]])
        // erscheint schon genau rechts → dort aufnehmen, nichts bewegen
        let o2 = run([ws[0], w(9, 2, 3630, 0, 640, 1440)], ext3([[], [[4]], []]), focus: 9, "new")
        expect(o2.moves == [] && o2.model.layouts["11"]?.columns[2] == [[9]])
        // allein auf dem Laptop, Dialoge, ignorierte Apps: lassen
        expect(run([w(9, 1, 100, 100, 600, 400)], LayoutModel(), focus: 9, "new").moves == [])
        expect(run([ws[0], w(9, 2, 2000, 300, 400, 200, standard: false)], ext3([[], [[4]], []]), focus: 9, "new").moves == [])
        let o3 = run([ws[0], w(9, 2, 2000, 300, 723, 700, app: "System Settings")], ext3([[], [[4]], []]), focus: 9, "new",
                     ignored: ["System Settings"])
        expect(o3.moves == [] && !o3.model.contains(9))
    }

    func testNearKnowsTheRounding() {
        // gleich bis auf Rundung: ein Pixel Abweichung je Größe gilt noch als am Soll (zwei gültige
        // Rundungen derselben Geometrie streuen höchstens so weit), zwei Pixel sind echte Abweichung
        let t = Rect(x: 100, y: 50, w: 640, h: 720)
        expect(Planner.near(t, t))
        expect(Planner.near(t, Rect(x: 101, y: 49, w: 639, h: 721)))
        expect(!Planner.near(t, Rect(x: 102, y: 50, w: 640, h: 720)))
        expect(!Planner.near(t, Rect(x: 100, y: 50, w: 642, h: 720)))
    }

    func testKeysKeepEveryColumnWide() {
        // linke Grenze auf 0,616 gezogen, rechte Spalte ¼; → auf das rechte Fenster will ⅓ → die Mitte behält 8%,
        // die linke Grenze gibt nach
        let ws = [w(4, 2, 3288, 0, 342, 1440), w(5, 2, 3630, 0, 640, 1440)]
        let o = run(ws, ext3([0.61640625, 0.75], [[], [[4]], [[5]]]), focus: 5, "left")
        expect(approx(o.model.layouts["11"]?.bounds, [2.0 / 3 - 0.08, 2.0 / 3]))
        expect(approx(Planner.spread([0.9, 0.95], keep: 0), [0.84, 0.92]))
    }

    func testSideKeysOnEmptyExternalLayout() {
        // kein Fenster in Spalten: ← legt die linke Spalte an (¼, volle Höhe), erneut → Breite ⅓
        let o = run([w(9, 2, 2000, 300, 900, 700)], LayoutModel(), focus: 9, "left")
        expect(o.moves == [Move(9, 2, left)] && o.model.layouts["11"]?.columns[0] == [[9]])
        let o2 = run([w(9, 2, 1710, 0, 640, 1440)], o.model, focus: 9, "left")
        expect(approx(o2.model.layouts["11"]?.bounds, [1.0 / 3, 0.75]))
    }

    func testRightIntoVisuallyEmptyColumnTakesFullHeight() {
        // Log 2026-12-10 08:47: center → br → center → right. br hat in der (visuell leeren) rechten
        // Spalte eine freie Hälfte angelegt; sie überlebt den Weg zurück in die Mitte, weil ausgeblendete
        // Fenster (6, 7) ihren Eintrag behalten. Beim rechten Pfeil füllte das Fenster nur die Hälfte –
        // obwohl es allein in der Spalte steht. Es soll die ganze Spalte einnehmen.
        let hidden = { (id: Int, y: Double) in Window(id: id, app: "G", display: 2, frame: Rect(x: 3630, y: y, w: 640, h: 720), visible: false) }
        var ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), hidden(6, 0), hidden(7, 720)]
        // wie beim Dienst: die Rahmen der Fenster folgen ihren Verschiebungen
        func step(_ m: LayoutModel, focus: Int, _ a: String) -> Outcome {
            let o = run(ws, m, focus: focus, a)
            ws = ws.map { v in o.moves.first(where: { $0.id == v.id }).map { Window(id: v.id, app: v.app, display: $0.display, frame: $0.frame, visible: v.visible) } ?? v }
            return o
        }
        let c1 = step(ext3([[], [[4]], [[5], [6], [7]]]), focus: 5, "center")   // 5 in die Mitte
        expect(c1.model.layouts["11"]?.columns == [[], [[4], [5]], [[6], [7]]])
        let c2 = step(c1.model, focus: 5, "br")                                 // Hälfte der leeren Spalte
        expect(c2.model.layouts["11"]?.columns[2] == [[], [5], [6], [7]])
        let c3 = step(c2.model, focus: 5, "center")                             // zurück in die Mitte
        expect(c3.model.layouts["11"]?.columns[2] == [[], [6], [7]])
        let c4 = step(c3.model, focus: 5, "right")                              // → ganze Spalte
        expect(c4.model.layouts["11"]?.columns[2] == [[5], [6], [7]])
        expect(c4.moves.contains(Move(5, 2, right)))
    }

    func testNewWindowIntoVisuallyEmptyColumnTakesFullHeight() {
        // derselbe Grundfall über „new“: ein neues Fenster erscheint genau in der (visuell leeren)
        // rechten Spalte – ausgeblendete Fenster und eine alte freie Hälfte – und soll die volle Höhe
        // einnehmen, nicht unter die freien Hälfte eingereiht werden
        let hidden = { (id: Int, y: Double) in Window(id: id, app: "G", display: 2, frame: Rect(x: 3630, y: y, w: 640, h: 720), visible: false) }
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), hidden(6, 0), hidden(7, 720)]
        let o = run(ws, ext3([[], [[4]], [[], [6], [7]]]), focus: 5, "new")
        expect(o.model.layouts["11"]?.columns[2] == [[5], [6], [7]])
        expect(!o.moves.contains { $0.id == 5 })   // steht schon in voller Höhe – kein Versatz
    }

    func testMaximizeAndBack() {
        // Mitte: 4 oben, 5 unten; ↩ auf 5 löst auf; ↩ → Vollbild; ↩ → zurück unten in die Mitte (eigener Platz)
        let ws = [w(4, 2, 2350, 0, 1280, 720), w(5, 2, 2350, 720, 1280, 720)]
        let m = ext3([[], [[4], [5]], []])
        let un = run(ws, m, focus: 5, "maximize")
        expect(un.model.layouts["11"]?.columns[1] == [[5, 4]])
        let full = run([w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 2350, 0, 1280, 1440)], un.model, focus: 5, "maximize")
        expect(!full.model.contains(5) && full.model.places?["5"] == LayoutModel.Place(key: "11", col: 1, slot: 0, shared: true))
        let back = run([w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 1710, 0, 2560, 1440)], full.model, focus: 5, "maximize")
        expect(back.model.layouts["11"]?.columns[1] == [[5, 4]] && back.moves == [Move(5, 2, mid)] && back.model.places == nil)
        // allein in der Mitte: ↩ → Vollbild, ↩ → zurück
        let one = run([w(4, 2, 2350, 0, 1280, 1440)], ext3([[], [[4]], []]), focus: 4, "maximize")
        let again = run([w(4, 2, 1710, 0, 2560, 1440)], one.model, focus: 4, "maximize")
        expect(again.moves == [Move(4, 2, mid)] && again.model.layouts["11"]?.columns[1] == [[4]])
        // andere Taste dazwischen: Erinnerung weg
        let moved = run([w(4, 2, 1710, 0, 2560, 1440)], one.model, focus: 4, "tl")
        expect(moved.model.places == nil)
        // MacBook: nur 1 Vollbild, 2 bleibt rechts; ↩ auf 1 → zurück links
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        let lf = run([w(1, 1, 0, 0, 855, 1112), w(2, 1, 855, 0, 855, 1112)], lm, focus: 1, "maximize")
        let lb = run([w(1, 1, 0, 0, 1710, 1112), w(2, 1, 855, 0, 855, 1112)], lf.model, focus: 1, "maximize")
        expect(lb.model.layouts["L10"]?.columns == [[[1]], [[2]]] && lb.moves == [Move(1, 1, lhalf)])
    }

    func testFourthsCycleToNextSplit() {
        // extern: links ⅙ → ¼ → ⅓ → ⅙; frei gezogene 0,2 → ¼
        let ws = [w(2, 2, 1710, 0, 427, 1440), w(4, 2, 2137, 0, 1493, 1440)]
        func b(_ b0: Double) -> [Double]? { run(ws, ext3([b0, 0.75], [[[2]], [[4]], []]), focus: 2, "first-fourth").model.layouts["11"]?.bounds }
        expect(approx(b(1.0 / 6), [0.25, 0.75]) && approx(b(0.25), [1.0 / 3, 0.75]) && approx(b(1.0 / 3), [1.0 / 6, 0.75]))
        expect(approx(b(0.2), [0.25, 0.75]))
        // MacBook rechts: ¼ → ⅓ → ½ → ⅔ → ¼
        let lw = [w(1, 1, 0, 0, 1283, 1112), w(2, 1, 1283, 0, 427, 1112)]
        func lb(_ r: Double) -> [Double]? {
            run(lw, LayoutModel(layouts: ["L10": ScreenLayout(bounds: [1 - r], columns: [[[1]], [[2]]])]), focus: 2, "last-fourth").model.layouts["L10"]?.bounds
        }
        expect(approx(lb(0.25), [2.0 / 3]) && approx(lb(1.0 / 3), [0.5]) && approx(lb(0.5), [1.0 / 3]) && approx(lb(2.0 / 3), [0.75]))
    }

    func testScreenMovesRememberTheirPlace() {
        // extern rechts: 5 oben, 6 unten; Laptop: 1 links. ⌃⌥1 auf 6 → MacBook (freie rechte Spalte), ⌃⌥2 → wieder unten rechts
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], [[5], [6]]]),
                                      "L10": ScreenLayout(bounds: [0.5], columns: [[[1]], []])])
        let ws = [w(1, 1, 0, 0, 855, 1112), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        let o = run(ws, m, focus: 6, "to-macbook")
        expect(o.model.layouts["L10"]?.columns[1] == [[6]] && o.model.places?["6"]?.key == "11")
        let ws2 = [w(1, 1, 0, 0, 855, 1112), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), w(6, 1, 855, 0, 855, 1112)]
        let back = run(ws2, o.model, focus: 6, "to-external")
        expect(back.model.layouts["11"]?.columns[2] == [[5], [6]] && back.model.layouts["L10"]?.columns[1] == [])
        expect(back.moves.first == Move(6, 2, bottom(right)))
        // … und ⌃⌥1 wieder: zurück in die rechte Laptop-Spalte
        let again = run(ws, back.model, focus: 6, "to-macbook")
        expect(again.model.layouts["L10"]?.columns[1] == [[6]])
        // per ⌃⌥1 aufs leere MacBook (Vollbild), dann ↩: bleibt auf dem MacBook, springt nicht auf den externen zurück
        let lone = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        let full = run(lone, m, focus: 6, "to-macbook")
        expect(full.moves.first == Move(6, 1, laptop.frame))
        let mx = run([w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), w(6, 1, 0, 0, 1710, 1112)], full.model, focus: 6, "maximize")
        expect(mx.moves == [] && mx.model.places?["6"]?.key == "11")   // Rückweg per ⌃⌥2 bleibt möglich
        // ohne gemerkten Platz: wie bisher unten in die Mitte
        expect(run([w(1, 1, 0, 0, 855, 1112), w(4, 2, 2350, 0, 1280, 1440)], m, focus: 1, "to-external").model.layouts["11"]?.columns[1] == [[4], [1]])
    }

    func testMoveWithinStack() {
        // rechts 5/6/7: ↓ auf 5 → 6/5/7, ↑ auf 5 ganz oben → nichts
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 480), w(6, 2, 3630, 480, 640, 480), w(7, 2, 3630, 960, 640, 480)]
        let m = ext3([[], [[4]], [[5], [6], [7]]])
        let d = run(ws, m, focus: 5, "move-down")
        expect(d.model.layouts["11"]?.columns[2] == [[6], [5], [7]])
        expect(d.moves.first == Move(5, 2, Rect(x: 3630, y: 480, w: 640, h: 480)) && d.moves.contains(Move(6, 2, Rect(x: 3630, y: 0, w: 640, h: 480))))
        expect(run(ws, m, focus: 5, "move-up").moves == [])
        expect(run(ws, m, focus: 7, "move-down").moves == [])
        // halbe Spalte: ↓ wechselt in die freie Hälfte
        let h = run([ws[0], w(5, 2, 3630, 0, 640, 720)], ext3([[], [[4]], [[5], []]]), focus: 5, "move-down")
        expect(h.model.layouts["11"]?.columns[2] == [[], [5]] && h.moves == [Move(5, 2, bottom(right))])
        // geteilte Fläche, freies Fenster: nichts
        expect(run([w(4, 2, 2350, 0, 1280, 1440), w(8, 2, 2350, 0, 1280, 1440)], ext3([[], [[4, 8]], []]), focus: 4, "move-down").moves == [])
        expect(run([w(9, 2, 2000, 300, 900, 700)], LayoutModel(), focus: 9, "move-up").moves == [])
        // MacBook: Zweierstapel tauschen
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1], [2]], []])])
        let l = run([w(1, 1, 0, 0, 855, 556), w(2, 1, 0, 556, 855, 556)], lm, focus: 2, "move-up")
        expect(l.model.layouts["L10"]?.columns[0] == [[2], [1]])
    }

    func testFocusTargets() {
        // extern: links 2, Mitte 4 oben / 5 unten, rechts 6 (davor verdeckt 7 an gleicher Stelle); Laptop links 1
        let ws = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 720), w(5, 2, 2350, 720, 1280, 720),
                  w(6, 2, 3630, 0, 640, 1440), w(7, 2, 3630, 0, 640, 1440), w(1, 1, 0, 0, 855, 1112)]
        func target(_ f: Int, _ d: String) -> Int? {
            Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: f, builtinUUID: "BUILTIN"), LayoutModel()).focusTarget(d)
        }
        expect(target(5, "up") == 4 && target(4, "down") == 5)
        expect(target(4, "left") == 2 && target(5, "right") == 6)      // vorderes von zwei gleich liegenden
        expect(target(2, "left") == 1)                                   // über den Rand auf den Laptop
        expect(target(6, "right") == nil && target(4, "up") == nil)
    }

    func testFocusTargetsFullscreen() {
        // echte Anordnung: extern über dem Laptop (Logo-Setup); ↓ vom externen Fenster soll das native
        // Vollbild auf dem Laptop fokussieren, ↑ aus dem Vollbild das externe Fenster – wie ein dort
        // maximes (freies, vollflächiges) Fenster, das ohnehin schon Ziel ist
        let oben = Display(index: 2, uuid: "EXT", frame: Rect(x: 0, y: -1080, w: 1920, h: 1080))
        let unten = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 105, y: 0, w: 1710, h: 1112))
        let sp = [Space(id: 21, display: 2, visible: true), Space(id: 20, display: 1, visible: true)]
        func ziel(_ f: Int, _ ws: [Window], _ d: String) -> Int? {
            Planner(Scene(displays: [unten, oben], spaces: sp, windows: ws, focusID: f, builtinUUID: "BUILTIN"),
                    LayoutModel()).focusTarget(d)
        }
        let extern = w(4, 2, 100, -1000, 800, 600)   // Mitte y = −700
        let voll = Window(id: 9, app: "V", display: 1, frame: Rect(x: 105, y: 0, w: 1710, h: 1074), nativeFullscreen: true)
        let maxi = Window(id: 8, app: "M", display: 1, frame: Rect(x: 105, y: 0, w: 1710, h: 1074))   // ↩ maximes Fenster
        expect(ziel(4, [extern, voll], "down") == 9)   // Vollbild darunter ist Focus-Ziel
        expect(ziel(9, [extern, voll], "up") == 4)     // und umgekehrt
        expect(ziel(4, [extern, maxi], "down") == 8)   // maximes Fenster verhält sich gleich
        // unter dem Laptop liegt nichts: ↓ nimmt nichts an, ↑ findet das Vollbild oben
        let vollOben = Window(id: 7, app: "V", display: 2, frame: Rect(x: 0, y: -1080, w: 1920, h: 1080), nativeFullscreen: true)
        let mac = w(1, 1, 200, 100, 800, 600)
        expect(ziel(1, [mac, vollOben], "down") == nil && ziel(1, [mac, vollOben], "up") == 7)
    }

    func testNonResizableWindowsStayFree() {
        // Laptop: Nextcloud frei, Finder-Kopierfenster (404×88, Größe nicht änderbar) erscheint → bleibt frei,
        // Nextcloud wird nicht verteilt
        let copy = Window(id: 9, app: "Finder", display: 1, frame: Rect(x: 1220, y: 0, w: 404, h: 88), resizable: false)
        let nc = w(5, 1, 200, 100, 900, 700)
        let o = run([copy, nc], LayoutModel(), focus: 9, "new")
        expect(o.moves == [] && o.model == LayoutModel())
        // ← auf Nextcloud: das Kopierfenster wird nicht als „anderes Fenster“ auf die freie Seite geholt
        let o2 = run([nc, copy], LayoutModel(), focus: 5, "left")
        expect(o2.moves == [Move(5, 1, lhalf)] && !o2.model.contains(9))
        // per Taste ausdrücklich: geht
        expect(run([copy, nc], LayoutModel(), focus: 9, "left").model.contains(9))
    }

    func testStackKeysAndCycling() {
        // tr auf freiem Fenster: oben in die rechte Spalte, der Rest rückt nach unten
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), w(9, 2, 2000, 300, 900, 700)]
        let o = run(ws, ext3([[], [[4]], [[5]]]), focus: 9, "tr")
        expect(o.moves == [Move(9, 2, top(right)), Move(5, 2, bottom(right))])
        // schon oben, Spalte gestapelt → Breite ¼ → ⅓, beide ziehen mit, Mitte wird schmaler
        let o2 = run([ws[0], w(5, 2, 3630, 720, 640, 720), w(9, 2, 3630, 0, 640, 720)], o.model, focus: 9, "tr")
        expect(approx(o2.model.layouts["11"]?.bounds, [0.25, 2.0 / 3]))
        expect(o2.moves.contains(Move(9, 2, Rect(x: 3417, y: 0, w: 853, h: 720))))
        expect(o2.moves.contains(Move(4, 2, Rect(x: 2350, y: 0, w: 1067, h: 1440))))
        // place tr auf einem Fenster, das schon rechts liegt: nie umschalten
        expect(run([ws[0], w(5, 2, 3630, 0, 640, 1440)], ext3([[], [[4]], [[5]]]), focus: 5, "tr", placing: true).moves == [])
        // Mitte ½ → ⅓ (Seiten ⅓) → ⅔ (Seiten ⅙) → ½
        let c1 = run([w(4, 2, 2350, 0, 1280, 1440)], ext3([[], [[4]], []]), focus: 4, "center")
        expect(approx(c1.model.layouts["11"]?.bounds, [1.0 / 3, 2.0 / 3]))
        let c2 = run([w(4, 2, 2563, 0, 853, 1440)], c1.model, focus: 4, "center")
        expect(approx(c2.model.layouts["11"]?.bounds, [1.0 / 6, 5.0 / 6]))
        let c3 = run([w(4, 2, 2137, 0, 1706, 1440)], c2.model, focus: 4, "center")
        expect(approx(c3.model.layouts["11"]?.bounds, [0.25, 0.75]))
        // freie Breite (gezogen): Mitte 0,4 → ½
        expect(approx(run([w(4, 2, 2478, 0, 1024, 1440)], ext3([0.3, 0.7], [[], [[4]], []]), focus: 4, "center").model.layouts["11"]?.bounds, [0.25, 0.75]))
        // Seitenspalte aus ⅙: eigener Druck → ¼
        expect(approx(run([w(2, 2, 1710, 0, 427, 1440)], ext3([1.0 / 6, 5.0 / 6], [[[2]], [], []]), focus: 2, "tl").model.layouts["11"]?.bounds, [0.25, 5.0 / 6]))
        // ohne andere Spaltenfenster: Standardbreiten
        let f = run([w(9, 2, 2000, 300, 900, 700)], ext3([1.0 / 3, 5.0 / 6], [[], [], []]), focus: 9, "tl")
        expect(approx(f.model.layouts["11"]?.bounds, [0.25, 0.75]) && f.moves == [Move(9, 2, top(left))])
    }

    func testWideWindows() {
        // ¼|½|¼: links 2, Mitte 4, rechts 5; ⌃⌥⇧A auf 9 → über links+Mitte, volle Höhe; 2 und 4 bleiben dahinter
        let ws = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), w(9, 2, 2000, 300, 900, 700)]
        let m = ext3([[[2]], [[4]], [[5]]])
        let o = run(ws, m, focus: 9, "wide-left")
        expect(o.moves == [Move(9, 2, Rect(x: 1710, y: 0, w: 1920, h: 1440))])
        expect(o.model.layouts["11"]?.wide == [ScreenLayout.Wide(id: 9, col: 0, cols: 2)] && o.model.layouts["11"]?.columns == m.layouts["11"]?.columns)
        // erneuter Druck: rechte Spalte ¼ → ⅓, das breite Fenster wird schmaler
        let ws2 = [ws[0], ws[1], ws[2], w(9, 2, 1710, 0, 1920, 1440)]
        let o2 = run(ws2, o.model, focus: 9, "wide-left")
        expect(approx(o2.model.layouts["11"]?.bounds, [0.25, 2.0 / 3]))
        expect(o2.moves.contains(Move(9, 2, Rect(x: 1710, y: 0, w: 1707, h: 1440))))
        // ⌃⌥⇧S: über Mitte+rechts
        let o3 = run(ws, m, focus: 9, "wide-right")
        expect(o3.moves == [Move(9, 2, Rect(x: 2350, y: 0, w: 1920, h: 1440))])
        // Innenkante ziehen (rechte Kante von 9 auf 3800): Grenze rechts folgt, rechte Spalte zieht nach
        var p = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: [ws[0], ws[1], w(5, 2, 3630, 0, 640, 1440), w(9, 2, 1710, 0, 2090, 1440)],
                              focusID: nil, builtinUUID: "BUILTIN", existing: [2, 4, 5, 9]), o.model)
        let o4 = p.reconcile(previous: [2: 2, 4: 2, 5: 2, 9: 2])
        expect(approx(o4.model.layouts["11"]?.bounds, [0.25, 2090.0 / 2560]))
        expect(o4.moves.contains(Move(5, 2, Rect(x: 3800, y: 0, w: 470, h: 1440))))
        // →/← auf dem breiten Fenster: Breite gegen die verbleibende Spalte (rechts ¼ → ⅙ bzw. ¼ → ⅓), bleibt breit
        let gr = run(ws2, o.model, focus: 9, "right")
        expect(approx(gr.model.layouts["11"]?.bounds, [0.25, 5.0 / 6]) && gr.model.layouts["11"]?.wide != nil)
        expect(gr.moves.contains(Move(9, 2, Rect(x: 1710, y: 0, w: 2133, h: 1440))))
        expect(approx(run(ws2, o.model, focus: 9, "left").model.layouts["11"]?.bounds, [0.25, 2.0 / 3]))
        // an den Enden bleibt es stehen
        var narrow = o.model; narrow.layouts["11"]!.bounds = [0.25, 5.0 / 6]
        expect(approx(run(ws2, narrow, focus: 9, "right").model.layouts["11"]?.bounds, [0.25, 5.0 / 6]))
        // breit über Mitte+rechts: ← verbreitert (linke Spalte schmaler)
        let wr = run(ws, m, focus: 9, "wide-right")
        let ws3 = [ws[0], ws[1], ws[2], w(9, 2, 2350, 0, 1920, 1440)]
        expect(approx(run(ws3, wr.model, focus: 9, "left").model.layouts["11"]?.bounds, [1.0 / 6, 0.75]))
        // Stapeltaste auf dem breiten Fenster: wieder normal einsortiert
        let o5 = run(ws2, o.model, focus: 9, "br")
        expect(o5.model.layouts["11"]?.wide == nil && o5.model.layouts["11"]?.columns[2] == [[5], [9]])
        // geschlossen: dahinter liegende Fenster bleiben, wo sie sind
        var q = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: Array(ws[0...2]), focusID: nil, builtinUUID: "BUILTIN",
                              existing: [2, 4, 5]), o.model)
        let o6 = q.reconcile(previous: [2: 2, 4: 2, 5: 2, 9: 2])
        expect(o6.moves == [] && o6.model.layouts["11"]?.wide == nil)
    }

    func testSideKeysKeepHalfFree() {
        // tr in leere rechte Spalte: obere Hälfte, unten bleibt frei
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(9, 2, 2000, 300, 900, 700)]
        let o = run(ws, ext3([[], [[4]], []]), focus: 9, "tr")
        expect(o.moves == [Move(9, 2, top(right))] && o.model.layouts["11"]?.columns[2] == [[9], []])
        // erneuter Druck auf tr: Breite wechselt, Hälfte bleibt frei
        let o2 = run([ws[0], w(9, 2, 3630, 0, 640, 720)], o.model, focus: 9, "tr")
        expect(approx(o2.model.layouts["11"]?.bounds, [0.25, 2.0 / 3]) && o2.model.layouts["11"]?.columns[2] == [[9], []])
        // br auf ein anderes Fenster: füllt die freie untere Hälfte
        let o3 = run([ws[0], w(9, 2, 3630, 0, 640, 720), w(8, 2, 2000, 300, 900, 700)], o.model, focus: 8, "br")
        expect(o3.moves == [Move(8, 2, bottom(right))] && o3.model.layouts["11"]?.columns[2] == [[9], [8]])
        // tr auf ein anderes Fenster: oben dazu, die freie untere Hälfte verschwindet, 9 rutscht nach unten
        let o3b = run([ws[0], w(9, 2, 3630, 0, 640, 720), w(8, 2, 2000, 300, 900, 700)], o.model, focus: 8, "tr")
        expect(o3b.model.layouts["11"]?.columns[2] == [[8], [9]] && o3b.moves.contains(Move(9, 2, bottom(right))))
        // br auf ein anderes Fenster neben einem unteren Halbfenster: 9 rutscht nach oben
        let lowHalf = ext3([[], [[4]], [[], [9]]])
        let o3c = run([ws[0], w(9, 2, 3630, 720, 640, 720), w(8, 2, 2000, 300, 900, 700)], lowHalf, focus: 8, "br")
        expect(o3c.model.layouts["11"]?.columns[2] == [[9], [8]] && o3c.moves.contains(Move(9, 2, top(right))))
        // br auf das obere Fenster selbst: wechselt in die untere Hälfte
        let o4 = run([ws[0], w(9, 2, 3630, 0, 640, 720)], o.model, focus: 9, "br")
        expect(o4.moves == [Move(9, 2, bottom(right))] && o4.model.layouts["11"]?.columns[2] == [[], [9]])
        // → auf das halbe Fenster: ganze Spalte, erst danach wechselt die Breite
        let o5 = run([ws[0], w(9, 2, 3630, 0, 640, 720)], o.model, focus: 9, "right")
        expect(o5.moves == [Move(9, 2, right)] && o5.model.layouts["11"]?.columns[2] == [[9]])
        expect(approx(run([ws[0], w(9, 2, 3630, 0, 640, 1440)], o5.model, focus: 9, "right").model.layouts["11"]?.bounds, [0.25, 2.0 / 3]))
        // → auf ein freies Fenster: ganze Spalte (keine freie Hälfte)
        expect(run(ws, ext3([[], [[4]], []]), focus: 9, "right").moves == [Move(9, 2, right)])
        // Mitte (tc) bleibt voll hoch
        expect(run([w(9, 2, 2000, 300, 900, 700)], LayoutModel(), focus: 9, "tc").moves == [Move(9, 2, mid)])
        // bl auf dem Laptop-Fenster holt es nach extern: untere Hälfte
        let lap = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], []])])
        expect(run([w(1, 1, 0, 0, 855, 1112)], lap, focus: 1, "bl").moves.first == Move(1, 2, bottom(left)))
        // Laptop: q2 (rechts oben, unten frei), → auf das Fenster → ganze Spalte
        let q = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2], []]])])
        let o6 = run([w(1, 1, 0, 0, 855, 1112), w(2, 1, 855, 0, 855, 556)], q, focus: 2, "right")
        expect(o6.moves == [Move(2, 1, rhalf)] && o6.model.layouts["L10"]?.columns[1] == [[2]])
    }

    func testSideArrows() {
        func ext(_ b0: Double) -> ([Window], LayoutModel) {
            let x1 = (1710 + b0 * 2560).rounded()
            return ([w(2, 2, 1710, 0, x1 - 1710, 1440), w(4, 2, x1, 0, 3630 - x1, 1440)], ext3([b0, 0.75], [[[2]], [[4]], []]))
        }
        func b(_ x: (([Window], LayoutModel)), _ a: String) -> [Double]? { run(x.0, x.1, focus: 2, a).model.layouts["11"]?.bounds }
        expect(approx(b(ext(1.0 / 3), "left"), [0.25, 0.75]))          // ⅓ + ← → ¼
        expect(approx(b(ext(0.25), "left"), [1.0 / 3, 0.75]))          // ¼ + ← → ⅓ (klein → groß)
        expect(approx(b(ext(0.25), "right"), [1.0 / 3, 0.75]))         // ¼ + → → ⅓
        expect(approx(b(ext(0.29), "right"), [1.0 / 3, 0.75]))         // frei gezogen → nächster Wert in Druckrichtung
        expect(approx(b(ext(1.0 / 6), "right"), [0.25, 0.75]))         // ⅙ + → → ¼
        let mv = run(ext(1.0 / 3).0, ext(1.0 / 3).1, focus: 2, "right")   // ⅓ + → → rechte Spalte
        expect(mv.model.layouts["11"]?.columns[2] == [[2]])
        // Laptop: 1 links, 2 rechts
        func lap(_ bd: Double) -> ([Window], LayoutModel) {
            let x = (bd * 1710).rounded()
            return ([w(1, 1, 0, 0, x, 1112), w(2, 1, x, 0, 1710 - x, 1112)],
                    LayoutModel(layouts: ["L10": ScreenLayout(bounds: [bd], columns: [[[1]], [[2]]])]))
        }
        func lb(_ bd: Double, _ a: String) -> LayoutModel { let l = lap(bd); return run(l.0, l.1, focus: 1, a).model }
        expect(approx(lb(2.0 / 3, "left").layouts["L10"]?.bounds, [0.5]))      // ⅔ + ← → ½
        expect(approx(lb(0.5, "left").layouts["L10"]?.bounds, [1.0 / 3]))      // ½ + ← → ⅓
        expect(approx(lb(1.0 / 3, "left").layouts["L10"]?.bounds, [2.0 / 3]))  // ⅓ + ← → ⅔
        expect(approx(lb(1.0 / 3, "right").layouts["L10"]?.bounds, [0.5]))     // ⅓ + → → ½
        let flip = lb(2.0 / 3, "right")                                    // ⅔ + → → rechts, ½|½
        expect(approx(flip.layouts["L10"]?.bounds, [0.5]) && flip.layouts["L10"]?.columns[1] == [[1, 2]])
    }

    func testLaptopPinAndDistribute() {
        let st = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], []])])
        // 1 links, 9 frei → ← auf 9: 9 links, 1 wandert nach rechts
        let a = [w(1, 1, 0, 0, 855, 1112), w(9, 1, 300, 300, 500, 400)]
        expect(run(a, st, focus: 9, "left").moves == [Move(9, 1, lhalf), Move(1, 1, rhalf)])
        // rechts belegt → nichts verteilen, 1 bleibt dahinter
        var st2 = st; st2.layouts["L10"]!.columns[1] = [[2]]
        expect(run(a + [w(2, 1, 855, 0, 855, 1112)], st2, focus: 9, "left").moves == [Move(9, 1, lhalf)])
        // neues Fenster neben einem frei liegenden: neues links, das andere rechts
        let c = [w(9, 1, 300, 300, 500, 400), w(3, 1, 200, 100, 700, 600)]
        expect(run(c, LayoutModel(), focus: 9, "new").moves == [Move(9, 1, lhalf), Move(3, 1, rhalf)])
        // Obsidian (5) maximiert, gemerkt ¼ ohne Spaltenfenster → ← auf Terminal beginnt mit ½|½
        let mx = [w(6, 1, 300, 200, 600, 500), w(5, 1, 0, 0, 1710, 1112)]
        let o = run(mx, LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.25])]), focus: 6, "left")
        expect(approx(o.model.layouts["L10"]?.bounds, [0.5]) && o.moves == [Move(6, 1, lhalf), Move(5, 1, rhalf)])
        // Spalten belegt → gemerkte Breite bleibt
        let lw = [w(1, 1, 0, 0, 428, 1112), w(6, 1, 600, 200, 600, 500)]
        let o2 = run(lw, LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.25], columns: [[[1]], []])]), focus: 6, "right")
        expect(approx(o2.model.layouts["L10"]?.bounds, [0.25]))
    }

    func testLaptopStacks() {
        // q1 auf freiem Fenster: oben links, das vorhandene rutscht nach unten; rechte Spalte bleibt
        let ws = [w(1, 1, 0, 0, 855, 1112), w(2, 1, 855, 0, 855, 1112), w(9, 1, 300, 300, 500, 400)]
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        expect(run(ws, m, focus: 9, "q1").moves == [Move(9, 1, Rect(x: 0, y: 0, w: 855, h: 556)), Move(1, 1, Rect(x: 0, y: 556, w: 855, h: 556))])
        // ⅓|⅔, q4 auf leerer rechter Spalte → nur die untere Hälfte
        let m2 = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [1.0 / 3], columns: [[[1]], []])])
        expect(run([w(1, 1, 0, 0, 570, 1112), ws[2]], m2, focus: 9, "q4").moves == [Move(9, 1, Rect(x: 570, y: 556, w: 1140, h: 556))])
        // Stapel 1/2 links, 2 geht nach rechts (leer) → volle Höhe, 1 wieder voll hoch
        let m3 = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1], [2]], []])])
        let o = run([w(1, 1, 0, 0, 855, 556), w(2, 1, 0, 556, 855, 556)], m3, focus: 2, "right")
        expect(o.moves == [Move(2, 1, rhalf), Move(1, 1, lhalf)])
        // Taste holt ein Laptop-Fenster auf den externen Monitor → die andere Laptop-Spalte füllt
        let m4 = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        let o4 = run([w(1, 1, 0, 0, 855, 1112), w(2, 1, 855, 0, 855, 1112)], m4, focus: 1, "tl")
        expect(o4.moves.contains(Move(2, 1, laptop.frame)) && o4.moves.first?.id == 1)
        expect(o4.model.layouts["L10"]?.ids == [] && o4.model.layouts["11"]?.columns[0] == [[1], []])
    }

    func testMaximize() {
        // Mitte: 4 oben, 5 unten (fokussiert) → aufgelöst, 5 vorn
        let ws = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 720), w(5, 2, 2350, 720, 1280, 720)]
        let m = ext3([[[2]], [[4], [5]], []])
        let o = run(ws, m, focus: 5, "maximize")
        expect(o.model.layouts["11"]?.columns[1] == [[5, 4]] && o.moves == [Move(5, 2, mid), Move(4, 2, mid)])
        // aufgelöst, nochmal ↩ → ganzer Bildschirm, 5 frei
        let un = [ws[0], w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 2350, 0, 1280, 1440)]
        let o2 = run(un, o.model, focus: 5, "maximize")
        expect(o2.moves == [Move(5, 2, ext.frame)] && !o2.model.contains(5))
        // Space stapelt die aufgelöste Mitte neu
        expect(run(un, o.model, focus: 5, "center").model.layouts["11"]?.columns[1] == [[4], [5]])
        // Seitenfenster: erst in voller Höhe in die Mitte, die Mittelfenster dahinter
        let o4 = run(ws, m, focus: 2, "maximize")
        expect(o4.model.layouts["11"]?.columns == [[], [[2, 4, 5]], []])
        expect(o4.moves.first == Move(2, 2, mid) && o4.moves.contains(Move(4, 2, mid)))
        // freies Fenster ohne Layout: ebenfalls zuerst in die Mitte
        expect(run([w(7, 2, 2000, 300, 900, 700)], LayoutModel(), focus: 7, "maximize").moves == [Move(7, 2, mid)])
        // MacBook-Split: nur dieses Fenster ganzer Bildschirm, das andere bleibt in seiner Spalte
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        let o5 = run([w(1, 1, 0, 0, 855, 1112), w(2, 1, 855, 0, 855, 1112)], lm, focus: 1, "maximize")
        expect(o5.moves == [Move(1, 1, laptop.frame)] && o5.model.layouts["L10"]?.columns == [[], [[2]]])
    }

    func testFourths() {
        // extern ⅓|⅓|⅓: links 2, Mitte 4; 9 frei → first-fourth: links ⅙, 2 oben, 9 unten, Mitte breiter
        let ws = [w(2, 2, 1710, 0, 853, 1440), w(4, 2, 2563, 0, 854, 1440), w(9, 2, 2000, 300, 900, 700)]
        let o = run(ws, ext3([1.0 / 3, 2.0 / 3], [[[2]], [[4]], []]), focus: 9, "first-fourth")
        expect(approx(o.model.layouts["11"]?.bounds, [1.0 / 6, 2.0 / 3]))
        expect(o.moves.contains(Move(9, 2, Rect(x: 1710, y: 720, w: 427, h: 720))))
        expect(o.moves.contains(Move(2, 2, Rect(x: 1710, y: 0, w: 427, h: 720))))
        expect(o.moves.contains(Move(4, 2, Rect(x: 2137, y: 0, w: 1280, h: 1440))))
        // Laptop: 1 links, last-fourth auf 9 → rechts ¼, 1 bekommt ¾
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], []])])
        let o2 = run([w(1, 1, 0, 0, 855, 1112), w(9, 1, 300, 300, 500, 400)], lm, focus: 9, "last-fourth")
        expect(o2.moves == [Move(9, 1, Rect(x: 1283, y: 0, w: 427, h: 1112)), Move(1, 1, Rect(x: 0, y: 0, w: 1283, h: 1112))])
        // Laptop: Obsidian maximiert, Terminal → first-fourth: Terminal links ¼, Obsidian rechts ¾
        let o3 = run([w(6, 1, 1282, 0, 428, 1112), w(5, 1, 0, 0, 1710, 1112)], LayoutModel(), focus: 6, "first-fourth")
        expect(o3.moves == [Move(6, 1, Rect(x: 0, y: 0, w: 428, h: 1112)), Move(5, 1, Rect(x: 428, y: 0, w: 1282, h: 1112))])
    }

    func testMoveBetweenScreens() {
        // extern rechts 5/9; Laptop links 1 → to-macbook: freie rechte Laptop-Spalte, 5 rückt nach
        let ws = [w(1, 1, 0, 0, 855, 1112), w(5, 2, 3630, 0, 640, 720), w(9, 2, 3630, 720, 640, 720)]
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [], [[5], [9]]]),
                                      "L10": ScreenLayout(bounds: [0.5], columns: [[[1]], []])])
        let o = run(ws, m, focus: 9, "to-macbook")
        expect(o.moves == [Move(9, 1, rhalf), Move(5, 2, right)])
        // Laptop leer → maximiert
        expect(run(Array(ws[1...]), m, focus: 9, "to-macbook").moves.first == Move(9, 1, laptop.frame))
        // to-external: unten in den Mittelstapel; Laptop-Spalte rechts war leer → nichts füllen
        let o3 = run(ws, m, focus: 1, "to-external")
        expect(o3.moves == [Move(1, 2, mid)])
        expect(run(ws, m, focus: 9, "to-external").moves == [])
    }

    func testFloatCenterAndQuarters() {
        // rechts 5/6; ⌃⌥C auf 5 → mittig, Größe bleibt, frei; 6 volle Höhe
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        let m = ext3([[], [[4]], [[5], [6]]])
        let o = run(ws, m, focus: 5, "float-center")
        expect(o.moves == [Move(5, 2, Rect(x: 2670, y: 360, w: 640, h: 720)), Move(6, 2, right)])
        expect(!o.model.contains(5))
        // Viertel extern: frei, Spalte rückt nach
        let q = run(ws, m, focus: 5, "q4")
        expect(q.moves == [Move(5, 2, Rect(x: 2990, y: 720, w: 1280, h: 720)), Move(6, 2, right)])
    }

    func testRestackForcesTargets() {
        let ws = [w(4, 2, 2300, 50, 1200, 1300)]
        expect(run(ws, ext3([[], [[4]], []]), focus: 4, "restack").moves == [Move(4, 2, mid)])
    }

    func testExcludedDisplay() {
        // Fernseher (Bildschirm 3, ignore-display) fehlt in der Szene, seine Fenster tragen weiter Index 3
        let tvWin = w(9, 3, 4400, 100, 1200, 800)
        // Stapeltaste auf einem Fenster dort holt es herüber (wie vom Laptop); Tasten für den eigenen Bildschirm: nichts
        let ok = run([w(4, 2, 2350, 0, 1280, 1440), tvWin], ext3([[], [[4]], []]), focus: 9, "tl")
        expect(ok.model.layouts["11"]?.columns[0] == [[9], []] && ok.moves.first?.display == 2)
        expect(run([w(4, 2, 2350, 0, 1280, 1440), tvWin], ext3([[], [[4]], []]), focus: 9, "q1").moves == [])
        // neu dort erschienen: herüber, unten in den Mittelstapel
        let sc = Scene(displays: [laptop, ext], spaces: spaces, windows: [w(4, 2, 2350, 0, 1280, 1440), tvWin], focusID: nil, builtinUUID: "BUILTIN")
        let o = Planner.rescue(9, scene: sc, model: ext3([[], [[4]], []]))
        expect(o?.moves == [Move(9, 2, bottom(mid)), Move(4, 2, top(mid))] && o?.model.layouts["11"]?.columns[1] == [[4], [9]])
        // nur Laptop + Fernseher: auf den Laptop, nach der Laptop-Regel (allein → bleibt) mittig
        let lap = Scene(displays: [laptop], spaces: [spaces[1]], windows: [w(9, 3, 1710, 0, 2000, 1200)], focusID: nil, builtinUUID: "BUILTIN")
        let o2 = Planner.rescue(9, scene: lap, model: LayoutModel())
        expect(o2?.moves.count == 1 && o2?.moves.first?.display == 1 && o2?.moves.first?.frame == Rect(x: 86, y: 56, w: 1539, h: 1001))
        // Fenster auf einem verwalteten Bildschirm: kein Fall
        expect(Planner.rescue(4, scene: sc, model: LayoutModel()) == nil)
        // ein Spaltenfenster auf den Fernseher gezogen: verlässt die Spalte, die Mitte schließt die Lücke
        var p = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: [w(4, 2, 2350, 0, 1280, 720), tvWin],
                              focusID: nil, builtinUUID: "BUILTIN", existing: [4, 9]), ext3([[], [[4], [9]], []]))
        let o3 = p.reconcile(previous: [4: 2, 9: 2])
        expect(!o3.model.contains(9) && o3.moves == [Move(4, 2, mid)])
    }

    func testSwap() {
        func swap(_ ws: [Window], _ m: LayoutModel, _ f: Int, _ partner: Int?) -> Outcome {
            var p = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: f, builtinUUID: "BUILTIN"), m)
            p.partner = partner
            return p.decide("swap")
        }
        // links 1 (¼), Mitte 2 oben / 3 unten mit eigenen Höhen: 1 ↔ 3 tauschen nur die Fenster, Höhen bleiben
        var m = ext3([[[1]], [[2], [3]], []])
        m.layouts["11"]!.weights = ["2": 1.5, "3": 0.5]
        let ws = [w(1, 2, 1710, 0, 640, 1440), w(2, 2, 2350, 0, 1280, 1080), w(3, 2, 2350, 1080, 1280, 360)]
        let o = swap(ws, m, 1, 3)
        expect(o.model.layouts["11"]?.columns == [[[3]], [[2], [1]], []] && o.model.layouts["11"]?.bounds == [0.25, 0.75])
        expect(o.model.layouts["11"]?.weights == ["2": 1.5, "1": 0.5])
        expect(o.moves.count == 2 && o.moves.contains(Move(3, 2, left)) && o.moves.contains(Move(1, 2, Rect(x: 2350, y: 1080, w: 1280, h: 360))))
        // Partner frei: es nimmt den Spaltenplatz, das Spaltenfenster seinen Rahmen
        let fr = Rect(x: 2000, y: 200, w: 900, h: 700)
        let o2 = swap(ws + [w(9, 2, 2000, 200, 900, 700)], m, 1, 9)
        expect(o2.model.layouts["11"]?.columns[0] == [[9]] && !o2.model.contains(1))
        expect(o2.moves.contains(Move(9, 2, left)) && o2.moves.contains(Move(1, 2, fr)))
        // über Bildschirme: Laptop-Spalte ↔ externe Spalte
        let lap = LayoutModel(layouts: ["11": m.layouts["11"]!, "L10": ScreenLayout(bounds: [0.5], columns: [[[5]], [[6]]])])
        let o3 = swap(ws + [w(5, 1, 0, 0, 855, 1112), w(6, 1, 855, 0, 855, 1112)], lap, 5, 1)
        expect(o3.model.layouts["L10"]?.columns[0] == [[1]] && o3.model.layouts["11"]?.columns[0] == [[5]])
        expect(o3.moves.contains(Move(1, 1, lhalf)) && o3.moves.contains(Move(5, 2, left)))
        // kein Partner: nichts
        expect(swap(ws, m, 1, nil).moves == [] && swap(ws, m, 1, 1).moves == [])
    }

    func testPlace() {
        expect(PlaceTarget.parse(["center", "2"]) == PlaceTarget(column: .center, position: .index(2)))
        expect(PlaceTarget.parse(["mac-left"]) == PlaceTarget(column: .macLeft, position: .none))
        expect(PlaceTarget.parse(["left", "top"])?.position == .top && PlaceTarget.parse(["right", "bottom"])?.position == .bottom)
        expect(PlaceTarget.parse(["middle"]) == nil && PlaceTarget.parse(["left", "0"]) == nil && PlaceTarget.parse(["mac-left", "3"]) == nil)
        let m = ext3([[[1]], [[2], [3]], []])
        let ws = [w(1, 2, 1710, 0, 640, 1440), w(2, 2, 2350, 0, 1280, 720), w(3, 2, 2350, 720, 1280, 720), w(9, 2, 2000, 300, 900, 700)]
        // an Platz 1 der Mitte
        let o = run(ws, m, focus: 9, "place center 1")
        expect(o.model.layouts["11"]?.columns[1] == [[9], [2], [3]] && o.model.layouts["11"]?.bounds == [0.25, 0.75])
        expect(o.moves.contains(Move(9, 2, Rect(x: 2350, y: 0, w: 1280, h: 480))))
        // nochmal: nichts (keine Breitenänderung wie bei tc)
        let ws2 = [ws[0], w(2, 2, 2350, 480, 1280, 480), w(3, 2, 2350, 960, 1280, 480), w(9, 2, 2350, 0, 1280, 480)]
        let again = run(ws2, o.model, focus: 9, "place center 1")
        expect(again.model == o.model && again.moves == [])
        // 2 nach unten, N zu groß → unten; leere rechte Spalte → volle Höhe
        expect(run(ws, m, focus: 2, "place center bottom").model.layouts["11"]?.columns[1] == [[3], [2]])
        expect(run(ws, m, focus: 9, "place center 7").model.layouts["11"]?.columns[1] == [[2], [3], [9]])
        let r = run(ws, m, focus: 9, "place right")
        expect(r.model.layouts["11"]?.columns[2] == [[9]] && r.moves.contains(Move(9, 2, right)))
        // leeres Layout: Standardbreiten
        expect(run([w(9, 2, 2000, 300, 900, 700)], LayoutModel(), focus: 9, "place left").model.layouts["11"]?.bounds == [0.25, 0.75])
        // MacBook: vorn in die Spalte; als Hälfte
        let lap = run(ws, m, focus: 9, "place mac-right")
        expect(lap.model.layouts["L10"]?.columns[1] == [[9]] && lap.moves.contains { $0.id == 9 && $0.display == 1 })
        let half = run(ws, m, focus: 9, "place mac-left bottom")
        expect(half.model.layouts["L10"]?.columns[0] == [[], [9]])
        // nur MacBook: extern geht nicht
        var p = Planner(Scene(displays: [laptop], spaces: [spaces[1]], windows: [w(9, 1, 100, 100, 600, 400)], focusID: 9, builtinUUID: "BUILTIN"), LayoutModel())
        expect(p.placeProblem(PlaceTarget(column: .left, position: .none)) == "kein externer Bildschirm" && p.decide("place left").moves == [])
        // Platzbeschreibung
        let q = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: ws2, focusID: nil, builtinUUID: "BUILTIN"), o.model)
        expect(q.placeOf(9) == PlaceInfo(display: 2, column: "center", slot: 1, slots: 3, shared: false, frame: Rect(x: 2350, y: 0, w: 1280, h: 480)))
        expect(q.placeOf(1)?.column == "left" && q.placeOf(1)?.slots == 1)
    }
}
