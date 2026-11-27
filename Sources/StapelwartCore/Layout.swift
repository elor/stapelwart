import Foundation

/// Layout-Entscheidungen, 1:1 aus `yabai-columns` (jq) übernommen.
/// Eingabe: Bildschirme, Spaces, Fenster, Fokus, Zustand → Ausgabe: Rasterbefehle + neuer Zustand.
///
/// Externer Monitor: drei Spalten in Zwölfteln (Zustand [links, rechts], Standard ¼|½|¼ = [3,3]),
/// Spalten sind Stapel. Laptop: zwei Spalten (Zustand "L<space>", linke Breite 6/4/8).
public struct Engine {
    public let ctx: Context
    let tol = 30.0

    public init(_ ctx: Context) { self.ctx = ctx }

    // MARK: Grundgrößen

    func isBuiltin(_ d: Display) -> Bool {
        ctx.builtinUUID.isEmpty ? (d.frame.x == 0 && d.frame.y <= 50) : d.uuid == ctx.builtinUUID
    }

    var fw: Window? { ctx.focusID.flatMap { id in ctx.windows.first { $0.id == id } } }

    func display(_ index: Int) -> Display? { ctx.displays.first { $0.index == index } }

    /// Zielbildschirm der Spaltentasten: erster nicht eingebauter, sonst der des Fokus
    var ext: Display {
        if let d = ctx.displays.first(where: { !isBuiltin($0) }) { return d }
        if let f = fw, let d = display(f.display) { return d }
        return ctx.displays[0]
    }
    var isExt: Bool { !isBuiltin(ext) }
    var F: Rect { ext.frame }
    var land: Bool { F.w >= F.h }

    func spaceKey(_ displayIndex: Int) -> String {
        String(ctx.spaces.first { $0.display == displayIndex && $0.visible }?.id ?? 0)
    }
    var sid: String { spaceKey(ext.index) }

    var lr: (Int, Int) {
        if case let .pair(a, b)? = ctx.state[sid] { return (a, b) }
        return (3, 3)
    }

    func eligible(_ w: Window) -> Bool {
        w.visible && w.standard && w.closable && !ctx.ignored.contains(w.app) && !ctx.floating.contains(w.id)
    }
    var vis: [Window] { ctx.windows.filter { $0.display == ext.index && eligible($0) } }

    // MARK: Spalten (extern)

    typealias Col = (start: Int, width: Int)

    func cols(_ lr: (Int, Int)) -> [Col] {
        [(0, lr.0), (lr.0, 12 - lr.0 - lr.1), (12 - lr.1, lr.1)]
    }

    func px(_ c: Col) -> (x: Double, w: Double) {
        (F.x + Double(c.start) * F.w / 12, Double(c.width) * F.w / 12)
    }

    /// effektive Spalte für win: mindestens minw breit; links bündig am linken, rechts am rechten
    /// Bildschirmrand, in der Mitte um die Spaltenmitte
    func effx(_ win: Window, _ c: Col) -> (x: Double, w: Double) {
        let p = px(c), ew = max(p.w, minw(win))
        if ew <= p.w { return p }
        if c.start == 0 { return (F.x, ew) }
        if c.start + c.width == 12 { return (F.x + F.w - ew, ew) }
        return (p.x + p.w / 2 - ew / 2, ew)
    }

    /// linke Kante passt, Breite passt (oder etwas breiter wegen Mindestbreite)
    func incol(_ win: Window, _ c: Col) -> Bool {
        let e = effx(win, c)
        return abs(win.frame.x - e.x) < tol && win.frame.w - e.w > -tol && win.frame.w - e.w < F.w / 24
    }

    /// Raster für win in Spalte c, Zeile k von n: in Zwölfteln, bei Mindestbreite pixelgenau
    func cg(_ win: Window, _ c: Col, _ n: Int, _ k: Int) -> Grid {
        if minw(win) > Double(c.width) * F.w / 12 {
            let e = effx(win, c)
            return Grid(n, Int(floor(F.w)), Int(floor(e.x - F.x)), k, Int(floor(e.w)), 1)
        }
        return Grid(n, 12, c.start, k, c.width, 1)
    }

    func colof(_ win: Window, _ cs: [Col]) -> Int? { (0..<3).first { incol(win, cs[$0]) } }

    /// Fenster nimmt Zeile i von k gleich hohen Zeilen ein
    func fits(_ win: Window, _ k: Int, _ i: Int) -> Bool {
        abs(win.frame.h - F.h / Double(k)) < F.h / 24 + 10
            && Int(floor((win.frame.midY - F.y) / F.h * Double(k))) == i
    }

