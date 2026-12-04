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
    public mutating func closed(_ id: Int, current: Int?, alive: Set<Int>) -> Int? {
        let was = wasFocused(id)
        forget(id)
        guard was, current == nil || current == id || !alive.contains(current!) else { return nil }
        return ids.first { alive.contains($0) }
    }
}
