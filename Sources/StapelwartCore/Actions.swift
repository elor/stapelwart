import Foundation

extension Planner {
    public static let positions = ["tl", "tc", "tr", "bl", "bc", "br"]
    public static let actions = positions + ["center", "left", "right", "q1", "q2", "q3", "q4", "maximize",
                                             "first-fourth", "last-fourth", "float-center",
                                             "to-macbook", "to-external", "wide-left", "wide-right", "fullscreen",
                                             "move-up", "move-down", "focus-left", "focus-right", "focus-up", "focus-down",
                                             "swap", "restack", "new"]

    /// Aktion auf das Fokusfenster (für "new": das neue Fenster). "restack" setzt alle Spalten neu.
    /// "fullscreen" (natives Vollbild, grüner Knopf) erledigt der Dienst selbst – hier ändert sie nichts.
    public mutating func decide(_ action: String) -> Outcome {
        let before = model
        let snap = self
        let visBefore: (Int, Int) -> Bool = { id, d in snap.seen(id, d) }
        if action == "restack" {
            return Outcome(moves: relayout(from: before, visBefore, visBefore, force: true), model: model)
        }
        guard let f = fw else { return Outcome(model: model) }
        perform(action, f)
        let acted = self
        closeFreeHalves { acted.after($0, $1) }
        if action != "swap" { resetChangedHeights(from: before) }   // Tauschen nimmt die Höhen mit
        keepColumnsWide(from: before)
        let after = self
        let visAfter: (Int, Int) -> Bool = { id, d in after.after(id, d) }
        laptopFill(before, visBefore, visAfter)
        var moves = relayout(from: before, visBefore, visAfter) + free
        // Fokusfenster zuerst, jedes Fenster nur einmal (spätere Angabe gewinnt)
        var seenIDs = Set<Int>()
        moves = moves.reversed().filter { seenIDs.insert($0.id).inserted }.reversed()
        moves.sort { ($0.id == f.id ? 0 : 1) < ($1.id == f.id ? 0 : 1) }
        return Outcome(moves: moves, model: model, notes: notes)
    }

    mutating func perform(_ action: String, _ f: Window) {
        // jede andere Taste auf einem breiten Fenster behandelt es wie ein freies (←/→ ändern seine Breite)
        if !action.hasPrefix("wide-"), action != "left", action != "right", action != "swap", model.locate(f.id).map({ model.layouts[$0.key]?.wideOf(f.id) != nil }) == true {
            model.remove(f.id)
        }
        if action.hasPrefix("place ") {
            if let t = PlaceTarget.parse(action.split(separator: " ").dropFirst().map(String.init)) { place(f, t) }
            return
        }
        switch action {
        case "wide-left", "wide-right": wideCols(f, action == "wide-left" ? 0 : 1)
        case "move-up", "move-down": stackShift(f, action == "move-up" ? -1 : 1)
        case "swap": swapWithPartner(f)
        case "new": placeNew(f)
        case "center":
            if land { stackpos(f, 1, top: false) } else { freeBand(f, ext, "c", vertical: true) }
        case "left", "right": side(f, action == "left" ? 0 : 2)
        case "maximize": maximize(f)
        case "float-center":
            guard let D = display(f.display) else { return }
            let G = D.frame, w = min(f.frame.w, G.w), h = min(f.frame.h, G.h)
            setFree(f, D, Rect(x: (G.x + (G.w - w) / 2).rounded(), y: (G.y + (G.h - h) / 2).rounded(), w: w, h: h))
        case "to-macbook": toMacbook(f)
        case "to-external": toExternal(f)
        case "first-fourth", "last-fourth": fourth(f, action == "first-fourth" ? 0 : 1)
        case "q1", "q2", "q3", "q4":
            let q = ["q1": (0, 0), "q2": (1, 0), "q3": (0, 1), "q4": (1, 1)][action]!
            guard let D = display(f.display) else { return }
            if isBuiltin(D) { laptopStack(f, q.0, q.1); return }
            let G = D.frame
            setFree(f, D, Rect(x: G.x + Double(q.0) * (G.w / 2).rounded(), y: G.y + Double(q.1) * (G.h / 2).rounded(),
                               w: (G.w / 2).rounded(), h: (G.h / 2).rounded()))
        default:
            guard let idx = Planner.positions.firstIndex(of: action) else { return }
            if land { stackpos(f, idx % 3, top: idx / 3 == 0, half: idx % 3 != 1) } else { eights(f, action) }
        }
    }

