import AppKit
import ApplicationServices
import Carbon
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
    /// eigene Verschiebungen: Fenster-ID → Zeitpunkt; deren AX-Ereignisse (verschoben/Größe)
    /// eine Sekunde ignorieren, sonst rennt der Abgleich gegen langsame Apps (Spotify, Finder)
    var movedByUs: [Int: CFAbsoluteTime] = [:]
    var lastApply: CFAbsoluteTime = 0
    /// laufende Nummer der letzten Verschiebung je Fenster: die Nachkontrolle einer älteren
    /// Verschiebung darf ein inzwischen neu gesetztes Fenster nicht auf ihr altes Ziel zurücksetzen
    var moveGen: [Int: Int] = [:]
    var genCounter = 0
    var reconcileNeedsRerun = false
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
                    self.log("dump \(w.model.id) \(w.model.app) disp=\(w.model.display) \(Int(f.x)),\(Int(f.y)) \(Int(f.w))×\(Int(f.h)) std=\(w.model.standard) close=\(w.model.closable)")
                }
                self.log("dump modell: \(self.describeModel())")
                return
            }
            let parts = o.split(separator: " ").map(String.init)
            if let a = parts.first, Planner.actions.contains(a) { self.run(a, focus: parts.count > 1 ? Int(parts[1]) : nil) }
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
        let snap = System.snapshot()
        refreshWatches(snap)
        loadModel(snap)
        for w in snap.windows { baseline[w.model.id] = w.model.frame }
        remember(snap)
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
        log("config geladen: \(config.hotkeys.count) Hotkeys, minw \(config.minWidths), ignore \(config.ignore.sorted()), ignore-new \(config.ignoreNew.sorted()), manage-floating \(config.manageFloating.sorted())")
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
    @discardableResult
    func learnMinWidth(_ app: String, _ w: Double) -> Bool {
        guard config.minWidths[app] == nil, w > (learned[app] ?? 0) + 1 else { return false }
        learned[app] = w.rounded()
        if let d = try? JSONSerialization.data(withJSONObject: learned, options: [.sortedKeys]) { try? d.write(to: learnedURL) }
        log("minw gelernt: \(app) \(Int(w)) px")
        return true
    }

    /// Nutzer zieht ein Fenster schmaler als seine gelernte Mindestbreite (Finder blendet dann die Sidebar aus):
    /// der gelernte Wert war zu hoch → auf die beobachtete Breite senken
    func unlearnNarrower(_ snap: Snapshot) {
        var changed = false
        for w in snap.windows {
            let app = w.model.app
            guard config.minWidths[app] == nil, let l = learned[app], w.model.frame.w < l - 1 else { continue }
            learned[app] = w.model.frame.w.rounded()
            changed = true
            log("minw gesenkt: \(app) \(Int(l)) → \(Int(w.model.frame.w)) px (schmaler gezogen)")
        }
        if changed, let d = try? JSONSerialization.data(withJSONObject: learned, options: [.sortedKeys]) { try? d.write(to: learnedURL) }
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
    func recoverLost(_ snap: Snapshot) {
        var p = planner(snap)
        let o = p.recoverLost()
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

    /// zuletzt bestätigter Rahmen je Fenster: Abweichungen davon sind Nutzeränderungen
    var baseline: [Int: Rect] = [:]
    /// Fenster mit gemeldeter Rahmenänderung (nicht von uns) seit dem letzten Abgleich
    var touched: Set<Int> = []
    /// beim letzten Abgleich sichtbare Fenster → Bildschirm
    var lastSeen: [Int: Int] = [:]

    func remember(_ snap: Snapshot) {
        lastSeen = Dictionary(snap.windows.map { ($0.model.id, $0.model.display) }, uniquingKeysWith: { a, _ in a })
    }

    var settling: Set<Int> {
        let now = CFAbsoluteTimeGetCurrent()
        return Set(movedByUs.filter { now - $0.value < 1.0 }.keys)
    }

    // MARK: Aktionen

    func describe(_ w: LiveWindow?) -> String {
        guard let w else { return "fw=–" }
        let f = w.model.frame
        return "fw=\(w.model.id) \(w.model.app) disp=\(w.model.display) x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h))"
            + (w.model.closable ? "" : " (ohne Schließen-Knopf)")
    }

    func planner(_ snap: Snapshot, focus: Int? = nil) -> Planner {
        Planner(snap.scene(minWidths: minWidths, ignored: config.ignore, focus: focus), model)
    }

    /// Hotkey-Aktion: frische Momentaufnahme, auf dem Modell entscheiden, anwenden
    func run(_ action: String, focus: Int? = nil) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let snap = System.snapshot()
        if action == "fullscreen" {   // natives Vollbild: kein Platz im Modell, macOS macht den Rest
            let w = (focus ?? snap.focusID).flatMap { snap.live($0) }
            let on = w?.element.flatMap { System.toggleFullscreen($0) }
            log("fullscreen \(describe(w)) → " + (on.map { $0 ? "an" : "aus" } ?? "nicht möglich"))
            return
        }
        var p = planner(snap, focus: focus)
        let o = p.decide(action)
        log("\(action) \(describe((focus ?? snap.focusID).flatMap { snap.live($0) }))")
        commit(o, snap)
        if !o.moves.isEmpty { log("  ↳ \(o.moves.count) Befehle in \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms") }
    }

    /// Ergebnis übernehmen: Modell speichern (bei Änderung), Notizen loggen, Fenster setzen
    func commit(_ o: Outcome, _ snap: Snapshot) {
        for n in o.notes { log("  · \(n)") }
        if o.model != model {
            model = o.model
            saveModel()
            log("  modell: \(describeModel())")
        }
        apply(o.moves, snap)
    }

    /// live: Vorschau beim Ziehen – nicht nachsetzen, nicht nachkontrollieren, nicht loggen
    func apply(_ moves: [Move], _ snap: Snapshot, live: Bool = false) {
        let now = CFAbsoluteTimeGetCurrent()
        if !moves.isEmpty { lastApply = now }
        var targets: [(LiveWindow, AXUIElement, Rect)] = []
        var liveJobs: [(LiveWindow, AXUIElement, Rect)] = []
        var gens: [Int: Int] = [:]
        for m in moves {
            movedByUs[m.id] = now
            genCounter += 1; moveGen[m.id] = genCounter; gens[m.id] = genCounter
            baseline[m.id] = m.frame
            lastSeen[m.id] = m.display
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
    /// einmal neu setzen; was danach noch abweicht (Mindestgröße, langsame App), loggen und
    /// den tatsächlichen Rahmen als Basis übernehmen
    func verify(_ targets: [(LiveWindow, AXUIElement, Rect, Int)], retry: Bool) {
        let current = targets.filter { moveGen[$0.0.model.id] == $0.3 }
        guard !current.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let now = System.snapshot()
            var again: [(LiveWindow, AXUIElement, Rect, Int)] = []
            for (w, el, r, gen) in current {
                guard self.moveGen[w.model.id] == gen else { continue }          // inzwischen neu gesetzt
                guard let f = now.live(w.model.id)?.model.frame else { continue }   // inzwischen zu/ausgeblendet
                self.baseline[w.model.id] = f
                let off = max(abs(f.x - r.x), abs(f.y - r.y), abs(f.w - r.w), abs(f.h - r.h))
                guard off > 40 else { continue }
                if retry {
                    self.log("  ↻ \(w.model.id) \(w.model.app) nicht übernommen (\(Int(off)) px) – setze erneut")
                    self.movedByUs[w.model.id] = CFAbsoluteTimeGetCurrent()
                    _ = System.setFrame(el, pid: w.pid, r)
                    again.append((w, el, r, gen))
                } else {
                    self.log("  ≠ \(w.model.id) \(w.model.app) weicht \(Int(off)) px ab (x=\(Int(f.x)) y=\(Int(f.y)) w=\(Int(f.w)) h=\(Int(f.h)))")
                    if f.w > r.w + 8, self.learnMinWidth(w.model.app, f.w) {   // App lässt sich nicht schmaler machen
                        // mit der gelernten Breite neu setzen (bündig am Rand)
                        if let m = self.planner(now).target(of: w.model.id) { self.apply([m], now) }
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
        if moveDrag != nil {
            if System.mouseDown {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.runReconcile(reason) }
                return
            }
            _ = finishMoveDrag()
        }
        // frühestens 0,5 s nach der letzten eigenen Verschiebung (Apps setzen Rahmen verzögert)
        let wait = lastApply + 0.5 - CFAbsoluteTimeGetCurrent()
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.runReconcile(reason) }
            return
        }
        if System.mouseDown {   // Fenster wird gezogen: nach dem Loslassen
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.runReconcile(reason) }
            return
        }
        reconcileNeedsRerun = false
        endLiveDrag()
        moveDragRejected = nil
        let snap = System.snapshot()
        refreshWatches(snap)
        unlearnNarrower(snap)
        var p = planner(snap)
        let busy = settling
        let o = p.reconcile(previous: lastSeen, settling: busy, baseline: baseline, touched: touched)
        touched = []
        if !o.moves.isEmpty || o.model != model { log("abgleich (\(reason))") }
        commit(o, snap)
        recoverLost(snap)
        // was nicht bewegt wurde und nicht unterwegs ist, gilt so, wie es jetzt liegt
        let moved = Set(o.moves.map(\.id))
        for w in snap.windows where !moved.contains(w.model.id) && !busy.contains(w.model.id) { baseline[w.model.id] = w.model.frame }
        remember(snap)
        for m in o.moves { lastSeen[m.id] = m.display }
        reconcilePending = false
        if reconcileNeedsRerun { scheduleReconcile(reason + "+") }
    }

    // MARK: Kante ziehen, live

    var liveDragPending = false
    /// Momentaufnahme vom Beginn des Ziehens; je Schritt wird nur der Rahmen des gezogenen Fensters neu gelesen
    var dragSnap: Snapshot?
    var dragID: Int?
    var dragSteps = 0, dragMillis = 0.0

    /// während die Maustaste gedrückt ist, höchstens alle 20 ms Geschwister und Nachbarn nachziehen
    func scheduleLiveDrag(_ id: Int) {
        guard !liveDragPending else { return }
        liveDragPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            self.liveDragPending = false
            guard System.mouseDown else { self.endLiveDrag(); return }   // losgelassen: der Abgleich übernimmt
            let t0 = CFAbsoluteTimeGetCurrent()
            if self.dragID != id || self.dragSnap == nil { self.dragSnap = System.snapshot(); self.dragID = id }
            guard var snap = self.dragSnap, let i = snap.windows.firstIndex(where: { $0.model.id == id }),
                  let el = snap.windows[i].element, let f = System.frame(el) else { return }
            snap.windows[i].model.frame = f
            var p = self.planner(snap)
            if let o = p.dragPreview(id, baseline: self.baseline[id]), !o.moves.isEmpty {
                self.apply(o.moves, snap, live: true)
                for m in o.moves { if let j = snap.windows.firstIndex(where: { $0.model.id == m.id }) { snap.windows[j].model.frame = m.frame } }
            }
            self.dragSnap = snap
            self.dragSteps += 1
            self.dragMillis += (CFAbsoluteTimeGetCurrent() - t0) * 1000
        }
    }

    func endLiveDrag() {
        if dragSteps > 0 { log("kante live: \(dragSteps) Schritte, Ø \(Int(dragMillis / Double(dragSteps))) ms") }
        dragSnap = nil; dragID = nil; dragSteps = 0; dragMillis = 0
    }

    // MARK: Fenster an der Titelleiste ziehen, live

    struct MoveDrag {
        var id: Int
        /// Momentaufnahme vom Beginn des Ziehens; Rahmen der nachgezogenen Fenster werden darin fortgeschrieben
        var snap: Snapshot
        /// Modell der zuletzt gezeigten Vorschau
        var shown: LayoutModel?
        var steps = 0
    }
    var moveDrag: MoveDrag?
    /// Fenster, dessen Ziehen sich als Größenänderung herausgestellt hat (Kante links/oben): bis zum Loslassen kein Verschieben
    var moveDragRejected: Int?

    /// Spaltenfenster wird bei gedrückter Maustaste verschoben: alle 30 ms nachsehen, über welcher Spalte der
    /// Zeiger steht, und dort schon Platz machen. Abgelegt wird beim Abgleich nach dem Loslassen.
    func scheduleMoveDrag(_ id: Int) {
        guard moveDrag == nil, moveDragRejected != id, dragID == nil, model.contains(id) else { return }
        let snap = System.snapshot()
        guard let w = snap.live(id), let base = baseline[id] else { return }
        // nur echtes Verschieben: Größe unverändert (eine links/oben gezogene Kante verschiebt das Fenster auch)
        guard abs(w.model.frame.w - base.w) <= 2, abs(w.model.frame.h - base.h) <= 2 else { moveDragRejected = id; return }
        moveDrag = MoveDrag(id: id, snap: snap)
        moveDragTick()
    }

    func moveDragTick() {
        guard var d = moveDrag, System.mouseDown else { return }   // losgelassen: der Abgleich legt ab
        if let i = d.snap.windows.firstIndex(where: { $0.model.id == d.id }), let el = d.snap.windows[i].element,
           let f = System.frame(el) {
            let o = d.snap.windows[i].model.frame
            if abs(f.w - o.w) > 2 || abs(f.h - o.h) > 2 {   // doch eine Größenänderung: Vorschau zurücknehmen
                moveDrag = nil; moveDragRejected = d.id
                if let shown = d.shown {
                    let p = planner(d.snap)
                    let vis: (Int, Int) -> Bool = { id, disp in d.snap.live(id)?.model.display == disp }
                    apply(p.restore(from: shown, vis).filter { $0.id != d.id }, d.snap, live: true)
                }
                return
            }
            d.snap.windows[i].model.frame = f
        }
        let pt = System.pointer
        var p = planner(d.snap)
        if let (o, _) = p.dragMove(d.id, x: pt.x, y: pt.y, shown: d.shown, drop: false), o.model != (d.shown ?? model) {
            apply(o.moves, d.snap, live: true)
            for m in o.moves {
                if let j = d.snap.windows.firstIndex(where: { $0.model.id == m.id }) { d.snap.windows[j].model.frame = m.frame }
            }
            d.shown = o.model
            d.steps += 1
        }
        moveDrag = d
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.moveDragTick() }
    }

    /// nach dem Loslassen: das gezogene Fenster dort einsortieren, wo der Zeiger steht. true = es wurde gezogen
    func finishMoveDrag() -> Bool {
        guard let d = moveDrag else { return false }
        moveDrag = nil
        let snap = System.snapshot()
        let pt = System.pointer
        var p = planner(snap)
        guard let (o, placed) = p.dragMove(d.id, x: pt.x, y: pt.y, shown: d.shown, drop: true) else { return false }
        log("gezogen \(describe(snap.live(d.id))) → " + (placed ? "abgelegt" : "kein Spaltenlayout, frei")
            + (d.steps > 0 ? " (\(d.steps) Vorschauen)" : ""))
        commit(o, snap)
        if placed { touched.remove(d.id) }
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
            self.handledNew.insert(id)
            // Standardplatz aus der Config (place <App> <Aktion>), sonst die allgemeine Regel
            let action = self.config.placements[w.model.app] ?? "new"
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
        case kAXWindowCreatedNotification:
            if let id = System.windowID(el) { handleNewWindow(id) }
            scheduleReconcile("neu")
        case kAXUIElementDestroyedNotification:
            scheduleReconcile("zu")
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            guard let id = System.windowID(el) else { scheduleReconcile("Rahmen"); return }
            if let t = movedByUs[id], CFAbsoluteTimeGetCurrent() - t < 1.0 { return }
            touched.insert(id)
            if note == kAXWindowResizedNotification && System.mouseDown && model.contains(id) { scheduleLiveDrag(id) }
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
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                // Space-Wechsel (auch Sperren/Entsperren): Fenster gleiten noch herein – erst danach abgleichen,
                // sonst werden Zwischenlagen zu Basisrahmen
                if name == NSWorkspace.activeSpaceDidChangeNotification {
                    self.lastApply = max(self.lastApply, CFAbsoluteTimeGetCurrent() + 0.3)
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
}
