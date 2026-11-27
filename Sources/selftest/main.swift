// Selbsttest ohne XCTest/swift-testing (nur Kommandozeilen-Toolchain): swift run selftest
import Foundation
import StapelwartCore

var failures = 0, checks = 0
func expect(_ ok: @autoclosure () -> Bool, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !ok() { failures += 1; print("✗ \(file):\(line)") }
}

/// Grenzen ungefähr gleich (Anteile aus Brüchen sind nicht bitgenau)
func approx(_ a: [Double]?, _ b: [Double]) -> Bool {
    guard let a, a.count == b.count else { return false }
    return zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 }
}

struct ConfigTests {
    func testDefaultConfigParsesCleanly() {
        let c = Config.parse(Config.defaultText)
        expect(c.errors == [])
        expect(c.hotkeys.count == 21)
        expect(c.ignore == ["System Settings"])
        expect(c.minWidths["Calendar"] == 680)
    }

    func testSkhdSyntax() {
        let c = Config.parse("""
        ctrl + alt - 0x23 : tl   # Kommentar
        ctrl + alt + shift - left : left
        cmd - space : center
        """)
        expect(c.errors == [])
        expect(c.hotkeys[0] == Hotkey(keyCode: 0x23, ctrl: true, alt: true, action: "tl", line: 1))
        expect(c.hotkeys[1].keyCode == 0x7B)
        expect(c.hotkeys[1].shift)
        expect(c.hotkeys[2] == Hotkey(keyCode: 0x31, cmd: true, action: "center", line: 3))
    }

    func testErrorsCarryLineNumbers() {
        let c = Config.parse("ctrl - 0x23 : fliegen\nhyper - p : tl\nctrl - nope : tl\nminw Calendar\n")
        expect(c.hotkeys == [])
        expect(c.errors.map { String($0.prefix(8)) } == ["Zeile 1:", "Zeile 2:", "Zeile 3:", "Zeile 4:"])
    }

    func testPlace() {
        let c = Config.parse("place Signal tr\nplace Microsoft Outlook tl\nplace Foo fliegen\nplace Bar\n")
        expect(c.placements == ["Signal": "tr", "Microsoft Outlook": "tl"])
        expect(c.errors.count == 2)
    }

    func testMinwAndIgnoreNew() {
        let c = Config.parse("minw Microsoft Teams 900\nignore-new Finder\n")
        expect(c.minWidths["Microsoft Teams"] == 900)
        expect(c.ignoreNew == ["Finder"])
    }
}