    /// Fenster der Spalte (nach y sortiert) füllen die Höhe lückenlos und gleichmäßig
    func stacked(_ ws: [Window]) -> Bool { ws.indices.allSatisfy { fits(ws[$0], ws.count, $0) } }

    func column(_ c: Int, _ cs: [Col], excluding: Int? = nil) -> [Window] {
        vis.filter { $0.id != excluding && colof($0, cs) == c }.sorted { $0.frame.y < $1.frame.y }
    }

    /// Spalte gleichmäßig verteilen. Fenster, die schon genau in einen Platz passen, behalten ihn
    /// (z. B. ein wieder eingeblendetes Fenster an alter Stelle); die übrigen füllen die freien
    /// Plätze nach ihrer Mitte – nicht nach der Oberkante, die bei voller Höhe mit einem
    /// Nachbarn gleich sein kann.
    func regrid(_ cs: [Col], _ c: Int, _ ws: [Window]) -> [Command] {
        let k = ws.count
        var slot = [Int?](repeating: nil, count: k)     // Platz → Index in ws
        var placed = Set<Int>()
        for (wi, w) in ws.enumerated() {
            if let i = (0..<k).first(where: { slot[$0] == nil && fits(w, k, $0) }) { slot[i] = wi; placed.insert(wi) }
        }
        var rest = ws.indices.filter { !placed.contains($0) }.sorted { ws[$0].frame.midY < ws[$1].frame.midY }
        for i in 0..<k where slot[i] == nil { slot[i] = rest.removeFirst() }
        return (0..<k).map { i in .move(id: ws[slot[i]!].id, grid: cg(ws[slot[i]!], cs[c], k, i)) }
    }

    /// Fokusfenster verlässt seine Spalte (Ziel newc, nil = keine Spalte): die übrigen teilen sich die Höhe
    func vacate(_ cs: [Col], _ newc: Int?) -> [Command] {
        guard let f = fw, land, f.display == ext.index, let oc = colof(f, cs), oc != newc else { return [] }
        return regrid(cs, oc, column(oc, cs, excluding: f.id))
    }

    /// Spaltenbreiten auf nlr umstellen, alle Spaltenmitglieder mitziehen (Höhe und Lage bleiben)
    func retoggle(_ cs: [Col], _ nlr: (Int, Int)) -> Decision {
        let ns = cols(nlr)
        var st = ctx.state; st[sid] = .pair(nlr.0, nlr.1)
        var cmds: [Command] = []
        for w in vis {
            guard let i = colof(w, cs), ns[i] != cs[i] else { continue }
            let n = max(Int((F.h / w.frame.h).rounded()), 1)
            let k = min(Int(floor((w.frame.midY - F.y) / F.h * Double(n))), n - 1)
            cmds.append(.move(id: w.id, grid: cg(w, ns[i], n, k)))
        }
        return Decision(commands: cmds, state: st)
    }

    /// Spalte als Stapel: r0 = 0 legt oben auf, 1 unten drunter; alle teilen die Höhe.
    /// Liegt das Fenster schon an diesem Ende einer lückenlosen Spalte: Breite umschalten.
    func stackpos(_ c: Int, _ r0: Int) -> Decision {
        guard let f = fw else { return Decision() }
        let cs = cols(lr)
        let m = column(c, cs, excluding: f.id)
        let inc = f.display == ext.index && colof(f, cs) == c
        let col = column(c, cs)
        let end = r0 == 0 ? col.first?.id : col.last?.id
        if inc && end == f.id && stacked(col) {
            if ctx.placing { return Decision() }   // liegt schon an seinem Platz
            let (l, r) = lr
            // außen ¼ ↔ ⅓ (aus ⅙ → ¼); Mitte ½ → ⅓ → ⅔ → ½, Seiten symmetrisch ¼ / ⅓ / ⅙
            func side(_ v: Int) -> Int { v == 3 ? 4 : 3 }
            let mid: [Int: (Int, Int)] = [6: (4, 4), 4: (2, 2), 8: (3, 3)]
            let nlr: (Int, Int) = c == 0 ? (side(l), r) : c == 2 ? (l, side(r)) : (mid[cs[1].width] ?? (3, 3))
            return retoggle(cs, nlr)
        }
        let all = r0 == 0 ? [f] + m : m + [f]
        let k = all.count
        let fi = all.firstIndex { $0.id == f.id }!
        var cmds: [Command] = [.focus(id: f.id, display: ext.index, grid: cg(f, cs[c], k, fi))]
        for i in 0..<k where i != fi {
            cmds.append(.move(id: all[i].id, grid: cg(all[i], cs[c], k, i)))
        }
        cmds += vacate(cs, c)
        return Decision(commands: cmds)
    }

    // MARK: freies Zentrieren / Halbseiten

