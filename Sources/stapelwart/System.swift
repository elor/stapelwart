import AppKit
import ApplicationServices
import ColorSync
import StapelwartCore

// MARK: Private Schnittstellen (SkyLight / AX), wie yabai und alt-tab sie nutzen

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ wid: UnsafeMutablePointer<CGWindowID>) -> AXError

@_silgen_name("SLSMainConnectionID")
func SLSMainConnectionID() -> Int32

typealias SLSNotifyProc = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void

@_silgen_name("SLSRegisterConnectionNotifyProc")
func SLSRegisterConnectionNotifyProc(_ cid: Int32, _ handler: SLSNotifyProc, _ event: UInt32, _ context: UnsafeMutableRawPointer?) -> Int32

@_silgen_name("SLSRequestNotificationsForWindows")
func SLSRequestNotificationsForWindows(_ cid: Int32, _ windows: UnsafePointer<UInt32>, _ count: Int32) -> Int32

@_silgen_name("SLSCopyManagedDisplaySpaces")
func SLSCopyManagedDisplaySpaces(_ cid: Int32) -> Unmanaged<CFArray>?

@_silgen_name("SLSManagedDisplayGetCurrentSpace")
func SLSManagedDisplayGetCurrentSpace(_ cid: Int32, _ displayUUID: CFString) -> UInt64

// MARK: Momentaufnahme

/// Ein sichtbares Fenster mit frischem AX-Element (nie über Aufrufe hinweg gemerkt)
struct LiveWindow {
    var model: Window
    var pid: pid_t
    var element: AXUIElement?
    var title: String
}

struct Snapshot {
    var displays: [Display]
    var spaces: [Space]
    var windows: [LiveWindow]
    var focusID: Int?
    var builtinUUID: String
    /// alle existierenden Fenster-IDs (auch ausgeblendete, minimierte, andere Spaces)
    var existing: Set<Int>
    /// alle Bildschirme, auch die ausgeschlossenen (ignore-display); `displays` enthält nur die verwalteten
    var allDisplays: [Display] = []
    /// Indizes der ausgeschlossenen Bildschirme (ihre Fenster behalten diesen Index, liegen also „nirgends“)
    var excluded: Set<Int> = []
    /// aktueller Space je ausgeschlossenem Bildschirm: ID und ob er ein Vollbild-Space ist
    var excludedSpaces: [Int: (id: UInt64, fullscreen: Bool)] = [:]

    func live(_ id: Int) -> LiveWindow? { windows.first { $0.model.id == id } }

    func scene(minWidths: [String: Double], ignored: Set<String>, focus: Int? = nil, windowMinWidths: [Int: Double] = [:]) -> Scene {
        var s = Scene(displays: displays, spaces: spaces, windows: windows.map(\.model), focusID: focus ?? focusID,
                      builtinUUID: builtinUUID, minWidths: minWidths, ignored: ignored, existing: existing)
        s.windowMinWidths = windowMinWidths
        return s
    }
}

enum System {
    static let cid = SLSMainConnectionID()
    static let ownPID = ProcessInfo.processInfo.processIdentifier
    /// Apps aus `manage-floating`: auch ihre schwebenden Fenster (Ebene 1–3) gehören in die Momentaufnahme
    static var floatingApps: Set<String> = []
    /// `ignore-display`: diese Bildschirme kommen nicht in die Momentaufnahme fürs Layout
    static var ignoreDisplays: [DisplayRule] = []
    /// AirPlay-Erkennung je UUID (IORegistry nur einmal je Bildschirm lesen)
    static var airplayCache: [String: Bool] = [:]

