import Foundation
import StapelwartCore

/// Stufe-2-Replay-Harness: liest das Log des laufenden Dienstes (Umgebung `STAPELWART_LOG`) und
/// zerlegt jede Ereigniszeile mit `Event.parse` — das Parse ist der Vertrag zwischen Daemon und
/// Auswertung, eine Zeile, die nicht parses, ist ein Formatdrift.
/// Harte Invarianten:
/// - jede Ereigniszeile parst,
/// - je Daemon-Sitzung (zwischen zwei `start pid=`) erscheint ein Fenster höchstens einmal —
///   situngsübergreifend ist eine ID wiederzuverwenden (Neustart meldet bekannte Fenster noch einmal),
/// - ein Tab-Wechsel wechselt nicht von sich selbst.
/// Weiche Kennzahl (kein Fehler): die Tab-Kette. Das Protokoll ist bewusst best effort — ein
/// Wechsel wird nur aufgezeichnet, wenn das neue Fenster genau an die Stelle des alten tritt
/// (`Tol.samePlace`). Schließt dazwischen ein Tab, erscheint ein neues oder verschiebt sich der
/// Rahmen, ist eine Unterbrechung legitim. Zähler anzeigen, nicht scheitern.
struct ReplayTests {
    func testLoggedEvents() {
        guard let path = ProcessInfo.processInfo.environment["STAPELWART_LOG"],
              let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("replay: kein Log (STAPELWART_LOG nicht gesetzt) – übersprungen")
            return
        }
        var events: [Event] = []
        var unparsed = 0
        var dupsInSession = 0
        var seenInSession = Set<Int>()
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.contains(" start pid=") { seenInSession = [] }   // neue Sitzung: IDs dürfen wiederkehren
            guard line.contains(" event ") else { continue }
            guard let e = Event.parse(String(line)) else { unparsed += 1; continue }
            events.append(e)
            if case .appeared(let id, _) = e {
                if seenInSession.contains(id) { dupsInSession += 1 }
                seenInSession.insert(id)
            }
        }
        if unparsed > 0 { print("replay: \(unparsed) Zeilen parsen nicht als Ereignis") }
        expect(unparsed == 0)
        if dupsInSession > 0 { print("replay: \(dupsInSession) Fenster doppelt als erschienen innerhalb einer Sitzung") }
        expect(dupsInSession == 0)

        // Tab-Kette: Kontinuität zählt, Erklärungen zählen, Lücken anzeigen
        var lastTo: [String: Int] = [:]          // App → zuletzt gesehener Tab
        var explained = 0, gaps = 0, selfSwitches = 0
        var closedSince: [String: Set<Int>] = [:]   // App → seit dem letzten Wechsel geschlossene IDs
        var appearedSince: [String: Set<Int>] = [:] // App → seit dem letzten Wechsel erschienene IDs
        var switches = 0
        for e in events {
            switch e {
            case .closed(let id, let app): closedSince[app, default: []].insert(id)
            case .appeared(let id, let app): appearedSince[app, default: []].insert(id)
            case .tabSwitched(let from, let to, let app):
                switches += 1
                if from == to { selfSwitches += 1 }
                if let prev = lastTo[app], prev != from {
                    if closedSince[app]?.contains(prev) == true { explained += 1 }
                    else if appearedSince[app]?.contains(from) == true { explained += 1 }
                    else { gaps += 1 }
                }
                lastTo[app] = to
                closedSince[app] = []; appearedSince[app] = []
            default: break
            }
        }
        if selfSwitches > 0 { print("replay: \(selfSwitches) Tab-Wechsel von sich selbst") }
        expect(selfSwitches == 0)
        print("replay: \(events.count) Ereignisse, \(unparsed) unparsbar, \(switches) Tab-Wechsel"
            + " (\(explained) erklärt unterbrochen, \(gaps) Lücken – by design), \(dupsInSession) Doppel in Sitzungen")
    }
}