    // MARK: Im Stapel verschieben, Fokus

    /// ⌃⌥Tab: Fokusfenster und zuvor fokussiertes Fenster tauschen ihre Plätze; das Layout (Spalten, Breiten,
    /// Höhen) bleibt. Ein freies Fenster tauscht seinen Rahmen. Natives Vollbild oder kein Partner: nichts
    mutating func swapWithPartner(_ f: Window) {
        guard let pid = partner, pid != f.id, let p = win(pid), !f.nativeFullscreen, !p.nativeFullscreen,
              let Df = display(f.display), let Dp = display(p.display) else { return }
        let fIn = model.contains(f.id), pIn = model.contains(p.id)
        guard fIn || pIn || f.frame != p.frame else { return }
        model.swap(f.id, p.id)
        override[f.id] = Dp.index
        override[p.id] = Df.index
        if !pIn { free.append(Move(f.id, Dp.index, p.frame)) }
        if !fIn { free.append(Move(p.id, Df.index, f.frame)) }
    }

    /// ⌃⌥↑/↓: Platz mit dem Nachbarn darüber/darunter tauschen (eine freie Hälfte zählt als Platz);
    /// geteilte Fläche, breite oder freie Fenster: nichts
    mutating func stackShift(_ f: Window, _ dir: Int) {
        guard let loc = model.locate(f.id), loc.slot >= 0, var L = model.layouts[loc.key], let D = displayOf(key: loc.key),
              seen(f.id, D.index) else { return }
        let c = loc.col
        if L.columns[c][loc.slot].filter({ seen($0, D.index) }).count > 1 { return }
        let shown = L.columns[c].indices.filter { i in L.columns[c][i].isEmpty || L.columns[c][i].contains { seen($0, D.index) } }
        guard let p = shown.firstIndex(of: loc.slot), shown.indices.contains(p + dir) else { return }
        L.columns[c].swapAt(shown[p], shown[p + dir])
        model.layouts[loc.key] = L
    }

    /// ⌃⌥⇧←→↑↓: nächstes sichtbares Fenster in dieser Richtung (auch auf dem anderen Bildschirm); nebeneinander
    /// liegende mit überlappender Höhe (bzw. Breite) zuerst; verdeckte Fenster einer geteilten Fläche zählen nicht.
    /// Native Vollbild-Fenster zählen mit: liegt auf dem anderen Bildschirm eines in dieser Richtung (⌃⌘↓ auf den
    /// Laptop unter dem externen Monitor), ist es das Fokus-Ziel – wie ein dort maximes Fenster.
    /// Ändert nichts – den Fokus setzt der Dienst.
    public func focusTarget(_ dir: String) -> Int? {
        guard let f = fw else { return nil }
        let a = f.frame
        var front: [Rect] = [a]   // schon gesehene (weiter vorn liegende) Rahmen
        var best: (score: Double, id: Int)?
        for w in scene.windows where w.id != f.id && w.visible && w.standard {
            let b = w.frame
            if front.contains(where: { Planner.close($0, b, Tol.samePlace) }) { continue }
            front.append(b)
            let dx = b.midX - a.midX, dy = b.midY - a.midY
            let along: Double, across: Double, overlap: Bool
            switch dir {
            case "left": (along, across, overlap) = (-dx, dy, b.y < a.y + a.h && b.y + b.h > a.y)
            case "right": (along, across, overlap) = (dx, dy, b.y < a.y + a.h && b.y + b.h > a.y)
            case "up": (along, across, overlap) = (-dy, dx, b.x < a.x + a.w && b.x + b.w > a.x)
            default: (along, across, overlap) = (dy, dx, b.x < a.x + a.w && b.x + b.w > a.x)
            }
            guard along > Tol.inDirection else { continue }
            let score = along + 2 * abs(across) - (overlap ? 1_000_000 : 0)
            if best == nil || score < best!.score { best = (score, w.id) }
        }
        return best?.id
    }

