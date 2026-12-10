import Foundation
import StapelwartCore

struct SessionTests {
    let r = Rect(x: 0, y: 0, w: 640, h: 720)

    func testOwnMovesAreNotUserChanges() {
        var s = Session()
        let g = s.sent([Move(5, 2, r)], now: 10)
        expect(s.baseline[5] == r && s.previous[5] == 2 && s.lastApply == 10)
        expect(s.settling(now: 10.5) == [5] && s.settling(now: 11.1) == [])
        expect(!s.reported(5, now: 10.4) && s.touched.isEmpty)       // eigene Verschiebung
        expect(s.reported(5, now: 11.2) && s.touched == [5])          // danach: Nutzer/App
        expect(s.isCurrent(5, gen: g[5]!))
        s.sent([Move(5, 2, r)], now: 12)
        expect(!s.isCurrent(5, gen: g[5]!))                            // überholt
        expect(s.reconcileWait(now: 12.2) > 0 && s.reconcileWait(now: 12.6) <= 0)
    }

    func testCheckRetriesThenLearns() {
        var s = Session()
        let g = s.sent([Move(5, 2, r)], now: 0)[5]!
        let wide = Rect(x: 0, y: 0, w: 770, h: 720)
        expect(s.check(id: 5, app: "Outlook", target: r, gen: g, observed: r, retry: true, now: 0.3) == .ok)
        expect(s.check(id: 5, app: "Outlook", target: r, gen: g, observed: wide, retry: true, now: 0.3) == .retry(off: 130))
        expect(s.settling(now: 1.2) == [5])                            // Retry zählt als eigene Verschiebung
        expect(s.check(id: 5, app: "Outlook", target: r, gen: g, observed: wide, retry: false, now: 0.6) == .deviates(off: 130, learned: 770))
        expect(s.minWidths["Outlook"] == 770 && s.baseline[5] == wide)
        // knapp zu breit (21 px, unter der Retry-Schwelle): gleich beim ersten Blick lernen
        var k = Session()
        let gk = k.sent([Move(5, 2, Rect(x: 0, y: 0, w: 749, h: 720))], now: 0)[5]!
        expect(k.check(id: 5, app: "Outlook", target: Rect(x: 0, y: 0, w: 749, h: 720), gen: gk,
                       observed: Rect(x: 0, y: 0, w: 770, h: 720), retry: true, now: 0.3) == .deviates(off: 21, learned: 770))
        // gesperrtes Fenster (per macOS eingerastet): Breite UND Höhe verweigert → nichts lernen
        var t = Session()
        let half = Rect(x: 0, y: 0, w: 960, h: 1065), tiled = Rect(x: 0, y: 0, w: 1920, h: 2130)
        let gt = t.sent([Move(8, 2, half)], now: 0)[8]!
        expect(t.check(id: 8, app: "Ghostty", target: half, gen: gt, observed: tiled, retry: false, now: 0.6) == .deviates(off: 1065, learned: nil))
        expect(t.learned["Ghostty"] == nil)
        // eingerastet, Höhe passt zufällig (beide voll hoch), Lage nicht → nichts lernen
        let col = Rect(x: 1710, y: 0, w: 427, h: 1440), right = Rect(x: 2990, y: 0, w: 1280, h: 1440)
        let gr = t.sent([Move(9, 2, col)], now: 1)[9]!
        expect(t.check(id: 9, app: "Finder", target: col, gen: gr, observed: right, retry: false, now: 1.6) == .deviates(off: 1280, learned: nil))
        // eingerastet auf der linken Laptop-Hälfte, Lage und Höhe passen zufällig → Kachelrahmen, nichts lernen
        let lap = Rect(x: 0, y: 0, w: 1710, h: 1112), lhalf = Rect(x: 0, y: 0, w: 855, h: 1112)
        let gl = t.sent([Move(10, 1, Rect(x: 0, y: 0, w: 754, h: 1112))], now: 3)[10]!
        expect(t.check(id: 10, app: "Ghostty", target: Rect(x: 0, y: 0, w: 754, h: 1112), gen: gl, observed: lhalf,
                       retry: false, now: 3.6, screen: lap) == .deviates(off: 101, learned: nil))
        expect(Session.isTiled(lhalf, lap) && !Session.isTiled(Rect(x: 0, y: 0, w: 770, h: 1112), lap))
        // Zeichenraster: 18 px breiter, Lage und Höhe leicht anders → nichts lernen (sonst wächst die Breite schrittweise)
        let gq = t.sent([Move(8, 2, Rect(x: 0, y: 0, w: 1920, h: 1065))], now: 2)[8]!
        expect(t.check(id: 8, app: "Ghostty", target: Rect(x: 0, y: 0, w: 1920, h: 1065), gen: gq,
                       observed: Rect(x: -9, y: -5, w: 1938, h: 1075), retry: true, now: 2.3) == .ok)
        expect(t.learned["Ghostty"] == nil)
        // zweites Fenster derselben App im selben Durchgang: nichts Neues zu lernen, trotzdem neu setzen
        let g3 = s.sent([Move(6, 2, r)], now: 1)[6]!
        expect(s.check(id: 6, app: "Outlook", target: r, gen: g3, observed: wide, retry: false, now: 1.6) == .deviates(off: 130, learned: 770))
        // Config hat Vorrang, nichts lernen
        var c = Session(configMinWidths: ["Outlook": 700])
        let g2 = c.sent([Move(5, 2, r)], now: 0)[5]!
        expect(c.check(id: 5, app: "Outlook", target: r, gen: g2, observed: wide, retry: false, now: 0.6) == .deviates(off: 130, learned: nil))
        // überholt / verschwunden
        expect(s.check(id: 5, app: "Outlook", target: r, gen: g - 1, observed: wide, retry: false, now: 1) == .stale)
        expect(s.check(id: 5, app: "Outlook", target: r, gen: g, observed: nil, retry: false, now: 1) == .gone)
    }

