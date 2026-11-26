import AppKit
import ScreenCaptureKit
import StapelwartCore

/// Proxy-Animation ohne SIP: Schnappschuss je Fenster in einem Overlay, das vom alten zum neuen
/// Rahmen gleitet und am Ende ausblendet. Das echte Fenster wird sofort gesetzt (anderer Apps'
/// Fenster lassen sich ohne yabais Scripting Addition nicht verstecken).
enum Animator {
    /// Bildschirmaufnahme erlaubt? (für die Schnappschüsse nötig)
    static var permitted: Bool { CGPreflightScreenCaptureAccess() }

    /// Schnappschüsse der Fenster (IDs), höchstens `timeout` Sekunden; fehlende fallen weg
    static func capture(_ ids: [Int], timeout: Double, _ done: @escaping ([Int: CGImage]) -> Void) {
        let lock = NSLock()
        var finished = false
        func finish(_ r: [Int: CGImage]) {
            lock.lock(); defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            DispatchQueue.main.async { done(r) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish([:]) }
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
                finish([:]); return
            }
            var images: [Int: CGImage] = [:]
            await withTaskGroup(of: (Int, CGImage?).self) { group in
                for id in ids {
                    guard let win = content.windows.first(where: { Int($0.windowID) == id }) else { continue }
                    group.addTask {
                        let filter = SCContentFilter(desktopIndependentWindow: win)
                        let cfg = SCStreamConfiguration()
                        let scale = Double(filter.pointPixelScale)
                        cfg.width = Int(win.frame.width * scale)
                        cfg.height = Int(win.frame.height * scale)
                        cfg.showsCursor = false
                        cfg.ignoreShadowsSingleWindow = true
                        let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                        return (id, img)
                    }
                }
                for await (id, img) in group { if let img { images[id] = img } }
            }
            finish(images)
        }
    }

    /// Rect (oben links, global) → Cocoa (unten links, Hauptbildschirm)
    static func cocoa(_ r: Rect) -> NSRect {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.x, y: mainH - r.y - r.h, width: r.w, height: r.h)
    }

    static func timing(_ name: String) -> CAMediaTimingFunction {
        switch name {
        case "linear": return CAMediaTimingFunction(name: .linear)
        case "ease-in": return CAMediaTimingFunction(name: .easeIn)
        case "ease-in-out": return CAMediaTimingFunction(name: .easeInEaseOut)
        default: return CAMediaTimingFunction(name: .easeOut)
        }
    }

    /// Overlay mit Schnappschuss von `from` nach `to` gleiten lassen, dann ausblenden
    static func slide(_ image: CGImage, from: Rect, to: Rect, _ anim: Config.Animation) {
        let win = NSWindow(contentRect: cocoa(from), styleMask: .borderless, backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.ignoresMouseEvents = true
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        let view = NSView(frame: NSRect(origin: .zero, size: win.frame.size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        view.autoresizingMask = [.width, .height]
        win.contentView = view
        win.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Double(anim.ms) / 1000
            ctx.timingFunction = timing(anim.easing)
            win.animator().setFrame(cocoa(to), display: true)
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = Double(anim.fadeMs) / 1000
                win.animator().alphaValue = 0
            }, completionHandler: { win.orderOut(nil) })
        })
    }
}