struct ModelTests {
    let laptop = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 0, y: 0, w: 1710, h: 1112))
    let ext = Display(index: 2, uuid: "EXT", frame: Rect(x: 1710, y: 0, w: 2560, h: 1440))
    var spaces: [Space] { [Space(id: 11, display: 2, visible: true), Space(id: 10, display: 1, visible: true)] }

    func testRectsFromBoundsAndSlots() {
        let L = ScreenLayout(bounds: [0.25, 0.75], columns: [[[1]], [[2], [3]], []])
        expect(L.rect(col: 0, slot: 0, of: 1, in: ext.frame) == Rect(x: 1710, y: 0, w: 640, h: 1440))
        expect(L.rect(col: 1, slot: 1, of: 2, in: ext.frame) == Rect(x: 2350, y: 720, w: 1280, h: 720))
        // freie Grenze auf den Pixel: 0,3 × 2560 = 768
        let L2 = ScreenLayout(bounds: [0.3, 0.75])
        expect(L2.rect(col: 1, slot: 0, of: 1, in: ext.frame) == Rect(x: 2478, y: 0, w: 1152, h: 1440))
        // Drittel runden auf ganze Pixel, Höhe in drei Plätzen lückenlos
        let L3 = ScreenLayout(bounds: [1.0 / 3, 2.0 / 3])
        let a = L3.rect(col: 0, slot: 0, of: 3, in: ext.frame), b = L3.rect(col: 1, slot: 1, of: 3, in: ext.frame)
        expect(a == Rect(x: 1710, y: 0, w: 853, h: 480))
        expect(b.x == a.x + a.w && b.y == 480 && b.h == 480)
    }

    func testMinWidthFlushAtEdges() {
        let L = ScreenLayout(bounds: [1.0 / 6, 5.0 / 6])
        // rechts ⅙ (427 px), App braucht 800 → bündig am rechten Rand
        expect(L.rect(col: 2, slot: 0, of: 2, in: ext.frame, minWidth: 800) == Rect(x: 1710 + 1760, y: 0, w: 800, h: 720))
        // links → bündig links
        expect(L.rect(col: 0, slot: 0, of: 1, in: ext.frame, minWidth: 800).x == 1710)
        // Mitte → um die Spaltenmitte
        let M = ScreenLayout(bounds: [0.45, 0.55])
        let r = M.rect(col: 1, slot: 0, of: 1, in: ext.frame, minWidth: 600)
        expect(r.w == 600 && abs(r.midX - (1710 + 1280)) <= 1)
        // Laptop: rechte Spalte bündig rechts
        let T = ScreenLayout(bounds: [0.75])
        expect(T.rect(col: 1, slot: 0, of: 1, in: laptop.frame, minWidth: 680) == Rect(x: 1030, y: 0, w: 680, h: 1112))
    }

    func testRemoveCollapsesSlots() {
        var L = ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[2, 3], [4]], [[], [5]]])
        L.remove(2); expect(L.columns[1] == [[3], [4]])
        L.remove(3); expect(L.columns[1] == [[4]])
        L.remove(5); expect(L.columns[2] == [])     // nur noch ein bewusst leerer Platz → Spalte leer
        var m = LayoutModel(layouts: ["11": L, "L10": ScreenLayout(bounds: [0.5], columns: [[[7]], []])])
        expect(m.locate(7)?.key == "L10")
        m.remove(7); expect(!m.contains(7))
    }

    func testJSONRoundTrip() {
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.3, 0.7], columns: [[[1]], [[2, 3]], [[], [4]]])])
        expect(LayoutModel.decode(m.encoded()) == m)
        expect(LayoutModel.decode(Data("kaputt".utf8)) == nil)
    }

    func testMigrationFromTwelfths() {
        let legacy = Data(#"{"11":[4,2],"L10":9,"U11":1}"#.utf8)
        let (m, un) = LayoutModel.migrate(legacy)
        expect(m.layouts["11"]?.bounds == [4.0 / 12, 1 - 2.0 / 12])
        expect(m.layouts["L10"]?.bounds == [0.75])
        expect(un == ["11"])
    }

    func testAdoptExistingFromGeometry() {
        let c = 2560.0 / 12
        // extern ⅓|⅓|⅓ (Zustand [4,4]): links 1; Mitte aufgelöst 2+3 hintereinander; rechts 4 oben, 5 unten;
        // 6 frei. Laptop ½|½: 7 links
        let ws = [Window(id: 1, app: "A", display: 2, frame: Rect(x: 1710, y: 0, w: 4 * c, h: 1440)),
                  Window(id: 2, app: "B", display: 2, frame: Rect(x: 1710 + 4 * c, y: 0, w: 4 * c, h: 1440)),
                  Window(id: 3, app: "C", display: 2, frame: Rect(x: 1710 + 4 * c, y: 0, w: 4 * c, h: 1440)),
                  Window(id: 4, app: "D", display: 2, frame: Rect(x: 1710 + 8 * c, y: 0, w: 4 * c, h: 720)),
                  Window(id: 5, app: "E", display: 2, frame: Rect(x: 1710 + 8 * c, y: 720, w: 4 * c, h: 720)),
                  Window(id: 6, app: "F", display: 2, frame: Rect(x: 2000, y: 300, w: 900, h: 700)),
                  Window(id: 7, app: "G", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 1112))]
        let sc = Scene(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: nil, builtinUUID: "BUILTIN")
        var p = Planner(sc, LayoutModel())
        p.adoptExisting(legacy: Data(#"{"11":[4,4],"L10":6,"U11":1}"#.utf8))
        expect(p.model.layouts["11"]?.columns == [[[1]], [[2, 3]], [[4], [5]]])
        expect(p.model.layouts["L10"]?.columns == [[[7]], []])
        expect(!p.model.contains(6))
        // ohne Auflöse-Merkung wird die Mitte wieder gestapelt
        var q = Planner(sc, LayoutModel())
        q.adoptExisting(legacy: Data(#"{"11":[4,4]}"#.utf8))
        expect(q.model.layouts["11"]?.columns[1] == [[2], [3]])
    }
}

struct ReconcileTests {
    let laptop = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 0, y: 0, w: 1710, h: 1112))
    let ext = Display(index: 2, uuid: "EXT", frame: Rect(x: 1710, y: 0, w: 2560, h: 1440))
    var spaces: [Space] { [Space(id: 11, display: 2, visible: true), Space(id: 10, display: 1, visible: true)] }

    func scene(_ ws: [Window], existing: Set<Int>? = nil, focus: Int? = nil) -> Scene {
        Scene(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: focus, builtinUUID: "BUILTIN",
              existing: existing ?? Set(ws.map(\.id)))
    }
    func w(_ id: Int, _ d: Int, _ x: Double, _ y: Double, _ wd: Double, _ h: Double, app: String = "A") -> Window {
        Window(id: id, app: app, display: d, frame: Rect(x: x, y: y, w: wd, h: h))
    }
    func prev(_ ids: [Int: Int]) -> [Int: Int] { ids }

    func testClosedWindowColumnMovesUp() {
        // rechts 5 oben, 6 unten; 6 geschlossen → 5 volle Höhe; Mitte unangetastet
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], [[5], [6]]])])
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [4: 2, 5: 2, 6: 2])
        expect(o.moves == [Move(5, 2, Rect(x: 3630, y: 0, w: 640, h: 1440))])
        expect(o.model.layouts["11"]?.columns[2] == [[5]])
    }

    func testHiddenWindowReturnsToItsSlot() {
        // Spotify (6) oben rechts ausgeblendet: bleibt im Modell, Signal (5) füllt; eingeblendet → wieder oben
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], [[6], [5]]])])
        let hidden = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 720, 640, 720)]
        var p = Planner(scene(hidden, existing: [4, 5, 6]), m)
        let o = p.reconcile(previous: [4: 2, 5: 2, 6: 2])
        expect(o.moves == [Move(5, 2, Rect(x: 3630, y: 0, w: 640, h: 1440))])
        expect(o.model == m)
        // zurück: Spotify erscheint irgendwo (alte Stelle, volle Höhe überlappend) → oben, Signal unten
        let back = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 1440), w(6, 2, 3630, 0, 640, 1440, app: "Spotify")]
        var q = Planner(scene(back), o.model)
        let o2 = q.reconcile(previous: [4: 2, 5: 2])
        expect(o2.moves.contains(Move(6, 2, Rect(x: 3630, y: 0, w: 640, h: 720))))
        expect(o2.moves.contains(Move(5, 2, Rect(x: 3630, y: 720, w: 640, h: 720))))
        expect(o2.moves.count == 2)
    }

    func testMovedWindowBecomesFree() {
        // 5 per Maus/Raycast mitten auf den Bildschirm gezogen → frei, 6 rückt nach
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [], [[5], [6]]])])
        let ws = [w(5, 2, 2400, 200, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [5: 2, 6: 2])
        expect(!o.model.contains(5))
        expect(o.moves == [Move(6, 2, Rect(x: 3630, y: 0, w: 640, h: 1440))])
        // nur senkrecht verändert (Mindesthöhe, Stapel gezogen): bleibt im Modell, nichts erzwingen
        let ws2 = [w(5, 2, 3630, 0, 640, 900), w(6, 2, 3630, 720, 640, 720)]
        var q = Planner(scene(ws2), m)
        let o2 = q.reconcile(previous: [5: 2, 6: 2])
        expect(o2.moves == [] && o2.model == m)
    }

    func testOtherDisplayLeavesColumn() {
        // Teams (2) vom Laptop rechts auf den externen Monitor geschoben → Laptop links füllt den Bildschirm
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        let ws = [w(1, 1, 0, 0, 855, 1112), w(2, 2, 2000, 100, 855, 1112)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [1: 1, 2: 1])
        expect(o.moves == [Move(1, 1, Rect(x: 0, y: 0, w: 1710, h: 1112))])
        expect(o.model.layouts["L10"]?.ids == [])
    }

    func testLaptopStackHalfAndFill() {
        // links Stapel 1/2, rechts 3: 2 geschlossen → 1 volle Höhe, keine Füllung
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1], [2]], [[3]]])])
        let ws = [w(1, 1, 0, 0, 855, 556), w(3, 1, 855, 0, 855, 1112)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [1: 1, 2: 1, 3: 1])
        expect(o.moves == [Move(1, 1, Rect(x: 0, y: 0, w: 855, h: 1112))])
        // rechts Zweierstapel 2/3, links 1 geschlossen → 2 und 3 in voller Breite übereinander, danach frei
        let m2 = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2], [3]]])])
        let ws2 = [w(2, 1, 855, 0, 855, 556), w(3, 1, 855, 556, 855, 556)]
        var q = Planner(scene(ws2), m2)
        let o2 = q.reconcile(previous: [1: 1, 2: 1, 3: 1])
        expect(o2.moves == [Move(2, 1, Rect(x: 0, y: 0, w: 1710, h: 556)), Move(3, 1, Rect(x: 0, y: 556, w: 1710, h: 556))])
        expect(o2.model.layouts["L10"]?.ids == [])
        // Space gewechselt: beide Spalten unsichtbar → nichts füllen
        var r = Planner(scene([], existing: [1, 2, 3]), m2)
        let o3 = r.reconcile(previous: [1: 1, 2: 1, 3: 1])
        expect(o3.moves == [] && o3.model == m2)
    }

    func testSettlingAndDriftAreLeftAlone() {
        // Ghostty 8 px schmaler als verlangt (Zeichenraster): bleibt, wie es ist
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], []])])
        var p = Planner(scene([w(4, 2, 2350, 0, 1272, 1440)]), m)
        expect(p.reconcile(previous: [4: 2]).moves == [])
        // gerade von uns gesetzt und noch unterwegs: nicht als Verschiebung werten
        var q = Planner(scene([w(4, 2, 2000, 100, 900, 700)]), m)
        let o = q.reconcile(previous: [4: 2], settling: [4])
        expect(o.model == m && o.moves == [])
    }
    func testEdgeDrag() {
        // ¼|½|¼: links 2, Mitte 4, rechts 5/6
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2]], [[4]], [[5], [6]]])])
        let base = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        let all = [2: 2, 4: 2, 5: 2, 6: 2]
        func drag(_ i: Int, _ nw: Window) -> Outcome {
            var ws = base; ws[i] = nw
            var p = Planner(scene(ws), m)
            return p.reconcile(previous: all)
        }
        // rechte Kante von 2 auf 0,3 → Mitte zieht nach, 2 selbst bleibt
        let o = drag(0, w(2, 2, 1710, 0, 768, 1440))
        expect(approx(o.model.layouts["11"]?.bounds, [0.3, 0.75]))
        expect(o.moves == [Move(4, 2, Rect(x: 2478, y: 0, w: 1152, h: 1440))])
        // linke Kante der Mitte → linke Spalte folgt
        let o2 = drag(1, w(4, 2, 2200, 0, 1430, 1440))
        expect(approx(o2.model.layouts["11"]?.bounds, [490.0 / 2560, 0.75]))
        expect(o2.moves == [Move(2, 2, Rect(x: 1710, y: 0, w: 490, h: 1440))])
        // linke Kante von 5 (rechte Spalte) → Geschwister 6 und die Mitte folgen, Stapel bleibt
        let o3 = drag(2, w(5, 2, 3500, 0, 770, 720))
        expect(approx(o3.model.layouts["11"]?.bounds, [0.25, 1790.0 / 2560]))
        expect(o3.moves.contains(Move(6, 2, Rect(x: 3500, y: 720, w: 770, h: 720))))
        expect(o3.moves.contains(Move(4, 2, Rect(x: 2350, y: 0, w: 1150, h: 1440))))
        expect(!o3.moves.contains { $0.id == 5 })
        // zu weit gezogen → Mitte behält mindestens 8%
        let o4 = drag(0, w(2, 2, 1710, 0, 2400, 1440))
        expect(approx(o4.model.layouts["11"]?.bounds, [0.67, 0.75]))
        // Kante am Bildschirmrand: keine Grenze, nichts erzwingen
        let o5 = drag(0, w(2, 2, 1800, 0, 550, 1440))
        expect(o5.moves == [] && o5.model == m)
        // Ecke gezogen (Kante + Höhe): Grenze übernommen, Höhe kommt zurück
        let o6 = drag(2, w(5, 2, 3500, 0, 770, 600))
        expect(o6.moves.contains(Move(5, 2, Rect(x: 3500, y: 0, w: 770, h: 720))))
        // Laptop ½|½: rechte Kante von 1 auf 1000
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[3]]])])
        var p = Planner(scene([w(1, 1, 0, 0, 1000, 1112), w(3, 1, 855, 0, 855, 1112)]), lm)
        let o7 = p.reconcile(previous: [1: 1, 3: 1])
        expect(approx(o7.model.layouts["L10"]?.bounds, [1000.0 / 1710]))
        expect(o7.moves == [Move(3, 1, Rect(x: 1000, y: 0, w: 710, h: 1112))])
        // Basisrahmen statt Soll: eine App mit Mindestbreite liegt breiter, das ist keine Nutzeränderung
        var q = Planner(scene([w(1, 1, 0, 0, 1000, 1112), w(3, 1, 855, 0, 855, 1112)]), lm)
        let o8 = q.reconcile(previous: [1: 1, 3: 1], baseline: [1: Rect(x: 0, y: 0, w: 1000, h: 1112)])
        expect(o8.moves == [] && o8.model == lm)
    }
}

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
        expect(approx(f.model.layouts["11"]?.bounds, [0.25, 0.75]) && f.moves == [Move(9, 2, left)])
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
        expect(o4.model.layouts["L10"]?.ids == [] && o4.model.layouts["11"]?.columns[0] == [[1]])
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
        // Laptop-Split: beide ganzer Bildschirm
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        let o5 = run([w(1, 1, 0, 0, 855, 1112), w(2, 1, 855, 0, 855, 1112)], lm, focus: 1, "maximize")
        expect(o5.moves == [Move(1, 1, laptop.frame), Move(2, 1, laptop.frame)] && o5.model.layouts["L10"]?.ids == [])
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
}

