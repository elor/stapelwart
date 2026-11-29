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
        expect(c.hotkeys.count == 24)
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

    func testManageFloating() {
        let c = Config.parse("manage-floating Zoom\nmanage-floating\n")
        expect(c.manageFloating == ["Zoom"] && c.errors.count == 1)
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
        // nur senkrecht per Titelleiste verschoben (beide waagrechten Kanten): bleibt im Modell, nichts erzwingen
        let ws2 = [w(5, 2, 3630, 100, 640, 720), w(6, 2, 3630, 720, 640, 720)]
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

    func testTabSwitchKeepsSlot() {
        // Laptop: Terminal (1) links, Browser (2) rechts. Neuer Tab im Terminal: Fenster 1 wird unsichtbar,
        // Fenster 7 derselben App erscheint an derselben Stelle → 7 übernimmt den Platz, der Browser bleibt
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[2]]])])
        let base = [1: Rect(x: 0, y: 0, w: 855, h: 1112), 2: Rect(x: 855, y: 0, w: 855, h: 1112)]
        var hidden = w(1, 1, 0, 0, 855, 1112, app: "T"); hidden.visible = false
        var p = Planner(scene([w(7, 1, 0, 0, 855, 1112, app: "T"), hidden, w(2, 1, 855, 0, 855, 1112, app: "B")]), m)
        let o = p.reconcile(previous: [1: 1, 2: 1], baseline: base)
        expect(o.moves == [])
        expect(o.model.layouts["L10"]?.columns == [[[7]], [[2]]])
        // Tab geschlossen: 7 existiert nicht mehr, 1 ist wieder da
        var q = Planner(scene([w(1, 1, 0, 0, 855, 1112, app: "T"), w(2, 1, 855, 0, 855, 1112, app: "B")], existing: [1, 2]), o.model)
        let o2 = q.reconcile(previous: [7: 1, 2: 1], baseline: [7: base[1]!, 2: base[2]!])
        expect(o2.moves == [])
        expect(o2.model.layouts["L10"]?.columns == [[[1]], [[2]]])
        // Fenster einer anderen App an derselben Stelle ist kein Tab: Spalte leer → Browser füllt
        var r = Planner(scene([w(8, 1, 0, 0, 855, 1112, app: "X"), hidden, w(2, 1, 855, 0, 855, 1112, app: "B")]), m)
        let o3 = r.reconcile(previous: [1: 1, 2: 1], baseline: base)
        expect(o3.moves == [Move(2, 1, Rect(x: 0, y: 0, w: 1710, h: 1112))])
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
    func testDragMoveIntoColumn() {
        // ¼|½|¼: links 2, Mitte 4, rechts 5/6
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2]], [[4]], [[5], [6]]])])
        let ws = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        func drag(_ id: Int, _ x: Double, _ y: Double, _ model: LayoutModel? = nil, _ windows: [Window]? = nil,
                  shown: LayoutModel? = nil, drop: Bool = false) -> (outcome: Outcome, placed: Bool)? {
            var p = Planner(scene(windows ?? ws), model ?? m)
            return p.dragMove(id, x: x, y: y, shown: shown, drop: drop)
        }
        // 2 über die obere Hälfte von 5 gezogen: Vorschau macht oben Platz, 2 selbst bleibt unberührt
        let o = drag(2, 3900, 200)!
        expect(o.placed && o.outcome.model.layouts["11"]?.columns == [[], [[4]], [[2], [5], [6]]])
        expect(Set(o.outcome.moves.map(\.id)) == [5, 6])
        expect(o.outcome.moves.contains(Move(5, 2, Rect(x: 3630, y: 480, w: 640, h: 480))))
        expect(o.outcome.moves.contains(Move(6, 2, Rect(x: 3630, y: 960, w: 640, h: 480))))
        // losgelassen: 2 rastet zuerst ein
        let d = drag(2, 3900, 200, drop: true)!
        expect(d.outcome.moves.first == Move(2, 2, Rect(x: 3630, y: 0, w: 640, h: 480)) && d.outcome.moves.count == 3)
        // untere Hälfte von 5 → zwischen 5 und 6
        expect(drag(2, 3900, 500)!.outcome.model.layouts["11"]?.columns[2] == [[5], [2], [6]])
        // im eigenen Platz losgelassen: nichts ändert sich, das Fenster rastet zurück
        let n = drag(5, 3900, 300, drop: true)!
        expect(n.outcome.model == m && n.outcome.moves == [Move(5, 2, Rect(x: 3630, y: 0, w: 640, h: 720))])
        // im eigenen Stapel nach unten: Reihenfolge tauscht
        let r = drag(5, 3900, 1200)!
        expect(r.outcome.model.layouts["11"]?.columns[2] == [[6], [5]])
        expect(r.outcome.moves == [Move(6, 2, Rect(x: 3630, y: 0, w: 640, h: 720))])
        // Vorschau stand rechts, losgelassen wird doch links im eigenen Platz: rechts schließt die Lücke wieder
        let pw = [w(2, 2, 1800, 100, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 480, 640, 480), w(6, 2, 3630, 960, 640, 480)]
        let b = drag(2, 2000, 700, nil, pw, shown: o.outcome.model, drop: true)!
        expect(b.outcome.model == m)
        expect(b.outcome.moves == [Move(2, 2, Rect(x: 1710, y: 0, w: 640, h: 1440)), Move(5, 2, Rect(x: 3630, y: 0, w: 640, h: 720)),
                                   Move(6, 2, Rect(x: 3630, y: 720, w: 640, h: 720))])
        // freie Hälfte (links 2 oben, unten frei): 4 dort abgelegt füllt sie; 2 selbst nach unten gezogen wechselt die Hälfte
        let h = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2], []], [[4]], []])])
        let hw = [w(2, 2, 1710, 0, 640, 720), w(4, 2, 2350, 0, 1280, 1440)]
        expect(drag(4, 2000, 1000, h, hw)!.outcome.model.layouts["11"]?.columns == [[[2], [4]], [], []])
        expect(drag(2, 2000, 1000, h, hw)!.outcome.model.layouts["11"]?.columns[0] == [[], [2]])
        expect(drag(2, 2000, 300, h, hw)!.outcome.model == h)
        // aufgelöste Mitte (4 und 7 hintereinander): vorn dazu, volle Höhe
        let u = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2]], [[4, 7]], []])])
        let uw = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(7, 2, 2350, 0, 1280, 1440)]
        let j = drag(2, 3000, 300, u, uw, drop: true)!
        expect(j.outcome.model.layouts["11"]?.columns == [[], [[2, 4, 7]], []])
        expect(j.outcome.moves == [Move(2, 2, Rect(x: 2350, y: 0, w: 1280, h: 1440))])
        // freie Fenster bleiben frei
        expect(drag(9, 3000, 300, nil, ws + [w(9, 2, 2000, 100, 500, 500)]) == nil)
    }

    func testDragMoveLaptop() {
        // Laptop ⅔|⅓: 1 links, 3 rechts. 1 nach rechts gezogen → Spalten tauschen, Breiten wandern mit
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [2.0 / 3], columns: [[[1]], [[3]]])])
        let ws = [w(1, 1, 0, 0, 1140, 1112), w(3, 1, 1140, 0, 570, 1112)]
        var p = Planner(scene(ws), m)
        let o = p.dragMove(1, x: 1500, y: 500, drop: true)!
        expect(o.placed && o.outcome.model.layouts["L10"]?.columns == [[[3]], [[1]]])
        expect(approx(o.outcome.model.layouts["L10"]?.bounds, [1.0 / 3]))
        expect(o.outcome.moves == [Move(1, 1, Rect(x: 570, y: 0, w: 1140, h: 1112)), Move(3, 1, Rect(x: 0, y: 0, w: 570, h: 1112))])
        // auf den externen Monitor in die Mitte gezogen (untere Hälfte von 4): unter 4, der Laptop-Rest füllt den Bildschirm
        let m2 = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[3]]]),
                                       "11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], []])])
        let ws2 = [w(1, 1, 0, 0, 855, 1112), w(3, 1, 855, 0, 855, 1112), w(4, 2, 2350, 0, 1280, 1440)]
        var q = Planner(scene(ws2), m2)
        let o2 = q.dragMove(1, x: 3000, y: 1000, drop: true)!
        expect(o2.outcome.model.layouts["11"]?.columns[1] == [[4], [1]])
        expect(o2.outcome.model.layouts["L10"]?.ids == [])
        expect(o2.outcome.moves.first == Move(1, 2, Rect(x: 2350, y: 720, w: 1280, h: 720)))
        expect(o2.outcome.moves.contains(Move(4, 2, Rect(x: 2350, y: 0, w: 1280, h: 720))))
        expect(o2.outcome.moves.contains(Move(3, 1, Rect(x: 0, y: 0, w: 1710, h: 1112))))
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
        // Ecke gezogen (linke + untere Kante): Spalten- und Zeilengrenze folgen, 5 bleibt, wie gezogen
        let o6 = drag(2, w(5, 2, 3500, 0, 770, 600))
        expect(o6.moves.contains(Move(6, 2, Rect(x: 3500, y: 600, w: 770, h: 840))))
        expect(!o6.moves.contains { $0.id == 5 })
        // Laptop ½|½: rechte Kante von 1 auf 1000
        let lm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[3]]])])
        var p = Planner(scene([w(1, 1, 0, 0, 1000, 1112), w(3, 1, 855, 0, 855, 1112)]), lm)
        let o7 = p.reconcile(previous: [1: 1, 3: 1])
        expect(approx(o7.model.layouts["L10"]?.bounds, [1000.0 / 1710]))
        expect(o7.moves == [Move(3, 1, Rect(x: 1000, y: 0, w: 710, h: 1112))])
        // Nachbar mit Mindestbreite (Finder 489): Grenze bleibt davor stehen, der Nachbar wird nicht überdeckt
        let fm = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[1]], [[3]]])])
        var fp = Planner(Scene(displays: [laptop, ext], spaces: spaces,
                               windows: [w(1, 1, 0, 0, 1500, 1112), w(3, 1, 855, 0, 855, 1112, app: "Finder")],
                               focusID: nil, builtinUUID: "BUILTIN", minWidths: ["Finder": 489], existing: [1, 3]), fm)
        let fo = fp.reconcile(previous: [1: 1, 3: 1])
        expect(approx(fo.model.layouts["L10"]?.bounds, [1221.0 / 1710]))
        expect(fo.moves.contains(Move(1, 1, Rect(x: 0, y: 0, w: 1221, h: 1112))))
        expect(fo.moves.contains(Move(3, 1, Rect(x: 1221, y: 0, w: 489, h: 1112))))
        // das gezogene Fenster selbst darf schmaler werden als seine Mindestbreite (Finder ohne Sidebar)
        var gp = Planner(Scene(displays: [laptop, ext], spaces: spaces,
                               windows: [w(1, 1, 0, 0, 316, 1112, app: "Finder"), w(3, 1, 855, 0, 855, 1112, app: "Finder")],
                               focusID: nil, builtinUUID: "BUILTIN", minWidths: ["Finder": 489], existing: [1, 3]), fm)
        expect(approx(gp.reconcile(previous: [1: 1, 3: 1]).model.layouts["L10"]?.bounds, [316.0 / 1710]))
        // Basisrahmen statt Soll: eine App mit Mindestbreite liegt breiter, das ist keine Nutzeränderung
        var q = Planner(scene([w(1, 1, 0, 0, 1000, 1112), w(3, 1, 855, 0, 855, 1112)]), lm)
        let o8 = q.reconcile(previous: [1: 1, 3: 1], baseline: [1: Rect(x: 0, y: 0, w: 1000, h: 1112)])
        expect(o8.moves == [] && o8.model == lm)
    }
    func testDragPreview() {
        // rechte Kante von 2 auf 0,3, Maus noch gedrückt: Mitte folgt, 2 selbst wird nicht angefasst
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2]], [[4]], [[5], [6]]])])
        let ws = [w(2, 2, 1710, 0, 768, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        var p = Planner(scene(ws), m)
        let o = p.dragPreview(2, baseline: Rect(x: 1710, y: 0, w: 640, h: 1440))
        expect(o?.moves == [Move(4, 2, Rect(x: 2478, y: 0, w: 1152, h: 1440))])
        // per Titelleiste verschoben (beide Kanten): keine Vorschau
        var q = Planner(scene([w(2, 2, 1900, 0, 640, 1440)] + ws.dropFirst()), m)
        expect(q.dragPreview(2, baseline: Rect(x: 1710, y: 0, w: 640, h: 1440)) == nil)
        // Kante am Bildschirmrand: keine Grenze, keine Vorschau
        var r = Planner(scene([w(2, 2, 1800, 0, 550, 1440)] + ws.dropFirst()), m)
        expect(r.dragPreview(2, baseline: Rect(x: 1710, y: 0, w: 640, h: 1440)) == nil)
    }
    func testRowDrag() {
        // rechts Stapel 5/6/7 (je ⅓); untere Kante von 5 auf 600 → 6 beginnt bei 600, 7 bleibt
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], [[5], [6], [7]]])])
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 600), w(6, 2, 3630, 480, 640, 480), w(7, 2, 3630, 960, 640, 480)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [4: 2, 5: 2, 6: 2, 7: 2])
        expect(o.moves == [Move(6, 2, Rect(x: 3630, y: 600, w: 640, h: 360))])
        // obere Kante von 7 auf 1200 → 6 wird länger, 5 bleibt
        let ws2 = [ws[0], w(5, 2, 3630, 0, 640, 480), w(6, 2, 3630, 480, 640, 480), w(7, 2, 3630, 1200, 640, 240)]
        var q = Planner(scene(ws2), m)
        let o2 = q.reconcile(previous: [4: 2, 5: 2, 6: 2, 7: 2])
        expect(o2.moves == [Move(6, 2, Rect(x: 3630, y: 480, w: 640, h: 720))])
        // Höhen bleiben, wenn 6 ausgeblendet wird und zurückkommt
        let L = o.model.layouts["11"]!
        var r = Planner(scene([ws[0], w(5, 2, 3630, 0, 640, 600), w(7, 2, 3630, 960, 640, 480)], existing: [4, 5, 6, 7]), o.model)
        let o3 = r.reconcile(previous: [4: 2, 5: 2, 6: 2, 7: 2])
        expect(o3.model.layouts["11"] == L)
        // obere Kante des obersten Fensters (Bildschirmrand): nichts
        var t = Planner(scene([ws[0], w(5, 2, 3630, 100, 640, 380), ws[2], ws[3]]), m)
        let o5 = t.reconcile(previous: [4: 2, 5: 2, 6: 2, 7: 2])
        expect(o5.moves == [] && o5.model == m)
        // zu weit: Nachbar behält mindestens 8% der Höhe
        var u = Planner(scene([ws[0], w(5, 2, 3630, 0, 640, 1400), ws[2], ws[3]]), m)
        let ub = u.reconcile(previous: [4: 2, 5: 2, 6: 2, 7: 2]).moves.first { $0.id == 6 }
        expect(ub?.frame.y == 845 && ub?.frame.h == 115)
        // Taste baut die Spalte um → wieder gleich hoch
        var k = Planner(Scene(displays: [laptop, ext], spaces: spaces, windows: [ws[0], w(5, 2, 3630, 0, 640, 600), w(6, 2, 3630, 600, 640, 360), w(7, 2, 3630, 960, 640, 480), w(9, 2, 2000, 300, 900, 700)],
                              focusID: 9, builtinUUID: "BUILTIN"), o.model)
        let ko = k.decide("br")
        expect(ko.model.layouts["11"]?.weights == nil && ko.moves.contains(Move(5, 2, Rect(x: 3630, y: 0, w: 640, h: 360))))
        // Vorschau beim Ziehen: Nachbar folgt live
        var v = Planner(scene(ws), m)
        expect(v.dragPreview(5, baseline: Rect(x: 3630, y: 0, w: 640, h: 480))?.moves == [Move(6, 2, Rect(x: 3630, y: 600, w: 640, h: 360))])
    }
    func testSpaceSwitchDoesNotFreeWindows() {
        // Space-Wechsel: alle Fenster mitten in der Gleitanimation (x versetzt), keins hat „verschoben“ gemeldet
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[1], [2]], [[4]], []])])
        let ws = [w(1, 2, 1910, 0, 640, 720), w(2, 2, 1910, 720, 640, 720), w(4, 2, 2550, 0, 1280, 1440)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [1: 2, 2: 2, 4: 2], touched: [])
        expect(o.model == m && o.moves == [])
        // gemeldetes Fenster wird weiterhin bewertet
        var q = Planner(scene(ws), m)
        expect(!q.reconcile(previous: [1: 2, 2: 2, 4: 2], touched: [4]).model.contains(4))
    }
    func testRecoverLostModel() {
        // Modell leer (verloren/neue IDs), Fenster liegen noch: links 1 (Grenze gezogen auf 0,3), Mitte 4, rechts
        // Stapel 5 (oben, 500 hoch) / 6; dazu ein freies Fenster 9 → Grenzen, Plätze und Höhen werden erschlossen
        let ws = [w(1, 2, 1710, 0, 768, 1440), w(4, 2, 2478, 0, 1152, 1440), w(5, 2, 3630, 0, 640, 500),
                  w(6, 2, 3630, 500, 640, 940), w(9, 2, 2000, 300, 900, 700)]
        var p = Planner(scene(ws), LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[77]], [], []])]))
        let o = p.recoverLost()
        let L = o.model.layouts["11"]
        expect(approx(L?.bounds, [0.3, 0.75]))
        expect(L?.columns == [[[1]], [[4]], [[5], [6]]])
        expect(o.moves == [])
        // Bildschirm mit Modellfenstern: nichts anfassen
        var q = Planner(scene(ws), o.model)
        expect(q.recoverLost().model == o.model)
        // keine Fenster an Spaltenplätzen: nichts erfinden
        var r = Planner(scene([w(9, 2, 2000, 300, 900, 700)]), LayoutModel())
        expect(r.recoverLost().model.layouts["11"] == nil)
    }

    func testMassFreeIsIgnored() {
        // zwei Fenster melden gleichzeitig eine Verschiebung (Bildschirm umgesteckt): nicht freigeben
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[1]], [[4]], []])])
        let ws = [w(1, 2, 1910, 100, 640, 1440), w(4, 2, 2550, 100, 1280, 1440)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [1: 2, 4: 2], touched: [1, 4])
        expect(o.model == m)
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

