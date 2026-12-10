import Foundation

/// Was ein Abgleich oder eine Tastenpresse als Absicht erkannt hat – typisiert, um es strukturiert zu
/// loggen. Ziel (Stufe 2, siehe docs/REFACTORING.md): echte Logs als Regressionstests replaysen.
/// Reines Protokoll, das bewusst daneben besteht: es ändert keine Verschiebung und kein Modell, die
/// bestehende Abgleich-Logik bleibt unangetastet.
public enum Event: Equatable, Sendable {
    /// Hotkey oder `--send`-Aktion
    case key(String)
    /// Neues Fenster erschienen
    case appeared(id: Int, app: String)
    /// Fenster geschlossen (verlässt das Layout, weil es nicht mehr existiert)
    case closed(id: Int, app: String)
    /// Fenster ausgeblendet (existiert noch, ist nicht sichtbar) – Erfassung folgt in Stufe 2
    case hidden(id: Int, app: String)
    /// Vom Nutzer verschoben → verlässt die Spalte
    case moved(id: Int, app: String)
    /// Senkrechte oder waagerechte Kante gezogen → Spalten- bzw. Zeilengrenze folgt
    case edgeDragged(id: Int, app: String)
    /// Tab-Wechsel: ein Fenster derselben App übernimmt den Platz eines anderen
    case tabSwitched(from: Int, to: Int, app: String)
    /// Mehrere Fenster auf einmal verschoben (Space-Wechsel, Bildschirm umgesteckt): das System, nicht der Nutzer
    case systemShift(count: Int)
}

extension Event {
    /// Eine Zeile pro Ereignis, maschinenlesbar fürs Replay (Stufe 2). Der Daemon hängt „event “ davor.
    public var logLine: String {
        switch self {
        case .key(let a):                           return "key \(a)"
        case .appeared(let id, let app):            return "appeared id=\(id) app=\(app)"
        case .closed(let id, let app):              return "closed id=\(id) app=\(app)"
        case .hidden(let id, let app):              return "hidden id=\(id) app=\(app)"
        case .moved(let id, let app):               return "moved id=\(id) app=\(app)"
        case .edgeDragged(let id, let app):         return "edgeDragged id=\(id) app=\(app)"
        case .tabSwitched(let from, let to, let a): return "tabSwitched from=\(from) to=\(to) app=\(a)"
        case .systemShift(let n):                   return "systemShift count=\(n)"
        }
    }
}