    /// volle Höhe, an Anker l/r/c ausgerichtet: Breite in Zwölfteln (6/4/8) oder nil
    func fit(_ f: Rect, _ G: Rect, _ a: Character) -> Int? {
        if f.h < 0.75 * G.h { return nil }
        for n in [6, 4, 8] {
            let pw = Double(n) * G.w / 12
            guard abs(f.w - pw) < tol else { continue }
            let ok: Bool
            switch a {
            case "l": ok = abs(f.x - G.x) < tol
            case "r": ok = abs(f.x + f.w - G.x - G.w) < tol
            default: ok = abs(f.midX - G.x - G.w / 2) < tol
            }
            if ok { return n }
        }
        return nil
    }

    func nextw(_ n: Int?) -> Int { [6: 4, 4: 8, 8: 6][n ?? 0] ?? 6 }
    func start(_ n: Int, _ a: Character) -> Int { a == "l" ? 0 : a == "r" ? 12 - n : (12 - n) / 2 }

    func swap(_ r: Rect) -> Rect { Rect(x: r.y, y: r.x, w: r.h, h: r.w) }

    // MARK: Laptop (zwei Spalten)

    func minw(_ w: Window) -> Double { ctx.minWidths[w.app] ?? 0 }

    /// effektive Spalte: Breite mind. minw, linke Spalte ab G.x, rechte endet am Rand
    func eff(_ w: Window, _ G: Rect, _ c: Col) -> (x: Double, w: Double) {
        let ww = max(Double(c.width) * G.w / 12, minw(w))
        return (c.start == 0 ? G.x : G.x + G.w - ww, ww)
    }

    func inG(_ w: Window, _ G: Rect, _ c: Col) -> Bool {
        let e = eff(w, G, c)
        return abs(w.frame.x - e.x) < tol && w.frame.w - e.w > -tol && w.frame.w - e.w < G.w / 24
    }

    /// Raster für w in Spalte c; keepv: Höhe und Lage behalten (Viertel bleiben Viertel)
    func lgrid(_ w: Window, _ G: Rect, _ c: Col, _ keepv: Bool) -> Grid {
        let n = keepv ? max(Int((G.h / w.frame.h).rounded()), 1) : 1
        let k = keepv ? max(min(Int(floor((w.frame.midY - G.y) / G.h * Double(n))), n - 1), 0) : 0
        if minw(w) > Double(c.width) * G.w / 12 {
            let e = eff(w, G, c)
            return Grid(n, Int(floor(G.w)), Int(floor(e.x - G.x)), k, Int(floor(e.w)), 1)
        }
        return Grid(n, 12, c.start, k, c.width, 1)
    }

    func lapcols(_ L: Int) -> [Col] { [(0, L), (L, 12 - L)] }

    func laptop(_ c: Int) -> Decision {
        guard let f = fw, let G = display(f.display)?.frame else { return Decision() }
        let key = "L" + spaceKey(f.display)
        var L = 6
        if case let .single(v)? = ctx.state[key] { L = v }
        let cs = lapcols(L)
        let lv = ctx.windows.filter { $0.display == f.display && eligible($0) }
        func lcol(_ w: Window) -> Int? { (0..<2).first { inG(w, G, cs[$0]) } }
        let fc = lcol(f)

        func lapmoves(_ nL: Int, flip: Bool) -> Decision {
            let ns = lapcols(nL)
            var st = ctx.state; st[key] = .single(nL)
            var cmds: [Command] = []
            for w in lv {
                guard let i = lcol(w) else { continue }
                let j = flip && w.id == f.id ? 1 - i : i
                // wandert das Fenster in eine leere Spalte, bekommt es die volle Höhe
                let keep = j == i || lv.contains { $0.id != f.id && lcol($0) == j }
                cmds.append(.move(id: w.id, grid: lgrid(w, G, ns[j], keep)))
            }
            return Decision(commands: cmds, state: st)
        }

        guard let fcol = fc else {
            // erstes Anheften (Taste oder neues Fenster). Ist die Gegenspalte frei, wird das andere
            // Fenster dorthin verteilt: erst was schon in der Zielspalte steht, sonst das vorderste
            // Fenster ohne Spalte (maximiert oder frei liegend)
            var cmds: [Command] = [.focus(id: f.id, display: nil, grid: lgrid(f, G, cs[c], false))]
            let others = lv.filter { $0.id != f.id && !$0.nativeFullscreen }
            if !others.contains(where: { lcol($0) == 1 - c }) {
                let inTarget = others.filter { lcol($0) == c }
                if !inTarget.isEmpty {
                    for w in inTarget { cmds.append(.move(id: w.id, grid: lgrid(w, G, cs[1 - c], true))) }
                } else if let free = others.first(where: { lcol($0) == nil }) {
                    cmds.append(.move(id: free.id, grid: lgrid(free, G, cs[1 - c], false)))
                }
            }
            return Decision(commands: cmds)
        }
        if ctx.placing {   // automatisches Platzieren: nicht durchwechseln
            return fcol == c ? Decision() : Decision(commands: [.focus(id: f.id, display: nil, grid: lgrid(f, G, cs[c], false))])
        }
        let w = cs[fcol].width
        let other = lv.contains { $0.id != f.id && inG($0, G, cs[1 - fcol]) }
        if c != fcol && !other { return lapmoves(12 - L, flip: true) }   // Gegenseite frei: hinüber, Breite bleibt
        if c != fcol && w >= 8 { return lapmoves(6, flip: true) }       // schon groß: auf die andere Seite
        let steps = [4, 6, 8]                                           // ⅓ ½ ⅔
        let nw = c != fcol
            ? (steps.first { $0 > w } ?? 8)                             // Gegenseite: vergrößern
            : (steps.last { $0 < w } ?? 8)                              // eigene Seite: verkleinern, klein → groß
        let nL = fcol == 0 ? nw : 12 - nw
        return nL == L ? Decision() : lapmoves(nL, flip: false)
    }

