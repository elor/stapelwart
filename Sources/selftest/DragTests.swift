import Foundation
import StapelwartCore

/// Kanten und Fenster ziehen (nutzt die Hilfen aus ReconcileTests)
extension ReconcileTests {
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
        // Zielbereich = Bereich unter dem Zeiger nach dem Einsortieren: links 2 Fenster, Ghostty-artiges 9 im unteren
        // Drittel (y 1000 von 1440: in der oberen Hälfte des unteren Fensters) → ganz unten, nicht in die Mitte
        let t = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2], [3]], [[4]], []])])
        let tw = [w(2, 2, 1710, 0, 640, 720), w(3, 2, 1710, 720, 640, 720), w(4, 2, 2350, 0, 1280, 1440)]
        expect(drag(4, 2000, 1000, t, tw)!.outcome.model.layouts["11"]?.columns[0] == [[2], [3], [4]])
        expect(drag(4, 2000, 700, t, tw)!.outcome.model.layouts["11"]?.columns[0] == [[2], [4], [3]])
        expect(drag(4, 2000, 400, t, tw)!.outcome.model.layouts["11"]?.columns[0] == [[4], [2], [3]])
        let pt = Planner(scene(tw), t)
        expect(pt.dropTarget(4, x: 2000, y: 1000) == Move(4, 2, Rect(x: 1710, y: 960, w: 640, h: 480)))
        // in der eigenen Spalte nach unten gezogen: unten einsortiert, an derselben Stelle losgelassen: bleibt
        expect(drag(2, 2000, 1300, t, tw)!.outcome.model.layouts["11"]?.columns[0] == [[3], [2]])
        expect(drag(2, 2000, 300, t, tw)!.outcome.model.layouts["11"]?.columns[0] == [[2], [3]])
        // aufgelöste Mitte (4 und 7 hintereinander): vorn dazu, volle Höhe
        let u = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2]], [[4, 7]], []])])
        let uw = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(7, 2, 2350, 0, 1280, 1440)]
        let j = drag(2, 3000, 300, u, uw, drop: true)!
        expect(j.outcome.model.layouts["11"]?.columns == [[], [[2, 4, 7]], []])
        expect(j.outcome.moves == [Move(2, 2, Rect(x: 2350, y: 0, w: 1280, h: 1440))])
        // freie Fenster bleiben frei
        expect(drag(9, 3000, 300, nil, ws + [w(9, 2, 2000, 100, 500, 500)]) == nil)
    }

    func testDropTargetForPlaceholder() {
        // leere rechte Spalte: Ziel ist die ganze Spalte; über dem oberen Fenster der Mitte: obere Hälfte der Mitte
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[1]], [[2]], []])])
        let ws = [w(1, 2, 1710, 0, 640, 1440), w(2, 2, 2350, 0, 1280, 1440)]
        let p = Planner(scene(ws), m)
        expect(p.dropTarget(1, x: 4000, y: 700) == Move(1, 2, Rect(x: 3630, y: 0, w: 640, h: 1440)))
        expect(p.dropTarget(1, x: 3000, y: 200) == Move(1, 2, Rect(x: 2350, y: 0, w: 1280, h: 720)))
        expect(p.model == m)   // nur gerechnet, nichts geändert
    }

    func testDragMoveToOtherScreenClosesGap() {
        // extern Mitte: 1 oben, 2 unten; 2 an der Titelleiste auf den Laptop gezogen (hängt schon dort) →
        // 1 bekommt die volle Höhe zurück
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[], [[1], [2]], []])])
        let ws = [w(1, 2, 2350, 0, 1280, 720), w(2, 1, 600, 300, 1280, 720)]
        var p = Planner(scene(ws), m)
        guard let (o, placed) = p.dragMove(2, x: 1200, y: 400, drop: true) else { expect(false); return }
        expect(placed && o.model.layouts["11"]?.columns[1] == [[1]])
        expect(o.moves.contains(Move(1, 2, Rect(x: 2350, y: 0, w: 1280, h: 1440))))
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

    func testEscapeWhileDraggingFloats() {
        // ¼|½|¼: links 2, Mitte 4, rechts 5/6; 5 an der Titelleiste über die linke Spalte gezogen
        let m = LayoutModel(layouts: ["11": ScreenLayout(bounds: [0.25, 0.75], columns: [[[2]], [[4]], [[5], [6]]])])
        let ws = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 3630, 0, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        var d = Drag.move(5, scene: scene(ws), model: m, baseline: Rect(x: 3630, y: 0, w: 640, h: 720))!
        let s1 = d.tick(frame: Rect(x: 1800, y: 900, w: 640, h: 720), pointer: (2000, 1000), model: m, baseline: nil)
        expect(s1.placeholder != nil && s1.live.contains { $0.id == 2 })   // links macht Platz
        // Escape: links nimmt 2 wieder die volle Höhe (rechts hat 6 die Lücke schon in der Vorschau geschlossen);
        // kein Platzhalter mehr
        let e = d.escape(model: m)
        expect(d.floating && e.placeholder == nil && e.live == [Move(2, 2, Rect(x: 1710, y: 0, w: 640, h: 1440))])
        // weiter gezogen über eine Spalte: keine Ablagezone
        let s2 = d.tick(frame: Rect(x: 2400, y: 300, w: 640, h: 720), pointer: (2600, 400), model: m, baseline: nil)
        expect(s2.placeholder == nil && s2.live.isEmpty)
        // losgelassen: frei, nicht im Modell, rechts bleibt 6 allein
        let now = [w(2, 2, 1710, 0, 640, 1440), w(4, 2, 2350, 0, 1280, 1440), w(5, 2, 2400, 300, 640, 720), w(6, 2, 3630, 0, 640, 1440)]
        let o = d.drop(scene: scene(now), model: m, pointer: (2600, 400))!
        expect(!o.placed && !o.outcome.model.contains(5) && o.outcome.model.layouts["11"]?.columns[2] == [[6]])
        expect(!o.outcome.moves.contains { $0.id == 5 })
        let fm = o.outcome.model
        // dialog-artige freie Fenster (kein Standardfenster, Größe fest) bekommen keine Ablagezonen
        var dlg = Window(id: 8, app: "A", display: 2, frame: Rect(x: 2400, y: 300, w: 500, h: 300), standard: false)
        expect(Drag.move(8, scene: scene(now + [dlg]), model: fm, baseline: dlg.frame) == nil)
        dlg.standard = true; dlg.resizable = false
        expect(Drag.move(8, scene: scene(now + [dlg]), model: fm, baseline: dlg.frame) == nil)
        // wieder gezogen (wie jedes freie Fenster): Ablagezonen – über die obere Hälfte von 6 → darüber
        var a = Drag.move(5, scene: scene(now), model: fm, baseline: Rect(x: 2400, y: 300, w: 640, h: 720))!
        expect(a.adopt)
        let s3 = a.tick(frame: Rect(x: 3500, y: 100, w: 640, h: 720), pointer: (3900, 200), model: fm, baseline: nil)
        expect(s3.placeholder == Rect(x: 3630, y: 0, w: 640, h: 720) && s3.live == [Move(6, 2, Rect(x: 3630, y: 720, w: 640, h: 720))])
        let again = [now[0], now[1], w(5, 2, 3500, 100, 640, 720), w(6, 2, 3630, 720, 640, 720)]
        let o2 = a.drop(scene: scene(again), model: fm, pointer: (3900, 200))!
        expect(o2.placed && o2.outcome.model.layouts["11"]?.columns[2] == [[5], [6]] && o2.outcome.moves.first == Move(5, 2, Rect(x: 3630, y: 0, w: 640, h: 720)))
        // erneut mit Escape: Vorschau zurück, bleibt frei
        var b = Drag.move(5, scene: scene(now), model: fm, baseline: Rect(x: 2400, y: 300, w: 640, h: 720))!
        _ = b.tick(frame: Rect(x: 3500, y: 100, w: 640, h: 720), pointer: (3900, 200), model: fm, baseline: nil)
        let e2 = b.escape(model: fm)
        expect(e2.live == [Move(6, 2, Rect(x: 3630, y: 0, w: 640, h: 1440))] && b.drop(scene: scene(now), model: fm, pointer: (3900, 200)) == nil)
    }
}
