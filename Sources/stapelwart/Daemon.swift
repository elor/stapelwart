import AppKit
import ApplicationServices
import Carbon
import StapelwartCore

/// Hält alles zusammen: Hotkeys → Entscheidung → Verschieben; Ereignisse → restack.
final class Daemon {
    static let shared = Daemon()

    let home = FileManager.default.homeDirectoryForCurrentUser
    lazy var logURL = home.appendingPathComponent(".cache/stapelwart.log")
    lazy var stateURL = home.appendingPathComponent(".cache/yabai-columns.json")
    lazy var configURL = home.appendingPathComponent(".config/stapelwart/stapelwartrc")

    var config = Config()
    var hotkeyRefs: [EventHotKeyRef] = []
    var observers: [pid_t: AXObserver] = [:]
    var watchedWindows: Set<Int> = []
    var slsWindows: Set<UInt32> = []
    var restackPending = false
    /// frei schwebende Fenster (⌃⌥C), werden von keiner Spaltenlogik erfasst
    var floating: Set<Int> = []
    /// neue Fenster, die schon einsortiert wurden (ein Durchgang je Fenster)
    var handledNew: Set<Int> = []
    /// zuletzt gesehene Laptop-Spaltenbelegung je Bildschirm: [IDs links, IDs rechts]
    var lastLapCols: [Int: [[Int]]] = [:]
    /// eigene Verschiebungen: Fenster-ID → Zeitpunkt; deren AX-Ereignisse (verschoben/Größe)
    /// eine Sekunde ignorieren, sonst rennt restack gegen langsame Apps (Spotify, Finder)
    var movedByUs: [Int: CFAbsoluteTime] = [:]
    var lastApply: CFAbsoluteTime = 0
    /// laufende Nummer der letzten Verschiebung je Fenster: die Nachkontrolle einer älteren
    /// Verschiebung darf ein inzwischen neu gesetztes Fenster nicht auf ihr altes Ziel zurücksetzen
    var moveGen: [Int: Int] = [:]
    var genCounter = 0
    var restackNeedsRerun = false
    var configSource: DispatchSourceFileSystemObject?

    // MARK: Log

