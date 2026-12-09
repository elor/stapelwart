import Foundation

/// Zuletzt fokussierte Fenster, neuestes zuerst. Schließt man das fokussierte Fenster und fokussiert macOS danach
/// kein anderes (die App bleibt ohne Fenster vorn, z. B. Spotify, Kalender), kehrt der Fokus zum vorherigen zurück.
public struct FocusHistory: Sendable {
    public private(set) var ids: [Int] = []
    static let limit = 30

    public init() {}

    public mutating func focused(_ id: Int) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > FocusHistory.limit { ids.removeLast() }
    }

    /// war das Fenster gerade fokussiert (zuletzt im Verlauf)?
    public func wasFocused(_ id: Int) -> Bool { ids.first == id }

    public mutating func forget(_ id: Int) { ids.removeAll { $0 == id } }

    /// Fenster id ist geschlossen. current = jetzt fokussiertes Fenster (nil = keins), alive = Fenster, die man
    /// fokussieren kann. Liefert das Fenster, zu dem der Fokus zurückkehren soll – nur wenn id fokussiert war und
    /// macOS nicht schon ein anderes Fenster fokussiert hat.
    /// inPlace = Fenster, das jetzt an seiner Stelle liegt (`windowInPlace`): hat Vorrang vor dem Verlauf –
    /// der Fokus bleibt an Ort und Stelle
    public mutating func closed(_ id: Int, current: Int?, alive: Set<Int>, inPlace: Int? = nil) -> Int? {
        let was = wasFocused(id)
        forget(id)
        guard was, current == nil || current == id || !alive.contains(current!) else { return nil }
        if let t = inPlace, t != id, alive.contains(t) { return t }
        return ids.first { alive.contains($0) }
    }

    /// Das vorderste Fenster, das jetzt über der Mitte des letzten Rahmens eines verschwundenen Fensters liegt –
    /// gemessen an seinem Soll im Layout (der Nachbar, der die Lücke schließt, ist evtl. noch unterwegs), sonst an
    /// seinem Rahmen. windows von vorn nach hinten.
    public static func windowInPlace(of last: Rect, windows: [Window], targets: [Int: Rect], alive: Set<Int>) -> Int? {
        let cx = last.x + last.w / 2, cy = last.y + last.h / 2
        return windows.first { w in
            guard alive.contains(w.id) else { return false }
            let r = targets[w.id] ?? w.frame
            return cx >= r.x && cx < r.x + r.w && cy >= r.y && cy < r.y + r.h
        }?.id
    }
}