    // MARK: Bausteine

    /// Fenster frei setzen (aus dem Modell nehmen)
    mutating func setFree(_ f: Window, _ D: Display, _ r: Rect) {
        model.remove(f.id)
        free.append(Move(f.id, D.index, r))
    }

    /// alle IDs der Spalte als ein Platz, id vorn (hintereinander, volle Höhe)
    func joinFront(_ id: Int, _ slots: [Slot]) -> [Slot] { [[id] + slots.flatMap { $0 }] }

    /// Fenster ohne Spalte auf Bildschirm d, von vorn nach hinten (für das Verteilen auf die freie Seite)
    func freeWindows(_ d: Int, except: Int) -> [Window] {
        scene.windows.filter { $0.id != except && $0.display == d && eligible($0) && $0.resizable && !$0.nativeFullscreen
            && !model.contains($0.id) }
    }

    func othersVisible(_ L: ScreenLayout, _ d: Int, except: Int) -> Bool {
        L.ids.contains { $0 != except && seen($0, d) }
    }

    // MARK: Externer Monitor: Spaltenstapel

    /// Spalte c als Stapel: oben auflegen oder unten einreihen; alle teilen die Höhe.
    /// Liegt das Fenster schon an diesem Ende der gestapelten Spalte: Breite umschalten.
    /// fresh: ohne andere Spaltenfenster mit Standardbreiten beginnen.
    /// half: Fenster in einer sonst leeren Spalte nimmt nur seine Hälfte ein, die andere bleibt frei
    /// (Seitentasten tl/tr/bl/br); ein freier Platz am Einfügeende wird gefüllt statt ein neuer angelegt.
    /// Steht das Fenster allein in der Spalte (keine sichtbaren Fenster darin), nimmt es ohne `half` die
    /// volle Höhe – eine dort übrig gebliebene freie Hälfte zählt nicht mit
    mutating func stackpos(_ f: Window, _ c: Int, top: Bool, fresh: Bool = true, half: Bool = false) {
        let key = key3, E = ext
        var L = model.layouts[key] ?? .three()
        if let loc = L.locate(f.id), loc.col == c, seen(f.id, E.index) {
            if placing { return }   // liegt schon in seiner Spalte
            let vs = visibleSlots(L, c, E.index, seen)
            let i = vs.firstIndex { $0.contains(f.id) }
            if vs.allSatisfy({ $0.count <= 1 }) && i == (top ? 0 : vs.count - 1) {
                L.bounds = toggled(L.bounds, c)
                model.layouts[key] = L
                return
            }
        }
        if fresh && !othersVisible(L, E.index, except: f.id) { L.bounds = ScreenLayout.threeDefault }
        model.layouts[key] = L
        model.remove(f.id)
        L = model.layouts[key]!
        L.columns[c] = L.columns[c].flatMap { $0.count > 1 ? $0.map { [$0] } : [$0] }   // aufgelöste Mitte neu stapeln
        let alone = !occupied(L, c, E.index, seen)
        if alone {
            let ghosts = L.columns[c].filter { !$0.isEmpty }   // ausgeblendete Fenster behalten ihren Eintrag
            if half {
                L.columns[c] = (top ? [[f.id], []] : [[], [f.id]]) + ghosts
            } else {
                L.columns[c] = [[f.id]] + ghosts   // visuell leere Spalte: volle Höhe, alte freie Hälfte entfällt
            }
        } else if top {
            if L.columns[c].first?.isEmpty == true { L.columns[c][0] = [f.id] } else { L.columns[c].insert([f.id], at: 0) }
        } else {
            if L.columns[c].last?.isEmpty == true { L.columns[c][L.columns[c].count - 1] = [f.id] } else { L.columns[c].append([f.id]) }
        }
        model.layouts[key] = L
        if f.display != E.index { override[f.id] = E.index }
    }