    func testUnlearnAndReconcileBookkeeping() {
        var s = Session(learned: ["Finder": 489])
        let narrow = Window(id: 7, app: "Finder", display: 1, frame: Rect(x: 0, y: 0, w: 316, h: 1000))
        // ein schmales Finder-Fenster, das gerade niemand gezogen hat, senkt nichts (sonst Pendeln beim Lernen)
        expect(s.unlearnNarrower([narrow]).isEmpty && s.minWidths["Finder"] == 489)
        s.touched = [7]
        expect(s.unlearnNarrower([narrow]).map(\.to) == [316] && s.windowMin[7] == 316)
        expect(s.minWidths["Finder"] == 489)   // die App behält ihren Wert, andere Finder-Fenster bleiben bei 489
        // später per Programm wieder schmal gesetzt und verweigert: die Ausnahme fällt, neu setzen mit 489
        let g = s.sent([Move(7, 1, Rect(x: 0, y: 0, w: 427, h: 1000))], now: 20)[7]!
        expect(s.check(id: 7, app: "Finder", target: Rect(x: 0, y: 0, w: 427, h: 1000), gen: g,
                       observed: Rect(x: 0, y: 0, w: 489, h: 1000), retry: false, now: 20.6) == .deviates(off: 62, learned: 489))
        expect(s.windowMin[7] == nil)
        let input = s.reconcileInput(now: 5)
        expect(input.touched == [7] && s.touched.isEmpty)
        s.reconciled([narrow], moves: [], settling: [])
        expect(s.baseline[7] == narrow.frame && s.previous == [7: 1])
        // App-Merkzettel: die zuletzt gesehene App steht je Fenster bereit, auch wenn es später weg ist
        expect(s.apps[7] == "Finder" && s.reconcileInput(now: 6).apps[7] == "Finder")
    }

    func testFocusHistory() {
        var h = FocusHistory()
        for id in [1, 2, 3] { h.focused(id) }            // zuletzt 3, davor 2, 1
        // 3 geschlossen, macOS fokussiert nichts → zurück zu 2
        expect(h.closed(3, current: nil, alive: [1, 2]) == 2)
        // 2 inzwischen fokussiert; 2 zu, macOS hat schon ein anderes Fenster derselben App (5) fokussiert → nichts
        var g = FocusHistory(); for id in [1, 2] { g.focused(id) }
        expect(g.closed(2, current: 5, alive: [1, 5]) == nil)
        // nicht fokussiertes Fenster zu → nichts; ausgeblendetes vorheriges wird übersprungen
        var k = FocusHistory(); for id in [1, 2, 3] { k.focused(id) }
        expect(k.closed(1, current: 3, alive: [2, 3]) == nil)
        expect(k.closed(3, current: nil, alive: []) == nil)
        var j = FocusHistory(); for id in [1, 2, 3] { j.focused(id) }
        expect(j.closed(3, current: 3, alive: [1]) == 1)
        // an Ort und Stelle: Mail (3) unten in der Mitte zu, Ghostty (4) darüber schließt die Lücke → Ghostty,
        // nicht das zuvor fokussierte Obsidian (2)
        var m = FocusHistory(); for id in [4, 2, 3] { m.focused(id) }
        let mailLast = Rect(x: 0, y: 720, w: 1280, h: 720)
        let ws = [Window(id: 2, app: "Obsidian", display: 1, frame: Rect(x: 1280, y: 0, w: 640, h: 1440)),
                  Window(id: 4, app: "Ghostty", display: 1, frame: Rect(x: 0, y: 0, w: 1280, h: 720))]
        // Ghostty steht noch oben, sein Soll ist schon die volle Höhe
        let here = FocusHistory.windowInPlace(of: mailLast, windows: ws, targets: [4: Rect(x: 0, y: 0, w: 1280, h: 1440)], alive: [2, 4])
        expect(here == 4 && m.closed(3, current: nil, alive: [2, 4], inPlace: here) == 4)
        // dort liegt nichts → wie bisher das vorherige
        let none = FocusHistory.windowInPlace(of: mailLast, windows: ws, targets: [:], alive: [2, 4])
        var n = FocusHistory(); for id in [4, 2, 3] { n.focused(id) }
        expect(none == nil && n.closed(3, current: nil, alive: [2, 4], inPlace: none) == 2)
        // Schalter
        expect(Config.parse("").focusReturn && !Config.parse("focus-return off\n").focusReturn)
    }
}