    /// Physisch angeschlossene Bildschirme stehen in der IORegistry mit Hersteller- und Produktnummer
    /// (DisplayAttributes/ProductAttributes, Apple Silicon); ein externer Bildschirm ohne solchen Eintrag ist virtuell
    /// (AirPlay, Sidecar). Findet sich gar kein Eintrag (Intel), gilt nichts als AirPlay.
    static func isAirPlay(_ did: CGDirectDisplayID, uuid u: String) -> Bool {
        if let v = airplayCache[u] { return v }
        var physical: [(Int, Int)] = []
        var it: io_iterator_t = 0
        if IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS {
            defer { IOObjectRelease(it) }
            var e = IOIteratorNext(it)
            while e != 0 {
                if let attrs = IORegistryEntryCreateCFProperty(e, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any], let pa = attrs["ProductAttributes"] as? [String: Any],
                   let v = (pa["LegacyManufacturerID"] as? NSNumber)?.intValue, let m = (pa["ProductID"] as? NSNumber)?.intValue {
                    physical.append((v, m))
                }
                IOObjectRelease(e)
                e = IOIteratorNext(it)
            }
        }
        let v = Int(CGDisplayVendorNumber(did)), m = Int(CGDisplayModelNumber(did))
        let result = !physical.isEmpty && !physical.contains { $0.0 == v && $0.1 == m }
        airplayCache[u] = result
        return result
    }

    static func axAttr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    static func windowID(_ el: AXUIElement) -> Int? {
        var wid: CGWindowID = 0
        return _AXUIElementGetWindow(el, &wid) == .success && wid != 0 ? Int(wid) : nil
    }