    /// ⌃⌥⇧A/S: über die beiden linken (side 0) bzw. rechten Spalten (side 1), volle Höhe; die Fenster dieser
    /// Spalten bleiben dahinter. Erneuter Druck: die verbleibende Spalte ¼ ↔ ⅓.
    mutating func wideCols(_ f: Window, _ side: Int) {
        guard land else { return }
        let key = key3, E = ext, col = side == 0 ? 0 : 1
        var L = model.layouts[key] ?? .three()
        if let w = L.wideOf(f.id), w.col == col, seen(f.id, E.index) {
            if placing { return }
            L.bounds = toggled(L.bounds, side == 0 ? 2 : 0)
            model.layouts[key] = L
            return
        }
        if !othersVisible(L, E.index, except: f.id) { L.bounds = ScreenLayout.threeDefault }
        model.layouts[key] = L
        model.remove(f.id)
        L = model.layouts[key]!
        L.wide = (L.wide ?? []) + [ScreenLayout.Wide(id: f.id, col: col, cols: 2)]
        model.layouts[key] = L
        if f.display != E.index { override[f.id] = E.index }
    }

    /// erneuter Druck: außen ¼ ↔ ⅓ (sonst → ¼); Mitte ½ → ⅓ → ⅔ → ½, Seiten symmetrisch ¼ / ⅓ / ⅙
    func toggled(_ b: [Double], _ c: Int) -> [Double] {
        var b = b
        switch c {
        case 0: b[0] = near(b[0], 0.25) ? 1.0 / 3 : 0.25
        case 2: b[1] = 1 - (near(1 - b[1], 0.25) ? 1.0 / 3 : 0.25)
        default:
            let m = b[1] - b[0]
            let s = near(m, 0.5) ? 1.0 / 3 : near(m, 1.0 / 3) ? 1.0 / 6 : 0.25
            b = [s, 1 - s]
        }
        return b
    }

    /// ←/→
    mutating func side(_ f: Window, _ c: Int) {
        if land && isExt && f.display == ext.index {
            let L = model.layouts[key3] ?? .three()
            // breites Fenster: Breite gegen die verbleibende Spalte; zu ihr hin breiter (sie ⅓ → ¼ → ⅙), weg schmaler
            if let w = L.wideOf(f.id), seen(f.id, ext.index) {
                let restRight = w.col == 0, toward = (c == 2) == restRight
                var b = L.bounds
                let v = restRight ? 1 - b[1] : b[0], steps = [1.0 / 6, 0.25, 1.0 / 3]
                let nv = toward ? (steps.last { $0 < v - eps } ?? steps[0]) : (steps.first { $0 > v + eps } ?? steps[2])
                if restRight { b[1] = 1 - nv } else { b[0] = nv }
                model.layouts[key3]!.bounds = b
                return
            }
            if L.wideOf(f.id) != nil { model.remove(f.id) }   // breit, aber nicht sichtbar: wie ein freies Fenster
            // schon in einer Seitenspalte: Richtung entscheidet, Position im Stapel bleibt
            //   eigene Seite: verkleinern (⅓ → ¼), klein → groß
            //   Gegenseite:   vergrößern (bis ⅓), schon groß → unten in die andere Seitenspalte
            if let fc = L.locate(f.id)?.col, fc != 1 {
                if placing && fc == c { return }
                var b = L.bounds
                let v = fc == 0 ? b[0] : 1 - b[1]
                let nv: Double
                if fc == c, L.columns[fc].contains(where: \.isEmpty) {
                    // Fenster hält nur eine Hälfte frei: erst die ganze Spalte einnehmen
                    model.layouts[key3]!.columns[fc] = L.columns[fc].filter { !$0.isEmpty }
                    return
                }
                if fc == c { nv = v > 0.25 + eps ? 0.25 : 1.0 / 3 }
                else if v < 1.0 / 3 - eps { nv = [0.25, 1.0 / 3].first { $0 > v + eps }! }
                else { stackpos(f, c, top: false); return }
                if fc == 0 { b[0] = nv } else { b[1] = 1 - nv }
                model.layouts[key3]!.bounds = b
                return
            }
            stackpos(f, c, top: false)
            return
        }
        if let D = display(f.display), isBuiltin(D) { laptop(f, D, c == 0 ? 0 : 1); return }
        guard let D = display(f.display) else { return }
        freeBand(f, D, c == 0 ? "l" : "r", vertical: false)
    }