    func laptopNew() -> Decision {
        guard let f = fw, let G = display(f.display)?.frame else { return Decision() }
        var L = 6
        if case let .single(v)? = ctx.state["L" + spaceKey(f.display)] { L = v }
        let cs = lapcols(L)
        let others = ctx.windows.filter { $0.id != f.id && $0.display == f.display && eligible($0) && !$0.nativeFullscreen }
        if others.isEmpty || (0..<2).contains(where: { inG(f, G, cs[$0]) }) { return Decision() }
        let occupied = { (c: Int) in others.contains { self.inG($0, G, cs[c]) } }
        return laptop(!occupied(0) ? 0 : (!occupied(1) ? 1 : 0))
    }

    /// Laptop: Viertel-Taste startet einen Zweierstapel in Spalte c (Breite wie die Spalte):
    /// Fokusfenster in Zeile r, die übrigen Fenster der Spalte in die andere Hälfte
    func laptopStack(_ c: Int, _ r: Int) -> Decision {
        guard let f = fw, let G = display(f.display)?.frame else { return Decision() }
        var L = 6
        if case let .single(v)? = ctx.state["L" + spaceKey(f.display)] { L = v }
        let cs = lapcols(L)
        func grid(_ w: Window, _ k: Int) -> Grid {
            if minw(w) > Double(cs[c].width) * G.w / 12 {
                let e = eff(w, G, cs[c])
                return Grid(2, Int(floor(G.w)), Int(floor(e.x - G.x)), k, Int(floor(e.w)), 1)
            }
            return Grid(2, 12, cs[c].start, k, cs[c].width, 1)
        }
        var cmds: [Command] = [.focus(id: f.id, display: nil, grid: grid(f, r))]
        for w in ctx.windows where w.id != f.id && w.display == f.display && eligible(w) && inG(w, G, cs[c]) {
            cmds.append(.move(id: w.id, grid: grid(w, 1 - r)))
        }
        return Decision(commands: cmds)
    }

    /// Merkung „Mittelspalte bewusst aufgelöst“ (maximize auf den Mittelstapel), je Space
    var unstackKey: String { "U" + sid }

