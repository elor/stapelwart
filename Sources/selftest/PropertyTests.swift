import Foundation
import StapelwartCore

/// Zufallstests: zufällige Folgen aus Tasten und Ereignissen auf einer simulierten Fensterwelt; nach jedem Schritt
/// werden Regeln geprüft, die immer gelten müssen. Bei einem Fehlschlag wird die Folge auf ein kleinstes
/// Gegenbeispiel gekürzt und ausgegeben.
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

    // MARK: simulierte Welt

    static let laptop = Display(index: 1, uuid: "BUILTIN", frame: Rect(x: 0, y: 0, w: 1710, h: 1112))
    static let ext = Display(index: 2, uuid: "EXT", frame: Rect(x: 1710, y: 0, w: 2560, h: 1440))
    static let spaces = [Space(id: 11, display: 2, visible: true), Space(id: 10, display: 1, visible: true)]
    static let minw: [String: Double] = ["Wide": 800]
    static let apps = ["A", "B", "C", "Wide"]

    struct World {
        /// ohne externen Monitor: nur der Laptop (Stapeltasten wirken dann dreispaltig auf ihm)
        var laptopOnly = false
        var windows: [Window] = []          // sichtbar, von vorn nach hinten
        var hidden: [Window] = []           // ausgeblendet (existieren weiter)
        var nextID = 100
        var model = LayoutModel()
        var previous: [Int: Int] = [:]
        var baseline: [Int: Rect] = [:]

        var existing: Set<Int> { Set(windows.map(\.id) + hidden.map(\.id)) }

        func scene(focus: Int?) -> Scene {
            Scene(displays: laptopOnly ? [PropertyTests.laptop] : [PropertyTests.laptop, PropertyTests.ext],
                  spaces: laptopOnly ? [PropertyTests.spaces[1]] : PropertyTests.spaces, windows: windows,
                  focusID: focus, builtinUUID: "BUILTIN", minWidths: PropertyTests.minw, existing: existing)
        }

        func display(_ i: Int) -> Display { i == 1 ? PropertyTests.laptop : PropertyTests.ext }

        /// Befehle kommen an (die Apps übernehmen die Rahmen; Mindestbreiten sind dem Planer bekannt)
        mutating func apply(_ moves: [Move]) {
            for m in moves {
                guard let i = windows.firstIndex(where: { $0.id == m.id }) else { continue }
                windows[i].frame = m.frame
                windows[i].display = m.display
                baseline[m.id] = m.frame
                previous[m.id] = m.display
            }
        }

        /// wie der Dienst nach einem Abgleich: was nicht bewegt wurde, gilt so, wie es liegt
        mutating func settle(except moved: Set<Int>) {
            for w in windows where !moved.contains(w.id) { baseline[w.id] = w.frame }
            previous = Dictionary(windows.map { ($0.id, $0.display) }, uniquingKeysWith: { a, _ in a })
        }

        /// Abgleich wie im Dienst (inkl. Wiederherstellung), Ergebnis angewendet; liefert das Ergebnis
        @discardableResult
        mutating func reconcile(touched: Set<Int>) -> Outcome {
            var p = Planner(scene(focus: nil), model)
            let o = p.reconcile(previous: previous, settling: [], baseline: baseline, touched: touched)
            model = o.model
            apply(o.moves)
            var moved = Set(o.moves.map(\.id))
            var r = Planner(scene(focus: nil), model)
            let ro = r.recoverLost()
            model = ro.model
            apply(ro.moves)
            moved.formUnion(ro.moves.map(\.id))
            settle(except: moved)
            return o
        }

        mutating func addWindow(_ rng: inout Rng) -> Int {
            let d = laptopOnly ? 1 : rng.int(2) + 1, F = display(d).frame
            let app = rng.pick(PropertyTests.apps)!
            let w = max(rng.range(300, F.w * 0.7), PropertyTests.minw[app] ?? 0), h = rng.range(250, F.h)
            let frame = Rect(x: (F.x + rng.range(0, F.w - w)).rounded(), y: (F.y + rng.range(0, F.h - h)).rounded(),
                             w: w.rounded(), h: h.rounded())
            let id = nextID
            nextID += 1
            windows.insert(Window(id: id, app: app, display: d, frame: frame), at: 0)
            previous[id] = d
            baseline[id] = frame
            return id
        }

        var modelWindows: [Window] { windows.filter { model.contains($0.id) } }
    }

    // MARK: Schritte

    enum Kind: CaseIterable { case key, new, close, hide, show, edge, rowEdge, titleDrag, raycast, spaceShift }

    /// Gewichtung: viele Tasten und neue Fenster, damit das Modell gefüllt bleibt
    static let weighted: [Kind] = Array(repeating: .key, count: 8) + Array(repeating: .new, count: 3)
        + [.close, .hide, .show, .show, .edge, .edge, .rowEdge, .rowEdge, .titleDrag, .titleDrag, .raycast, .spaceShift]

    /// Ein Schritt = Art + eigener Startwert für seine Parameter (bleibt beim Kürzen der Folge stabil)
    struct Step: CustomStringConvertible {
        var kind: Kind
        var seed: UInt64
        var description: String { "\(kind)#\(seed % 1000)" }
    }

    static let keys = Planner.actions.filter { !["restack", "new", "fullscreen"].contains($0) }

    /// Schritt ausführen und die Regeln prüfen; liefert die erste verletzte Regel (nil = alles gut)
    static func run(_ step: Step, _ world: inout World, _ log: inout [String]) -> String? {
        var rng = Rng(s: step.seed)
        switch step.kind {
        case .key:
            guard let f = rng.pick(world.windows), let a = rng.pick(keys) else { return nil }
            var p = Planner(world.scene(focus: f.id), world.model)
            let o = p.decide(a)
            log.append("\(a) auf \(f.id)")
            world.model = o.model
            world.apply(o.moves)
            // Regel 5: nach einer Taste, deren Befehle angekommen sind, bewegt der Abgleich nichts
            let r = world.reconcile(touched: [])
            if !r.moves.isEmpty { return "5 Abgleich nach Taste bewegt \(r.moves.map(\.id))" }
        case .new:
            let id = world.addWindow(&rng)
            var p = Planner(world.scene(focus: id), world.model)
            let o = p.decide("new")
            log.append("neu \(id)")
            world.model = o.model
            world.apply(o.moves)
            world.reconcile(touched: [])
        case .close:
            guard let w = rng.pick(world.windows) else { return nil }
            world.windows.removeAll { $0.id == w.id }
            log.append("zu \(w.id)")
            world.reconcile(touched: [])
            // Regel 6: geschlossene IDs sind aus dem Modell
            if world.model.contains(w.id) { return "6 geschlossenes Fenster \(w.id) steht noch im Modell" }
        case .hide:
            guard let w = rng.pick(world.windows) else { return nil }
            world.windows.removeAll { $0.id == w.id }
            world.hidden.append(w)
            log.append("aus \(w.id)")
            world.reconcile(touched: [])
        case .show:
            guard let w = rng.pick(world.hidden) else { return nil }
            world.hidden.removeAll { $0.id == w.id }
            world.windows.insert(w, at: 0)
            log.append("ein \(w.id)")
            world.reconcile(touched: [])
        case .edge:
            guard let w = rng.pick(world.modelWindows), let i = world.windows.firstIndex(where: { $0.id == w.id }) else { return nil }
            let d = rng.range(-200, 200).rounded()
            var f = w.frame
            if rng.int(2) == 0 { f.x += d; f.w -= d } else { f.w += d }
            guard f.w > 100 else { return nil }
            world.windows[i].frame = f
            log.append("kante \(w.id) \(Int(d))")
            world.reconcile(touched: [w.id])
        case .rowEdge:
            guard let w = rng.pick(world.modelWindows), let i = world.windows.firstIndex(where: { $0.id == w.id }) else { return nil }
            let d = rng.range(-200, 200).rounded()
            var f = w.frame
            if rng.int(2) == 0 { f.y += d; f.h -= d } else { f.h += d }
            guard f.h > 100 else { return nil }
            world.windows[i].frame = f
            log.append("zeile \(w.id) \(Int(d))")
            world.reconcile(touched: [w.id])
        case .titleDrag:
            guard let w = rng.pick(world.modelWindows), let i = world.windows.firstIndex(where: { $0.id == w.id }) else { return nil }
            let D = world.laptopOnly || rng.int(2) == 0 ? laptop : ext
            let x = D.frame.x + rng.range(5, D.frame.w - 5), y = D.frame.y + rng.range(5, D.frame.h - 5)
            world.windows[i].frame.x = x - w.frame.w / 2
            world.windows[i].frame.y = y
            world.windows[i].display = D.index
            log.append("gezogen \(w.id) nach \(D.index) \(Int(x)),\(Int(y))")
            var p = Planner(world.scene(focus: nil), world.model)
            guard let (o, placed) = p.dragMove(w.id, x: x, y: y, drop: true) else { return nil }
            world.model = o.model
            world.apply(o.moves)
            world.reconcile(touched: placed ? [] : [w.id])
        case .raycast:
            guard let w = rng.pick(world.modelWindows), let i = world.windows.firstIndex(where: { $0.id == w.id }) else { return nil }
            world.windows[i].frame.x += rng.range(80, 300).rounded()
            world.windows[i].frame.y += rng.range(-100, 100).rounded()
            log.append("raycast \(w.id)")
            world.reconcile(touched: [w.id])
        case .spaceShift:
            // Space-Wechsel: alle Fenster mitten in der Gleitanimation versetzt, keins meldet eine Verschiebung
            let before = Set(world.model.layouts.values.flatMap(\.ids))
            let saved = world.windows
            for i in world.windows.indices { world.windows[i].frame.x += 200 }
            log.append("space-wechsel")
            var p = Planner(world.scene(focus: nil), world.model)
            let o = p.reconcile(previous: world.previous, settling: [], baseline: world.baseline, touched: [])
            // Regel 7: dabei wird kein Fenster freigegeben
            if Set(o.model.layouts.values.flatMap(\.ids)) != before { return "7 Space-Wechsel hat Fenster ausgetragen" }
            world.windows = saved
        }
        return checkInvariants(&world)
    }

    /// Regeln 1–4
    static func checkInvariants(_ world: inout World) -> String? {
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
        // 3. Soll-Rechtecke im Bildschirm
        let p = Planner(world.scene(focus: nil), world.model)
        for w in world.windows {
            guard let m = p.target(of: w.id) else { continue }
            let F = world.display(m.display).frame, r = m.frame
            if r.x < F.x - 1 || r.y < F.y - 1 || r.x + r.w > F.x + F.w + 1 || r.y + r.h > F.y + F.h + 1 || r.w < 1 || r.h < 1 {
                return "3 Soll von \(w.id) außerhalb: \(r)"
            }
        }
        // 4. Abgleich ist idempotent
        var q = Planner(world.scene(focus: nil), world.model)
        let o = q.reconcile(previous: world.previous, settling: [], baseline: world.baseline, touched: [])
        if !o.moves.isEmpty { return "4 zweiter Abgleich bewegt \(o.moves.map(\.id))" }
        if o.model != world.model { return "4 zweiter Abgleich ändert das Modell" }
        return nil
    }

    // MARK: Lauf, Kürzen, Bericht

    /// Abdeckung (SELFTEST_STATS=1): wie viel Modell die Folgen tatsächlich erzeugen
    static var stats = (steps: 0, inModel: 0, maxInModel: 0, withStacks: 0, withWide: 0)

    /// Folge ab leerer Welt abspielen; liefert (Schrittindex, Regel, Protokoll) des ersten Fehlers
    static func play(_ steps: [Step], seed: UInt64) -> (Int, String, [String])? {
        var world = World()
        var rng = Rng(s: seed)
        world.laptopOnly = seed % 4 == 0
        for _ in 0..<5 { _ = world.addWindow(&rng) }   // Startfenster, noch ohne Spalten
        world.settle(except: [])
        var log: [String] = []
        for (i, s) in steps.enumerated() {
            if let fail = run(s, &world, &log) { return (i, fail, log) }
            stats.steps += 1
            let n = world.model.layouts.values.reduce(0) { $0 + $1.ids.count }
            stats.inModel += n
            stats.maxInModel = max(stats.maxInModel, n)
            if world.model.layouts.values.contains(where: { $0.columns.contains { $0.count > 1 } }) { stats.withStacks += 1 }
            if world.model.layouts.values.contains(where: { $0.wide != nil }) { stats.withWide += 1 }
        }
        return nil
    }

    static func shrink(_ steps: [Step], seed: UInt64) -> [Step] {
        var cur = steps
        var changed = true
        while changed {
            changed = false
            var i = 0
            while i < cur.count {
                var t = cur
                t.remove(at: i)
                if play(t, seed: seed) != nil { cur = t; changed = true } else { i += 1 }
            }
        }
        return cur
    }

    func testRandomSequences(seeds: Int = 200, length: Int = 40) {
        var failing = 0
        for seed in 1...UInt64(seeds) {
            var rng = Rng(s: seed &* 7919)
            let steps = (0..<length).map { _ in Step(kind: rng.pick(PropertyTests.weighted)!, seed: rng.next()) }
            guard let (i, rule, _) = PropertyTests.play(steps, seed: seed) else { expect(true); continue }
            failing += 1
            if failing == 1 {
                let short = PropertyTests.shrink(Array(steps[...i]), seed: seed)
                let (_, rule2, log2) = PropertyTests.play(short, seed: seed) ?? (0, rule, [])
                print("✗ Zufallstest Startwert \(seed): Regel \(rule2)")
                print("  kürzeste Folge (\(short.count) Schritte): " + log2.joined(separator: " → "))
            }
            expect(false)
        }
        if failing > 0 { print("  \(failing) von \(seeds) Startwerten verletzen eine Regel") }
        if ProcessInfo.processInfo.environment["SELFTEST_STATS"] != nil {
            let s = PropertyTests.stats
            print("Zufallstest: \(s.steps) Schritte, Ø \(String(format: "%.1f", Double(s.inModel) / Double(max(s.steps, 1)))) Fenster im Modell (max \(s.maxInModel)), Stapel in \(s.withStacks), breit in \(s.withWide) Schritten")
        }
    }
}
