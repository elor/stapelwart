import Foundation

/// Buchführung des Dienstes zwischen den Abgleichen – ohne Timer und Bedienungshilfen, die Zeit wird übergeben.
/// Der Dienst ruft sie zur richtigen Zeit auf; der Simulator im Selbsttest tut dasselbe mit simulierter Zeit.
public struct Session: Sendable {
    /// zuletzt bestätigter Rahmen je Fenster: Abweichungen davon sind Nutzeränderungen
    public var baseline: [Int: Rect] = [:]
    /// beim letzten Abgleich sichtbare Fenster → Bildschirm
    public var previous: [Int: Int] = [:]
    /// zuletzt bekannte App je Fenster – auch wenn es nicht mehr in der Szene steht (für Ereignisse)
    public var apps: [Int: String] = [:]
    /// Fenster mit gemeldeter Rahmenänderung (nicht von uns) seit dem letzten Abgleich
    public var touched: Set<Int> = []
    /// eigene Verschiebungen: Fenster → Zeitpunkt (deren Meldungen eine Weile nicht als Nutzeränderung zählen)
    public var movedAt: [Int: Double] = [:]
    /// Zeitpunkt der letzten eigenen Verschiebung (Abgleich wartet danach)
    public var lastApply: Double = 0
    /// laufende Nummer der letzten Verschiebung je Fenster: die Nachkontrolle einer älteren Verschiebung darf ein
    /// inzwischen neu gesetztes Fenster nicht auf ihr altes Ziel zurücksetzen
    public var gen: [Int: Int] = [:]
    var genCounter = 0
    /// gelernte Mindestbreiten (px) und die aus der Config (haben Vorrang)
    public var learned: [String: Double] = [:]
    public var configMinWidths: [String: Double] = [:]
    /// von Hand schmaler gezogene Fenster: ihre eigene Mindestbreite (die App bleibt beim Gelernten)
    public var windowMin: [Int: Double] = [:]

    /// eigene Verschiebungen zählen so lange nicht als Nutzeränderung (s)
    public static let settleTime = 1.0
    /// Abgleich frühestens so lange nach der letzten eigenen Verschiebung (s)
    public static let reconcileDelay = 0.5
    /// Nachkontrolle so lange nach dem Setzen (s)
    public static let verifyDelay = 0.3
    /// ab dieser Abweichung (px) gilt ein Rahmen als nicht übernommen
    public static let retryThreshold = 40.0
    /// so viel breiter als verlangt (px) → Mindestbreite der App lernen
    public static let learnMargin = 8.0

    public init(learned: [String: Double] = [:], configMinWidths: [String: Double] = [:]) {
        self.learned = learned; self.configMinWidths = configMinWidths
    }

    /// gelernte Mindestbreiten, Config-Einträge haben Vorrang
    public var minWidths: [String: Double] { learned.merging(configMinWidths) { _, cfg in cfg } }

    // MARK: Start, Sichtbarkeit

    public mutating func start(_ windows: [Window]) {
        for w in windows { baseline[w.id] = w.frame }
        remember(windows)
    }

    public mutating func remember(_ windows: [Window]) {
        previous = Dictionary(windows.map { ($0.id, $0.display) }, uniquingKeysWith: { a, _ in a })
        for w in windows { apps[w.id] = w.app }
    }

    // MARK: eigene Befehle

    /// Befehle wurden abgeschickt; liefert die Generation je Fenster (für die Nachkontrolle)
    @discardableResult
    public mutating func sent(_ moves: [Move], now: Double) -> [Int: Int] {
        if !moves.isEmpty { lastApply = now }
        var g: [Int: Int] = [:]
        for m in moves {
            movedAt[m.id] = now
            genCounter += 1
            gen[m.id] = genCounter
            g[m.id] = genCounter
            baseline[m.id] = m.frame
            previous[m.id] = m.display
        }
        return g
    }

    public func isCurrent(_ id: Int, gen g: Int) -> Bool { gen[id] == g }

    /// gerade von uns gesetzte Fenster (Rahmen noch unterwegs)
    public func settling(now: Double) -> Set<Int> {
        Set(movedAt.filter { now - $0.value < Session.settleTime }.keys)
    }

    /// macOS meldet „verschoben/Größe geändert“: eigene Verschiebungen der letzten Sekunde zählen nicht.
    /// true = vom Nutzer oder der App selbst
    @discardableResult
    public mutating func reported(_ id: Int, now: Double) -> Bool {
        if let t = movedAt[id], now - t < Session.settleTime { return false }
        touched.insert(id)
        return true
    }

    // MARK: Nachkontrolle

    public enum Check: Equatable {
        /// inzwischen neu gesetzt – diese Kontrolle ist überholt
        case stale
        /// Fenster nicht mehr sichtbar
        case gone
        case ok
        /// erster Blick: nicht übernommen → einmal neu setzen
        case retry(off: Double)
        /// zweiter Blick: weicht weiter ab; ggf. Mindestbreite gelernt (dann neu setzen)
        case deviates(off: Double, learned: Double?)
    }