    /// ↩: Fenster im Mittelstapel → Stapel auflösen (alle in voller Höhe, Fokusfenster vorn);
    /// Mittelfenster in voller Höhe (oder jedes andere Fenster) → ganzen Bildschirm einnehmen
    func maximize() -> Decision {
        guard let f = fw, let d = display(f.display) else { return Decision() }
        let cs = cols(lr)
        if land && isExt && f.display == ext.index && colof(f, cs) == 1 {
            let col = column(1, cs)
            if col.count > 1 && !col.allSatisfy({ fits($0, 1, 0) }) {
                var st = ctx.state; st[unstackKey] = .single(1)
                var cmds: [Command] = [.focus(id: f.id, display: nil, grid: cg(f, cs[1], 1, 0))]
                for w in col where w.id != f.id { cmds.append(.move(id: w.id, grid: cg(w, cs[1], 1, 0))) }
                return Decision(commands: cmds, state: st)
            }
        }
        let full = abs(f.frame.x - d.frame.x) < tol && abs(f.frame.w - d.frame.w) < tol && f.frame.h > 0.9 * d.frame.h
        if full { return Decision() }
        // extern, Fenster aus einer Seitenspalte oder frei liegend: erst in voller Höhe in die Mitte
        // (wie ein aufgelöstes Mittelfenster, vorn), erst der nächste Druck macht Vollbild
        if land && isExt && f.display == ext.index && colof(f, cs) != 1 {
            let others = column(1, cs, excluding: f.id)
            var cmds: [Command] = [.focus(id: f.id, display: nil, grid: cg(f, cs[1], 1, 0))]
            for w in others { cmds.append(.move(id: w.id, grid: cg(w, cs[1], 1, 0))) }
            var st: LayoutState? = nil
            if !others.isEmpty { var s2 = ctx.state; s2[unstackKey] = .single(1); st = s2 }
            return Decision(commands: cmds + vacate(cs, 1), state: st)
        }
        // Laptop-Split: wird ein Fenster aus den Spalten maximiert, auch die anderen Spaltenfenster
        if isBuiltin(d) {
            var L = 6
            if case let .single(v)? = ctx.state["L" + spaceKey(f.display)] { L = v }
            let cs = lapcols(L)
            func incolumn(_ w: Window) -> Bool { (0..<2).contains { inG(w, d.frame, cs[$0]) } }
            if incolumn(f) {
                var cmds: [Command] = [.focus(id: f.id, display: nil, grid: Grid(1, 1, 0, 0, 1, 1))]
                for w in ctx.windows where w.id != f.id && w.display == f.display && eligible(w) && incolumn(w) {
                    cmds.append(.move(id: w.id, grid: Grid(1, 1, 0, 0, 1, 1)))
                }
                return Decision(commands: cmds)
            }
        }
        return Decision(commands: [.focus(id: f.id, display: nil, grid: Grid(1, 1, 0, 0, 1, 1))] + vacate(cs, nil))
    }

    /// First/Last Fourth (Raycast): Fenster in die linke/rechte Spalte, die Spalte schmal – extern ⅙, Laptop ¼
    func fourth(_ side: Int) -> Decision {
        guard let f = fw, let d = display(f.display) else { return Decision() }
        if land && isExt && f.display == ext.index {
            let (l, r) = lr
            let nlr = side == 0 ? (2, r) : (l, 2)            // extern ⅙ (¼ ist dort der Standard)
            let c = side == 0 ? 0 : 2
            var d1 = retoggle(cols(lr), nlr)              // Spalten auf neue Breiten, Mitglieder ziehen mit
            // Lage nach Schritt 1 vorausrechnen, dann (falls nötig) unten in den Stapel einreihen
            var ws = ctx.windows
            for cmd in d1.commands {
                if let i = ws.firstIndex(where: { $0.id == cmd.id }), case let .move(_, g) = cmd {
                    ws[i].frame = g.rect(on: F)
                }
            }
            var c2 = ctx; c2.windows = ws; c2.state = d1.state ?? ctx.state
            let e2 = Engine(c2)
            if e2.colof(ws.first { $0.id == f.id }!, e2.cols(nlr)) != c {
                let d2 = e2.stackpos(c, 1)
                for cmd in d2.commands {
                    d1.commands.removeAll { $0.id == cmd.id }
                    d1.commands.append(cmd)
                }
            }
            return d1
        }
        if isBuiltin(d) {
            let key = "L" + spaceKey(f.display)
            var L = 6
            if case let .single(v)? = ctx.state[key] { L = v }
            let G = d.frame, cs = lapcols(L), nL = side == 0 ? 3 : 9, ns = lapcols(nL)
            var st = ctx.state; st[key] = .single(nL)
            var cmds: [Command] = [.focus(id: f.id, display: nil, grid: lgrid(f, G, ns[side], false))]
            let others = ctx.windows.filter { $0.id != f.id && $0.display == f.display && eligible($0) && !$0.nativeFullscreen }
            func lcol(_ w: Window) -> Int? { (0..<2).first { inG(w, G, cs[$0]) } }
            for w in others { if let i = lcol(w) { cmds.append(.move(id: w.id, grid: lgrid(w, G, ns[i], true))) } }
            // Gegenseite frei: das andere Fenster dorthin (wie bei ←/→) – was in der Zielspalte steht,
            // sonst das vorderste Fenster ohne Spalte (z. B. maximiert) → die verbleibenden ¾
            if !others.contains(where: { lcol($0) == 1 - side }) {
                let inTarget = others.filter { lcol($0) == side }
                let movers = inTarget.isEmpty ? Array(others.filter { lcol($0) == nil }.prefix(1)) : inTarget
                for w in movers {
                    cmds.removeAll { $0.id == w.id }
                    cmds.append(.move(id: w.id, grid: lgrid(w, G, ns[1 - side], !inTarget.isEmpty)))
                }
            }
            return Decision(commands: cmds, state: st)
        }
        return Decision(commands: [.focus(id: f.id, display: nil, grid: Grid(1, 4, side == 0 ? 0 : 3, 0, 1, 1))])
    }

