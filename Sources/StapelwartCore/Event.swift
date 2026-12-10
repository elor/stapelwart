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
    /// Fenster ausgeblendet (existiert noch, ist nicht sichtbar): minimiert oder die App versteckt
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

    /// Zerlegt eine Logzeile wieder in ein Ereignis – das Gegenstück zu `logLine`. Das Zeitstempel-Präfix
    /// und das „event “, das der Daemon davorhängt, werden überstanden; nil = keine Ereigniszeile.
    /// App-Namen dürfen Leerzeichen enthalten, deshalb wird „ app=“ als Trenner gesucht, nicht jedes Feld.
    public static func parse(_ line: String) -> Event? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        // mit Präfix („… event <Nutzlast>") ab dem ersten „event“-Token, sonst die ganze Zeile als
        // Nutzlast – so kommt ein nacktes `logLine` direkt durch (Round-Trip ohne Daemon-Präfix)
        let payload: String
        if let i = parts.firstIndex(of: "event"), i + 1 < parts.count {
            payload = parts[(i + 1)...].joined(separator: " ")
        } else {
            payload = parts.joined(separator: " ")
        }
        // „id=<Zahl> app=<Name>“ (der Name darf Leerzeichen und „=“ enthalten); die Werte beginnen
        // hinter dem jeweiligen Token, also an dessen upperBound
        func idApp(_ p: String, _ make: (Int, String) -> Event) -> Event? {
            guard let e = p.range(of: "id="), let a = p.range(of: " app=", range: e.upperBound..<p.endIndex) else { return nil }
            guard let id = Int(p[e.upperBound..<a.lowerBound]) else { return nil }
            return make(id, String(p[a.upperBound...]))
        }
        if payload.hasPrefix("key ") { return .key(String(payload.dropFirst(4))) }
        if payload.hasPrefix("appeared ") { return idApp(String(payload.dropFirst(9))) { .appeared(id: $0, app: $1) } }
        if payload.hasPrefix("closed ") { return idApp(String(payload.dropFirst(7))) { .closed(id: $0, app: $1) } }
        if payload.hasPrefix("hidden ") { return idApp(String(payload.dropFirst(7))) { .hidden(id: $0, app: $1) } }
        if payload.hasPrefix("moved ") { return idApp(String(payload.dropFirst(6))) { .moved(id: $0, app: $1) } }
        if payload.hasPrefix("edgeDragged ") { return idApp(String(payload.dropFirst(12))) { .edgeDragged(id: $0, app: $1) } }
        if payload.hasPrefix("tabSwitched ") {
            let p = String(payload.dropFirst(12))
            guard let f = p.range(of: "from="), let t = p.range(of: " to=", range: f.upperBound..<p.endIndex),
                  let a = p.range(of: " app=", range: t.upperBound..<p.endIndex),
                  let from = Int(p[f.upperBound..<t.lowerBound]),
                  let to = Int(p[t.upperBound..<a.lowerBound]) else { return nil }
            return .tabSwitched(from: from, to: to, app: String(p[a.upperBound...]))
        }
        if payload.hasPrefix("systemShift "), let c = Int(payload.dropFirst("systemShift count=".count)) {
            return .systemShift(count: c)
        }
        return nil
    }
}