    // MARK: freie Bänder (ohne Spaltenlayout, Hochformat)

    /// volle Höhe (bzw. Breite bei vertical), an Anker l/r/c: Breite ½ → ⅓ → ⅔ → ½
    mutating func freeBand(_ f: Window, _ D: Display, _ a: Character, vertical: Bool) {
        func swap(_ r: Rect) -> Rect { Rect(x: r.y, y: r.x, w: r.h, h: r.w) }
        let G = vertical ? swap(D.frame) : D.frame, fr = vertical ? swap(f.frame) : f.frame
        let tol = Tol.inColumn
        var cur: Double?
        if f.display == D.index && fr.h >= 0.75 * G.h {
            for n in [0.5, 1.0 / 3, 2.0 / 3] where abs(fr.w - n * G.w) < tol {
                let ok = a == "l" ? abs(fr.x - G.x) < tol : a == "r" ? abs(fr.x + fr.w - G.x - G.w) < tol
                    : abs(fr.midX - G.x - G.w / 2) < tol
                if ok { cur = n; break }
            }
        }
        if placing && cur != nil { return }
        let n = cur.map { near($0, 0.5) ? 1.0 / 3 : near($0, 1.0 / 3) ? 2.0 / 3 : 0.5 } ?? 0.5
        let w = (n * G.w).rounded()
        let x = a == "l" ? G.x : a == "r" ? G.x + G.w - w : (G.x + (G.w - w) / 2).rounded()
        let r = Rect(x: x, y: G.y, w: w, h: G.h)
        setFree(f, D, vertical ? swap(r) : r)
    }

    /// Hochformat-Rückfall für tl–br: Achtel
    mutating func eights(_ f: Window, _ pos: String) {
        let E = ext, G = E.frame
        let wide: [String: (Double, Double, Double, Double)] = [
            "tl": (0, 0, 1, 1), "tc": (1, 0, 2, 1), "tr": (3, 0, 1, 1), "bl": (0, 1, 1, 1), "bc": (1, 1, 2, 1), "br": (3, 1, 1, 1)]
        let port: [String: (Double, Double, Double, Double)] = [
            "tl": (0, 0, 1, 1), "tr": (1, 0, 1, 1), "tc": (0, 1, 2, 1), "bc": (0, 2, 2, 1), "bl": (0, 3, 1, 1), "br": (1, 3, 1, 1)]
        let (cols, rows): (Double, Double) = G.w >= G.h ? (4, 2) : (2, 4)
        guard let g = (G.w >= G.h ? wide : port)[pos] else { return }
        let cw = G.w / cols, rh = G.h / rows
        setFree(f, E, Rect(x: (G.x + g.0 * cw).rounded(), y: (G.y + g.1 * rh).rounded(), w: (g.2 * cw).rounded(), h: (g.3 * rh).rounded()))
    }

    // MARK: ↩, Viertel, Bildschirmwechsel

    /// ↩: Fenster im Mittelstapel → Stapel auflösen (alle in voller Höhe, Fokusfenster vorn);
    /// Seiten- oder freies Fenster extern → erst in voller Höhe in die Mitte; sonst ganzer Bildschirm
    mutating func maximize(_ f: Window) {
        guard let D = display(f.display) else { return }
        let onExt = land && isExt && f.display == ext.index
        let loc = model.layouts[key3]?.locate(f.id)
        if onExt, var L = model.layouts[key3], loc?.col == 1, visibleSlots(L, 1, D.index, seen).count > 1 {
            L.columns[1] = joinFront(f.id, L.columns[1].map { $0.filter { $0 != f.id } })
            model.layouts[key3] = L
            return
        }
        let G = D.frame
        if abs(f.frame.x - G.x) < Tol.coversScreen && abs(f.frame.w - G.w) < Tol.coversScreen && f.frame.h > 0.9 * G.h {
            restorePlace(f)   // erneutes ↩ auf dem Vollbild: zurück an den alten Platz
            return
        }
        if onExt && loc?.col != 1 {
            model.remove(f.id)
            var L = model.layouts[key3] ?? .three()
            L.columns[1] = joinFront(f.id, L.columns[1])
            model.layouts[key3] = L
            return
        }
        let place = model.place(of: f.id) ?? model.places?[String(f.id)]
        setFree(f, D, G)
        model.setPlace(f.id, place)
    }

