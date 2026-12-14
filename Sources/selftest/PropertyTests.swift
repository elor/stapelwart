import Foundation
import StapelwartCore

/// Zufallstests: zufällige Folgen aus Tasten und Ereignissen auf einer simulierten Fensterwelt mit unperfekten Apps
/// und simulierter Zeit. Der Ablauf des Dienstes (Befehle → Nachkontrolle mit Retry/Lernen → Abgleich nach
/// 0,5 s) läuft über die echte `Session`. Nach jedem Schritt werden Regeln geprüft; bei einem Fehlschlag wird die
/// Folge auf ein kleinstes Gegenbeispiel gekürzt und ausgegeben.
struct PropertyTests {
    // MARK: Zufall (SplitMix64, fester Startwert → reproduzierbar)

    struct Rng {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
        mutating func range(_ a: Double, _ b: Double) -> Double { a + Double(next() % 10_000) / 10_000 * (b - a) }
        mutating func pick<T>(_ a: [T]) -> T? { a.isEmpty ? nil : a[int(a.count)] }
    }

    // MARK: Apps

    /// Verhalten einer App, dem Planer unbekannt (außer Mindestbreiten aus der Config)
    struct App {
        var minW = 0.0
        /// per Maus geht es schmaler als per Programm (Finder blendet die Sidebar aus)
        var manualMinW: Double?
        var minH = 0.0
        /// Zeichenraster (Breite, Höhe) wie im Terminal, plus 10 px Rand
        var quantum: (Double, Double)?
        /// jede n-te Größenänderung wird verschluckt (Ghostty beim Zeichnen)
        var swallowEvery = 0
        /// übernimmt Rahmen erst nach dieser Zeit (s)
        var delay = 0.0
    }

    static let behaviour: [String: App] = [
        "A": App(), "B": App(),
        "Outlook": App(minW: 770),
        "Finder": App(minW: 489, manualMinW: 300),
        "Ghostty": App(quantum: (9, 18), swallowEvery: 3),
        "Spotify": App(minW: 800, delay: 0.2),
        "Signal": App(minH: 500),
    ]
    static let apps = ["A", "B", "Outlook", "Finder", "Ghostty", "Spotify", "Signal"]
    /// wie in der echten Config: nur Spotify ist bekannt, Outlook und Finder muss der Dienst lernen
    static let configMinW: [String: Double] = ["Spotify": 800]

    /// was die App aus einem verlangten Rahmen macht; anchorRight: linke Kante gezogen – die rechte steht, eine
    /// Mindestbreite klemmt nach links (wie macOS)
    static func realize(_ app: String, _ r: Rect, manual: Bool, anchorRight: Bool = false) -> Rect {
        let b = behaviour[app] ?? App()
        var w = max(r.w, manual ? (b.manualMinW ?? b.minW) : b.minW), h = max(r.h, b.minH)
        if let q = b.quantum {
            w = max(((w - 10) / q.0).rounded() * q.0 + 10, 100)   // zum nächsten Rasterschritt, auch nach oben
            h = max(((h - 10) / q.1).rounded() * q.1 + 10, 100)
        }
        return Rect(x: anchorRight ? r.x + r.w - w : r.x, y: r.y, w: w, h: h)
    }

    // MARK: Welt