    /// Nachkontrolle eines gesetzten Ziels; der tatsächliche Rahmen wird zur Basis
    /// - screen: nutzbare Fläche des Bildschirms; steht das Fenster genau auf einem Kachelrahmen von macOS
    ///   (Hälfte, Viertel, ganz), ist es eingerastet und gesperrt – daraus wird nichts gelernt
    public mutating func check(id: Int, app: String, target r: Rect, gen g: Int, observed f: Rect?,
                               retry: Bool, now: Double, screen: Rect? = nil) -> Check {
        guard gen[id] == g else { return .stale }
        guard let f else { return .gone }
        let locked = screen.map { Session.isTiled(f, $0) } ?? false
        baseline[id] = f
        let off = max(abs(f.x - r.x), abs(f.y - r.y), abs(f.w - r.w), abs(f.h - r.h))
        guard off > Session.retryThreshold else {
            // knapp zu breit (App verweigert < 40 px): kein Retry nötig, aber Mindestbreite lernen – sonst
            // überlappt das Fenster dauerhaft seinen Nachbarn
            // nur bei exakter Lage und Höhe – sonst ist es ein Zeichenraster (Ghostty), keine Mindestbreite
            if !locked, abs(f.x - r.x) <= Tol.atTarget, abs(f.h - r.h) <= Tol.atTarget, let l = adapt(id, app, f, r) { return .deviates(off: off, learned: l) }
            return .ok
        }
        if retry {
            movedAt[id] = now
            return .retry(off: off)
        }
        return .deviates(off: off, learned: locked ? nil : adapt(id, app, f, r))
    }

    /// Rahmen ist eine macOS-Kachel auf der nutzbaren Fläche F: Hälfte, Viertel oder ganz (Toleranz `Tol.atTarget`)
    public static func isTiled(_ f: Rect, _ F: Rect) -> Bool {
        let xs = [F.x, F.x + F.w / 2], ys = [F.y, F.y + F.h / 2]
        let ws = [F.w, F.w / 2], hs = [F.h, F.h / 2]
        func near(_ a: Double, _ b: [Double]) -> Bool { b.contains { abs(a - $0) <= Tol.atTarget } }
        guard near(f.w, ws), near(f.h, hs), near(f.x, xs), near(f.y, ys) else { return false }
        return f.x + f.w <= F.x + F.w + Tol.atTarget && f.y + f.h <= F.y + F.h + Tol.atTarget
    }

    /// Fenster blieb breiter als verlangt: Mindestbreite der App lernen; eine von Hand gesetzte Ausnahme dieses
    /// Fensters gilt dann nicht mehr (per Programm geht es eben nicht schmaler). Liefert die neue Breite, wenn
    /// sich etwas geändert hat (dann neu setzen).
    mutating func adapt(_ id: Int, _ app: String, _ f: Rect, _ r: Rect) -> Double? {
        // nur breiter geblieben, Höhe und Lage hat die App übernommen (sie wächst an der gesetzten Stelle nach
        // rechts) – verweigert sie alles (per macOS eingerastet, Vollbild), ist das keine Mindestbreite
        guard f.w > r.w + Session.learnMargin, abs(f.h - r.h) <= Session.retryThreshold,
              abs(f.x - r.x) <= Session.retryThreshold else { return nil }
        let dropped = windowMin.removeValue(forKey: id) != nil
        let learnedNow = learn(app, f.w)
        // Mindestbreite ist (inzwischen) bekannt, das Ziel war mit einem älteren Stand gerechnet – z. B. hat ein
        // anderes Fenster derselben App im selben Durchgang gelernt: ebenfalls neu setzen
        let stale = (minWidths[app] ?? 0) >= f.w - Tol.minChange
        return learnedNow || dropped || stale ? minWidths[app] ?? f.w : nil
    }

    // MARK: Mindestbreiten

    /// Fenster blieb trotz zweitem Setzen breiter als verlangt → Mindestbreite der App merken
    @discardableResult
    public mutating func learn(_ app: String, _ w: Double) -> Bool {
        guard configMinWidths[app] == nil, w > (learned[app] ?? 0) + Tol.minChange else { return false }
        learned[app] = w.rounded()
        return true
    }

    /// Nutzer zieht ein Fenster schmaler als die gelernte Mindestbreite seiner App (Finder blendet dann die Sidebar
    /// aus): für dieses Fenster gilt die beobachtete Breite. Die App behält ihren Wert – per Programm geht sie nicht
    /// schmaler, andere Fenster würden sonst ihre Nachbarn überlappen. Nur gemeldete Fenster zählen.
    public mutating func unlearnNarrower(_ windows: [Window]) -> [(id: Int, app: String, from: Double, to: Double)] {
        var out: [(id: Int, app: String, from: Double, to: Double)] = []
        for w in windows where touched.contains(w.id) {
            guard configMinWidths[w.app] == nil, let l = windowMin[w.id] ?? learned[w.app], w.frame.w < l - Tol.minChange else { continue }
            windowMin[w.id] = w.frame.w.rounded()
            out.append((w.id, w.app, l, w.frame.w))
        }
        return out
    }

    // MARK: Abgleich

    /// wie lange der Abgleich noch warten muss (≤ 0 = jetzt)
    public func reconcileWait(now: Double) -> Double { lastApply + Session.reconcileDelay - now }

    /// Space-Wechsel (auch Sperren/Entsperren): Fenster gleiten noch herein – erst danach abgleichen
    public mutating func spaceChanged(now: Double) { lastApply = max(lastApply, now + 0.3) }

    /// Eingaben für `Planner.reconcile`; leert die gemeldeten Fenster
    public mutating func reconcileInput(now: Double) -> (previous: [Int: Int], settling: Set<Int>, baseline: [Int: Rect], touched: Set<Int>, apps: [Int: String]) {
        defer { touched = [] }
        return (previous, settling(now: now), baseline, touched, apps)
    }

    /// nach dem Abgleich: was nicht bewegt wurde und nicht unterwegs ist, gilt so, wie es jetzt liegt
    public mutating func reconciled(_ windows: [Window], moves: [Move], settling: Set<Int>) {
        let moved = Set(moves.map(\.id))
        for w in windows where !moved.contains(w.id) && !settling.contains(w.id) { baseline[w.id] = w.frame }
        remember(windows)
        for m in moves { previous[m.id] = m.display }
    }
}