    /// ↩ auf einem per ↩ maximierten Fenster: zurück in Spalte und Platz, wo es vorher stand – nur auf demselben
    /// Bildschirm (einen per ⌃⌥1/2 gemerkten Platz auf dem anderen Bildschirm stellt nur der Rückweg per Taste her)
    mutating func restorePlace(_ f: Window) {
        guard let p = model.places?[String(f.id)], displayOf(key: p.key)?.index == f.display else { return }
        restore(f, p)
    }

    /// Fenster an einen gemerkten Platz zurücksetzen (false = Layout nicht sichtbar)
    @discardableResult
    mutating func restore(_ f: Window, _ p: LayoutModel.Place) -> Bool {
        guard model.layouts[p.key] != nil, let D = displayOf(key: p.key) else { return false }
        model.remove(f.id)
        var L = model.layouts[p.key]!
        let col = min(p.col, L.columns.count - 1)
        if p.shared, p.slot < L.columns[col].count, !L.columns[col][p.slot].isEmpty {
            L.columns[col][p.slot].insert(f.id, at: 0)
        } else {
            L.columns[col].insert([f.id], at: min(p.slot, L.columns[col].count))
        }
        model.layouts[p.key] = L
        if f.display != D.index { override[f.id] = D.index }
        return true
    }

    /// ⌃⌥2/0: auf den externen Monitor – an den gemerkten Platz, sonst unten in den Mittelstapel; der Platz auf
    /// dem MacBook wird für den Rückweg gemerkt
    mutating func toExternal(_ f: Window) {
        guard isExt && land && f.display != ext.index else { return }
        let here = model.place(of: f.id)
        if let p = model.places?[String(f.id)], p.key == key3, restore(f, p) {
        } else {
            stackpos(f, 1, top: false)
        }
        model.setPlace(f.id, here)
    }

    /// First/Last Fourth: in die linke/rechte Spalte, die Spalte schmal – extern ⅙, Laptop ¼.
    /// Steht das Fenster schon dort: nächstgrößerer Split (extern ⅙ → ¼ → ⅓ → ⅙, MacBook ¼ → ⅓ → ½ → ⅔ → ¼)
    mutating func fourth(_ f: Window, _ s: Int) {
        guard let D = display(f.display) else { return }
        func next(_ v: Double, _ steps: [Double]) -> Double { steps.first { $0 > v + eps } ?? steps[0] }
        if land && isExt && f.display == ext.index {
            var L = model.layouts[key3] ?? .three()
            let c = s == 0 ? 0 : 2
            if L.locate(f.id)?.col == c, seen(f.id, ext.index) {
                let v = next(s == 0 ? L.bounds[0] : 1 - L.bounds[1], [1.0 / 6, 0.25, 1.0 / 3])
                if s == 0 { L.bounds[0] = v } else { L.bounds[1] = 1 - v }
                model.layouts[key3] = L
                return
            }
            if s == 0 { L.bounds[0] = 1.0 / 6 } else { L.bounds[1] = 5.0 / 6 }
            model.layouts[key3] = L
            stackpos(f, c, top: false, fresh: false)
            return
        }
        if isBuiltin(D) {
            let key = key2(D.index)
            if var L = model.layouts[key], L.locate(f.id)?.col == s {
                let v = next(s == 0 ? L.bounds[0] : 1 - L.bounds[0], [0.25, 1.0 / 3, 0.5, 2.0 / 3])
                L.bounds = [s == 0 ? v : 1 - v]
                model.layouts[key] = L
                return
            }
            model.remove(f.id)
            var L = model.layouts[key] ?? .two()
            L.bounds = [s == 0 ? 0.25 : 0.75]
            distribute(&L, D, s, f.id)
            L.columns[s] = joinFront(f.id, L.columns[s])
            model.layouts[key] = L
            return
        }
        let G = D.frame, w = (G.w / 4).rounded()
        setFree(f, D, Rect(x: s == 0 ? G.x : G.x + G.w - w, y: G.y, w: w, h: G.h))
    }