let configTests = ConfigTests()
configTests.testDefaultConfigParsesCleanly()
configTests.testSkhdSyntax()
configTests.testErrorsCarryLineNumbers()
configTests.testPlace()
configTests.testMinwAndIgnoreNew()
configTests.testManageFloating()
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
reconcileTests.testTabSwitchKeepsSlot()
reconcileTests.testLaptopStackHalfAndFill()
reconcileTests.testSettlingAndDriftAreLeftAlone()
reconcileTests.testDragMoveIntoColumn()
reconcileTests.testDragMoveLaptop()
reconcileTests.testEdgeDrag()
reconcileTests.testDragPreview()
reconcileTests.testRowDrag()
reconcileTests.testSpaceSwitchDoesNotFreeWindows()
reconcileTests.testRecoverLostModel()
reconcileTests.testMassFreeIsIgnored()
let plannerTests = PlannerTests()
plannerTests.testNewWindows()
plannerTests.testStackKeysAndCycling()
plannerTests.testSideKeysKeepHalfFree()
plannerTests.testWideWindows()
plannerTests.testSideArrows()
plannerTests.testLaptopPinAndDistribute()
plannerTests.testLaptopStacks()
plannerTests.testMaximize()
plannerTests.testFourths()
plannerTests.testMoveBetweenScreens()
plannerTests.testFloatCenterAndQuarters()
plannerTests.testRestackForcesTargets()
print("selftest: \(checks - failures)/\(checks) ok")
if failures > 0 { exit(1) }