    static func appElement(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)   // hängende Apps blockieren nicht lange
        return app
    }

    static func uuid(_ id: CGDirectDisplayID) -> String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, u) as String
    }

    static func snapshot() -> Snapshot {
        // stabile Space-Schlüssel: Bildschirm-UUID + Nummer des Schreibtischs (Vollbild-Spaces zählen nicht mit)
        var stable: [UInt64: String] = [:], fullscreenSpaces: Set<UInt64> = []
        if let arr = SLSCopyManagedDisplaySpaces(cid)?.takeRetainedValue() as? [[String: Any]] {
            for d in arr {
                guard let uuid = d["Display Identifier"] as? String, uuid != "Main", let sps = d["Spaces"] as? [[String: Any]] else { continue }
                var n = 0
                for s in sps where (s["type"] as? Int ?? 0) == 4 {
                    if let id = (s["id64"] as? NSNumber)?.uint64Value ?? (s["ManagedSpaceID"] as? NSNumber)?.uint64Value { fullscreenSpaces.insert(id) }
                }
                for s in sps where (s["type"] as? Int ?? 0) == 0 {
                    n += 1
                    if let id = (s["id64"] as? NSNumber)?.uint64Value ?? (s["ManagedSpaceID"] as? NSNumber)?.uint64Value {
                        stable[id] = "\(uuid)#\(n)"
                    }
                }
            }
        }

        // Bildschirme: nutzbare Fläche (visibleFrame) in Koordinaten oben links
        let mainH = CGDisplayBounds(CGMainDisplayID()).height
        var displays: [Display] = [], spaces: [Space] = [], fulls: [(Int, CGRect)] = []
        var builtin = ""
        for (i, s) in NSScreen.screens.enumerated() {
            guard let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let did = CGDirectDisplayID(num.uint32Value)
            let u = uuid(did)
            if CGDisplayIsBuiltin(did) != 0 { builtin = u }
            let vf = s.visibleFrame
            let usable = Rect(x: vf.minX, y: mainH - vf.maxY, w: vf.width, h: vf.height)
            let builtinHere = CGDisplayIsBuiltin(did) != 0
            let mm = CGDisplayScreenSize(did)
            let inches = mm.width > 0 ? (mm.width * mm.width + mm.height * mm.height).squareRoot() / 25.4 : 0
            let px = Double(CGDisplayCopyDisplayMode(did)?.pixelWidth ?? Int(CGDisplayPixelsWide(did)))
            let dpi = mm.width > 0 ? px / (mm.width / 25.4) : 0
            displays.append(Display(index: i + 1, uuid: u, frame: usable, name: s.localizedName, inches: inches, dpi: dpi,
                                    airplay: !builtinHere && isAirPlay(did, uuid: u)))
            fulls.append((i + 1, CGDisplayBounds(did)))
            let sid = SLSManagedDisplayGetCurrentSpace(cid, u as CFString)
            spaces.append(Space(id: sid, display: i + 1, visible: true, key: stable[sid], fullscreen: fullscreenSpaces.contains(sid)))
        }

        func displayOf(_ r: CGRect) -> Int {
            let c = CGPoint(x: r.midX, y: r.midY)
            if let d = fulls.first(where: { $0.1.contains(c) }) { return d.0 }
            return fulls.max { $0.1.intersection(r).area < $1.1.intersection(r).area }?.0 ?? 1
        }

        // Fenster: was macOS wirklich zeigt (Layer 0), AX-Elemente frisch je App
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var axByPID: [pid_t: [Int: AXUIElement]] = [:]
        var windows: [LiveWindow] = []
        for w in info {
            let layer = w[kCGWindowLayer as String] as? Int ?? -1
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            guard layer == 0 || (1...3).contains(layer) && floatingApps.contains(owner),
                  let id = w[kCGWindowNumber as String] as? Int,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  ((w[kCGWindowAlpha as String] as? Double) ?? 1) > 0,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: bd), b.width > 1, b.height > 1 else { continue }
            if axByPID[pid] == nil {
                var map: [Int: AXUIElement] = [:]
                if let els: [AXUIElement] = axAttr(appElement(pid), kAXWindowsAttribute) {
                    for el in els { if let wid = windowID(el) { map[wid] = el } }
                }
                axByPID[pid] = map
            }
            let el = axByPID[pid]?[id]
            let subrole: String? = el.flatMap { axAttr($0, kAXSubroleAttribute) }
            let full: Bool = el.flatMap { axAttr($0, "AXFullScreen") } ?? false
            let title: String = el.flatMap { axAttr($0, kAXTitleAttribute) } ?? ""
            let closable = el.map { e -> Bool in
                var v: CFTypeRef?
                return AXUIElementCopyAttributeValue(e, kAXCloseButtonAttribute as CFString, &v) == .success && v != nil
            } ?? false
            // Größe nicht änderbar (Kopierfenster u. ä.); unbekannt zählt als änderbar
            let resizable = el.map { e -> Bool in
                var settable = DarwinBoolean(true)
                return AXUIElementIsAttributeSettable(e, kAXSizeAttribute as CFString, &settable) != .success || settable.boolValue
            } ?? true
            let model = Window(id: id, app: w[kCGWindowOwnerName as String] as? String ?? "",
                               display: displayOf(b), frame: Rect(x: b.minX, y: b.minY, w: b.width, h: b.height),
                               visible: true, standard: subrole == (kAXStandardWindowSubrole as String),
                               nativeFullscreen: full, closable: closable, resizable: resizable)
            windows.append(LiveWindow(model: model, pid: pid, element: el, title: title))
        }
        let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        let existing = Set(all.compactMap { $0[kCGWindowNumber as String] as? Int })
        // ignore-display: Bildschirm und seine Spaces fallen weg; seine Fenster bleiben mit ihrem Index (liegen „nirgends“)
        let excluded = DisplayRule.excluded(displays, by: ignoreDisplays)
        var exSpaces: [Int: (id: UInt64, fullscreen: Bool)] = [:]
        for sp in spaces where excluded.contains(sp.display) { exSpaces[sp.display] = (sp.id, fullscreenSpaces.contains(sp.id)) }
        return Snapshot(displays: displays.filter { !excluded.contains($0.index) }, spaces: spaces.filter { !excluded.contains($0.display) },
                        windows: windows, focusID: focusedWindowID(), builtinUUID: builtin, existing: existing,
                        allDisplays: displays, excluded: excluded, excludedSpaces: exSpaces)
    }

    /// Fokus frisch: vorderste App → ihr fokussiertes Fenster (nicht yabais „has-focus“)
    static func focusedWindowID() -> Int? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        guard let el: AXUIElement = axAttr(appElement(app.processIdentifier), kAXFocusedWindowAttribute) else { return nil }
        return windowID(el)
    }

    /// leichte Variante fürs Ziehen: nur die Größe, die Position nur, wenn sie sich ändert
    /// (Reihenfolge Position → Größe), ohne AXEnhancedUserInterface umzuschalten
    static func setFrameLight(_ el: AXUIElement, _ r: Rect, moveToo: Bool) {
        var size = CGSize(width: r.w, height: r.h), pos = CGPoint(x: r.x, y: r.y)
        if moveToo, let pv = AXValueCreate(.cgPoint, &pos) { AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv) }
        if let sv = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv) }
    }

    /// aktueller Rahmen eines Fensters über sein AX-Element (billig, ohne Momentaufnahme)
    static func frame(_ el: AXUIElement) -> Rect? {
        guard let pv: AXValue = axAttr(el, kAXPositionAttribute), let sv: AXValue = axAttr(el, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(pv, .cgPoint, &p), AXValueGetValue(sv, .cgSize, &sz) else { return nil }
        return Rect(x: p.x, y: p.y, w: sz.width, h: sz.height)
    }

    /// natives Vollbild umschalten (wie der grüne Knopf); liefert den neuen Zustand, nil = Fenster kann es nicht
    static func toggleFullscreen(_ el: AXUIElement) -> Bool? {
        let on: Bool? = axAttr(el, "AXFullScreen")
        if let on, AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, (!on) as CFBoolean) == .success { return !on }
        // App ohne setzbares AXFullScreen: den grünen Knopf drücken
        guard let button: AXUIElement = axAttr(el, kAXFullScreenButtonAttribute),
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { return nil }
        return !(on ?? false)
    }

    /// fokussiertes Fenster der vordersten App ist im nativen Vollbild (auch schon während des Übergangs)
    static func focusedIsFullscreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let el: AXUIElement = axAttr(appElement(app.processIdentifier), kAXFocusedWindowAttribute) else { return false }
        return axAttr(el, "AXFullScreen") ?? false
    }

    /// Fenster nach vorn holen und fokussieren: App vorn (AXFrontmost), Fenster Hauptfenster und angehoben
    static func focus(_ w: LiveWindow) {
        AXUIElementSetAttributeValue(appElement(w.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        guard let el = w.element else { return }
        AXUIElementSetAttributeValue(el, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    /// Mauszeiger in globalen Koordinaten (Ursprung oben links, wie die Fensterrahmen)
    static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Escape gerade gedrückt (Zustand abfragen, ohne Tastenereignisse abzufangen)
    static var escapeDown: Bool { CGEventSource.keyState(.combinedSessionState, key: 0x35) }

    static var mouseDown: Bool { CGEventSource.buttonState(.combinedSessionState, button: .left) }

    /// Position + Größe so setzen, dass auch Ghostty beides übernimmt (wie yabai):
    /// AXEnhancedUserInterface kurz aus, dann Größe → Position → Größe
    static func setFrame(_ el: AXUIElement, pid: pid_t, _ r: Rect) -> Bool {
        let app = appElement(pid)
        let enhanced: Bool = axAttr(app, "AXEnhancedUserInterface") ?? false
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        defer { if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }
        var size = CGSize(width: r.w, height: r.h), pos = CGPoint(x: r.x, y: r.y)
        guard let sv = AXValueCreate(.cgSize, &size), let pv = AXValueCreate(.cgPoint, &pos) else { return false }
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
        let ok = AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv) == .success
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
        return ok
    }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