struct EngineTests {
    // erfundene Anordnung: Laptop 1710×1112, externer Monitor 2560×1440 rechts daneben
    let laptop = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 0, y: 0, w: 1710, h: 1112))
    let ext = Display(index: 2, uuid: "EXT", frame: Rect(x: 1710, y: 0, w: 2560, h: 1440))
    var spaces: [Space] { [Space(id: 11, display: 2, visible: true), Space(id: 10, display: 1, visible: true)] }

    func ctx(_ ws: [Window], focus: Int?, state: LayoutState = [:]) -> Context {
        Context(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: focus, state: state, builtinUUID: "BUILTIN")
    }

    func testGridRect() {
        expect(Grid(2, 12, 3, 1, 6, 1).rect(on: Rect(x: 1710, y: 0, w: 2400, h: 1400)) == Rect(x: 2310, y: 700, w: 1200, h: 700))
    }

    func testNewWindowGoesBottomOfCenterStack() {
        let ws = [Window(id: 4, app: "A", display: 2, frame: Rect(x: 1710 + 640, y: 0, w: 1280, h: 1440)),
                  Window(id: 9, app: "B", display: 2, frame: Rect(x: 2000, y: 300, w: 900, h: 700))]
        let d = Engine(ctx(ws, focus: 9)).decide("new")
        expect(d.commands == [.focus(id: 9, display: 2, grid: Grid(2, 12, 3, 1, 6, 1)),
                                    .move(id: 4, grid: Grid(2, 12, 3, 0, 6, 1))])
    }

    func testNewWindowAlreadyInColumnStays() {
        // neues Fenster liegt schon genau in der rechten Spalte (¼) → nicht in die Mitte holen
        let ws = [Window(id: 4, app: "A", display: 2, frame: Rect(x: 1710 + 640, y: 0, w: 1280, h: 1440)),
                  Window(id: 9, app: "B", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 1440))]
        expect(Engine(ctx(ws, focus: 9)).decide("new") == Decision())
    }

    func testNewWindowOnLaptopIsIgnored() {
        let ws = [Window(id: 9, app: "B", display: 1, frame: Rect(x: 100, y: 100, w: 600, h: 400))]
        expect(Engine(ctx(ws, focus: 9)).decide("new") == Decision())
    }

    func testNewDialogIsIgnored() {
        let ws = [Window(id: 9, app: "B", display: 2, frame: Rect(x: 2000, y: 300, w: 400, h: 200), standard: false)]
        expect(Engine(ctx(ws, focus: 9)).decide("new") == Decision())
    }

    func testCenterCycleHalfThirdTwoThirds() {
        // Mitte ⅓ (Zustand [4,4]) → ⅔, Seiten ⅙; dann ⅔ → ½, Seiten ¼
        let c = 2560.0 / 12
        let w1 = [Window(id: 2, app: "A", display: 2, frame: Rect(x: 1710, y: 0, w: 4 * c, h: 1440)),
                  Window(id: 4, app: "B", display: 2, frame: Rect(x: 1710 + 4 * c, y: 0, w: 4 * c, h: 720)),
                  Window(id: 9, app: "C", display: 2, frame: Rect(x: 1710 + 4 * c, y: 720, w: 4 * c, h: 720))]
        let d1 = Engine(ctx(w1, focus: 9, state: ["11": .pair(4, 4)])).decide("center")
        expect(d1.state?["11"] == .pair(2, 2))
        expect(d1.commands.contains(.move(id: 9, grid: Grid(2, 12, 2, 1, 8, 1))))
        expect(d1.commands.contains(.move(id: 2, grid: Grid(1, 12, 0, 0, 2, 1))))
        let w2 = [Window(id: 2, app: "A", display: 2, frame: Rect(x: 1710, y: 0, w: 2 * c, h: 1440)),
                  Window(id: 4, app: "B", display: 2, frame: Rect(x: 1710 + 2 * c, y: 0, w: 8 * c, h: 720)),
                  Window(id: 9, app: "C", display: 2, frame: Rect(x: 1710 + 2 * c, y: 720, w: 8 * c, h: 720))]
        let d2 = Engine(ctx(w2, focus: 9, state: ["11": .pair(2, 2)])).decide("center")
        expect(d2.state?["11"] == .pair(3, 3))
        expect(d2.commands.contains(.move(id: 9, grid: Grid(2, 12, 3, 1, 6, 1))))
        // Seitenspalte aus ⅙: eigener Druck → ¼
        let d3 = Engine(ctx(w2, focus: 2, state: ["11": .pair(2, 2)])).decide("tl")
        expect(d3.state?["11"] == .pair(3, 2))
    }

    func testRestackKeepsWindowInItsSlot() {
        // rechts: wieder eingeblendetes Fenster (oben, halbe Höhe) + Nachbar in voller Höhe
        // (gleiche Oberkante) → das obere bleibt oben, der Nachbar kommt halbiert nach unten
        let ws = [Window(id: 6, app: "B", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 1440)),
                  Window(id: 5, app: "A", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 720))]
        let d = Engine(ctx(ws, focus: nil)).decide("restack")
        expect(d.commands.contains(.move(id: 5, grid: Grid(2, 12, 9, 0, 3, 1))))
        expect(d.commands.contains(.move(id: 6, grid: Grid(2, 12, 9, 1, 3, 1))))
    }

    func testSideKeyInColumnKeepsPosition() {
        // rechts: oberes Fenster (fokussiert) + unteres, Mitte belegt; → auf dem oberen: nur Breite ¼ → ⅓, bleibt oben
        let ws = [Window(id: 4, app: "M", display: 2, frame: Rect(x: 1710 + 640, y: 0, w: 1280, h: 1440)),
                  Window(id: 5, app: "S", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 720)),
                  Window(id: 6, app: "G", display: 2, frame: Rect(x: 1710 + 1920, y: 720, w: 640, h: 720))]
        let d = Engine(ctx(ws, focus: 5)).decide("right")
        expect(d.state?["11"] == .pair(3, 4))
        expect(d.commands.contains(.move(id: 5, grid: Grid(2, 12, 8, 0, 4, 1))))
        expect(d.commands.contains(.move(id: 6, grid: Grid(2, 12, 8, 1, 4, 1))))
    }

    func testMinWidthOnExternalSideColumn() {
        // rechte Spalte ⅙ (Zustand [2,2], 427 px); Spotify kann nicht unter 800 px → bündig am rechten Rand,
        // zählt trotzdem zur Spalte; Signal darunter
        let c = 2560.0 / 12
        let ws = [Window(id: 4, app: "M", display: 2, frame: Rect(x: 1710 + 2 * c, y: 0, w: 8 * c, h: 1440)),
                  Window(id: 5, app: "Spotify", display: 2, frame: Rect(x: 1710 + 2560 - 800, y: 0, w: 800, h: 720)),
                  Window(id: 6, app: "Signal", display: 2, frame: Rect(x: 1710 + 10 * c, y: 0, w: 2 * c, h: 1440))]
        let cx = Context(displays: [laptop, ext], spaces: spaces, windows: ws, focusID: nil,
                         state: ["11": .pair(2, 2)], builtinUUID: "BUILTIN", minWidths: ["Spotify": 800])
        let d = Engine(cx).decide("restack")
        expect(d.commands.contains(.move(id: 5, grid: Grid(2, 2560, 1760, 0, 800, 1))))
        expect(d.commands.contains(.move(id: 6, grid: Grid(2, 12, 10, 1, 2, 1))))
    }

    func testIgnoredAppIsNotManaged() {
        // System Settings: nicht einsortieren und nicht als Spaltennachbar mitzählen
        let ws = [Window(id: 4, app: "A", display: 2, frame: Rect(x: 1710 + 640, y: 0, w: 1280, h: 1440)),
                  Window(id: 9, app: "System Settings", display: 2, frame: Rect(x: 2000, y: 300, w: 723, h: 700))]
        var cx = ctx(ws, focus: 9); cx.ignored = ["System Settings"]
        expect(Engine(cx).decide("new") == Decision())
        let ws2 = [Window(id: 5, app: "A", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 1440)),
                   Window(id: 9, app: "System Settings", display: 2, frame: Rect(x: 1710 + 1920, y: 720, w: 640, h: 720))]
        var cx2 = ctx(ws2, focus: nil); cx2.ignored = ["System Settings"]
        expect(Engine(cx2).decide("restack") == Decision())
        expect(Config.parse("ignore System Settings\n").ignore == ["System Settings"])
    }

    func testLaptopQuarterStartsStack() {
        // Laptop, Spalten ½|½: links ein Fenster in voller Höhe; q1 auf einem freien Fenster →
        // freies Fenster oben links, das vorhandene rutscht nach unten; rechte Spalte bleibt
        let ws = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 1112)),
                  Window(id: 2, app: "B", display: 1, frame: Rect(x: 855, y: 0, w: 855, h: 1112)),
                  Window(id: 9, app: "C", display: 1, frame: Rect(x: 300, y: 300, w: 500, h: 400))]
        let d = Engine(ctx(ws, focus: 9, state: ["L10": .single(6)])).decide("q1")
        expect(d.commands == [.focus(id: 9, display: nil, grid: Grid(2, 12, 0, 0, 6, 1)),
                              .move(id: 1, grid: Grid(2, 12, 0, 1, 6, 1))])
        // Spalten ⅓|⅔: q4 → untere Hälfte der rechten ⅔-Spalte
        let d2 = Engine(ctx([Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 570, h: 1112)),
                             Window(id: 9, app: "C", display: 1, frame: Rect(x: 300, y: 300, w: 500, h: 400))],
                            focus: 9, state: ["L10": .single(4)])).decide("q4")
        expect(d2.commands == [.focus(id: 9, display: nil, grid: Grid(2, 12, 4, 1, 8, 1))])
    }

    func testLaptopStackHalfExpandsWhenPartnerLeaves() {
        // Laptop ½|½, links Stapel: 1 oben, 2 unten. 2 geht mit → nach rechts → 1 wird wieder voll hoch
        let ws = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 556)),
                  Window(id: 2, app: "B", display: 1, frame: Rect(x: 0, y: 556, w: 855, h: 556))]
        let d = Engine(ctx(ws, focus: 2, state: ["L10": .single(6)])).decide("right")
        expect(d.commands.contains(.move(id: 1, grid: Grid(1, 12, 0, 0, 6, 1))))
        // geschlossen: nur noch die obere Hälfte da → restack macht sie voll hoch
        let d2 = Engine(ctx([ws[0]], focus: nil, state: ["L10": .single(6)])).decide("restack")
        expect(d2.commands == [.move(id: 1, grid: Grid(1, 12, 0, 0, 6, 1))])
        // … auch wenn die übrig gebliebene Hälfte den Fokus hat (nach dem Schließen üblich)
        let d2f = Engine(ctx([ws[0]], focus: 1, state: ["L10": .single(6)])).decide("restack")
        expect(d2f.commands == [.move(id: 1, grid: Grid(1, 12, 0, 0, 6, 1))])
        // vollständiger Stapel bleibt unangetastet
        expect(Engine(ctx(ws, focus: nil, state: ["L10": .single(6)])).decide("restack") == Decision())
    }

    func testLaptopDistributesOtherWindow() {
        let st: LayoutState = ["L10": .single(6)]
        // 1 steht links (½), 9 frei → ← auf 9: 9 links, 1 wandert nach rechts
        let a = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 1112)),
                 Window(id: 9, app: "B", display: 1, frame: Rect(x: 300, y: 300, w: 500, h: 400))]
        let d1 = Engine(ctx(a, focus: 9, state: st)).decide("left")
        expect(d1.commands == [.focus(id: 9, display: nil, grid: Grid(1, 12, 0, 0, 6, 1)),
                               .move(id: 1, grid: Grid(1, 12, 6, 0, 6, 1))])
        // rechts ebenfalls belegt → nichts verteilen, 1 bleibt dahinter
        let b = a + [Window(id: 2, app: "C", display: 1, frame: Rect(x: 855, y: 0, w: 855, h: 1112))]
        expect(Engine(ctx(b, focus: 9, state: st)).decide("left").commands.count == 1)
        // neues Fenster neben einem frei liegenden: neues links, das andere rechts
        let c = [Window(id: 3, app: "A", display: 1, frame: Rect(x: 200, y: 100, w: 700, h: 600)),
                 Window(id: 9, app: "B", display: 1, frame: Rect(x: 300, y: 300, w: 500, h: 400))]
        let d3 = Engine(ctx(c, focus: 9, state: st)).decide("new")
        expect(d3.commands == [.focus(id: 9, display: nil, grid: Grid(1, 12, 0, 0, 6, 1)),
                               .move(id: 3, grid: Grid(1, 12, 6, 0, 6, 1))])
        // neues Fenster allein auf dem Laptop: bleibt, wo es ist
        expect(Engine(ctx([c[1]], focus: 9, state: st)).decide("new") == Decision())
    }

    func testMaximizeUnstacksThenFills() {
        let c = 2560.0 / 12
        // Mitte ½ (Zustand [3,3]): 4 oben, 5 unten (fokussiert); links 2
        let ws = [Window(id: 2, app: "L", display: 2, frame: Rect(x: 1710, y: 0, w: 3 * c, h: 1440)),
                  Window(id: 4, app: "A", display: 2, frame: Rect(x: 1710 + 3 * c, y: 0, w: 6 * c, h: 720)),
                  Window(id: 5, app: "B", display: 2, frame: Rect(x: 1710 + 3 * c, y: 720, w: 6 * c, h: 720))]
        let d1 = Engine(ctx(ws, focus: 5)).decide("maximize")
        expect(d1.commands == [.focus(id: 5, display: nil, grid: Grid(1, 12, 3, 0, 6, 1)),
                               .move(id: 4, grid: Grid(1, 12, 3, 0, 6, 1))])
        expect(d1.state?["U11"] == .single(1))
        // aufgelöst: beide voll hoch, Merkung gesetzt → restack lässt die Mitte in Ruhe
        let un = [ws[0], Window(id: 4, app: "A", display: 2, frame: Rect(x: 1710 + 3 * c, y: 0, w: 6 * c, h: 1440)),
                  Window(id: 5, app: "B", display: 2, frame: Rect(x: 1710 + 3 * c, y: 0, w: 6 * c, h: 1440))]
        expect(Engine(ctx(un, focus: nil, state: ["U11": .single(1)])).decide("restack") == Decision())
        // nochmal ↩ auf das Mittelfenster in voller Höhe → ganzer Bildschirm
        let d2 = Engine(ctx(un, focus: 5, state: ["U11": .single(1)])).decide("maximize")
        expect(d2.commands.first == .focus(id: 5, display: nil, grid: Grid(1, 1, 0, 0, 1, 1)))
        // Space stapelt neu und hebt die Merkung auf
        let d3 = Engine(ctx(un, focus: 5, state: ["U11": .single(1)])).decide("center")
        expect(d3.state?["U11"] == nil && !d3.commands.isEmpty)
        // Seitenfenster: erst in voller Höhe in die Mitte (Mittelfenster dahinter, Mitte aufgelöst) …
        let d4 = Engine(ctx(ws, focus: 2)).decide("maximize")
        expect(d4.commands.first == .focus(id: 2, display: nil, grid: Grid(1, 12, 3, 0, 6, 1)))
        expect(d4.commands.contains(.move(id: 4, grid: Grid(1, 12, 3, 0, 6, 1))))
        expect(d4.state?["U11"] == .single(1))
        // … erst der nächste Druck (jetzt Mittelfenster in voller Höhe) macht Vollbild
        let mid = [Window(id: 2, app: "L", display: 2, frame: Rect(x: 1710 + 3 * c, y: 0, w: 6 * c, h: 1440))]
        let d5 = Engine(ctx(mid, focus: 2)).decide("maximize")
        expect(d5.commands.first == .focus(id: 2, display: nil, grid: Grid(1, 1, 0, 0, 1, 1)))
        // frei liegendes Fenster ohne Spaltenlayout: ebenfalls zuerst in die Mitte
        let free = [Window(id: 7, app: "F", display: 2, frame: Rect(x: 2000, y: 300, w: 900, h: 700))]
        expect(Engine(ctx(free, focus: 7)).decide("maximize").commands.first == .focus(id: 7, display: nil, grid: Grid(1, 12, 3, 0, 6, 1)))
    }

    func testFirstLastFourth() {
        let c = 2560.0 / 12
        // extern [4,4]: links 2 (⅓), Mitte 4; 9 frei → first-fourth: links ⅙, 2 zieht mit, 9 unten links
        let ws = [Window(id: 2, app: "L", display: 2, frame: Rect(x: 1710, y: 0, w: 4 * c, h: 1440)),
                  Window(id: 4, app: "M", display: 2, frame: Rect(x: 1710 + 4 * c, y: 0, w: 4 * c, h: 1440)),
                  Window(id: 9, app: "N", display: 2, frame: Rect(x: 2000, y: 300, w: 900, h: 700))]
        let d = Engine(ctx(ws, focus: 9, state: ["11": .pair(4, 4)])).decide("first-fourth")
        expect(d.state?["11"] == .pair(2, 4))
        expect(d.commands.contains(.focus(id: 9, display: 2, grid: Grid(2, 12, 0, 1, 2, 1))))
        expect(d.commands.contains(.move(id: 2, grid: Grid(2, 12, 0, 0, 2, 1))))
        expect(d.commands.contains(.move(id: 4, grid: Grid(1, 12, 2, 0, 6, 1))))
        // Laptop ½|½: rechts 2; last-fourth auf 9 → rechts ¼ (L=9), 2 bleibt rechts mit ¼
        let lw = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 1112)),
                  Window(id: 9, app: "B", display: 1, frame: Rect(x: 300, y: 300, w: 500, h: 400))]
        let d2 = Engine(ctx(lw, focus: 9, state: ["L10": .single(6)])).decide("last-fourth")
        expect(d2.state?["L10"] == .single(9))
        expect(d2.commands.contains(.focus(id: 9, display: nil, grid: Grid(1, 12, 9, 0, 3, 1))))
        expect(d2.commands.contains(.move(id: 1, grid: Grid(1, 12, 0, 0, 9, 1))))
        // Laptop: Obsidian maximiert, Terminal → first-fourth: Terminal links ¼, Obsidian rechts ¾
        let mx = [Window(id: 5, app: "O", display: 1, frame: Rect(x: 0, y: 0, w: 1710, h: 1112)),
                  Window(id: 6, app: "T", display: 1, frame: Rect(x: 1282, y: 0, w: 428, h: 1112))]
        let d3 = Engine(ctx(mx, focus: 6, state: ["L10": .single(6)])).decide("first-fourth")
        expect(d3.commands == [.focus(id: 6, display: nil, grid: Grid(1, 12, 0, 0, 3, 1)),
                               .move(id: 5, grid: Grid(1, 12, 3, 0, 9, 1))])
    }

    func testFreshColumnsStartWithDefaultWidths() {
        // Laptop: gemerkt ¼ (L=3), Obsidian maximiert → ← auf Terminal startet mit ½|½
        let mx = [Window(id: 5, app: "O", display: 1, frame: Rect(x: 0, y: 0, w: 1710, h: 1112)),
                  Window(id: 6, app: "T", display: 1, frame: Rect(x: 300, y: 200, w: 600, h: 500))]
        let d = Engine(ctx(mx, focus: 6, state: ["L10": .single(3)])).decide("left")
        expect(d.state?["L10"] == .single(6))
        expect(d.commands == [.focus(id: 6, display: nil, grid: Grid(1, 12, 0, 0, 6, 1)),
                              .move(id: 5, grid: Grid(1, 12, 6, 0, 6, 1))])
        // extern: gemerkt [4,2], kein Fenster in Spalten → tl startet mit ¼|½|¼
        let ws = [Window(id: 9, app: "N", display: 2, frame: Rect(x: 2000, y: 300, w: 900, h: 700))]
        let d2 = Engine(ctx(ws, focus: 9, state: ["11": .pair(4, 2)])).decide("tl")
        expect(d2.state?["11"] == .pair(3, 3))
        expect(d2.commands.first == .focus(id: 9, display: 2, grid: Grid(1, 12, 0, 0, 3, 1)))
        // Spalten belegt → gemerkte Breite bleibt
        let lw = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 427, h: 1112)),
                  Window(id: 6, app: "T", display: 1, frame: Rect(x: 600, y: 200, w: 600, h: 500))]
        expect(Engine(ctx(lw, focus: 6, state: ["L10": .single(3)])).decide("right").state?["L10"] != .single(6))
    }

    func testLaptopMaximizeDissolvesSplit() {
        // Laptop ½|½: 1 links, 2 rechts; maximize auf 1 → beide ganzer Bildschirm
        let ws = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 1112)),
                  Window(id: 2, app: "B", display: 1, frame: Rect(x: 855, y: 0, w: 855, h: 1112))]
        let d = Engine(ctx(ws, focus: 1, state: ["L10": .single(6)])).decide("maximize")
        expect(d.commands == [.focus(id: 1, display: nil, grid: Grid(1, 1, 0, 0, 1, 1)),
                              .move(id: 2, grid: Grid(1, 1, 0, 0, 1, 1))])
    }

    func testMoveBetweenScreens() {
        let c = 2560.0 / 12
        // extern: 9 rechts; Laptop: links 1 → to-macbook: freie rechte Laptop-Spalte, rechts extern rückt nach
        let ws = [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: 855, h: 1112)),
                  Window(id: 5, app: "S", display: 2, frame: Rect(x: 1710 + 9 * c, y: 0, w: 3 * c, h: 720)),
                  Window(id: 9, app: "N", display: 2, frame: Rect(x: 1710 + 9 * c, y: 720, w: 3 * c, h: 720))]
        let d = Engine(ctx(ws, focus: 9, state: ["L10": .single(6)])).decide("to-macbook")
        expect(d.commands.first == .focus(id: 9, display: 1, grid: Grid(1, 12, 6, 0, 6, 1)))
        expect(d.commands.contains(.move(id: 5, grid: Grid(1, 12, 9, 0, 3, 1))))
        // Laptop leer → maximiert
        let d2 = Engine(ctx(Array(ws[1...]), focus: 9)).decide("to-macbook")
        expect(d2.commands.first == .focus(id: 9, display: 1, grid: Grid(1, 1, 0, 0, 1, 1)))
        // to-external: Laptop-Fenster unten in den Mittelstapel
        let d3 = Engine(ctx(ws, focus: 1, state: ["L10": .single(6)])).decide("to-external")
        expect(d3.commands.first == .focus(id: 1, display: 2, grid: Grid(1, 12, 3, 0, 6, 1)))
        // schon auf dem Ziel: nichts
        expect(Engine(ctx(ws, focus: 9)).decide("to-external") == Decision())
    }

    func testSideArrowsGrowShrink() {
        let c = 2560.0 / 12
        // extern: Fenster 2 links, Mitte 4 belegt
        func ext(_ lw: Int, _ st: (Int, Int)) -> [Window] {
            [Window(id: 2, app: "L", display: 2, frame: Rect(x: 1710, y: 0, w: Double(lw) * c, h: 1440)),
             Window(id: 4, app: "M", display: 2, frame: Rect(x: 1710 + Double(st.0) * c, y: 0, w: Double(12 - st.0 - st.1) * c, h: 1440))]
        }
        func run(_ ws: [Window], _ st: (Int, Int), _ a: String) -> Decision {
            Engine(ctx(ws, focus: 2, state: ["11": .pair(st.0, st.1)])).decide(a)
        }
        expect(run(ext(4, (4, 3)), (4, 3), "left").state?["11"] == .pair(3, 3))     // ⅓ + ← → ¼
        expect(run(ext(3, (3, 3)), (3, 3), "left").state?["11"] == .pair(4, 3))     // ¼ + ← → ⅓ (klein → groß)
        expect(run(ext(3, (3, 3)), (3, 3), "right").state?["11"] == .pair(4, 3))    // ¼ + → → ⅓
        let mv = run(ext(4, (4, 3)), (4, 3), "right")                                 // ⅓ + → → rechte Spalte
        expect(mv.commands.first == .focus(id: 2, display: 2, grid: Grid(1, 12, 9, 0, 3, 1)))
        // Laptop: 1 links, 2 rechts (Gegenseite belegt)
        func lap(_ L: Int) -> [Window] {
            [Window(id: 1, app: "A", display: 1, frame: Rect(x: 0, y: 0, w: Double(L) * 1710 / 12, h: 1112)),
             Window(id: 2, app: "B", display: 1, frame: Rect(x: Double(L) * 1710 / 12, y: 0, w: Double(12 - L) * 1710 / 12, h: 1112))]
        }
        func lrun(_ L: Int, _ a: String) -> Decision { Engine(ctx(lap(L), focus: 1, state: ["L10": .single(L)])).decide(a) }
        expect(lrun(8, "left").state?["L10"] == .single(6))    // ⅔ + ← → ½
        expect(lrun(6, "left").state?["L10"] == .single(4))    // ½ + ← → ⅓
        expect(lrun(4, "left").state?["L10"] == .single(8))    // ⅓ + ← → ⅔ (klein → groß)
        expect(lrun(4, "right").state?["L10"] == .single(6))   // ⅓ + → → ½
        expect(lrun(8, "right").state?["L10"] == .single(6))   // ⅔ + → → rechts, ½|½
    }

    func testLaptopQuarterMovesToEmptySideFullHeight() {
        // ½|½: q2 (rechts oben, fokussiert) + q4 (rechts unten); ← auf q2 → links volle Höhe, q4 voll hoch
        let ws = [Window(id: 2, app: "A", display: 1, frame: Rect(x: 855, y: 0, w: 855, h: 556)),
                  Window(id: 4, app: "B", display: 1, frame: Rect(x: 855, y: 556, w: 855, h: 556))]
        let d = Engine(ctx(ws, focus: 2, state: ["L10": .single(6)])).decide("left")
        expect(d.commands.contains(.move(id: 2, grid: Grid(1, 12, 0, 0, 6, 1))))
        expect(d.commands.contains(.move(id: 4, grid: Grid(1, 12, 6, 0, 6, 1))))
    }

    func testLaptopFillAfterColumnEmptied() {
        // Laptop ½|½: rechts Zweierstapel 2 (oben) / 3 (unten); links leer → beide in voller Breite, übereinander
        let ws = [Window(id: 2, app: "B", display: 1, frame: Rect(x: 855, y: 0, w: 855, h: 556)),
                  Window(id: 3, app: "C", display: 1, frame: Rect(x: 855, y: 556, w: 855, h: 556))]
        let e = Engine(ctx(ws, focus: nil, state: ["L10": .single(6)]))
        expect(e.laptopColumns()[1] == [[], [2, 3]])
        expect(e.laptopFill(display: 1, emptied: 0) == [.move(id: 2, grid: Grid(2, 1, 0, 0, 1, 1)),
                                                         .move(id: 3, grid: Grid(2, 1, 0, 1, 1, 1))])
    }

    func testPlacingNeverCycles() {
        // Spotify kommt (ausgeblendet → wieder da) an seinem alten Platz oben rechts zurück:
        // place tr darf die Spaltenbreite nicht umschalten, der Hotkey tr schon
        let ws = [Window(id: 4, app: "M", display: 2, frame: Rect(x: 1710 + 640, y: 0, w: 1280, h: 1440)),
                  Window(id: 5, app: "Spotify", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 1440))]
        var cx = ctx(ws, focus: 5); cx.placing = true
        expect(Engine(cx).decide("tr") == Decision())
        expect(Engine(ctx(ws, focus: 5)).decide("tr").state?["11"] == .pair(3, 4))
    }

    func testFloatCenter() {
        // rechts: 5 oben, 6 unten; ⌃⌥C auf 5 → mittig auf dem externen Bildschirm, Größe bleibt, 6 bekommt volle Höhe
        let ws = [Window(id: 4, app: "M", display: 2, frame: Rect(x: 1710 + 640, y: 0, w: 1280, h: 1440)),
                  Window(id: 5, app: "A", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 720)),
                  Window(id: 6, app: "B", display: 2, frame: Rect(x: 1710 + 1920, y: 720, w: 640, h: 720))]
        let d = Engine(ctx(ws, focus: 5)).decide("float-center")
        expect(d.commands.first == .focus(id: 5, display: nil, grid: Grid(1440, 2560, 960, 360, 640, 720)))
        expect(d.commands.contains(.move(id: 6, grid: Grid(1, 12, 9, 0, 3, 1))))
        // schwebend und zufällig in Spaltenlage: restack zählt es nicht mit (6 bleibt voll hoch)
        let after = [ws[0], Window(id: 5, app: "A", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 720)),
                     Window(id: 6, app: "B", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 1440))]
        var cx = ctx(after, focus: nil); cx.floating = [5]
        expect(Engine(cx).decide("restack") == Decision())
    }

    func testHiddenWindowsDoNotBlockRestack() {
        // ein ausgeblendetes Fenster (Signal ⌘W) fehlt in der Liste → Nachbar füllt die Spalte
        let ws = [Window(id: 5, app: "A", display: 2, frame: Rect(x: 1710 + 1920, y: 0, w: 640, h: 720))]
        let d = Engine(ctx(ws, focus: nil)).decide("restack")
        expect(d.commands == [.move(id: 5, grid: Grid(1, 12, 9, 0, 3, 1))])
    }
}