    static let laptop = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 0, y: 0, w: 1710, h: 1112))
    static let ext = Display(index: 2, uuid: "EXT", frame: Rect(x: 1710, y: 0, w: 2560, h: 1440))
    static let spaces = [Space(id: 11, display: 2, visible: true), Space(id: 10, display: 1, visible: true)]
    /// Fernseher mit ignore-display: nie in der Szene, seine Fenster tragen Index 3
    static let tv = Display(index: 3, uuid: "TV", frame: Rect(x: -3840, y: 0, w: 3840, h: 2160))

    enum Ev {
        case appApply(Int, Rect)          // verzögerte App übernimmt den Rahmen
        case reset(Int, Rect, Int, Int)   // zweites Setzen nach 80 ms (Größe geändert): id, Ziel, Generation, Bildschirm
        case verify([(Int, Rect, Int, Int)], Bool)
        case reconcile
        case newWindow(Int)               // Dienst sortiert ein neues Fenster ein (0,15 s nach dem Erscheinen)
    }

    struct World {
        var laptopOnly = false
        var windows: [Window] = []          // sichtbar, von vorn nach hinten
        var hidden: [Window] = []           // ausgeblendet / Tab im Hintergrund (existieren weiter)
        var nextID = 100
        var model = LayoutModel()
        var session = Session(configMinWidths: PropertyTests.configMinW)
        var now = 100.0
        var queue: [(t: Double, n: Int, ev: Ev)] = []
        var seq = 0
        var reconcileScheduled = false
        var sizeChanges: [Int: Int] = [:]
        var processed = 0
        /// vom Nutzer selbst veränderte Fenster, seitdem nicht neu gesetzt – dürfen neben ihrem Soll stehen
        /// (Stapelwart zwingt nie zurück, z. B. Außenkante am Bildschirmrand, senkrecht an der Titelleiste)
        var userPlaced: Set<Int> = []
        /// gerade beendeter Kantenzug: nach dem nächsten Abgleich Vorschau-Fenster nachsetzen
        var endedEdge: Drag?
        /// per macOS-Kacheln eingerastet: verweigert jede Größe und Lage von außen, bis der Nutzer es wegzieht
        var tiled: Set<Int> = []
        /// von reconciles committete Ereignisse – für den Characterization-Dump (SELFTEST_DUMP_EVENTS)
        var eventLog: [Event] = []
        /// erste Abweichung zwischen `classify` und den von `reconcile` emittierten Ereignissen
        /// (SELTEST_CHECK_CLASSIFY=1); wird als Regel 21 in checkInvariants gemeldet
        var classifyMismatch: String?

        var existing: Set<Int> { Set(windows.map(\.id) + hidden.map(\.id)) }

        func scene(focus: Int?) -> Scene {
            Scene(displays: laptopOnly ? [PropertyTests.laptop] : [PropertyTests.laptop, PropertyTests.ext],
                  spaces: laptopOnly ? [PropertyTests.spaces[1]] : PropertyTests.spaces, windows: windows,
                  focusID: focus, builtinUUID: "BUILTIN", minWidths: session.minWidths, existing: existing,
                  windowMinWidths: session.windowMin)
        }
        func planner(focus: Int? = nil) -> Planner { Planner(scene(focus: focus), model) }
        func display(_ i: Int) -> Display { i == 1 ? PropertyTests.laptop : i == 3 ? PropertyTests.tv : PropertyTests.ext }
        func win(_ id: Int) -> Window? { windows.first { $0.id == id } }
        var modelWindows: [Window] { windows.filter { model.contains($0.id) } }

        mutating func schedule(_ dt: Double, _ ev: Ev) {
            seq += 1
            queue.append((now + dt, seq, ev))
        }

        mutating func scheduleReconcile() {
            guard !reconcileScheduled else { return }
            reconcileScheduled = true
            schedule(0, .reconcile)
        }

        /// Rahmen eines Fensters ändert sich; macOS meldet es (eigene Verschiebungen filtert die Session)
        mutating func frameChanged(_ id: Int, _ f: Rect, display: Int? = nil) {
            guard let i = windows.firstIndex(where: { $0.id == id }) else { return }
            if let d = display { windows[i].display = d }
            guard windows[i].frame != f else { return }
            windows[i].frame = f
            if session.reported(id, now: now) { scheduleReconcile() }
        }

        /// wir setzen einen Rahmen; die App reagiert auf ihre Art
        mutating func setFrame(_ id: Int, _ r: Rect, display: Int) {
            guard let w = win(id), !tiled.contains(id) else { return }
            let b = PropertyTests.behaviour[w.app] ?? App()
            var f = PropertyTests.realize(w.app, r, manual: false)
            if r.w != w.frame.w || r.h != w.frame.h, b.swallowEvery > 0 {
                sizeChanges[id, default: 0] += 1
                if sizeChanges[id]! % b.swallowEvery == 0 {   // Größe verschluckt, Position übernommen
                    f.w = w.frame.w
                    f.h = w.frame.h
                }
            }
            if let i = windows.firstIndex(where: { $0.id == id }) { windows[i].display = display }
            if b.delay > 0 { schedule(b.delay, .appApply(id, f)) } else { frameChanged(id, f) }
        }

        /// wie Daemon.apply: Buchführung, setzen, bei Größenänderung nach 80 ms nochmal, Nachkontrolle nach 0,3 s
        mutating func send(_ moves: [Move]) {
            guard !moves.isEmpty else { return }
            for m in moves { userPlaced.remove(m.id) }
            let gens = session.sent(moves, now: now)
            var checks: [(Int, Rect, Int, Int)] = []
            for m in moves {
                guard let w = win(m.id) else { continue }
                let resized = abs(w.frame.w - m.frame.w) > 1 || abs(w.frame.h - m.frame.h) > 1
                setFrame(m.id, m.frame, display: m.display)
                if resized { schedule(0.08, .reset(m.id, m.frame, gens[m.id]!, m.display)) }
                checks.append((m.id, m.frame, gens[m.id]!, m.display))
            }
            schedule(Session.verifyDelay, .verify(checks, true))
        }

        /// Vorschau beim Ziehen (wie Daemon.apply live): setzen ohne Nachkontrolle
        mutating func sendLive(_ moves: [Move]) {
            guard !moves.isEmpty else { return }
            session.sent(moves, now: now)
            for m in moves {
                userPlaced.remove(m.id)
                setFrame(m.id, m.frame, display: m.display)
            }
        }

        /// Zielgröße beim Ziehen: die App klemmt (Mindestbreite …), macOS begrenzt am unteren Bildschirmrand
        mutating func resizeDuringDrag(_ id: Int, _ r: Rect) -> Rect? {
            guard let w = win(id), !tiled.contains(id) else { return win(id)?.frame }
            var f = PropertyTests.realize(w.app, r, manual: false)
            let F = display(w.display).frame
            if f.y + f.h > F.y + F.h { f.h = max(100, F.y + F.h - f.y) }
            frameChanged(id, f)
            return f
        }

        mutating func commit(_ o: Outcome) {
            eventLog.append(contentsOf: o.events)
            model = o.model
            send(o.moves)
        }

        /// ein Ereignis aus der Warteschlange abarbeiten
        mutating func step(_ ev: Ev) {
            switch ev {
            case let .appApply(id, f):
                frameChanged(id, f)
            case let .reset(id, r, g, d):
                if session.isCurrent(id, gen: g) { setFrame(id, r, display: d) }
            case let .verify(list, retry):
                var again: [(Int, Rect, Int, Int)] = []
                for (id, r, g, d) in list {
                    let w = win(id)
                    switch session.check(id: id, app: w?.app ?? "", target: r, gen: g, observed: w?.frame, retry: retry, now: now,
                                         screen: w.map { display($0.display).frame }) {
                    case .stale, .gone, .ok: continue
                    case .retry:
                        setFrame(id, r, display: d)
                        again.append((id, r, g, d))
                    case let .deviates(_, learned):
                        if learned != nil, let m = planner().target(of: id) { send([m]) }
                    }
                }
                if !again.isEmpty { schedule(Session.verifyDelay, .verify(again, false)) }
            case .reconcile:
                let wait = session.reconcileWait(now: now)
                if wait > 0 { schedule(wait, .reconcile); return }
                reconcileScheduled = false
                _ = session.unlearnNarrower(windows)
                let input = session.reconcileInput(now: now)
                var p = planner()
                let wasOccupied = p.occupiedLayouts(previous: input.previous)
                let checkClassify = ProcessInfo.processInfo.environment["SELFTEST_CHECK_CLASSIFY"] != nil
                let predicted = checkClassify ? p.classify(previous: input.previous, settling: input.settling,
                                                            baseline: input.baseline, touched: input.touched, apps: input.apps) : []
                let o = p.reconcile(previous: input.previous, settling: input.settling, baseline: input.baseline, touched: input.touched, apps: input.apps)
                if checkClassify, predicted != o.events, classifyMismatch == nil {
                    classifyMismatch = "classify \(predicted.map(\.logLine)) ≠ reconcile \(o.events.map(\.logLine))"
                }
                commit(o)
                var r = planner()
                let ro = r.recoverLost(only: wasOccupied.subtracting(r.occupiedLayouts()).subtracting(o.cleared))
                if ro.model != model { commit(ro) }
                if let d = endedEdge {
                    endedEdge = nil
                    send(d.settle(scene: scene(focus: nil), model: model).filter { m in !o.moves.contains { $0.id == m.id } })
                }
                session.reconciled(windows, moves: o.moves, settling: input.settling)
            case let .newWindow(id):
                guard !model.contains(id), let w = win(id) else { return }
                if w.display == PropertyTests.tv.index {   // wie Daemon.rescueFromExcluded
                    if let o = Planner.rescue(id, scene: scene(focus: id), model: model) { commit(o) }
                    return
                }
                var p = planner(focus: id)
                commit(p.decide("new"))
            }
        }

        /// Warteschlange abarbeiten, bis Ruhe ist; nil = ok, sonst Regelverletzung (Pendeln)
        mutating func drain() -> String? {
            var n = 0
            while let i = queue.indices.min(by: { (queue[$0].t, queue[$0].n) < (queue[$1].t, queue[$1].n) }) {
                let e = queue.remove(at: i)
                now = max(now, e.t)
                if PropertyTests.traceEvents { print(String(format: "        %.2f ", now) + "\(e.ev)") }
                step(e.ev)
                n += 1
                processed += 1
                if n > 400 { return "8 keine Ruhe nach 400 Ereignissen (Pendeln)" }
            }
            return nil
        }

        mutating func addWindow(_ rng: inout Rng) -> Int {
            // jedes fünfte erscheint auf dem ausgeschlossenen Fernseher
            let d = rng.int(5) == 0 ? 3 : laptopOnly ? 1 : rng.int(2) + 1, F = display(d).frame
            let app = rng.pick(PropertyTests.apps)!
            let w = rng.range(300, F.w * 0.7), h = rng.range(250, F.h)
            let r = PropertyTests.realize(app, Rect(x: (F.x + rng.range(0, F.w - w)).rounded(), y: (F.y + rng.range(0, F.h - h)).rounded(),
                                                    w: w.rounded(), h: h.rounded()), manual: true)
            let id = nextID
            nextID += 1
            windows.insert(Window(id: id, app: app, display: d, frame: r), at: 0)
            return id
        }
    }

    // MARK: Schritte

    enum Kind: CaseIterable { case key, new, close, hide, show, edge, rowEdge, titleDrag, raycast, spaceShift, tab, rest, macTile,
                              liveEdge, liveMove }

    /// Gewichtung: viele Tasten und neue Fenster, damit das Modell gefüllt bleibt
    static let weighted: [Kind] = Array(repeating: .key, count: 8) + Array(repeating: .new, count: 3)
        + [.close, .hide, .show, .show, .edge, .edge, .rowEdge, .rowEdge, .titleDrag, .titleDrag, .raycast,
           .spaceShift, .tab, .tab, .rest, .macTile, .liveEdge, .liveEdge, .liveMove, .liveMove, .liveMove]

    /// Ein Schritt = Art + eigener Startwert für seine Parameter (bleibt beim Kürzen der Folge stabil)
    struct Step {
        var kind: Kind
        var seed: UInt64
    }

    static let keys = Planner.actions.filter { !["restack", "new", "fullscreen"].contains($0) } + ["place"]

    /// Schritt ausführen und die Regeln prüfen; liefert die erste verletzte Regel (nil = alles gut)
    static func run(_ step: Step, _ world: inout World, _ log: inout [String]) -> String? {
        var rng = Rng(s: step.seed)
        world.now += 1.5   // Bedienpause zwischen zwei Schritten
        switch step.kind {
        case .key:
            guard let f = rng.pick(world.windows), var a = rng.pick(keys) else { return nil }
            if a == "place" {   // place <spalte> [top|bottom|N] wie von einem Skript
                let col = rng.pick(PlaceTarget.Column.allCases.map(\.rawValue))!
                let pos = col.hasPrefix("mac") ? ["", " top", " bottom", " 1", " 2"] : ["", " top", " bottom", " 1", " 2", " 3", " 5"]
                a = "place " + col + rng.pick(pos)!
            }
            var p = world.planner(focus: f.id)
            if a == "swap" { p.partner = rng.pick(world.windows.filter { $0.id != f.id })?.id }
            let before = world.model
            let o = p.decide(a)
            log.append("\(a) auf \(f.app)#\(f.id)" + (a == "swap" ? " ↔ \(p.partner.map(String.init) ?? "–")" : ""))
            world.commit(o)
            let decided = world.model
            // 18. Tauschen ändert das Layout nicht: gleiche Layouts, Grenzen, Plätze je Spalte und Höhen
            if a == "swap" {
                for (k, L) in decided.layouts {
                    guard let B = before.layouts[k], B.bounds == L.bounds, B.columns.map({ $0.map(\.count) }) == L.columns.map({ $0.map(\.count) }),
                          (B.wide ?? []).count == (L.wide ?? []).count,
                          (B.weights ?? [:]).values.sorted() == (L.weights ?? [:]).values.sorted() else { return "18 Tauschen ändert Layout \(k)" }
                }
            }
            world.scheduleReconcile()   // Fokuswechsel o. ä. löst ohnehin einen Abgleich aus
            if let e = world.drain() { return e }
            // 20. place ist idempotent: nach Ruhe dasselbe nochmal ändert nichts
            if a.hasPrefix("place ") && !world.tiled.contains(f.id) {
                var q = world.planner(focus: f.id)
                let qm = q.decide(a).model; if qm != world.model { return "20 \(a) zweimal ändert das Modell: \(String(data: world.model.encoded(), encoding: .utf8)!) → \(String(data: qm.encoded(), encoding: .utf8)!)" }
            }
            // Regel 9: was die Apps danach treiben (Raster, Verzögerung, Retries, Mindestbreiten), ändert das Modell nicht
            // Taste auf einem eingerasteten (gesperrten) Fenster: es bleibt, wo es ist – der Abgleich trägt es korrekt aus
            if world.model != decided && !world.tiled.contains(f.id) && !(a == "swap" && !world.tiled.isEmpty) {
                if ProcessInfo.processInfo.environment["SELFTEST_TRACE"] != nil {
                    print("  nach Taste: \(String(data: decided.encoded(), encoding: .utf8)!)")
                    print("  nach Ruhe:  \(String(data: world.model.encoded(), encoding: .utf8)!)")
                }
                return "9 Abgleich nach Taste ändert das Modell"
            }
        case .new:
            let id = world.addWindow(&rng)
            world.userPlaced.insert(id)   // liegt, wo die App es öffnet, bis Stapelwart es setzt
            let onTV = world.win(id)!.display == PropertyTests.tv.index
            log.append("neu \(world.win(id)!.app)#\(id)" + (onTV ? " auf dem Fernseher" : ""))
            world.schedule(0.15, .newWindow(id))
            world.scheduleReconcile()
            if let e = world.drain() { return e }
            // 17. auf dem ausgeschlossenen Bildschirm erschienen → herübergeholt
            if onTV, let w = world.win(id), w.display == PropertyTests.tv.index { return "17 \(w.app)#\(id) bleibt auf dem Fernseher" }
        case .close:
            guard let w = rng.pick(world.windows) else { return nil }
            world.windows.removeAll { $0.id == w.id }
            log.append("zu \(w.id)")
            world.scheduleReconcile()
            if let e = world.drain() { return e }
            // Regel 6: geschlossene IDs sind aus dem Modell
            if world.model.contains(w.id) { return "6 geschlossenes Fenster \(w.id) steht noch im Modell" }
        case .hide:
            guard let w = rng.pick(world.windows) else { return nil }
            world.windows.removeAll { $0.id == w.id }
            world.hidden.append(w)
            log.append("aus \(w.id)")
            world.scheduleReconcile()
            if let e = world.drain() { return e }
        case .show:
            guard let w = rng.pick(world.hidden) else { return nil }
            world.hidden.removeAll { $0.id == w.id }
            world.windows.insert(w, at: 0)
            log.append("ein \(w.id)")
            world.scheduleReconcile()
            if let e = world.drain() { return e }
        case .edge, .rowEdge:
            guard let w = rng.pick(world.modelWindows) else { return nil }
            let d = rng.range(-200, 200).rounded()
            var f = w.frame
            let leftEdge = step.kind == .edge && rng.int(2) == 0
            if step.kind == .edge { if leftEdge { f.x += d; f.w -= d } else { f.w += d } }
            else { if rng.int(2) == 0 { f.y += d; f.h -= d } else { f.h += d } }
            guard f.w > 150, f.h > 150 else { return nil }
            log.append("\(step.kind == .edge ? "kante" : "zeile") \(w.id) \(Int(d))")
            world.userPlaced.insert(w.id)
            world.tiled.remove(w.id)
            world.frameChanged(w.id, realize(w.app, f, manual: true, anchorRight: leftEdge))
            if let e = world.drain() { return e }
        case .titleDrag:
            // Spaltenfenster oder freie, die beim Ziehen Ablagezonen bekommen
            let pl = world.planner()
            let free = world.windows.filter { !world.model.contains($0.id) && pl.adoptable($0.id) }
            guard let w = rng.pick(world.modelWindows + free) else { return nil }
            let adopt = !world.model.contains(w.id)
            let D = world.laptopOnly || rng.int(2) == 0 ? laptop : ext
            let x = D.frame.x + rng.range(5, D.frame.w - 5), y = D.frame.y + rng.range(5, D.frame.h - 5)
            let esc = rng.int(4) == 0   // beim Ziehen Escape gedrückt
            log.append("gezogen \(w.id) nach \(D.index) \(Int(x)),\(Int(y))" + (esc ? " mit Escape" : ""))
            world.userPlaced.insert(w.id)
            world.tiled.remove(w.id)
            world.frameChanged(w.id, Rect(x: x - w.frame.w / 2, y: y, w: w.frame.w, h: w.frame.h), display: D.index)
            var p = world.planner()
            if let (o, placed) = p.dragMove(w.id, x: x, y: y, drop: true, float: esc, adopt: adopt) {
                world.commit(o)
                if placed { world.session.touched.remove(w.id) }
            }
            if let e = world.drain() { return e }
            // 19. mit Escape abgelegt: frei
            if esc && world.model.contains(w.id) { return "19 \(w.app)#\(w.id) nach Escape noch im Modell" }
        case .raycast:
            guard let w = rng.pick(world.modelWindows) else { return nil }
            var f = w.frame
            f.x += rng.range(80, 300).rounded()
            f.y += rng.range(-100, 100).rounded()
            log.append("raycast \(w.id)")
            world.userPlaced.insert(w.id)
            world.tiled.remove(w.id)
            world.frameChanged(w.id, f)
            if let e = world.drain() { return e }
        case .spaceShift:
            // Space-Wechsel: alle Fenster mitten in der Gleitanimation versetzt, keins meldet eine Verschiebung
            let before = Set(world.model.layouts.values.flatMap(\.ids))
            let saved = world.windows
            for i in world.windows.indices { world.windows[i].frame.x += 200 }
            log.append("space-wechsel")
            var s = world.session
            let input = s.reconcileInput(now: world.now)
            var p = world.planner()
            let o = p.reconcile(previous: input.previous, settling: input.settling, baseline: input.baseline, touched: input.touched, apps: input.apps)
            // Regel 7: dabei wird kein Fenster freigegeben
            if Set(o.model.layouts.values.flatMap(\.ids)) != before { return "7 Space-Wechsel hat Fenster ausgetragen" }
            world.windows = saved
            world.session.spaceChanged(now: world.now)
            world.scheduleReconcile()
            if let e = world.drain() { return e }
        case .tab:
            // neuer Tab: neues Fenster derselben App an genau derselben Stelle, das alte geht in den Hintergrund
            guard let w = rng.pick(world.modelWindows), let loc = world.model.locate(w.id) else { return nil }
            let id = world.nextID
            world.nextID += 1
            world.windows.removeAll { $0.id == w.id }
            world.hidden.append(w)
            world.windows.insert(Window(id: id, app: w.app, display: w.display, frame: w.frame), at: 0)
            log.append("tab \(w.id) → \(id)")
            world.schedule(0.15, .newWindow(id))
            world.scheduleReconcile()
            if let e = world.drain() { return e }
            // Regel 11: der neue Tab übernimmt Spalte und Platz
            guard let now = world.model.locate(id), now.key == loc.key, now.col == loc.col, now.slot == loc.slot,
                  !world.model.contains(w.id) else {
                return "11 Tab \(id) hat den Platz von \(w.id) nicht übernommen"
            }
        case .macTile:
            // Nutzer rastet ein Fenster per macOS-Kacheln an eine Bildschirmhälfte
            guard let w = rng.pick(world.windows) else { return nil }
            let F = world.display(w.display).frame, left = rng.int(2) == 0
            let half = Rect(x: left ? F.x : F.x + (F.w / 2).rounded(), y: F.y, w: (F.w / 2).rounded(), h: F.h)
            log.append("eingerastet \(w.app)#\(w.id) \(left ? "links" : "rechts")")
            world.frameChanged(w.id, half)
            world.tiled.insert(w.id)
            world.userPlaced.insert(w.id)
            if let e = world.drain() { return e }
        case .liveEdge:
            // Kante bei gedrückter Maus in drei Takten ziehen, Nachbarn folgen live; loslassen → Abgleich
            guard let w = rng.pick(world.modelWindows), var d = Drag.edge(w.id, scene: world.scene(focus: nil)) else { return nil }
            let total = rng.range(-200, 200).rounded(), leftEdge = rng.int(2) == 0
            log.append("kante live \(w.id) \(Int(total))")
            world.userPlaced.insert(w.id)
            world.tiled.remove(w.id)
            for k in 1...3 {
                var f = w.frame
                let dk = (total * Double(k) / 3).rounded()
                if leftEdge { f.x += dk; f.w -= dk } else { f.w += dk }
                guard f.w > 150 else { break }
                world.frameChanged(w.id, realize(w.app, f, manual: true, anchorRight: leftEdge))
                let step = d.tick(frame: world.win(w.id)?.frame, pointer: (0, 0), model: world.model, baseline: world.session.baseline[w.id])
                if step.live.contains(where: { $0.id == w.id }) { return "14 Kantenvorschau bewegt das gezogene Fenster selbst" }
                world.sendLive(step.live)
                world.now += 0.02
            }
            world.endedEdge = d
            if let e = world.drain() { return e }
        case .liveMove:
            // an der Titelleiste über drei Punkte ziehen: Platzhalter, Zielgröße (macOS begrenzt am Rand), Vorschau;
            // loslassen → Ablegen, dann Abgleich
            let lp = world.planner()
            guard let w = rng.pick(world.modelWindows + world.windows.filter { !world.model.contains($0.id) && lp.adoptable($0.id) }),
                  var d = Drag.move(w.id, scene: world.scene(focus: nil), model: world.model, baseline: world.session.baseline[w.id])
            else { return nil }
            let D = world.laptopOnly || rng.int(2) == 0 ? laptop : ext
            let grab = (x: w.frame.w / 2, y: 10.0)
            log.append("live gezogen \(w.app)#\(w.id) nach \(D.index)")
            world.userPlaced.insert(w.id)
            world.tiled.remove(w.id)
            var placeholder: Rect?, pt = (x: 0.0, y: 0.0), cancelled = false
            for _ in 1...3 {
                pt = (D.frame.x + rng.range(5, D.frame.w - 5), D.frame.y + rng.range(5, D.frame.h - 5))
                let cur = world.win(w.id)!.frame
                world.frameChanged(w.id, Rect(x: pt.x - grab.x, y: pt.y - grab.y, w: cur.w, h: cur.h), display: D.index)
                let step = d.tick(frame: world.win(w.id)?.frame, pointer: pt, model: world.model,
                                  baseline: world.session.baseline[w.id], dragResize: true) { r in world.resizeDuringDrag(w.id, r) }
                if step.live.contains(where: { $0.id == w.id }) { return "14 Vorschau bewegt das gezogene Fenster selbst" }
                world.sendLive(step.live)
                if step.cancelled { cancelled = true; break }
                placeholder = step.placeholder
                world.now += 0.03
            }
            if !cancelled, let (o, placed) = d.drop(scene: world.scene(focus: nil), model: world.model, pointer: pt) {
                world.commit(o)
                if placed { world.session.touched.remove(w.id) }
                // Regel 14: Platzhalter und Ablegen stimmen überein
                if (placeholder != nil) != placed { return "14 Platzhalter \(placeholder != nil ? "gezeigt" : "fehlt"), abgelegt: \(placed)" }
                if let ph = placeholder, let m = world.planner().target(of: w.id), !Planner.near(m.frame, ph) {
                    return "14 \(w.app)#\(w.id) landet bei \(m.frame), Platzhalter war \(ph)"
                }
            }
            if let e = world.drain() { return e }
            if !cancelled, placeholder != nil, !world.model.contains(w.id) { return "14 abgelegtes Fenster \(w.id) ist nach dem Abgleich frei" }
        case .rest:
            let before = world.model
            world.now += 3
            log.append("ruhe")
            if let e = world.drain() { return e }
            if world.model != before { return "9 Modell ändert sich ohne Eingabe" }
        }
        return checkInvariants(&world)
    }

    /// Regeln 1–4, 10, 12, 13, 15, 16
    static func checkInvariants(_ world: inout World) -> String? {
        // 21. classify (reine Ereignis-Ableitung) stimmt mit reconcile überein (SELTEST_CHECK_CLASSIFY)
        if let m = world.classifyMismatch { return "21 \(m)" }
        // 1. jede ID höchstens einmal
        var seen = Set<Int>()
        for L in world.model.layouts.values {
            for id in L.ids where !seen.insert(id).inserted { return "1 Fenster \(id) doppelt im Modell" }
        }
        // 2. Grenzen aufsteigend, Spalten ≥ minColumn, Gewichte > 0
        for (k, L) in world.model.layouts {
            let e = [0.0] + L.bounds + [1.0]
            for i in 0..<(e.count - 1) where e[i + 1] - e[i] < Planner.minColumn - 1e-9 {
                return "2 Spalte \(i) in \(k) zu schmal: \(L.bounds)"
            }
            if let w = L.weights, w.values.contains(where: { $0 <= 0 }) { return "2 Gewicht ≤ 0 in \(k)" }
        }
        // 3. Soll-Rechtecke im Bildschirm; 10. Apps an ihrer Mindestbreite: Soll ist nicht schmaler (gelernt)
        let p = world.planner()
        for w in world.windows {
            guard let m = p.target(of: w.id) else { continue }
            let F = world.display(m.display).frame, r = m.frame
            if r.x < F.x - 1 || r.y < F.y - 1 || r.x + r.w > F.x + F.w + 1 || r.y + r.h > F.y + F.h + 1 || r.w < 1 || r.h < 1 {
                return "3 Soll von \(w.id) außerhalb: \(r)"
            }
            let minW = behaviour[w.app]?.minW ?? 0
            if minW > 0, !world.tiled.contains(w.id), !world.userPlaced.contains(w.id), w.frame.w <= minW + 2, r.w < w.frame.w - Session.learnMargin {
                return "10 \(w.app)#\(w.id) liegt an seiner Mindestbreite \(Int(w.frame.w)), Soll nur \(Int(r.w))"
            }
        }
        // 12. nach Ruhe steht jedes von Stapelwart gesetzte Spaltenfenster an seinem Soll – bis auf Zeichenraster,
        //     Mindestbreite/-höhe der App; vom Nutzer selbst veränderte Fenster sind ausgenommen
        for w in world.windows where !world.userPlaced.contains(w.id) && !world.tiled.contains(w.id) {
            guard let m = p.target(of: w.id) else { continue }
            let b = behaviour[w.app] ?? App(), t = m.frame, f = w.frame
            let (qw, qh) = b.quantum ?? (0, 0)
            let wOK = f.w >= t.w - qw - 2 && f.w <= max(t.w + qw, b.minW, b.manualMinW ?? 0) + 2
            let hOK = f.h >= t.h - qh - 2 && f.h <= max(t.h + qh, b.minH) + 2
            if abs(f.x - t.x) > 2 || abs(f.y - t.y) > 2 || !wOK || !hOK {
                return "12 \(w.app)#\(w.id) steht neben seinem Soll: ist \(Int(f.x)),\(Int(f.y)) \(Int(f.w))×\(Int(f.h)), soll \(Int(t.x)),\(Int(t.y)) \(Int(t.w))×\(Int(t.h))"
            }
        }
        // 13. gelernte Mindestbreiten sind echt: nie mehr als die der App (per Programm) plus ein Rasterschritt –
        //     gesperrte (eingerastete) Fenster und Zeichenraster lehren nichts
        for (app, l) in world.session.learned {
            let b = behaviour[app] ?? App()
            if l > b.minW + (b.quantum?.0 ?? 0) + 2 { return "13 \(app): Mindestbreite \(Int(l)) gelernt, echt \(Int(b.minW))" }
        }
        // 16. kein Fenster auf dem ausgeschlossenen Bildschirm steht in einem Layout
        if let w = world.windows.first(where: { $0.display == PropertyTests.tv.index && world.model.contains($0.id) }) {
            return "16 \(w.app)#\(w.id) liegt auf dem Fernseher und im Modell"
        }
        // 15. eine freie Hälfte gibt es nur neben genau einem sichtbaren Fenster
        let visible = Set(world.windows.map(\.id))
        for (k, L) in world.model.layouts {
            for (c, col) in L.columns.enumerated() where col.contains(where: \.isEmpty) {
                let n = col.filter { $0.contains { visible.contains($0) } }.count
                if n > 1 { return "15 freier Platz in \(k) Spalte \(c) neben \(n) Fenstern: \(col)" }
            }
        }
        // 4. Abgleich ist idempotent (nach Ruhe, nichts unterwegs)
        var s = world.session
        let input = s.reconcileInput(now: world.now + 5)
        var q = world.planner()
        let o = q.reconcile(previous: input.previous, settling: input.settling, baseline: input.baseline, touched: input.touched, apps: input.apps)
        if !o.moves.isEmpty { return "4 zweiter Abgleich bewegt \(o.moves.map(\.id))" }
        if o.model != world.model { return "4 zweiter Abgleich ändert das Modell" }
        return nil
    }

    // MARK: Lauf, Kürzen, Bericht

    /// Abdeckung (SELFTEST_STATS=1): wie viel Modell die Folgen tatsächlich erzeugen
    static var stats = (steps: 0, inModel: 0, maxInModel: 0, withStacks: 0, withWide: 0, events: 0, learned: 0)

    /// Characterization (SELFTEST_DUMP_EVENTS=<Datei>): Event-Folge je Startwert, für den Vorher/Nachher-Vergleich
    static var eventDump: [(seed: UInt64, events: [Event])] = []

    /// Folge ab leerer Welt abspielen; liefert (Schrittindex, Regel, Protokoll) des ersten Fehlers
    static func play(_ steps: [Step], seed: UInt64, count: Bool = false, verbose: Bool = false) -> (Int, String, [String])? {
        var world = World()
        var rng = Rng(s: seed)
        world.laptopOnly = seed % 4 == 0
        for _ in 0..<5 { world.userPlaced.insert(world.addWindow(&rng)) }   // Startfenster, noch ohne Spalten
        world.session.start(world.windows)
        var log: [String] = []
        func dump(_ title: String) {
            print("    \(title)")
            print("      modell: \(String(data: world.model.encoded(), encoding: .utf8)!)")
            for w in world.windows {
                print("      \(w.app)#\(w.id) d\(w.display) \(Int(w.frame.x)),\(Int(w.frame.y)) \(Int(w.frame.w))×\(Int(w.frame.h))")
            }
        }
        if verbose { dump("Start") }
        for (i, s) in steps.enumerated() {
            let fail = run(s, &world, &log)
            if verbose { dump("nach „\(log.last ?? "-")“" + (fail.map { " ✗ \($0)" } ?? "")) }
            if let fail { return (i, fail, log) }
            guard count else { continue }
            stats.steps += 1
            let n = world.model.layouts.values.reduce(0) { $0 + $1.ids.count }
            stats.inModel += n
            stats.maxInModel = max(stats.maxInModel, n)
            if world.model.layouts.values.contains(where: { $0.columns.contains { $0.count > 1 } }) { stats.withStacks += 1 }
            if world.model.layouts.values.contains(where: { $0.wide != nil }) { stats.withWide += 1 }
        }
        if count { stats.events += world.processed; stats.learned += world.session.learned.count }
        if count, ProcessInfo.processInfo.environment["SELFTEST_DUMP_EVENTS"] != nil { eventDump.append((seed, world.eventLog)) }
        return nil
    }

    /// Folge kürzen, solange sie an derselben Regel scheitert
    /// SELFTEST_EVENTS=1: jedes Ereignis der letzten, gekürzten Folge ausgeben
    nonisolated(unsafe) static var traceEvents = false

    static func shrink(_ steps: [Step], seed: UInt64, rule: String) -> [Step] {
        var cur = steps
        var changed = true
        while changed {
            changed = false
            var i = 0
            while i < cur.count {
                var t = cur
                t.remove(at: i)
                if let f = play(t, seed: seed), f.1.hasPrefix(rule) { cur = t; changed = true } else { i += 1 }
            }
        }
        return cur
    }

    func testRandomSequences(seeds: Int = 200, length: Int = 40) {
        PropertyTests.eventDump = []
        var failing = 0
        var rules: [String: Int] = [:]
        var shownFocus = false   // kürzeste Folge nur einmal ausgeben (SELFTEST_FOCUS=<Regel>: für diese Regel)
        for seed in 1...UInt64(seeds) {
            var rng = Rng(s: seed &* 7919)
            let steps = (0..<length).map { _ in Step(kind: rng.pick(PropertyTests.weighted)!, seed: rng.next()) }
            guard let (i, rule, _) = PropertyTests.play(steps, seed: seed, count: true) else { expect(true); continue }
            failing += 1
            rules[String(rule.prefix(2)).trimmingCharacters(in: .whitespaces), default: 0] += 1
            let focus = ProcessInfo.processInfo.environment["SELFTEST_FOCUS"]
            if focus.map({ rule.hasPrefix($0 + " ") }) ?? (failing == 1), !shownFocus {
                shownFocus = true
                let short = PropertyTests.shrink(Array(steps[...i]), seed: seed, rule: String(rule.prefix { $0 != " " }) + " ")
                let verbose = ProcessInfo.processInfo.environment["SELFTEST_VERBOSE"] != nil
                PropertyTests.traceEvents = ProcessInfo.processInfo.environment["SELFTEST_EVENTS"] != nil
                let (_, rule2, log2) = PropertyTests.play(short, seed: seed, verbose: verbose) ?? (0, rule, [])
                PropertyTests.traceEvents = false
                print("✗ Zufallstest Startwert \(seed): Regel \(rule2)")
                print("  kürzeste Folge (\(short.count) Schritte): " + log2.joined(separator: " → "))
            }
            checks += 1; failures += 1   // ohne Zeilenausgabe je Startwert
        }
        if failing > 0 {
            print("  \(failing) von \(seeds) Startwerten verletzen eine Regel: "
                  + rules.sorted { $0.key < $1.key }.map { "Regel \($0.key) ×\($0.value)" }.joined(separator: ", "))
        }
        if ProcessInfo.processInfo.environment["SELFTEST_STATS"] != nil {
            let s = PropertyTests.stats
            print("Zufallstest: \(s.steps) Schritte, \(s.events) Ereignisse, Ø \(String(format: "%.1f", Double(s.inModel) / Double(max(s.steps, 1)))) Fenster im Modell (max \(s.maxInModel)), Stapel in \(s.withStacks), breit in \(s.withWide) Schritten, \(s.learned) gelernte Mindestbreiten")
        }
        if let path = ProcessInfo.processInfo.environment["SELFTEST_DUMP_EVENTS"] {
            let lines = PropertyTests.eventDump.map { "\($0.seed): \($0.events.map(\.logLine).joined(separator: " | "))" }
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            let n = PropertyTests.eventDump.reduce(0) { $0 + $1.events.count }
            print("Characterization: \(n) Ereignisse über \(PropertyTests.eventDump.count) Startwerte nach \(path)")
        }
    }
}
