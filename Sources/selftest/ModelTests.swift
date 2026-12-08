import Foundation
import StapelwartCore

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

    func testRowsNeverBelowMinimum() {
        // zwei Zeilen auf 8% | 92% gezogen, ein drittes Fenster kommt dazu (Gewicht 1): die schmale bleibt bei 8%
        var L = ScreenLayout(bounds: [0.5], columns: [[[1], [2], [3]], []])
        L.weights = ["1": 1.84, "2": 0.16]
        let e = L.rowEdges([[1], [3], [2]])
        expect(abs((e[3] - e[2]) - 0.08) < 1e-9 && e.last == 1 && abs(e[1] - 1.84 / 2.84 * 0.92) < 1e-9)
        // ohne Gewichte: gleich hoch
        expect(ScreenLayout(bounds: [0.5], columns: [[[1], [2]], []]).rowEdges([[1], [2]]) == [0, 0.5, 1])
    }
}