    /// ⌃⌥1/9: aufs MacBook – an den gemerkten Platz, sonst freie Spalte, wenn die andere belegt ist, sonst maximiert;
    /// der Platz auf dem externen Monitor wird für den Rückweg gemerkt
    mutating func toMacbook(_ f: Window) {
        guard let lap = laptopDisplay, f.display != lap.index else { return }
        let here = model.place(of: f.id)
        defer { model.setPlace(f.id, here) }
        let key = key2(lap.index)
        if let p = model.places?[String(f.id)], p.key == key, restore(f, p) { return }
        var L = model.layouts[key] ?? .two()
        let used = (0..<2).map { occupied(L, $0, lap.index, seen) }
        if used[0] != used[1] {
            model.remove(f.id)
            L = model.layouts[key] ?? L
            let c = used[0] ? 1 : 0
            L.columns[c] = joinFront(f.id, L.columns[c])
            model.layouts[key] = L
            override[f.id] = lap.index
        } else {
            setFree(f, lap, lap.frame)
        }
    }

    // MARK: Laptop (zwei Spalten)

    /// Gegenseite 1-c frei: was schon in Spalte c steht dorthin, sonst das vorderste Fenster ohne Spalte
    mutating func distribute(_ L: inout ScreenLayout, _ D: Display, _ c: Int, _ fid: Int) {
        guard !occupied(L, 1 - c, D.index, seen) else { return }
        if occupied(L, c, D.index, seen) {
            L.columns[1 - c] = L.columns[c]
            L.columns[c] = []
        } else if let w = freeWindows(D.index, except: fid).first {
            L.columns[1 - c] = [[w.id]]
        }
    }

    /// in Spalte c einreihen: eine Fläche → vorn dazu, ein Stapel → in die Hälfte, in der das Fenster liegt
    func join(_ f: Window, _ slots: [Slot], _ D: Display) -> [Slot] {
        let vs = slots.filter { $0.isEmpty || $0.contains { seen($0, D.index) } }
        guard vs.count > 1 else { return joinFront(f.id, slots) }
        let k = max(min(Int((f.frame.midY - D.frame.y) / D.frame.h * Double(vs.count)), vs.count - 1), 0)
        guard let i = slots.firstIndex(of: vs[k]) else { return joinFront(f.id, slots) }
        var s = slots
        s[i].insert(f.id, at: 0)
        return s
    }

    mutating func laptop(_ f: Window, _ D: Display, _ c: Int) {
        let key = key2(D.index)
        var L = model.layouts[key] ?? .two()
        guard let fcol = L.locate(f.id)?.col else {
            // erstes Anheften (Taste oder neues Fenster), das andere Fenster auf die freie Seite verteilen
            model.remove(f.id)
            L = model.layouts[key] ?? L
            if !othersVisible(L, D.index, except: f.id) { L.bounds = ScreenLayout.twoDefault }
            distribute(&L, D, c, f.id)
            L.columns[c] = joinFront(f.id, L.columns[c])
            model.layouts[key] = L
            return
        }
        if placing {
            guard fcol != c else { return }
            L.remove(f.id)
            L.columns[c] = joinFront(f.id, L.columns[c])
            model.layouts[key] = L
            return
        }
        if c == fcol, L.columns[fcol].contains(where: \.isEmpty) {   // freie Hälfte: erst die ganze Spalte
            L.columns[fcol] = L.columns[fcol].filter { !$0.isEmpty }
            model.layouts[key] = L
            return
        }
        let b = L.bounds[0], w = fcol == 0 ? b : 1 - b
        let other = occupied(L, 1 - fcol, D.index, seen)
        if c != fcol && !other {                       // Gegenseite frei: hinüber, Breite bleibt
            L.remove(f.id)
            L.columns[1 - fcol] = joinFront(f.id, L.columns[1 - fcol])
            L.bounds = [1 - b]
        } else if c != fcol && w >= 2.0 / 3 - eps {    // schon groß: auf die andere Seite, ½|½
            L.remove(f.id)
            L.columns[1 - fcol] = join(f, L.columns[1 - fcol], D)
            L.bounds = [0.5]
        } else {
            let steps = [1.0 / 3, 0.5, 2.0 / 3]          // ⅓ ½ ⅔
            let nw = c != fcol
                ? (steps.first { $0 > w + eps } ?? 2.0 / 3)   // Gegenseite: vergrößern
                : (steps.last { $0 < w - eps } ?? 2.0 / 3)    // eigene Seite: verkleinern, klein → groß
            let nb = fcol == 0 ? nw : 1 - nw
            if near(nb, b) { return }
            L.bounds = [nb]
        }
        model.layouts[key] = L
    }

