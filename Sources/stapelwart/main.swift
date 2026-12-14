import AppKit
import StapelwartCore

// stapelwart                       – Hintergrunddienst (LaunchAgent)
// stapelwart --simulate DIR ACTION – Trockenlauf mit yabai-JSON aus DIR (displays/spaces/windows.json),
//                                    Modell in DIR/layout.json (fehlt es: aus state.json erschlossen)
// stapelwart --action ACTION       – Aktion einmal ausführen (Debug, wirkt auf das fokussierte Fenster)
// stapelwart --send ACTION [ID]    – Aktion an den laufenden Dienst schicken (wie ein Hotkey; mit ID auf dieses Fenster)
// stapelwart --send ACTION… [--window ID] [--wait] [--focus]
//                                  – für Skripte: --wait wartet auf das Ergebnis (JSON, Exit 1 mit Grund),
//                                    --focus fokussiert das Fenster danach; ACTION auch „place SPALTE [top|bottom|N]“
// stapelwart --default-config      – eingebaute Startbelegung ausgeben
// stapelwart --dump                – Momentaufnahme (Bildschirme, Spaces, Fenster, Fokus) ausgeben
// stapelwart --status [--json]     – Sicht des laufenden Dienstes: Spalten, Plätze, freie Fenster, Mindestbreiten

let args = CommandLine.arguments
_ = NSApplication.shared   // nötig, damit NSScreen.visibleFrame die Menüleisten aller Bildschirme kennt

if args.count >= 2 && args[1] == "--default-config" { print(Config.defaultText); exit(0) }

if args.count >= 2 && args[1] == "--dump" {   // nur lesen: Momentaufnahme ausgeben
    let rc = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/stapelwart/stapelwartrc")
    let cfg = Config.parse((try? String(contentsOf: rc, encoding: .utf8)) ?? "")
    System.floatingApps = cfg.manageFloating
    System.ignoreDisplays = cfg.ignoreDisplays
    let s = System.snapshot()
    print("eingebaut: \(s.builtinUUID)  fokus: \(s.focusID.map(String.init) ?? "–")  bedienungshilfen: \(AXIsProcessTrusted())")
    for d in s.allDisplays {
        print("display \(d.index) \(d.summary) frame=\(d.frame)" + (s.excluded.contains(d.index) ? " – ignore-display" : ""))
    }
    for sp in s.spaces { print("space \(sp.id) display=\(sp.display) key=\(sp.key ?? "–")") }
    for w in s.windows {
        let f = w.model.frame
        print("win \(w.model.id) \(w.model.app) disp=\(w.model.display) x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h)) std=\(w.model.standard) close=\(w.model.closable) resize=\(w.model.resizable) ax=\(w.element != nil)")
    }
    exit(0)
}

if args.count >= 4 && args[1] == "--simulate" {
    let dir = URL(fileURLWithPath: args[2])
    func read(_ n: String) -> Data { (try? Data(contentsOf: dir.appendingPathComponent(n))) ?? Data("[]".utf8) }
    do {
        let scene = try YabaiJSON.scene(displays: read("displays.json"), spaces: read("spaces.json"),
                                        windows: read("windows.json"),
                                        builtinUUID: ProcessInfo.processInfo.environment["YC_BI"] ?? "")
        let modelURL = dir.appendingPathComponent("layout.json")
        var p = Planner(scene, LayoutModel())
        if let m = LayoutModel.decode(try? Data(contentsOf: modelURL)) { p.model = m }
        else { p.adoptExisting(legacy: try? Data(contentsOf: dir.appendingPathComponent("state.json"))) }
        let o = p.decide(args[3])
        for n in o.notes { print("· \(n)") }
        for m in o.moves { print(m) }
        try o.model.encoded().write(to: modelURL)
    } catch {
        FileHandle.standardError.write(Data("Fehler: \(error)\n".utf8)); exit(1)
    }
    exit(0)
}