    /// ⌃⌥1/9: aufs MacBook – freie Spalte, wenn die andere belegt ist, sonst maximiert;
    /// die verlassene Spalte auf dem externen Monitor rückt nach
    func toMacbook() -> Decision {
        guard let f = fw, let lap = ctx.displays.first(where: { isBuiltin($0) }), f.display != lap.index else { return Decision() }
        let G = lap.frame
        let key = "L" + spaceKey(lap.index)
        var L = 6
        if case let .single(v)? = ctx.state[key] { L = v }
        let cs = lapcols(L)
        let others = ctx.windows.filter { $0.id != f.id && $0.display == lap.index && eligible($0) && !$0.nativeFullscreen }
        let used = (0..<2).map { c in others.contains { inG($0, G, cs[c]) } }
        let grid: Grid
        if used[0] != used[1] {
            let c = used[0] ? 1 : 0
            grid = lgrid(f, G, cs[c], false)
        } else {
            grid = Grid(1, 1, 0, 0, 1, 1)
        }
        return Decision(commands: [.focus(id: f.id, display: lap.index, grid: grid)] + vacate(cols(lr), nil))
    }

    /// ⌃⌥2/0: auf den externen Monitor, unten in den Mittelstapel
    func toExternal() -> Decision {
        guard let f = fw, isExt, land, f.display != ext.index else { return Decision() }
        return stackpos(1, 1)
    }

    // MARK: Achtel (Hochformat-Rückfall für tl–br, aus yabai-eights)

    func eights(_ pos: String) -> Decision {
        guard let f = fw else { return Decision() }
        let landscape: [String: Grid] = [
            "tl": Grid(2, 4, 0, 0, 1, 1), "tc": Grid(2, 4, 1, 0, 2, 1), "tr": Grid(2, 4, 3, 0, 1, 1),
            "bl": Grid(2, 4, 0, 1, 1, 1), "bc": Grid(2, 4, 1, 1, 2, 1), "br": Grid(2, 4, 3, 1, 1, 1),
        ]
        let portrait: [String: Grid] = [
            "tl": Grid(4, 2, 0, 0, 1, 1), "tr": Grid(4, 2, 1, 0, 1, 1),
            "tc": Grid(4, 2, 0, 1, 2, 1), "bc": Grid(4, 2, 0, 2, 2, 1),
            "bl": Grid(4, 2, 0, 3, 1, 1), "br": Grid(4, 2, 1, 3, 1, 1),
        ]
        guard let g = (land ? landscape : portrait)[pos] else { return Decision() }
        return Decision(commands: [.focus(id: f.id, display: ext.index, grid: g)])
    }

    // MARK: Einstieg

    public static let positions = ["tl", "tc", "tr", "bl", "bc", "br"]
    public static let actions = positions + ["center", "left", "right", "q1", "q2", "q3", "q4", "maximize",
                                             "first-fourth", "last-fourth", "float-center",
                                             "to-macbook", "to-external", "restack", "new"]

    /// pos: Aktion; für "new" ist ctx.focusID das neue Fenster.
    /// Danach Laptop-Ausgleich: bleibt in einer Laptop-Spalte nur eine Stapelhälfte übrig
    /// (Fenster ging weg), bekommt sie wieder die volle Höhe – vorausberechnet aus den Befehlen.
    public func decide(_ pos: String) -> Decision {
        // Spalten entstehen neu (kein anderes Fenster steht in einer Spalte, z. B. alle maximiert):
        // mit Standardbreiten starten statt mit der zuletzt gemerkten Breite
        guard pos != "restack", let f = fw else { return decidePlain(pos) }
        var st = ctx.state
        if land && isExt, let cur = st[sid], cur != .pair(3, 3),
           !vis.contains(where: { $0.id != f.id && colof($0, cols(lr)) != nil }) {
            st[sid] = .pair(3, 3)
        }
        if let d = display(f.display), isBuiltin(d) {
            let key = "L" + spaceKey(f.display)
            if case let .single(v)? = st[key], v != 6 {
                let cs = lapcols(v)
                let taken = ctx.windows.contains { w in w.id != f.id && w.display == f.display && eligible(w)
                    && (0..<2).contains(where: { i in inG(w, d.frame, cs[i]) }) }
                if !taken { st[key] = .single(6) }
            }
        }
        guard st != ctx.state else { return decidePlain(pos) }
        var c2 = ctx; c2.state = st
        var d = Engine(c2).decidePlain(pos)
        if d.state == nil { d.state = st }
        return d
    }