    /// Laptop: Viertel-Taste startet einen Zweierstapel in Spalte c: Fokusfenster in Zeile r,
    /// die übrigen Fenster der Spalte in die andere Hälfte (leer bleibt sie frei)
    mutating func laptopStack(_ f: Window, _ c: Int, _ r: Int) {
        let key = key2(f.display)
        model.remove(f.id)
        var L = model.layouts[key] ?? .two()
        let others = L.columns[c].flatMap { $0 }
        L.columns[c] = r == 0 ? [[f.id], others] : [others, [f.id]]
        model.layouts[key] = L
    }

    // MARK: neue Fenster

    mutating func placeNew(_ f: Window) {
        // nicht größenveränderbare Fenster (Kopieren, Fortschritt) bleiben frei – nur per Taste
        guard eligible(f), f.resizable, !model.contains(f.id), let D = display(f.display) else { return }
        if isBuiltin(D) {
            // Laptop: in eine freie Spalte (links bevorzugt), das andere Fenster auf die Gegenseite;
            // allein auf dem Bildschirm: lassen
            guard scene.windows.contains(where: { $0.id != f.id && $0.display == D.index && eligible($0) && !$0.nativeFullscreen })
            else { return }
            if adoptInPlace(f, key2(D.index), D) { return }
            let L = model.layouts[key2(D.index)] ?? .two()
            let c = !occupied(L, 0, D.index, seen) ? 0 : !occupied(L, 1, D.index, seen) ? 1 : 0
            laptop(f, D, c)
            return
        }
        // extern (quer): unten in den Mittelstapel, außer es erscheint schon an einem Spaltenplatz
        guard isExt && land && f.display == ext.index else { return }
        if adoptInPlace(f, key3, D) { return }
        stackpos(f, 1, top: false)
    }

    /// neues Fenster erscheint genau in einer Spalte (App öffnet an alter Stelle): dort aufnehmen,
    /// Platz nach seiner Höhe in der Spalte
    mutating func adoptInPlace(_ f: Window, _ key: String, _ D: Display) -> Bool {
        guard var L = model.layouts[key] else { return false }
        let F = D.frame
        for c in L.columns.indices {
            guard matchesColumn(f.frame, L, D, c, minWidth: minw(f.id)) else { continue }
            let vs = visibleSlots(L, c, D.index, seen)
            if vs.isEmpty {
                // Spalte visuell leer (ausgeblendete Fenster behalten ihren Eintrag): das neue Fenster
                // nimmt die volle Höhe, eine alte freie Hälfte entfällt
                L.columns[c] = [[f.id]] + L.columns[c].filter { !$0.isEmpty }
            } else if L.isTwo && (vs.count <= 1 || f.frame.h > 0.75 * F.h) {
                L.columns[c] = joinFront(f.id, L.columns[c])
            } else {
                // vor den ersten sichtbaren Platz, dessen Mitte tiefer liegt
                let n = vs.count
                let k = (0..<n).first { i in F.y + (Double(i) + 0.5) * F.h / Double(n) > f.frame.midY } ?? n
                if k < n, let i = L.columns[c].firstIndex(of: vs[k]) { L.columns[c].insert([f.id], at: i) }
                else { L.columns[c].append([f.id]) }
            }
            model.layouts[key] = L
            return true
        }
        return false
    }
}
