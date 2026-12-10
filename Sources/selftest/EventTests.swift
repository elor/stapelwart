import Foundation
import StapelwartCore

/// Stufe 2: das Ereignis-Codec — `logLine` schreibt, `parse` liest wieder. Beide Richtungen müssen
/// deckungsgleich sein, sonst driftet das Log von der Auswertung ab.
struct EventTests {
    func testLogLineRoundTrip() {
        let all: [Event] = [.key("focus-left"),
                            .appeared(id: 8429, app: "Mail"),
                            .closed(id: 8590, app: "System Information"),
                            .hidden(id: 1057, app: "Microsoft Teams"),
                            .moved(id: 8776, app: "System Settings"),
                            .edgeDragged(id: 739, app: "Mail"),
                            .tabSwitched(from: 2492, to: 8726, app: "Ghostty"),
                            .systemShift(count: 3)]
        for e in all {
            expect(Event.parse(e.logLine) == e)
            expect(Event.parse("13:28:32.015 event \(e.logLine)") == e)   // mit Zeitstempel-Präfix
        }
    }

    func testParseRealLogLines() {
        // wörtliche Zeilen aus ~/.cache/stapelwart.log
        expect(Event.parse("11:03:54.971 event key focus-left") == .key("focus-left"))
        expect(Event.parse("11:04:20.386 event appeared id=8429 app=Mail") == .appeared(id: 8429, app: "Mail"))
        expect(Event.parse("11:10:55.078 event appeared id=8497 app=System Information") == .appeared(id: 8497, app: "System Information"))
        expect(Event.parse("11:22:14.183 event tabSwitched from=2492 to=8726 app=Ghostty") == .tabSwitched(from: 2492, to: 8726, app: "Ghostty"))
        expect(Event.parse("12:38:56.791 event moved id=8776 app=System Settings") == .moved(id: 8776, app: "System Settings"))
        // keine Ereigniszeilen
        expect(Event.parse("13:28:32.015 abgleich (WindowResized)") == nil)
        expect(Event.parse("13:28:32.015   · 739 Mail: Kante gezogen → Grenze 1 0.500 → 0.649") == nil)
        expect(Event.parse("event appeared id=abc app=Mail") == nil)
        expect(Event.parse("event systemShift count=x") == nil)
        expect(Event.parse("") == nil)
    }
}