    func decidePlain(_ pos: String) -> Decision {
        var d = decideCore(pos)
        if ["tc", "bc", "center", "new", "to-external"].contains(pos), !d.commands.isEmpty, ctx.state[unstackKey] != nil {
            var st = d.state ?? ctx.state
            st.removeValue(forKey: unstackKey)
            d.state = st
        }
        var predicted = ctx.windows
        for c in d.commands {
            guard let i = predicted.firstIndex(where: { $0.id == c.id }) else { continue }
            let (target, grid): (Int, Grid) = {
                switch c {
                case let .focus(_, disp, g): return (disp ?? predicted[i].display, g)
                case let .move(_, g): return (predicted[i].display, g)
                }
            }()
            guard let area = display(target)?.frame else { continue }
            predicted[i].frame = grid.rect(on: area)
            predicted[i].display = target
        }
        // Ausgleich ersetzt frühere Befehle für dasselbe Fenster; bei Tastendrücken bleibt das Fokusfenster,
        // wie die Aktion es setzt – beim Nachrücken (restack) nicht: nach dem Schließen hat oft gerade das
        // übrig gebliebene Fenster den Fokus
        for extra in lapRestack(predicted) where pos == "restack" || extra.id != ctx.focusID {
            d.commands.removeAll { $0.id == extra.id }
            d.commands.append(extra)
        }
        return d
    }

    /// Laptop-Spalten: einzelne Stapelhälften (nur oben oder nur unten, keine volle Höhe daneben) → volle Höhe
    func lapRestack(_ windows: [Window]) -> [Command] {
        var cmds: [Command] = []
        for d in ctx.displays where isBuiltin(d) {
            let G = d.frame
            var L = 6
            if case let .single(v)? = ctx.state["L" + spaceKey(d.index)] { L = v }
            let cs = lapcols(L)
            for c in 0..<2 {
                let col = windows.filter { $0.display == d.index && eligible($0) && inG($0, G, cs[c]) }
                let full = col.filter { $0.frame.h > 0.75 * G.h }
                let half = col.filter { abs($0.frame.h - G.h / 2) < G.h / 8 }
                let top = half.filter { $0.frame.midY < G.y + G.h / 2 }
                let bottom = half.filter { $0.frame.midY >= G.y + G.h / 2 }
                guard full.isEmpty, top.isEmpty != bottom.isEmpty else { continue }
                for w in top + bottom { cmds.append(.move(id: w.id, grid: lgrid(w, G, cs[c], false))) }
            }
        }
        return cmds
    }

    /// Laptop-Spalten je eingebautem Bildschirm: [IDs links, IDs rechts] (für „Spalte durch Schließen leer“)
    public func laptopColumns() -> [Int: [[Int]]] {
        var out: [Int: [[Int]]] = [:]
        for d in ctx.displays where isBuiltin(d) {
            var L = 6
            if case let .single(v)? = ctx.state["L" + spaceKey(d.index)] { L = v }
            let cs = lapcols(L)
            out[d.index] = (0..<2).map { c in
                ctx.windows.filter { $0.display == d.index && eligible($0) && inG($0, d.frame, cs[c]) }.map(\.id)
            }
        }
        return out
    }

    /// Laptop wie ein Tiling-Fenstermanager: ist Spalte `emptied` durch Schließen leer geworden, nehmen die
    /// Fenster der anderen Spalte die volle Breite ein (ein Stapel bleibt übereinander)
    public func laptopFill(display index: Int, emptied: Int) -> [Command] {
        guard let d = display(index) else { return [] }
        let G = d.frame
        var L = 6
        if case let .single(v)? = ctx.state["L" + spaceKey(index)] { L = v }
        let cs = lapcols(L)
        return ctx.windows.filter { $0.display == index && eligible($0) && inG($0, G, cs[1 - emptied]) }.map { w in
            let n = max(Int((G.h / w.frame.h).rounded()), 1)
            let k = max(min(Int(floor((w.frame.midY - G.y) / G.h * Double(n))), n - 1), 0)
            return .move(id: w.id, grid: Grid(n, 1, 0, k, 1, 1))
        }
    }

