import AppKit
import ApplicationServices
import Carbon
import Darwin
import StapelwartCore

/// Hält alles zusammen: Hotkeys → Modell → Verschieben; Ereignisse → Abgleich.
final class Daemon {
    static let shared = Daemon()

    let home = FileManager.default.homeDirectoryForCurrentUser
    lazy var logURL = home.appendingPathComponent(".cache/stapelwart.log")
    lazy var configURL = home.appendingPathComponent(".config/stapelwart/stapelwartrc")

    var config = Config()
    var hotkeyRefs: [EventHotKeyRef] = []
    var observers: [pid_t: AXObserver] = [:]
    var watchedWindows: Set<Int> = []
    var slsWindows: Set<UInt32> = []
    var reconcilePending = false
    /// neue Fenster, die schon einsortiert wurden (ein Durchgang je Fenster)
    var handledNew: Set<Int> = []
    /// Buchführung zwischen den Abgleichen (Basisrahmen, gemeldete Fenster, eigene Verschiebungen,
    /// Nachkontrolle, Mindestbreiten) – im Kern, damit der Simulator im Selbsttest dieselbe Logik prüft
    var session = Session()
    /// zuletzt fokussierte Fenster (Fokus zurück nach dem Schließen)
    var focusHistory = FocusHistory()
    /// schon im Log genannte Bildschirme (UUID)
    var seenDisplays: Set<String> = []
    /// je ausgeschlossenem Bildschirm (UUID): aktueller und vorheriger Space, App je Vollbild-Space
    struct ExcludedState { var cur: UInt64 = 0; var prev: UInt64?; var fullscreenApp: [UInt64: pid_t] = [:] }
    var excludedState: [String: ExcludedState] = [:]

    /// neue Bildschirme einmal ins Log; Spaces der ausgeschlossenen mitschreiben (für das Zurückholen des Vollbilds)
    func noteDisplays(_ snap: Snapshot) {
        for d in snap.allDisplays where seenDisplays.insert(d.uuid).inserted {
            log("bildschirm \(d.index): \(d.summary)" + (snap.excluded.contains(d.index) ? " – ignore-display, nicht verwaltet" : ""))
        }
        for d in snap.allDisplays where snap.excluded.contains(d.index) {
            guard let sp = snap.excludedSpaces[d.index] else { continue }
            var st = excludedState[d.uuid] ?? ExcludedState()
            if sp.id != st.cur { st.prev = st.cur == 0 ? nil : st.cur; st.cur = sp.id }
            if sp.fullscreen, let w = snap.windows.first(where: { $0.model.display == d.index && $0.model.nativeFullscreen }) {
                st.fullscreenApp[sp.id] = w.pid
            }
            excludedState[d.uuid] = st
        }
    }

