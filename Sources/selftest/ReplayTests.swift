import Foundation
import StapelwartCore

/// Stufe-2-Replay-Harness: liest das Log des laufenden Dienstes (Umgebung `STAPELWART_LOG`) und
/// zerlegt jede Ereigniszeile mit `Event.parse` — das Parse ist der Vertrag zwischen Daemon und
/// Auswertung, eine Zeile, die nicht parses, ist ein Formatdrift. Dazu Sequenz-Invarianten:
/// je Fenster höchstens ein `appeared` (doppelte Erfassung über zwei Signalquellen) und
/// Tab-Wechsel-Kontinuität (ein Wechsel beginnt am zuletzt sichtbaren Tab derselben App).
/// Ohne gesetzte Umgebung: Überspringen, kein Fehler.
struct ReplayTests {
    func testLoggedEvents() {
        guard let path = ProcessInfo.processInfo.environment["STAPELWART_LOG"],
              let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("replay: kein Log (STAPELWART_LOG nicht gesetzt) – übersprungen")
            return
        }
        var events: [Event] = []
        var unparsed = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where line.contains(" event ") {
            if let e = Event.parse(String(line)) { events.append(e) } else { unparsed += 1 }
        }
        if unparsed > 0 { print("replay: \(unparsed) Zeilen parsen nicht als Ereignis") }
        expect(unparsed == 0)

        let appearedIDs = events.compactMap { e -> Int? in
            if case .appeared(let id, _) = e { return id } else { return nil }
        }
        if Set(appearedIDs).count != appearedIDs.count { print("replay: Fenster doppelt als erschienen gemeldet") }
        expect(Set(appearedIDs).count == appearedIDs.count)

        var lastTo: [String: Int] = [:]
        var tabBreaks = 0
        for e in events {
            guard case .tabSwitched(let from, let to, let app) = e else { continue }
            if let last = lastTo[app], last != from { tabBreaks += 1 }
            lastTo[app] = to
        }
        if tabBreaks > 0 { print("replay: \(tabBreaks) Tab-Wechsel ohne Kontinuität") }
        expect(tabBreaks == 0)

        print("replay: \(events.count) Ereignisse, \(unparsed) unparsbar, \(appearedIDs.count) neue Fenster, \(tabBreaks) Tab-Brüche")
    }
}