import Foundation
import StapelwartCore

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
        // das geschlossene Fenster steht nicht mehr in der Szene: ohne App-Buchführung bleibt "?"
        expect(o.events.contains(.closed(id: 6, app: "?")))
        // mit dem App-Merkzettel der Buchführung steht der Name im Ereignis
        var q = Planner(scene(ws), m)
        let o2 = q.reconcile(previous: [4: 2, 5: 2, 6: 2], apps: [6: "Mail"])
        expect(o2.events.contains(.closed(id: 6, app: "Mail")))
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
        expect(o.events.contains(.moved(id: 5, app: "A")))
        // nur senkrecht per Titelleiste verschoben (beide waagrechten Kanten): bleibt im Modell, nichts erzwingen
        let ws2 = [w(5, 2, 3630, 100, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        var q = Planner(scene(ws2), m)
        let o2 = q.reconcile(previous: [5: 2, 6: 2])
        expect(o2.moves == [] && o2.model == m)
        expect(o2.events.isEmpty)   // reine Senkrechtverschiebung: kein Kantenziehen, nicht frei → kein Ereignis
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
        expect(o.events.contains(.tabSwitched(from: 1, to: 7, app: "T")))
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
        expect(o2.cleared == ["L10"])   // absichtlich geleert: kein Fall für die Wiederherstellung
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

    func testRecoveryOnlyForLayoutsThatLostTheirWindows() {
        // freies Fenster bündig rechts am Laptop (macOS-Kacheln), Layout war schon leer: nicht einfangen
        let ws = [w(4, 1, 855, 0, 855, 1112)]
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5])])
        var p = Planner(scene(ws), m)
        expect(p.occupiedLayouts(previous: [4: 1]).isEmpty)
        expect(p.recoverLost(only: []).model == m)
        // Layout hatte eben noch ein sichtbares Fenster und hat jetzt keins → wiederherstellen
        let m2 = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[], [[77]]])])
        var q = Planner(scene(ws), m2)
        let lost = q.occupiedLayouts(previous: [77: 1]).subtracting(q.occupiedLayouts())
        expect(lost == ["L10"] && q.recoverLost(only: lost).model.layouts["L10"]?.columns[1] == [[4]])
    }

    func testStableSpaceKeys() {
        // Layout unter alter Space-ID 11 → wird beim Abgleich auf den stabilen Schlüssel umbenannt
        let sp = [Space(id: 11, display: 2, visible: true, key: "EXT#1"), Space(id: 10, display: 1, visible: true, key: "BUILTIN#1")]
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[4]], []]),
                                      "L10": ScreenLayout(bounds: [0.5], columns: [[[1]], []])])
        let ws = [w(4, 2, 2350, 0, 1280, 1440), w(1, 1, 0, 0, 855, 1112)]
        var p = Planner(Scene(displays: [laptop, ext], spaces: sp, windows: ws, focusID: nil, builtinUUID: "BUILTIN", existing: [1, 4]), m)
        let o = p.reconcile(previous: [4: 2, 1: 1])
        expect(o.model.layouts["EXT#1"]?.columns[1] == [[4]] && o.model.layouts["LBUILTIN#1"]?.columns[0] == [[1]])
        expect(o.model.layouts["11"] == nil && o.moves == [])
        // leere Layouts unter alten IDs werden weggeräumt, volle bleiben
        var mo = m
        mo.layouts["702"] = ScreenLayout(bounds: [0.25, 0.75])
        mo.layouts["L5"] = ScreenLayout(bounds: [0.5], columns: [[[77]], []])
        var pm = Planner(Scene(displays: [laptop, ext], spaces: sp, windows: ws, focusID: nil, builtinUUID: "BUILTIN", existing: [1, 4, 77]), mo)
        pm.migrateSpaceKeys()
        expect(pm.model.layouts["702"] == nil && pm.model.layouts["L5"] != nil)
        // Monitor nach dem Wiederanstecken mit neuer Space-ID 99: gleicher Schlüssel → Layout gefunden
        let sp2 = [Space(id: 99, display: 2, visible: true, key: "EXT#1"), sp[1]]
        let q = Planner(Scene(displays: [laptop, ext], spaces: sp2, windows: ws, focusID: nil, builtinUUID: "BUILTIN", existing: [1, 4]), o.model)
        expect(q.target(of: 4) == Move(4, 2, Rect(x: 2350, y: 0, w: 1280, h: 1440)))
        // Monitor abgesteckt: macOS parkt Fenster 4 auf dem Laptop – es bleibt im externen Layout
        var r = Planner(Scene(displays: [laptop], spaces: [sp[1]], windows: [w(4, 1, 100, 100, 1280, 900), ws[1]], focusID: nil,
                              builtinUUID: "BUILTIN", existing: [1, 4]), o.model)
        let o3 = r.reconcile(previous: [4: 2, 1: 1])
        expect(o3.model.layouts["EXT#1"]?.columns[1] == [[4]])
    }

    func testMassFreeIsIgnored() {
        // zwei Fenster melden gleichzeitig eine Verschiebung (Bildschirm umgesteckt): nicht freigeben
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[1]], [[4]], []])])
        let ws = [w(1, 2, 1910, 100, 640, 1440), w(4, 2, 2550, 100, 1280, 1440)]
        var p = Planner(scene(ws), m)
        let o = p.reconcile(previous: [1: 2, 4: 2], touched: [1, 4])
        expect(o.model == m)
    }

    func testFullscreenSpaceKeepsTheLayout() {
        // extern drei Spalten; 3 geht ins native Vollbild: der Bildschirm zeigt den Vollbild-Space, die anderen
        // Fenster sind während der Animation noch zu sehen – niemand verlässt seine Spalte
        let m = LayoutModel(layouts: ["EXT#1": ScreenLayout(bounds: [0.25, 0.75], columns: [[[1]], [[2]], [[3]]])])
        let desk = [w(1, 2, 1710, 0, 640, 1440), w(2, 2, 2350, 0, 1280, 1440)]
        var full = Window(id: 3, app: "A", display: 2, frame: ext.frame)
        full.nativeFullscreen = true
        let fsSpaces = [Space(id: 99, display: 2, visible: true, fullscreen: true), Space(id: 10, display: 1, visible: true, key: "BUILTIN#1")]
        var p = Planner(Scene(displays: [laptop, ext], spaces: fsSpaces, windows: desk + [full], focusID: 3, builtinUUID: "BUILTIN",
                              existing: [1, 2, 3]), m)
        let o = p.reconcile(previous: [1: 2, 2: 2, 3: 2])
        expect(o.model == m && o.moves == [])
        // zurück auf dem Schreibtisch: alles an seinem Platz
        let back = [Space(id: 11, display: 2, visible: true, key: "EXT#1"), Space(id: 10, display: 1, visible: true, key: "BUILTIN#1")]
        var q = Planner(Scene(displays: [laptop, ext], spaces: back, windows: desk + [w(3, 2, 3630, 0, 640, 1440)], focusID: 3,
                              builtinUUID: "BUILTIN", existing: [1, 2, 3]), o.model)
        let o2 = q.reconcile(previous: [1: 2, 2: 2])
        expect(o2.model == m && o2.moves == [])
    }

    // MARK: Replay echter Log-Sequenzen (Stufe 2)

    func testLoggedEdgeDragThenCloseReplay() {
        // Aus dem echten Log (2026-12-10, Mail#739): Fenster am Laptop, rechte Kante gezogen (Grenze
        // 0.500 → 0.649), kurz darauf geschlossen. Die Sequenz muss dieselben Ereignisse erzeugen.
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[739]], []])])
        let dragged = w(739, 1, 0, 0, 1110, 1112, app: "Mail")   // rechte Kante 255 px weiter rechts als vorher
        var p = Planner(scene([dragged]), m)
        let o = p.reconcile(previous: [739: 1], baseline: [739: Rect(x: 0, y: 0, w: 855, h: 1112)], touched: [739])
        expect(o.events == [.edgeDragged(id: 739, app: "Mail")])
        expect(o.model.contains(739) && o.moves == [])
        expect(approx(o.model.layouts["L10"]?.bounds, [1110.0 / 1710]))
        // Geschlossen: die Buchführung kennt den App-Namen, das Ereignis fragt nicht mehr die (leere) Szene
        var q = Planner(scene([], existing: []), o.model)
        let o2 = q.reconcile(previous: [739: 1], apps: [739: "Mail"])
        expect(o2.events.contains(.closed(id: 739, app: "Mail")))
    }

    func testLoggedTabPingPongReplay() {
        // Aus dem echten Log: Ghostty-Tab siebenfach hin und her (2492 ↔ 8726). Jeder Wechsel muss den
        // Platz vom vorher sichtbaren Fenster übernehmen und das Ereignis in die richtige Richtung melden.
        let m = LayoutModel(layouts: ["L10": ScreenLayout(bounds: [0.5], columns: [[[2492]], []])])
        let place = Rect(x: 0, y: 0, w: 855, h: 1112)
        let otherFrame = Rect(x: 855, y: 0, w: 855, h: 1112)
        var model = m
        var previous: [Int: Int] = [2492: 1]
        var baselines = [2492: place, 2: otherFrame]
        var prevTab = 2492, newTab = 8726
        for _ in 0..<7 {
            var outgoing = w(prevTab, 1, 0, 0, 855, 1112, app: "Ghostty"); outgoing.visible = false
            let incoming = w(newTab, 1, 0, 0, 855, 1112, app: "Ghostty")
            let other = w(2, 1, 855, 0, 855, 1112, app: "B")
            var p = Planner(scene([incoming, outgoing, other]), model)
            let o = p.reconcile(previous: previous, baseline: baselines)
            expect(o.events == [.tabSwitched(from: prevTab, to: newTab, app: "Ghostty")])
            expect(o.model.layouts["L10"]?.columns[0] == [[newTab]] && o.moves == [])
            previous = [newTab: 1, 2: 1]
            baselines = [newTab: place, 2: otherFrame]
            model = o.model
            (prevTab, newTab) = (newTab, prevTab)
        }
        expect(model.layouts["L10"]?.columns == [[[8726]], []])   // sieben Wechsel: beim zweiten Tab gelandet
    }
}