    /// Neues Fenster auf einem ausgeschlossenen Bildschirm: herüberholen; zeigte der Bildschirm vorher ein
    /// Vollbild (Präsentation, Video), dessen App wieder nach vorn holen und dann das Fenster fokussieren
    func rescueFromExcluded(_ w: LiveWindow, _ snap: Snapshot, action: String) {
        noteDisplays(snap)
        guard let o = Planner.rescue(w.model.id, scene: scene(snap, focus: w.model.id), model: model, action: action) else { return }
        log("neu \(describe(w)) auf ausgeschlossenem Bildschirm \(w.model.display) → herübergeholt")
        commit(o, snap)
        guard let d = snap.allDisplays.first(where: { $0.index == w.model.display }), let st = excludedState[d.uuid],
              snap.excludedSpaces[d.index]?.fullscreen == false, let prev = st.prev, let pid = st.fullscreenApp[prev],
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        log("bildschirm \(d.index): Vollbild von \(app.localizedName ?? "\(pid)") wieder nach vorn")
        app.activate()
        let id = w.model.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if let lw = System.snapshot().live(id) { System.focus(lw) }
        }
    }

    func noteFocus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if let id = System.focusedWindowID() { self.focusHistory.focused(id) }
        }
    }

    /// Vom Abgleich gemeldet: diese Fenster sind seit dem letzten Abgleich verschwunden (geschlossen, versteckt,
    /// unsichtbar – dieselben Signale wie der Reflow). War das zuletzt fokussierte darunter und hat macOS kein
    /// anderes fokussiert, zum vorherigen zurück
    func windowsGone(_ gone: Set<Int>, lastFrames: [Int: Rect]) {
        guard config.focusReturn, let id = focusHistory.ids.first, gone.contains(id) else { return }
        let last = lastFrames[id]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // ins Vollbild gewechselt (das Fenster verschwindet kurz und zieht auf einen eigenen Space): nicht
            // zurückholen, sonst springt macOS auf den Schreibtisch zurück
            if System.focusedIsFullscreen() || self.now - self.lastSpaceChange < Daemon.spaceChangeGuard {
                self.log("fokus bleibt: \(id) verschwunden beim Wechsel ins Vollbild/auf einen anderen Space")
                return
            }
            let snap = System.snapshot()
            let alive = Set(snap.windows.filter { $0.model.standard && $0.model.closable }.map(\.model.id))
            // an Ort und Stelle: das Fenster, das jetzt dort liegt (meist der Nachbar, der die Lücke geschlossen hat)
            let p = self.planner(snap)
            let targets = Dictionary(snap.windows.compactMap { w in p.target(of: w.model.id).map { (w.model.id, $0.frame) } },
                                     uniquingKeysWith: { a, _ in a })
            let here = last.flatMap { FocusHistory.windowInPlace(of: $0, windows: snap.windows.map(\.model), targets: targets, alive: alive) }
            guard let t = self.focusHistory.closed(id, current: snap.focusID, alive: alive, inPlace: here), let w = snap.live(t) else { return }
            self.log("fokus nach dem Schließen von \(id) → \(w.model.app)#\(t)" + (t == here ? " (an seiner Stelle)" : " (vorheriges)"))
            System.focus(w)
            self.focusHistory.focused(t)
        }
    }
    var now: Double { CFAbsoluteTimeGetCurrent() }
    /// letzter Space-Wechsel (auch Wechsel ins/aus dem Vollbild)
    var lastSpaceChange = 0.0
    /// so lange (s) nach einem Space-Wechsel gilt der Wechsel als noch im Gange: der Fokus bleibt,
    /// wo macOS ihn lässt (es kehrt nicht in die alte Lage zurück)
    static let spaceChangeGuard = 2.0
    var reconcileNeedsRerun = false
    var configSource: DispatchSourceFileSystemObject?

    // MARK: Log

    lazy var logHandle: FileHandle? = {
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        return openLogAppend()
    }()

    /// O_APPEND: Der Kernel setzt den Offset bei jedem Schreiben ans Ende der Datei – auch eine
    /// zweite Instanz (Überbleibsel eines launchd-Retrys) hängt Zeilen an, statt andere zu überschreiben
    func openLogAppend() -> FileHandle? {
        let fd = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        return fd >= 0 ? FileHandle(fileDescriptor: fd, closeOnDealloc: true) : nil
    }
    let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    var logWrites = 0
    /// ab dieser Größe wird das Log zu stapelwart.log.1 (eine Generation)
    static let logLimit: UInt64 = 2_000_000

    func log(_ s: String) {
        logHandle?.write(Data("\(timeFmt.string(from: Date())) \(s)\n".utf8))
        logWrites += 1
        if logWrites % 200 == 0 { rotateLogIfNeeded() }
    }

    func rotateLogIfNeeded() {
        guard let h = logHandle, h.offsetInFile > Daemon.logLimit else { return }
        try? h.close()
        let old = logURL.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: logURL, to: old)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        logHandle = openLogAppend()
        log("log rotiert (vorheriges: \(old.lastPathComponent))")
    }

    // MARK: Status (stapelwart --status)

    lazy var statusURL = home.appendingPathComponent(".cache/stapelwart-status.txt")

    /// lesbare Übersicht: je sichtbarem Bildschirm Grenzen, Spalten mit Plätzen, breite und freie Fenster;
    /// Mindestbreiten aus Config, gelernt und je Fenster
    func statusText() -> String {
        let snap = System.snapshot()
        let byID = Dictionary(snap.windows.map { ($0.model.id, $0.model) }, uniquingKeysWith: { a, _ in a })
        func pct(_ v: Double) -> String {
            let p = (v * 1000).rounded() / 10
            return p == p.rounded() ? "\(Int(p))%" : String(format: "%.1f%%", p)
        }
        func name(_ id: Int) -> String {
            guard let w = byID[id] else { return "#\(id) (ausgeblendet)" }
            let t = snap.live(id)?.title ?? ""
            return "\(w.app)#\(id)" + (t.isEmpty ? "" : " „\(Daemon.shortTitle(t))“")
        }
        var out: [String] = []
        var shown = Set<String>()
        out.append("Bildschirme:")
        for d in snap.allDisplays {
            out.append("  \(d.index): \(d.summary)" + (snap.excluded.contains(d.index) ? " – ignore-display, nicht verwaltet" : ""))
        }
        for d in snap.displays {
            let sp = snap.spaces.first { $0.display == d.index }
            let sk = sp?.layoutKey ?? "0"
            let builtin = d.uuid == snap.builtinUUID
            out.append("\(builtin ? "Laptop" : "Externer Bildschirm") (Bildschirm \(d.index), Space \(sp?.id ?? 0), Schreibtisch \(sk.split(separator: "#").last ?? "?"))")
            for key in [sk, "L" + sk] {
                guard let L = model.layouts[key], !L.ids.isEmpty || !L.bounds.isEmpty else { continue }
                shown.insert(key)
                guard !L.ids.isEmpty else { continue }
                let names = L.isTwo ? ["links", "rechts"] : ["links", "Mitte", "rechts"]
                out.append("  \(L.isTwo ? "zwei Spalten" : "drei Spalten"), Grenzen " + L.bounds.map(pct).joined(separator: " | "))
                for (c, col) in L.columns.enumerated() {
                    // sichtbare Plätze mit ihrer Höhe; ausgeblendete Fenster belegen keinen Platz, sie stehen dahinter
                    let vis = col.compactMap { slot -> Slot? in slot.isEmpty ? slot : (slot.contains { byID[$0] != nil } ? slot.filter { byID[$0] != nil } : nil) }
                    let rows = L.rowEdges(vis)
                    var slots = vis.enumerated().map { k, slot -> String in
                        let h = vis.count > 1 ? " (\(pct(rows[k + 1] - rows[k])))" : ""
                        return slot.isEmpty ? "frei" + h : slot.map(name).joined(separator: " + ") + h
                    }
                    let hidden = col.flatMap { $0 }.filter { byID[$0] == nil }
                    if !hidden.isEmpty { slots.append("ausgeblendet: " + hidden.map { "#\($0)" }.joined(separator: ", ")) }
                    out.append("    \(names[c]): " + (slots.isEmpty ? "–" : slots.joined(separator: " / ")))
                }
                for w in L.wide ?? [] { out.append("    breit über \(names[w.col]) + \(names[w.col + w.cols - 1]): \(name(w.id))") }
            }
            let free = snap.windows.filter { $0.model.display == d.index && !model.contains($0.model.id) }.map { name($0.model.id) }
            out.append("  frei: " + (free.isEmpty ? "–" : free.joined(separator: ", ")))
        }
        let others = model.layouts.filter { !shown.contains($0.key) && !$0.value.ids.isEmpty }.count
        if others > 0 { out.append("weitere Layouts auf anderen Spaces: \(others)") }
        func list(_ m: [String: Double]) -> String { m.isEmpty ? "–" : m.sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value))" }.joined(separator: ", ") }
        out.append("Mindestbreiten (px): Config \(list(config.minWidths)); gelernt \(list(session.learned))")
        if !session.windowMin.isEmpty {
            out.append("  von Hand schmaler: " + session.windowMin.sorted { $0.key < $1.key }.map { "\(name($0.key)) \(Int($0.value))" }.joined(separator: ", "))
        }
        return out.joined(separator: "\n") + "\n"
    }

    // MARK: Einzelinstanz

    /// Lock-Datei für „nur ein Dienst”: flock auf dem offenen Dateideskriptor, beim Beenden oder
    /// Absturz automatisch gelöst. false = eine andere Instanz verwaltet bereits.
    var instanceLock: Int32 = -1

    @discardableResult
    func takeInstanceLock() -> Bool {
        let dir = home.appendingPathComponent(".cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent("stapelwart.lock").path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { return true }   // Lock unbenutzbar – deshalb den Dienst nicht blockieren
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return false }
        instanceLock = fd
        return true
    }

    // MARK: Start

    func start() {
        // Aktionen von außen (stapelwart --send AKTION, z. B. zum Testen) laufen im Dienst selbst
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.stapelwart.action"),
                                                            object: nil, queue: .main) { n in
            // object = "aktion" oder "aktion fenster-id" (Aktion auf ein bestimmtes Fenster, ohne Fokus)
            guard let o = n.object as? String else { return }
            if o == "status" {   // stapelwart --status: Sicht des Dienstes in eine Datei, die der Aufrufer ausgibt
                try? self.statusText().write(to: self.statusURL, atomically: true, encoding: .utf8)
                return
            }
            if o == "status-json" {   // stapelwart --status --json
                try? self.statusJSON().write(to: self.home.appendingPathComponent(".cache/stapelwart-status.json"), options: .atomic)
                return
            }
            if o == "send", let u = n.userInfo as? [String: String], let a = u["action"] {   // stapelwart --send … (--wait/--focus/--window)
                self.remoteSend(action: a, window: u["window"].flatMap { Int($0) }, focus: u["focus"] == "1", token: u["token"])
                return
            }
            if o == "dump" {   // Diagnose: Momentaufnahme mit den Augen des Dienstes (der hat die Freigabe)
                let s = System.snapshot()
                for w in s.windows {
                    let f = w.model.frame
                    self.log("dump \(w.model.id) \(w.model.app) disp=\(w.model.display) \(Int(f.x)),\(Int(f.y)) \(Int(f.w))×\(Int(f.h)) std=\(w.model.standard) close=\(w.model.closable) resize=\(w.model.resizable)")
                }
                self.log("dump modell: \(self.describeModel())")
                return
            }
            let parts = o.split(separator: " ").map(String.init)
            if let a = parts.first, Planner.actions.contains(a) { self.run(a, focus: parts.count > 1 ? Int(parts[1]) : nil) }
        }
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        log("start pid=\(ProcessInfo.processInfo.processIdentifier) bedienungshilfen=\(trusted ? "ja" : "NEIN – Freigabe nötig")")
        loadLearned()
        loadConfig()
        watchConfig()
        installHotkeyHandler()
        registerHotkeys()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { observe(app.processIdentifier) }
        observeWorkspace()
        registerSLS()
        let snap = System.snapshot()
        refreshWatches(snap)
        loadModel(snap)
        session.start(snap.windows.map(\.model))
        if let f = snap.focusID { focusHistory.focused(f) }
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
        System.floatingApps = config.manageFloating
        System.ignoreDisplays = config.ignoreDisplays
        session.configMinWidths = config.minWidths
        log("config geladen: \(config.hotkeys.count) Hotkeys, minw \(config.minWidths), ignore \(config.ignore.sorted()), ignore-new \(config.ignoreNew.sorted()), manage-floating \(config.manageFloating.sorted()), ignore-display \(config.ignoreDisplays.count)")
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

    func loadLearned() {
        guard let d = try? Data(contentsOf: learnedURL),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double] else { return }
        session.learned = o
    }

    func saveLearned() {
        if let d = try? JSONSerialization.data(withJSONObject: session.learned, options: [.sortedKeys]) { try? d.write(to: learnedURL) }
    }

    /// gelernte Mindestbreiten, Config-Einträge haben Vorrang
    var minWidths: [String: Double] { session.minWidths }

    /// schmaler gezogen als gelernt (Finder ohne Sidebar): gelernten Wert senken
    func unlearnNarrower(_ snap: Snapshot) {
        let lowered = session.unlearnNarrower(snap.windows.map(\.model))
        for (id, app, from, to) in lowered { log("minw für \(id) \(app): \(Int(from)) → \(Int(to)) px (von Hand schmaler gezogen)") }
    }

    // MARK: Layoutmodell

    lazy var modelURL = home.appendingPathComponent(".cache/stapelwart-layout.json")
    lazy var legacyURL = home.appendingPathComponent(".cache/yabai-columns.json")
    var model = LayoutModel()

    /// Modell laden; beim ersten Start einmalig aus dem alten Zustand und der heutigen Geometrie erschließen
    func loadModel(_ snap: Snapshot) {
        if let m = LayoutModel.decode(try? Data(contentsOf: modelURL)) {
            model = m
            log("modell geladen: \(m.layouts.count) Layouts")
            var mp = planner(snap)   // alte Space-IDs auf stabile Schlüssel umbenennen
            mp.migrateSpaceKeys()
            if mp.model != model {
                model = mp.model
                saveModel()
                log("modell: Layouts auf stabile Schlüssel umbenannt – \(describeModel())")
            }
            recoverLost(snap)   // z. B. nach einem Neustart des Macs: neue Fenster-IDs, Fenster liegen noch da
            return
        }
        if FileManager.default.fileExists(atPath: modelURL.path) { log("modell unlesbar – erschließe es aus den Fensterlagen") }
        var p = Planner(snap.scene(minWidths: minWidths, ignored: config.ignore), LayoutModel())
        p.adoptExisting(legacy: try? Data(contentsOf: legacyURL))
        model = p.model
        saveModel()
        log("modell erschlossen: \(describeModel())")
    }

    /// Sicherheitsnetz: Bildschirm ohne Modellfenster, aber Fenster an Spaltenplätzen → Modell daraus wiederherstellen
    func recoverLost(_ snap: Snapshot, only: Set<String>? = nil) {
        var p = planner(snap)
        let o = p.recoverLost(only: only)
        if o.model != model { commit(o, snap) }
    }

    func saveModel() { try? model.encoded().write(to: modelURL) }

    func describeModel() -> String {
        model.layouts.keys.sorted().compactMap { k in
            let L = model.layouts[k]!
            guard !L.ids.isEmpty else { return nil }
            let b = L.bounds.map { String(format: "%.3f", $0) }.joined(separator: "|")
            return "\(k) [\(b)] " + L.columns.map { $0.map { $0.map(String.init).joined(separator: "+") }.joined(separator: "/") }
                .map { $0.isEmpty ? "–" : $0 }.joined(separator: " ¦ ")
        }.joined(separator: "; ")
    }

    // MARK: Aktionen

    func describe(_ w: LiveWindow?) -> String {
        guard let w else { return "fw=–" }
        let f = w.model.frame
        return "fw=\(w.model.id) \(w.model.app) disp=\(w.model.display) x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h))"
            + (w.model.closable ? "" : " (ohne Schließen-Knopf)")
    }

    func planner(_ snap: Snapshot, focus: Int? = nil) -> Planner {
        Planner(snap.scene(minWidths: minWidths, ignored: config.ignore, focus: focus, windowMinWidths: session.windowMin), model)
    }

    /// Hotkey-Aktion: frische Momentaufnahme, auf dem Modell entscheiden, anwenden
    func run(_ action: String, focus: Int? = nil) {
        let t0 = CFAbsoluteTimeGetCurrent()
        log("event \(Event.key(action).logLine)")
        let snap = System.snapshot()
        if action.hasPrefix("focus-") {   // Fokus wechseln: das Modell bleibt, Fenster werden nicht bewegt
            let p = planner(snap, focus: focus)
            let target = p.focusTarget(String(action.dropFirst("focus-".count))).flatMap { snap.live($0) }
            log("\(action) \(describe((focus ?? snap.focusID).flatMap { snap.live($0) })) → " + (target.map { "\($0.model.app)#\($0.model.id)" } ?? "kein Fenster"))
            if let t = target { System.focus(t); focusHistory.focused(t.model.id) }
            return
        }
        if action == "fullscreen" {   // natives Vollbild: kein Platz im Modell, macOS macht den Rest
            let w = (focus ?? snap.focusID).flatMap { snap.live($0) }
            let on = w?.element.flatMap { System.toggleFullscreen($0) }
            log("fullscreen \(describe(w)) → " + (on.map { $0 ? "an" : "aus" } ?? "nicht möglich"))
            return
        }
        var p = planner(snap, focus: focus)
        if action == "swap" {   // Partner: das zuletzt fokussierte andere sichtbare Fenster
            let cur = focus ?? snap.focusID
            p.partner = focusHistory.ids.first { $0 != cur && snap.live($0) != nil }
        }
        let o = p.decide(action)
        log("\(action) \(describe((focus ?? snap.focusID).flatMap { snap.live($0) }))"
            + (p.partner.map { " ↔ \(describe(snap.live($0)))" } ?? ""))
        commit(o, snap)
        if !o.moves.isEmpty { log("  ↳ \(o.moves.count) Befehle in \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms") }
    }

    /// Ergebnis übernehmen: Modell speichern (bei Änderung), Notizen loggen, Fenster setzen
    func commit(_ o: Outcome, _ snap: Snapshot) {
        for n in o.notes { log("  · \(n)") }
        for e in o.events { log("event \(e.logLine)") }
        if o.model != model {
            model = o.model
            saveModel()
            log("  modell: \(describeModel())")
        }
        apply(o.moves, snap)
    }

    /// live: Vorschau beim Ziehen – nicht nachsetzen, nicht nachkontrollieren, nicht loggen
    func apply(_ moves: [Move], _ snap: Snapshot, live: Bool = false) {
        var targets: [(LiveWindow, AXUIElement, Rect)] = []
        var liveJobs: [(LiveWindow, AXUIElement, Rect)] = []
        let gens = session.sent(moves, now: now)
        for m in moves {
            guard let w = snap.live(m.id), let el = w.element else { if !live { log("  ✗ \(m) (Fenster ohne AX)") }; continue }
            if live { liveJobs.append((w, el, m.frame)); continue }
            let ok = System.setFrame(el, pid: w.pid, m.frame)
            log("  \(ok ? "→" : "✗") \(w.model.app) \(m)")
            targets.append((w, el, m.frame))
        }
        // Ghostty & Co. übernehmen eine Größenänderung gelegentlich nicht (z. B. beim Zeichnen):
        // bei geänderter Größe nach 80 ms einfach noch einmal setzen, statt auf die Nachkontrolle zu warten
        if live {
            // Vorschau: je App parallel (dann zählt nur die langsamste), innerhalb einer App nacheinander
            let groups = Dictionary(grouping: liveJobs, by: { $0.0.pid }).map(\.value)
            DispatchQueue.concurrentPerform(iterations: groups.count) { gi in
                for (w, el, r) in groups[gi] {
                    let o = w.model.frame
                    System.setFrameLight(el, r, moveToo: abs(o.x - r.x) > 0.5 || abs(o.y - r.y) > 0.5)
                }
            }
            return
        }
        let resized = targets.filter { abs($0.0.model.frame.w - $0.2.w) > Tol.minChange || abs($0.0.model.frame.h - $0.2.h) > Tol.minChange }
        if !resized.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                for (w, el, r) in resized where self.session.isCurrent(w.model.id, gen: gens[w.model.id] ?? -1) {
                    _ = System.setFrame(el, pid: w.pid, r)
                }
            }
        }
        verify(targets.map { ($0.0, $0.1, $0.2, gens[$0.0.model.id] ?? 0) }, retry: true)
    }

    /// Nachkontrolle nach 0,3 s: Apps verschlucken gelegentlich einen Rahmen (Ghostty) →
    /// einmal neu setzen; was danach noch abweicht (Mindestgröße, langsame App), loggen und
    /// den tatsächlichen Rahmen als Basis übernehmen
    func verify(_ targets: [(LiveWindow, AXUIElement, Rect, Int)], retry: Bool) {
        let current = targets.filter { session.isCurrent($0.0.model.id, gen: $0.3) }
        guard !current.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Session.verifyDelay) {
            let snap = System.snapshot()
            var again: [(LiveWindow, AXUIElement, Rect, Int)] = []
            for (w, el, r, gen) in current {
                let f = snap.live(w.model.id)?.model.frame
                let screen = snap.displays.first { $0.index == (snap.live(w.model.id)?.model.display ?? -1) }?.frame
                switch self.session.check(id: w.model.id, app: w.model.app, target: r, gen: gen, observed: f, retry: retry,
                                          now: self.now, screen: screen) {
                case .stale, .gone, .ok:
                    continue
                case let .retry(off):
                    self.log("  ↻ \(w.model.id) \(w.model.app) nicht übernommen (\(Int(off)) px) – setze erneut")
                    _ = System.setFrame(el, pid: w.pid, r)
                    again.append((w, el, r, gen))
                case let .deviates(off, learned):
                    if let f { self.log("  ≠ \(w.model.id) \(w.model.app) weicht \(Int(off)) px ab (x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h)))") }
                    if let l = learned {   // App lässt sich nicht schmaler machen: mit der gelernten Breite neu setzen
                        self.log("minw gelernt: \(w.model.app) \(Int(l)) px")
                        self.saveLearned()
                        if let m = self.planner(snap).target(of: w.model.id) { self.apply([m], snap) }
                    }
                }
            }
            self.verify(again, retry: false)
        }
    }

    // MARK: Abgleich (gebündelt: sofort laufen, danach einmal nachfassen)

    func scheduleReconcile(_ reason: String) {
        if reconcilePending { reconcileNeedsRerun = true; return }
        reconcilePending = true
        DispatchQueue.main.async { self.runReconcile(reason) }
    }

    func runReconcile(_ reason: String) {
        // an der Titelleiste gezogen: nach dem Loslassen sofort ablegen (nicht erst die Vorschau abwarten), dann abgleichen
        if drag?.kind == .move {
            if System.mouseDown {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.runReconcile(reason) }
                return
            }
            _ = finishMoveDrag()
        }
        // frühestens 0,5 s nach der letzten eigenen Verschiebung (Apps setzen Rahmen verzögert)
        let wait = session.reconcileWait(now: now)
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.runReconcile(reason) }
            return
        }
        if System.mouseDown {   // Fenster wird gezogen: nach dem Loslassen
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.runReconcile(reason) }
            return
        }
        reconcileNeedsRerun = false
        let endedEdge = endDrag()
        dragRejected = nil
        let snap = System.snapshot()
        refreshWatches(snap)
        noteDisplays(snap)
        unlearnNarrower(snap)
        var p = planner(snap)
        let input = session.reconcileInput(now: now)
        let wasOccupied = p.occupiedLayouts(previous: input.previous)
        let o = p.reconcile(previous: input.previous, settling: input.settling, baseline: input.baseline, touched: input.touched, apps: input.apps)
        if !o.moves.isEmpty || o.model != model { log("abgleich (\(reason))") }
        commit(o, snap)
        // Sicherheitsnetz nur für Layouts, die gerade alle sichtbaren Fenster verloren haben
        recoverLost(snap, only: wasOccupied.subtracting(planner(snap).occupiedLayouts()).subtracting(o.cleared))
        if let d = endedEdge {   // Vorschau-Fenster, die nicht an ihrem Soll stehen, nachsetzen
            let fix = d.settle(scene: scene(snap), model: model).filter { m in !o.moves.contains { $0.id == m.id } }
            if !fix.isEmpty { apply(fix, snap) }
        }
        // verschwundene Fenster: Fokus ggf. zurück (hört damit auf dieselben Signale wie der Reflow)
        windowsGone(Set(input.previous.keys).subtracting(snap.windows.map(\.model.id)), lastFrames: input.baseline)
        session.reconciled(snap.windows.map(\.model), moves: o.moves, settling: input.settling)
        reconcilePending = false
        if reconcileNeedsRerun { scheduleReconcile(reason + "+") }
    }

    // MARK: Ziehen mit der Maus (Kante oder Titelleiste), live – Entscheidungen in StapelwartCore/Drag

    let overlay = Overlay()
    var drag: Drag?
    /// Momentaufnahme vom Beginn des Ziehens (für die AX-Elemente)
    var dragSnap: Snapshot?
    /// Fenster, dessen Ziehen sich als Größenänderung herausgestellt hat: bis zum Loslassen kein Verschieben
    var dragRejected: Int?
    var dragTickPending = false
    var dragMillis = 0.0

    func scene(_ snap: Snapshot, focus: Int? = nil) -> Scene {
        snap.scene(minWidths: minWidths, ignored: config.ignore, focus: focus, windowMinWidths: session.windowMin)
    }

    /// Momentaufnahme mit den Rahmen, die das Ziehen fortgeschrieben hat (für das Setzen der Vorschau)
    func withDragFrames(_ snap: Snapshot, _ d: Drag) -> Snapshot {
        var s = snap
        for i in s.windows.indices {
            if let w = d.scene.windows.first(where: { $0.id == s.windows[i].model.id }) {
                s.windows[i].model.frame = w.frame
                s.windows[i].model.display = w.display
            }
        }
        return s
    }

    /// Kante gezogen: höchstens alle 20 ms Geschwister und Nachbarn nachziehen
    func scheduleLiveDrag(_ id: Int) {
        guard !dragTickPending else { return }
        if let d = drag, d.id != id || d.kind != .edge { return }
        dragTickPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            self.dragTickPending = false
            guard System.mouseDown else { self.endDrag(); return }   // losgelassen: der Abgleich übernimmt
            if self.drag == nil {
                let snap = System.snapshot()
                guard let d = Drag.edge(id, scene: self.scene(snap)) else { return }
                self.drag = d
                self.dragSnap = snap
            }
            self.dragTick()
        }
    }

    /// Titelleiste gezogen: alle 30 ms nachsehen, über welcher Spalte der Zeiger steht, und dort schon Platz machen.
    /// Abgelegt wird beim Abgleich nach dem Loslassen.
    func scheduleMoveDrag(_ id: Int) {
        guard drag == nil, dragRejected != id else { return }
        let snap = System.snapshot()
        guard let d = Drag.move(id, scene: scene(snap), model: model, baseline: session.baseline[id]) else {
            dragRejected = id
            return
        }
        drag = d
        dragSnap = snap
        moveTick()
    }

    func moveTick() {
        guard let d = drag, d.kind == .move, System.mouseDown else { return }   // losgelassen: der Abgleich legt ab
        dragTick()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.moveTick() }
    }

    /// ein Takt: frischen Rahmen und Zeiger an Drag geben, Vorschau setzen, Platzhalter zeigen
    func dragTick() {
        guard var d = drag, let snap = dragSnap else { return }
        let t0 = now
        let before = withDragFrames(snap, d)
        let el = snap.live(d.id)?.element
        let pt = System.pointer
        // Escape beim Ziehen an der Titelleiste: Ablagezonen aus, das Fenster wird frei
        if d.kind == .move, !d.floating, System.escapeDown {
            let esc = d.escape(model: model) { r in
                guard let el else { return nil }
                System.setFrameLight(el, r, moveToo: false)
                return System.frame(el)
            }
            log("gezogen \(describe(snap.live(d.id))): Escape → frei")
            if !esc.live.isEmpty { apply(esc.live, before, live: true) }
            overlay.hide()
            drag = d
            return
        }
        let step = d.tick(frame: el.flatMap { System.frame($0) }, pointer: (pt.x, pt.y), model: model,
                          baseline: session.baseline[d.id], dragResize: d.kind == .move && config.dragResize && el != nil) { r in
            guard let el else { return nil }
            System.setFrameLight(el, r, moveToo: false)
            return System.frame(el)
        }
        if !step.live.isEmpty { apply(step.live, before, live: true) }
        if d.kind == .move {
            if let r = step.placeholder, !step.cancelled { overlay.show(r) } else { overlay.hide() }
        }
        if step.cancelled {
            drag = nil
            dragRejected = d.id
            return
        }
        drag = d
        dragMillis += (now - t0) * 1000
    }

    /// Ende eines Kantenzugs (der Abgleich übernimmt die Grenze); liefert den Zug fürs Nachsetzen nach dem Abgleich
    @discardableResult
    func endDrag() -> Drag? {
        guard let d = drag, d.kind == .edge else { return nil }
        if d.steps > 0 { log("kante live: \(d.steps) Schritte, Ø \(Int(dragMillis / Double(d.steps))) ms") }
        drag = nil
        dragSnap = nil
        dragMillis = 0
        return d
    }

    /// nach dem Loslassen (Titelleiste): das Fenster dort einsortieren, wo der Zeiger steht. true = es wurde gezogen
    func finishMoveDrag() -> Bool {
        guard let d = drag, d.kind == .move else { return false }
        drag = nil
        dragSnap = nil
        overlay.hide()
        let snap = System.snapshot()
        let pt = System.pointer
        guard let (o, placed) = d.drop(scene: scene(snap), model: model, pointer: (pt.x, pt.y)) else { return false }
        log("gezogen \(describe(snap.live(d.id))) → " + (placed ? "abgelegt" : d.floating ? "frei (Escape)" : "kein Spaltenlayout, frei")
            + (d.steps > 0 ? " (\(d.steps) Vorschauen)" : ""))
        commit(o, snap)
        if placed { session.touched.remove(d.id) }
        return true
    }

    /// neues Fenster: kurz warten (Rahmen steht noch nicht), dann einsortieren
    func handleNewWindow(_ id: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let snap = System.snapshot()
            // je Fenster nur einmal (AX- und Fensterserver-Ereignis kommen beide); nur echte App-Fenster,
            // ignore/ignore-new haben Vorrang; Fenster im Modell (wieder eingeblendet) regelt der Abgleich
            guard !self.handledNew.contains(id), !self.model.contains(id), let w = snap.live(id), w.model.standard, w.model.closable,
                  !self.config.ignoreNew.contains(w.model.app), !self.config.ignore.contains(w.model.app) else { return }
            self.log("event \(Event.appeared(id: id, app: w.model.app).logLine)")
            guard w.model.resizable else {   // Kopier-/Fortschrittsfenster: bleibt frei, auch bei place
                self.handledNew.insert(id)
                self.log("neu \(self.describe(w)) – Größe nicht änderbar, bleibt frei")
                return
            }
            self.handledNew.insert(id)
            // Standardplatz aus der Config (place <App> <Aktion>) nur fürs erste Fenster der App, sonst die allgemeine Regel
            let others = snap.windows.contains { $0.model.app == w.model.app && $0.model.id != id && $0.model.standard && $0.model.closable }
            let external = snap.displays.contains { $0.uuid != snap.builtinUUID }
            let action = self.config.placement(for: w.model.app, otherWindowsOpen: others, externalScreen: external)
            if snap.excluded.contains(w.model.display) {
                self.rescueFromExcluded(w, snap, action: action)
                return
            }
            var p = self.planner(snap, focus: id)
            p.placing = action != "new"
            let o = p.decide(action)
            if !o.moves.isEmpty || o.model != self.model {
                self.log("neu \(self.describe(w))" + (action == "new" ? "" : " → place \(action)"))
                self.commit(o, snap)
            }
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
        case kAXFocusedWindowChangedNotification:
            if let id = System.windowID(el) { focusHistory.focused(id) }
            scheduleReconcile(note.replacingOccurrences(of: "AX", with: ""))
        case kAXWindowCreatedNotification:
            if let id = System.windowID(el) { handleNewWindow(id) }
            scheduleReconcile("neu")
        case kAXUIElementDestroyedNotification:
            scheduleReconcile("zu")
        case kAXWindowMiniaturizedNotification:
            if let id = System.windowID(el) { emitHidden(id) }
            scheduleReconcile(note.replacingOccurrences(of: "AX", with: ""))
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            guard let id = System.windowID(el) else { scheduleReconcile("Rahmen"); return }
            guard session.reported(id, now: now) else { return }   // eigene Verschiebung
            // eigene Zielgröße beim Ziehen an der Titelleiste ist kein Kantenziehen
            if note == kAXWindowResizedNotification && System.mouseDown && model.contains(id) && !(drag?.kind == .move && drag?.id == id) { scheduleLiveDrag(id) }
            if note == kAXWindowMovedNotification && System.mouseDown { scheduleMoveDrag(id) }
            scheduleReconcile(note.replacingOccurrences(of: "AX", with: ""))
        default:
            scheduleReconcile(note.replacingOccurrences(of: "AX", with: ""))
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
            self.scheduleReconcile("App beendet")
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { n in
                // App versteckt (Cmd+H): die Momentaufnahme enthält die Fenster nicht mehr (nur On-Screen),
                // deshalb zählt die Buchführung – zuletzt bekannte App je Fenster plus Sichtbarkeit beim
                // letzten Abgleich. Ein Fenster, das schon unsichtbar war (anderer Space, minimiert), zählt
                // nicht mit: es war nicht auf dem Bildschirm, als die App versteckt wurde.
                if name == NSWorkspace.didHideApplicationNotification,
                   let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   let visibleName = app.localizedName {
                    for (id, appName) in self.session.apps where appName == visibleName && self.session.previous[id] != nil {
                        self.emitHidden(id, app: appName)
                    }
                }
                // Space-Wechsel (auch Sperren/Entsperren): Fenster gleiten noch herein – erst danach abgleichen,
                // sonst werden Zwischenlagen zu Basisrahmen
                if name == NSWorkspace.didActivateApplicationNotification { self.noteFocus() }
                if name == NSWorkspace.activeSpaceDidChangeNotification {
                    self.lastSpaceChange = self.now
                    self.session.spaceChanged(now: self.now)
                }
                self.scheduleReconcile(name.rawValue)
            }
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
        case 803, 804, 816: scheduleReconcile("sls \(type)")
        case 811: handleNewWindow(Int(wid))
        default: break
        }
    }

    /// Fenster als ausgeblendet protokolliert (minimiert oder App versteckt): reines Ereignis fürs Log,
    /// die Abgleich-Logik lässt es unberührt. Nur precise Signale (AX-Miniaturisierung, Workspace-Hide) –
    /// der häufige SLS-816 «unsichtbar» ist zu verrauscht (Tab-Wechsel, Space-Wechsel, Verdeckung).
    func emitHidden(_ id: Int, app: String? = nil) {
        let name = app ?? System.snapshot().live(id)?.model.app ?? session.apps[id] ?? "?"
        log("event \(Event.hidden(id: id, app: name).logLine)")
    }
}