let configTests = ConfigTests()
configTests.testDefaultConfigParsesCleanly()
configTests.testSkhdSyntax()
configTests.testErrorsCarryLineNumbers()
configTests.testPlace()
configTests.testMinwAndIgnoreNew()
let modelTests = ModelTests()
modelTests.testRectsFromBoundsAndSlots()
modelTests.testMinWidthFlushAtEdges()
modelTests.testRemoveCollapsesSlots()
modelTests.testJSONRoundTrip()
modelTests.testMigrationFromTwelfths()
modelTests.testAdoptExistingFromGeometry()
let reconcileTests = ReconcileTests()
reconcileTests.testClosedWindowColumnMovesUp()
reconcileTests.testHiddenWindowReturnsToItsSlot()
reconcileTests.testMovedWindowBecomesFree()
reconcileTests.testOtherDisplayLeavesColumn()
reconcileTests.testLaptopStackHalfAndFill()
reconcileTests.testSettlingAndDriftAreLeftAlone()
reconcileTests.testEdgeDrag()
let plannerTests = PlannerTests()
plannerTests.testNewWindows()
plannerTests.testStackKeysAndCycling()
plannerTests.testSideArrows()
plannerTests.testLaptopPinAndDistribute()
plannerTests.testLaptopStacks()
plannerTests.testMaximize()
plannerTests.testFourths()
plannerTests.testMoveBetweenScreens()
plannerTests.testFloatCenterAndQuarters()
plannerTests.testRestackForcesTargets()
let engineTests = EngineTests()
engineTests.testGridRect()
engineTests.testNewWindowGoesBottomOfCenterStack()
engineTests.testNewWindowAlreadyInColumnStays()
engineTests.testNewWindowOnLaptopIsIgnored()
engineTests.testNewDialogIsIgnored()
engineTests.testCenterCycleHalfThirdTwoThirds()
engineTests.testRestackKeepsWindowInItsSlot()
engineTests.testSideKeyInColumnKeepsPosition()
engineTests.testMinWidthOnExternalSideColumn()
engineTests.testIgnoredAppIsNotManaged()
engineTests.testLaptopQuarterStartsStack()
engineTests.testLaptopStackHalfExpandsWhenPartnerLeaves()
engineTests.testLaptopDistributesOtherWindow()
engineTests.testMaximizeUnstacksThenFills()
engineTests.testFirstLastFourth()
engineTests.testFreshColumnsStartWithDefaultWidths()
engineTests.testLaptopMaximizeDissolvesSplit()
engineTests.testMoveBetweenScreens()
engineTests.testSideArrowsGrowShrink()
engineTests.testLaptopQuarterMovesToEmptySideFullHeight()
engineTests.testLaptopFillAfterColumnEmptied()
engineTests.testPlacingNeverCycles()
engineTests.testFloatCenter()
engineTests.testHiddenWindowsDoNotBlockRestack()
print("selftest: \(checks - failures)/\(checks) ok")
if failures > 0 { exit(1) }