    lazy var logHandle: FileHandle? = {
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: logURL); h?.seekToEndOfFile(); return h
    }()
    let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    func log(_ s: String) {
        logHandle?.write(Data("\(timeFmt.string(from: Date())) \(s)\n".utf8))
    }

    // MARK: Start

    func start() {
        // Aktionen von außen (stapelwart --send AKTION, z. B. zum Testen) laufen im Dienst selbst
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.stapelwart.action"),
                                                            object: nil, queue: .main) { n in
            // object = "aktion" oder "aktion fenster-id" (Aktion auf ein bestimmtes Fenster, ohne Fokus)
            guard let o = n.object as? String else { return }
            if o == "dump" {   // Diagnose: Momentaufnahme mit den Augen des Dienstes (der hat die Freigabe)
                let s = System.snapshot()
                for w in s.windows {
                    let f = w.model.frame
                    self.log("dump \(w.model.id) \(w.model.app) disp=\(w.model.display) \(Int(f.w))×\(Int(f.h)) std=\(w.model.standard) close=\(w.model.closable)")
                }
                return
            }
            let parts = o.split(separator: " ").map(String.init)
            if let a = parts.first, Engine.actions.contains(a) { self.run(a, focus: parts.count > 1 ? Int(parts[1]) : nil) }
        }
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        log("start pid=\(ProcessInfo.processInfo.processIdentifier) bedienungshilfen=\(trusted ? "ja" : "NEIN – Freigabe nötig")")
        loadConfig()
        watchConfig()
        installHotkeyHandler()
        registerHotkeys()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { observe(app.processIdentifier) }
        observeWorkspace()
        registerSLS()
        refreshWatches(System.snapshot())
        if !trusted {
            // Freigabe kommt später: einmal pro Sekunde prüfen, dann Beobachter neu aufsetzen (kein Fenster-Polling)
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
                guard AXIsProcessTrusted() else { return }
                t.invalidate(); self.log("bedienungshilfen=ja")
                for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { self.observe(app.processIdentifier) }
                self.refreshWatches(System.snapshot())
            }
        }
    }

    // MARK: Config

    func loadConfig() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: configURL.path) {
            try? fm.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Config.defaultText.write(to: configURL, atomically: true, encoding: .utf8)
            log("config angelegt: \(configURL.path)")
        }
        let text = (try? String(contentsOf: configURL, encoding: .utf8)) ?? Config.defaultText
        config = Config.parse(text)
        if config.minWidths.isEmpty { config.minWidths = ["Calendar": 680] }
        for e in config.errors { log("config FEHLER \(e)") }
        log("config geladen: \(config.hotkeys.count) Hotkeys, minw \(config.minWidths), ignore \(config.ignore.sorted()), ignore-new \(config.ignoreNew.sorted())")
    }

    var configFileSource: DispatchSourceFileSystemObject?

    /// Verzeichnis beobachten (Editoren ersetzen die Datei beim Speichern) und die Datei selbst
    /// (Anhängen/Überschreiben an Ort und Stelle); nach dem Ersetzen die Dateibeobachtung neu öffnen
    func watchConfig() {
        let dir = configURL.deletingLastPathComponent().path
        let fd = open(dir, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.configChanged() }
        src.setCancelHandler { close(fd) }
        src.resume()
        configSource = src
        watchConfigFile()
    }

    func watchConfigFile() {
        configFileSource?.cancel()
        let fd = open(configURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.configChanged() }
        src.setCancelHandler { close(fd) }
        src.resume()
        configFileSource = src
    }

    var reloadPending = false
    func configChanged() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.reloadPending = false
            self.loadConfig(); self.registerHotkeys(); self.watchConfigFile()
        }
    }

    // MARK: Hotkeys (Carbon, braucht keine Bedienungshilfen)

    func installHotkeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let d = Daemon.shared
            let i = Int(hk.id)
            if i < d.config.hotkeys.count { d.run(d.config.hotkeys[i].action) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func registerHotkeys() {
        for r in hotkeyRefs { UnregisterEventHotKey(r) }
        hotkeyRefs = []
        for (i, hk) in config.hotkeys.enumerated() {
            var mods: UInt32 = 0
            if hk.ctrl { mods |= UInt32(controlKey) }
            if hk.alt { mods |= UInt32(optionKey) }
            if hk.shift { mods |= UInt32(shiftKey) }
            if hk.cmd { mods |= UInt32(cmdKey) }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x7374_7077), id: UInt32(i))   // 'stpw'
            let err = RegisterEventHotKey(hk.keyCode, mods, id, GetApplicationEventTarget(), 0, &ref)
            if err == noErr, let ref { hotkeyRefs.append(ref) }
            else { log("hotkey FEHLER Zeile \(hk.line) (\(hk.action)): RegisterEventHotKey=\(err) – Taste belegt?") }
        }
    }

    // MARK: Mindestbreiten (Config + gelernt)

    lazy var learnedURL = home.appendingPathComponent(".cache/stapelwart-minw.json")
    lazy var learned: [String: Double] = {
        guard let d = try? Data(contentsOf: learnedURL),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double] else { return [:] }
        return o
    }()

    /// gelernte Mindestbreiten, Config-Einträge haben Vorrang
    var minWidths: [String: Double] { learned.merging(config.minWidths) { _, cfg in cfg } }

    /// Fenster blieb trotz zweitem Setzen breiter als verlangt → Mindestbreite der App merken
    func learnMinWidth(_ app: String, _ w: Double) {
        guard config.minWidths[app] == nil, w > (learned[app] ?? 0) + 1 else { return }
        learned[app] = w.rounded()
        if let d = try? JSONSerialization.data(withJSONObject: learned, options: [.sortedKeys]) { try? d.write(to: learnedURL) }
        log("minw gelernt: \(app) \(Int(w)) px")
    }

    // MARK: Zustand

    func loadState() -> LayoutState { (try? YabaiJSON.parseState(try? Data(contentsOf: stateURL))) ?? [:] }
    func saveState(_ st: LayoutState) { try? YabaiJSON.encodeState(st).write(to: stateURL) }

    // MARK: Aktionen

    func describe(_ w: LiveWindow?) -> String {
        guard let w else { return "fw=–" }
        let f = w.model.frame
        return "fw=\(w.model.id) \(w.model.app) disp=\(w.model.display) x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h))"
            + (w.model.closable ? "" : " (ohne Schließen-Knopf)")
    }

    /// Hotkey-Aktion: frische Momentaufnahme, entscheiden, anwenden
    func run(_ action: String, focus: Int? = nil) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let snap = System.snapshot()
        // jede andere Taste auf einem schwebenden Fenster holt es zurück in die Verwaltung
        if let id = focus ?? snap.focusID, action != "float-center", action != "restack" { floating.remove(id) }
        let ctx = snap.context(state: loadState(), minWidths: minWidths, ignored: config.ignore, focus: focus, floating: floating)
        let d = Engine(ctx).decide(action)
        let fid = focus ?? snap.focusID
        if action != "restack" || !d.commands.isEmpty {
            log("\(action) \(describe(fid.flatMap { snap.live($0) }))")
        }
        apply(d, snap)
        if !d.commands.isEmpty || d.state != nil {
            log("  ↳ \(d.commands.count) Befehle in \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms")
        }
        if action == "float-center", let id = focus ?? snap.focusID, !d.commands.isEmpty { floating.insert(id) }
        if action != "restack" && !d.commands.isEmpty { afterAction(d, snap) }
    }

    /// nach eigenen Aktionen: Laptop-Spaltenbelegung neu merken (0,4 s, wenn die Rahmen stehen).
    /// Verlässt ein Fenster per Taste den Laptop, stattdessen nachrücken – das prüft mit der alten Belegung.
    func afterAction(_ d: Decision, _ snap: Snapshot) {
        let laptops = Set(snap.displays.filter { $0.uuid == snap.builtinUUID }.map(\.index))
        let leavesLaptop = d.commands.contains { c in
            if case let .focus(id, disp?, _) = c, let w = snap.live(id) { return laptops.contains(w.model.display) && disp != w.model.display }
            return false
        }
        if leavesLaptop { scheduleRestack("Fenster verlässt den Laptop"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let s = System.snapshot()
            self.lastLapCols = Engine(s.context(state: self.loadState(), minWidths: self.minWidths, ignored: self.config.ignore, floating: self.floating)).laptopColumns()
        }
    }

    func apply(_ d: Decision, _ snap: Snapshot) {
        if let st = d.state { saveState(st) }
        let now = CFAbsoluteTimeGetCurrent()
        if !d.commands.isEmpty { lastApply = now }
        var targets: [(LiveWindow, AXUIElement, Rect)] = []
        var gens: [Int: Int] = [:]
        for c in d.commands {
            movedByUs[c.id] = now
            genCounter += 1; moveGen[c.id] = genCounter; gens[c.id] = genCounter
            guard let w = snap.live(c.id), let el = w.element else { log("  ✗ \(c) (Fenster ohne AX)"); continue }
            let target: Int
            let grid: Grid
            switch c {
            case let .focus(_, display, g): target = display ?? w.model.display; grid = g
            case let .move(_, g): target = w.model.display; grid = g
            }
            guard let area = snap.displays.first(where: { $0.index == target })?.frame else { continue }
            let r = grid.rect(on: area)
            let ok = System.setFrame(el, pid: w.pid, r)
            log("  \(ok ? "→" : "✗") \(w.model.id) \(w.model.app) --grid \(grid)\(target != w.model.display ? " (Bildschirm \(target))" : "")")
            targets.append((w, el, r))
        }
        // Ghostty & Co. übernehmen eine Größenänderung gelegentlich nicht (z. B. beim Zeichnen):
        // bei geänderter Größe nach 80 ms einfach noch einmal setzen, statt auf die Nachkontrolle zu warten
        let resized = targets.filter { abs($0.0.model.frame.w - $0.2.w) > 1 || abs($0.0.model.frame.h - $0.2.h) > 1 }
        if !resized.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                for (w, el, r) in resized where self.moveGen[w.model.id] == gens[w.model.id] {
                    _ = System.setFrame(el, pid: w.pid, r)
                }
            }
        }
        verify(targets.map { ($0.0, $0.1, $0.2, gens[$0.0.model.id] ?? 0) }, retry: true)
    }

    /// Nachkontrolle nach 0,3 s: Apps verschlucken gelegentlich einen Rahmen (Ghostty) →
    /// einmal neu setzen; was danach noch abweicht (Mindestgröße, langsame App), nur loggen
    func verify(_ targets: [(LiveWindow, AXUIElement, Rect, Int)], retry: Bool) {
        // nur Fenster, die seitdem nicht neu verschoben wurden
        let current = targets.filter { moveGen[$0.0.model.id] == $0.3 }
        guard !current.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let now = System.snapshot()
            var again: [(LiveWindow, AXUIElement, Rect, Int)] = []
            for (w, el, r, gen) in current {
                guard self.moveGen[w.model.id] == gen else { continue }          // inzwischen neu gesetzt
                guard let f = now.live(w.model.id)?.model.frame else { continue }   // inzwischen zu/ausgeblendet
                let off = max(abs(f.x - r.x), abs(f.y - r.y), abs(f.w - r.w), abs(f.h - r.h))
                guard off > 40 else { continue }
                if retry {
                    self.log("  ↻ \(w.model.id) \(w.model.app) nicht übernommen (\(Int(off)) px) – setze erneut")
                    self.movedByUs[w.model.id] = CFAbsoluteTimeGetCurrent()
                    _ = System.setFrame(el, pid: w.pid, r)
                    again.append((w, el, r, gen))
                } else {
                    self.log("  ≠ \(w.model.id) \(w.model.app) weicht \(Int(off)) px ab (x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h)))")
                    if f.w > r.w + 8 { self.learnMinWidth(w.model.app, f.w) }   // App lässt sich nicht schmaler machen
                }
            }
            self.verify(again, retry: false)
        }
    }

    // MARK: restack (gebündelt: sofort laufen, danach einmal nachfassen)

    func scheduleRestack(_ reason: String) {
        if restackPending { restackNeedsRerun = true; return }
        restackPending = true
        DispatchQueue.main.async { self.runRestack(reason) }
    }

    func runRestack(_ reason: String) {
        // frühestens 0,5 s nach der letzten eigenen Verschiebung (Apps setzen Rahmen verzögert)
        let wait = lastApply + 0.5 - CFAbsoluteTimeGetCurrent()
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.runRestack(reason) }
            return
        }
        if System.mouseDown {   // Fenster wird gezogen: nach dem Loslassen
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.runRestack(reason) }
            return
        }
        restackNeedsRerun = false
        let snap = System.snapshot()
        refreshWatches(snap)
        let eng = Engine(snap.context(state: loadState(), minWidths: minWidths, ignored: config.ignore, floating: floating))
        var d = eng.decide("restack")
        // Laptop: wurde eine Spalte leer, weil ihre Fenster verschwunden sind (geschlossen, ausgeblendet,
        // minimiert – nicht bloß verschoben), füllt die andere Spalte den Bildschirm
        let now = eng.laptopColumns()
        let displayOf = Dictionary(snap.windows.map { ($0.model.id, $0.model.display) }, uniquingKeysWith: { a, _ in a })
        for (disp, cols) in now {
            guard let prev = lastLapCols[disp] else { continue }
            // weg vom Laptop: geschlossen/ausgeblendet/minimiert oder auf einen anderen Bildschirm gewechselt
            for c in 0..<2 where !prev[c].isEmpty && cols[c].isEmpty && !cols[1 - c].isEmpty
                && prev[c].allSatisfy({ displayOf[$0] == nil || displayOf[$0] != disp }) {
                let fill = eng.laptopFill(display: disp, emptied: c)
                log("laptop: Spalte \(c == 0 ? "links" : "rechts") leer → andere Spalte füllt den Bildschirm")
                for cmd in fill { d.commands.removeAll { $0.id == cmd.id }; d.commands.append(cmd) }
            }
        }
        lastLapCols = now
        if !d.commands.isEmpty { log("restack (\(reason))"); apply(d, snap) }
        restackPending = false
        if restackNeedsRerun { scheduleRestack(reason + "+") }
    }

    /// neues Fenster: kurz warten (Rahmen steht noch nicht), dann unten in den Mittelstapel
    func handleNewWindow(_ id: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let snap = System.snapshot()
            // je Fenster nur einmal (AX- und Fensterserver-Ereignis kommen beide; ein zweites „tr“ würde
            // sonst die Spaltenbreite umschalten); nur echte App-Fenster, ignore/ignore-new haben Vorrang
            guard !self.handledNew.contains(id), let w = snap.live(id), w.model.standard, w.model.closable,
                  !self.config.ignoreNew.contains(w.model.app), !self.config.ignore.contains(w.model.app) else { return }
            self.handledNew.insert(id)
            // Standardplatz aus der Config (place <App> <Aktion>), sonst die allgemeine Regel
            let action = self.config.placements[w.model.app] ?? "new"
            var cx = snap.context(state: self.loadState(), minWidths: self.minWidths, ignored: self.config.ignore, focus: id, floating: self.floating)
            cx.placing = action != "new"
            let d = Engine(cx).decide(action)
            if !d.commands.isEmpty { self.log("neu \(self.describe(w))" + (action == "new" ? "" : " → place \(action)")); self.apply(d, snap); self.afterAction(d, snap) }
        }
    }

    // MARK: Ereignisse: Bedienungshilfen

    func observe(_ pid: pid_t) {
        guard observers[pid] == nil, pid != System.ownPID else { return }
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, element, note, _ in
            Daemon.shared.axEvent(note as String, element)
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let obs else { return }
        let app = System.appElement(pid)
        for n in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                  kAXApplicationHiddenNotification, kAXApplicationShownNotification] {
            AXObserverAddNotification(obs, app, n as CFString, nil)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observers[pid] = obs
    }

    /// pro Fenster: verschoben, Größe, zerstört, minimiert
    func watchWindow(_ w: LiveWindow) {
        guard let el = w.element, !watchedWindows.contains(w.model.id), let obs = observers[w.pid] else { return }
        for n in [kAXWindowMovedNotification, kAXWindowResizedNotification,
                  kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification] {
            AXObserverAddNotification(obs, el, n as CFString, nil)
        }
        watchedWindows.insert(w.model.id)
    }

    func refreshWatches(_ snap: Snapshot) {
        for w in snap.windows { observe(w.pid); watchWindow(w) }
        let ids = Set(snap.windows.map { UInt32($0.model.id) })
        if ids != slsWindows {   // Fensterserver-Abo für alle sichtbaren Fenster erneuern (wie yabai)
            slsWindows = ids
            var arr = Array(ids)
            _ = SLSRequestNotificationsForWindows(System.cid, &arr, Int32(arr.count))
        }
    }

    func axEvent(_ note: String, _ el: AXUIElement) {
        switch note {
        case kAXWindowCreatedNotification:
            if let id = System.windowID(el) { handleNewWindow(id) }
            scheduleRestack("neu")
        case kAXUIElementDestroyedNotification:
            scheduleRestack("zu")
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            if let id = System.windowID(el), let t = movedByUs[id], CFAbsoluteTimeGetCurrent() - t < 1.0 { return }
            scheduleRestack(note.replacingOccurrences(of: "AX", with: ""))
        default:
            scheduleRestack(note.replacingOccurrences(of: "AX", with: ""))
        }
    }

    // MARK: Ereignisse: Workspace

    func observeWorkspace() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self.observe(app.processIdentifier) }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self.observers[app.processIdentifier] = nil
            }
            self.scheduleRestack("App beendet")
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in self.scheduleRestack(name.rawValue) }
        }
    }

    // MARK: Ereignisse: Fensterserver (SkyLight)

    /// 802 eingeblendet, 803 ausgeblendet, 804 beendet, 811 neu, 815/816 sichtbar/unsichtbar
    static let slsNames: [UInt32: String] = [802: "eingeblendet", 803: "ausgeblendet", 804: "beendet",
                                             811: "neu", 815: "sichtbar", 816: "unsichtbar"]

    func registerSLS() {
        let proc: SLSNotifyProc = { type, data, len, _, _ in
            var wid: UInt32 = 0
            if let data, len >= 4 { wid = data.load(as: UInt32.self) }
            DispatchQueue.main.async { Daemon.shared.slsEvent(type, wid) }
        }
        for code in Daemon.slsNames.keys.sorted() {
            let err = SLSRegisterConnectionNotifyProc(System.cid, proc, code, nil)
            if err != 0 { log("sls Registrierung \(code) Fehler \(err)") }
        }
    }

    func slsEvent(_ type: UInt32, _ wid: UInt32) {
        log("sls \(type) \(Daemon.slsNames[type] ?? "?") win=\(wid)")
        switch type {
        case 803, 804, 816: scheduleRestack("sls \(type)")
        case 811: handleNewWindow(Int(wid))
        default: break
        }
    }
}