/// Antwortdatei des Dienstes abwarten (geändert nach `since`); nil = keine Antwort in `seconds`
func awaitReply(_ url: URL, since: Date, seconds: Double) -> Data? {
    for _ in 0..<Int(seconds / 0.05) {
        Thread.sleep(forTimeInterval: 0.05)
        let t = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        if t > since, let d = try? Data(contentsOf: url) { return d }
    }
    return nil
}

if args.count >= 3 && args[1] == "--status" && args[2] == "--json" {   // Sicht des Dienstes maschinenlesbar
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/stapelwart-status.json")
    let before = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.stapelwart.action"),
                                                                 object: "status-json", userInfo: nil, deliverImmediately: true)
    guard let d = awaitReply(url, since: before, seconds: 2) else {
        FileHandle.standardError.write(Data("Dienst antwortet nicht (läuft er? make restart)\n".utf8)); exit(2)
    }
    FileHandle.standardOutput.write(d); print()
    exit(0)
}

if args.count >= 2 && args[1] == "--status" {   // Übersicht des laufenden Dienstes (Modell, Mindestbreiten)
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/stapelwart-status.txt")
    let before = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.stapelwart.action"),
                                                                 object: "status", userInfo: nil, deliverImmediately: true)
    for _ in 0..<40 {   // bis zu 2 s auf die Antwort des Dienstes warten
        Thread.sleep(forTimeInterval: 0.05)
        let now = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        if now > before, let text = try? String(contentsOf: url, encoding: .utf8) { print(text, terminator: ""); exit(0) }
    }
    FileHandle.standardError.write(Data("Dienst antwortet nicht (läuft er? make restart)\n".utf8))
    exit(1)
}

if args.count >= 3 && args[1] == "--send" {   // Aktion an den laufenden Dienst schicken
    var words: [String] = [], window: String?, wait = false, focus = false
    var i = 2
    while i < args.count {
        switch args[i] {
        case "--wait": wait = true
        case "--focus": focus = true
        case "--window":
            guard i + 1 < args.count, Int(args[i + 1]) != nil else {
                FileHandle.standardError.write(Data("--window braucht eine Fenster-ID\n".utf8)); exit(1)
            }
            window = args[i + 1]; i += 1
        default: words.append(args[i])
        }
        i += 1
    }
    // alte Form „--send AKTION ID“ (nicht für place: dort ist die Zahl der Platz)
    if window == nil, words.count == 2, words[0] != "place", Int(words[1]) != nil { window = words.removeLast() }
    let nc = DistributedNotificationCenter.default()
    if !wait && !focus && words.first != "place" {   // wie bisher: Aktion [ID], ohne Rückmeldung
        nc.postNotificationName(Notification.Name("local.stapelwart.action"), object: (words + (window.map { [$0] } ?? [])).joined(separator: " "),
                                userInfo: nil, deliverImmediately: true)
        exit(0)
    }
    let token = UUID().uuidString
    var info = ["action": words.joined(separator: " ")]
    if let window { info["window"] = window }
    if focus { info["focus"] = "1" }
    if wait { info["token"] = token }
    nc.postNotificationName(Notification.Name("local.stapelwart.action"), object: "send", userInfo: info, deliverImmediately: true)
    if !wait { exit(0) }
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/stapelwart-send-\(token).json")
    guard let d = awaitReply(url, since: .distantPast, seconds: 3) else {
        FileHandle.standardError.write(Data("Dienst antwortet nicht (läuft er? make restart)\n".utf8)); exit(2)
    }
    try? FileManager.default.removeItem(at: url)
    if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["ok"] as? Bool == false {
        FileHandle.standardError.write(Data("\(o["error"] as? String ?? "Fehler")\n".utf8)); exit(1)
    }
    FileHandle.standardOutput.write(d); print()
    exit(0)
}

if args.count >= 3 && args[1] == "--action" {
    let d = Daemon.shared
    d.loadConfig()
    d.run(args[2])
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // kein Dock-Symbol, kein Fokus
guard Daemon.shared.takeInstanceLock() else {
    FileHandle.standardError.write(Data("stapelwart läuft schon als Dienst – zweites Exemplar startet nicht\n".utf8))
    exit(1)
}
Daemon.shared.start()
app.run()
