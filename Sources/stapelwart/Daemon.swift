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
    /// eigene Verschiebungen: Fenster-ID → Zeitpunkt; deren AX-Ereignisse (verschoben/Größe)
    /// eine Sekunde ignorieren, sonst rennt restack gegen langsame Apps (Spotify, Finder)
    var movedByUs: [Int: CFAbsoluteTime] = [:]
    var lastApply: CFAbsoluteTime = 0
    var screenCaptureAsked = false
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
            if let a = n.object as? String, Engine.actions.contains(a) { self.run(a) }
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
        log("config geladen: \(config.hotkeys.count) Hotkeys, minw \(config.minWidths), ignore-new \(config.ignoreNew.sorted()), animate \(config.animation.ms) ms")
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

    // MARK: Zustand

    func loadState() -> LayoutState { (try? YabaiJSON.parseState(try? Data(contentsOf: stateURL))) ?? [:] }
    func saveState(_ st: LayoutState) { try? YabaiJSON.encodeState(st).write(to: stateURL) }

    // MARK: Aktionen

    func describe(_ w: LiveWindow?) -> String {
        guard let w else { return "fw=–" }
        let f = w.model.frame
        return "fw=\(w.model.id) \(w.model.app) disp=\(w.model.display) x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h))"
    }

    /// Hotkey-Aktion: frische Momentaufnahme, entscheiden, anwenden
    func run(_ action: String, focus: Int? = nil) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let snap = System.snapshot()
        let ctx = snap.context(state: loadState(), minWidths: config.minWidths, focus: focus)
        let d = Engine(ctx).decide(action)
        let fid = focus ?? snap.focusID
        if action != "restack" || !d.commands.isEmpty {
            log("\(action) \(describe(fid.flatMap { snap.live($0) }))")
        }
        apply(d, snap)
        if !d.commands.isEmpty || d.state != nil {
            log("  ↳ \(d.commands.count) Befehle in \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms")
        }
    }

    /// Befehle ausführen; mit `animate` > 0 gleiten Schnappschüsse ins Ziel (restack nur mit animate-restack on)
    func apply(_ d: Decision, _ snap: Snapshot, restack: Bool = false) {
        if let st = d.state { saveState(st) }
        let now = CFAbsoluteTimeGetCurrent()
        let anim = config.animation
        // Ziele berechnen
        var targets: [(LiveWindow, AXUIElement, Rect, Grid, Int)] = []
        for c in d.commands {
            movedByUs[c.id] = now
            guard let w = snap.live(c.id), let el = w.element else { log("  ✗ \(c) (Fenster ohne AX)"); continue }
            let target: Int, grid: Grid
            switch c {
            case let .focus(_, display, g): target = display ?? w.model.display; grid = g
            case let .move(_, g): target = w.model.display; grid = g
            }
            guard let area = snap.displays.first(where: { $0.index == target })?.frame else { continue }
            targets.append((w, el, grid.rect(on: area), grid, target))
        }
        guard !targets.isEmpty else { return }
        lastApply = now

        func setAll() {
            for (w, el, r, grid, target) in targets {
                let ok = System.setFrame(el, pid: w.pid, r)
                log("  \(ok ? "→" : "✗") \(w.model.id) \(w.model.app) --grid \(grid)\(target != w.model.display ? " (Bildschirm \(target))" : "")")
            }
            verify(targets.map { ($0.0, $0.1, $0.2) }, retry: true)
        }

        // animieren? nicht beim Ziehen, nicht bei winzigen Wegen, nicht bei Mindestbreite > Ziel
        let wanted = anim.ms > 0 && (!restack || anim.restack) && !System.mouseDown
        let movers = !wanted ? [] : targets.filter { (w, _, r, _, _) in
            let f = w.model.frame
            return !anim.ignore.contains(w.model.app)
                && (config.minWidths[w.model.app] ?? 0) <= r.w
                && max(abs(f.x - r.x), abs(f.y - r.y), abs(f.w - r.w), abs(f.h - r.h)) >= 8
        }
        guard !movers.isEmpty else {
            if anim.ms > 0 { log("  (ohne Animation: \(!wanted ? (System.mouseDown ? "Maustaste unten" : "restack aus") : "keine passenden Fenster"))") }
            setAll(); return
        }
        log("  animation: \(movers.count) Fenster, Freigabe=\(Animator.permitted)")
        guard Animator.permitted else {
            if !screenCaptureAsked { screenCaptureAsked = true; CGRequestScreenCaptureAccess()
                log("animation: Bildschirmaufnahme-Freigabe für Stapelwart nötig – bis dahin ohne Animation") }
            setAll(); return
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        lastApply = now + Double(anim.ms + anim.fadeMs) / 1000   // restack erst nach der Animation
        Animator.capture(movers.map { $0.0.model.id }, timeout: 0.12) { images in
            let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
            self.log("  ⟿ \(images.count)/\(movers.count) Schnappschüsse in \(ms) ms, \(anim.ms) ms \(anim.easing)")
            for (w, _, r, _, _) in movers {
                if let img = images[w.model.id] { Animator.slide(img, from: w.model.frame, to: r, anim) }
            }
            setAll()
        }
    }

    /// Nachkontrolle nach 0,3 s: Apps verschlucken gelegentlich einen Rahmen (Ghostty) →
    /// einmal neu setzen; was danach noch abweicht (Mindestgröße, langsame App), nur loggen
    func verify(_ targets: [(LiveWindow, AXUIElement, Rect)], retry: Bool) {
        guard !targets.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let now = System.snapshot()
            var again: [(LiveWindow, AXUIElement, Rect)] = []
            for (w, el, r) in targets {
                guard let f = now.live(w.model.id)?.model.frame else { continue }   // inzwischen zu/ausgeblendet
                let off = max(abs(f.x - r.x), abs(f.y - r.y), abs(f.w - r.w), abs(f.h - r.h))
                guard off > 40 else { continue }
                if retry {
                    self.log("  ↻ \(w.model.id) \(w.model.app) nicht übernommen (\(Int(off)) px) – setze erneut")
                    self.movedByUs[w.model.id] = CFAbsoluteTimeGetCurrent()
                    _ = System.setFrame(el, pid: w.pid, r)
                    again.append((w, el, r))
                } else {
                    self.log("  ≠ \(w.model.id) \(w.model.app) weicht \(Int(off)) px ab (x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h)))")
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
        let d = Engine(snap.context(state: loadState(), minWidths: config.minWidths)).decide("restack")
        if !d.commands.isEmpty { log("restack (\(reason))"); apply(d, snap, restack: true) }
        restackPending = false
        if restackNeedsRerun { scheduleRestack(reason + "+") }
    }

    /// neues Fenster: kurz warten (Rahmen steht noch nicht), dann unten in den Mittelstapel
    func handleNewWindow(_ id: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let snap = System.snapshot()
            guard let w = snap.live(id), !self.config.ignoreNew.contains(w.model.app) else { return }
            let d = Engine(snap.context(state: self.loadState(), minWidths: self.config.minWidths, focus: id)).decide("new")
            if !d.commands.isEmpty { self.log("neu \(self.describe(w))"); self.apply(d, snap) }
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