    func decideCore(_ pos: String) -> Decision {
        if pos == "restack" {
            guard land && isExt else { return Decision() }   // Laptop-Spalten: über lapRestack in decide()
            let cs = cols(lr)
            var cmds: [Command] = []
            for c in 0..<3 {
                let col = column(c, cs)
                if c == 1 && ctx.state[unstackKey] != nil && col.allSatisfy({ fits($0, 1, 0) }) { continue }
                if !col.isEmpty && !stacked(col) { cmds += regrid(cs, c, col) }
            }
            return Decision(commands: cmds)
        }
        guard let f = fw else { return Decision() }

        switch pos {
        case "new":
            // neues Fenster auf dem Laptop: in eine freie Spalte (links bevorzugt), das andere Fenster
            // wird auf die Gegenseite verteilt; allein auf dem Bildschirm oder schon in einer Spalte: lassen
            if let d = display(f.display), isBuiltin(d), eligible(f) { return laptopNew() }
            // neues Standardfenster auf dem externen Bildschirm (quer): unten in den Mittelstapel
            guard isExt && land && f.display == ext.index && eligible(f) else { return Decision() }
            // liegt es schon in einer Spalte (App öffnet an alter Stelle), dort lassen –
            // restack verteilt die Spalte, falls es ein anderes Fenster überdeckt
            if colof(f, cols(lr)) != nil { return Decision() }
            return stackpos(1, 1)

        case "center":
            if land && isExt && vis.contains(where: { $0.id != f.id && colof($0, cols(lr)) != nil }) {
                return stackpos(1, 1)
            }
            let (of, oG) = land ? (f.frame, F) : (swap(f.frame), swap(F))
            if ctx.placing && f.display == ext.index && fit(of, oG, "c") != nil { return Decision() }
            let n = nextw(f.display == ext.index ? fit(of, oG, "c") : nil)
            let s = start(n, "c")
            let g = land ? Grid(1, 12, s, 0, n, 1) : Grid(12, 1, 0, s, 1, n)
            return Decision(commands: [.focus(id: f.id, display: ext.index, grid: g)] + vacate(cols(lr), nil))

        case "left", "right":
            let c = pos == "left" ? 0 : 2
            let cs = cols(lr)
            if land && f.display == ext.index && isExt && vis.contains(where: { $0.id != f.id && colof($0, cs) != nil }) {
                // schon in einer Seitenspalte: Richtung entscheidet, Position im Stapel bleibt
                //   eigene Seite: verkleinern (⅓ → ¼), klein → groß
                //   Gegenseite:   vergrößern (bis ⅓), schon groß → unten in die andere Seitenspalte
                if let fc = colof(f, cs), fc != 1 {
                    if ctx.placing && fc == c { return Decision() }
                    let (l, r) = lr
                    let v = fc == 0 ? l : r
                    let nv: Int
                    if fc == c { nv = v >= 4 ? 3 : 4 }
                    else if v < 4 { nv = v + 1 }
                    else { return stackpos(c, 1) }
                    return retoggle(cs, fc == 0 ? (nv, r) : (l, nv))
                }
                return stackpos(c, 1)   // sonst unten einreihen
            }
            if let d = display(f.display), isBuiltin(d) { return laptop(pos == "left" ? 0 : 1) }
            guard let G = display(f.display)?.frame else { return Decision() }
            let a: Character = pos == "left" ? "l" : "r"
            if ctx.placing && fit(f.frame, G, a) != nil { return Decision() }
            let n = nextw(fit(f.frame, G, a))
            return Decision(commands: [.focus(id: f.id, display: nil, grid: Grid(1, 12, start(n, a), 0, n, 1))]
                            + vacate(cols(lr), nil))

        case "float-center":
            // auf dem aktuellen Bildschirm zentrieren, Größe behalten (höchstens Bildschirmgröße);
            // das Fenster schwebt danach frei, die verlassene Spalte rückt nach
            guard let d = display(f.display) else { return Decision() }
            let G = d.frame, w = min(f.frame.w, G.w), h = min(f.frame.h, G.h)
            let x = (G.w - w) / 2, y = (G.h - h) / 2
            return Decision(commands: [.focus(id: f.id, display: nil,
                                              grid: Grid(Int(G.h), Int(G.w), Int(x), Int(y), Int(w), Int(h)))]
                            + vacate(cols(lr), nil))

        case "maximize":
            return maximize()

        case "to-macbook":
            return toMacbook()

        case "to-external":
            return toExternal()

        case "first-fourth", "last-fourth":
            return fourth(pos == "first-fourth" ? 0 : 1)

        case "q1", "q2", "q3", "q4":
            let q = ["q1": (0, 0), "q2": (1, 0), "q3": (0, 1), "q4": (1, 1)][pos]!
            if let d = display(f.display), isBuiltin(d) { return laptopStack(q.0, q.1) }
            return Decision(commands: [.focus(id: f.id, display: nil, grid: Grid(2, 2, q.0, q.1, 1, 1))]
                            + vacate(cols(lr), nil))


        default:
            guard let idx = Engine.positions.firstIndex(of: pos) else { return Decision() }
            if !land { return eights(pos) }
            return stackpos(idx % 3, idx / 3)
        }
    }
}
