import AppKit
import StapelwartCore

/// Platzhalter beim Ziehen an der Titelleiste: halbdurchsichtige Fläche dort, wo das Fenster landen würde.
/// Schwebendes Panel ohne Fokus und ohne Mausklicks, auf allen Spaces; Stapelwart verwaltet eigene Fenster nie.
final class Overlay {
    private var panel: NSPanel?

    /// Rahmen in globalen Koordinaten mit Ursprung oben links (wie die Fensterrahmen)
    func show(_ r: Rect) {
        let p = panel ?? make()
        // Cocoa zählt y von unten, bezogen auf den Hauptbildschirm
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let frame = NSRect(x: r.x, y: mainH - r.y - r.h, width: r.w, height: r.h).insetBy(dx: 4, dy: 4)
        if p.frame != frame { p.setFrame(frame, display: true) }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    func hide() { panel?.orderOut(nil) }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let v = NSView()
        v.wantsLayer = true
        v.layer?.cornerRadius = 10
        v.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        v.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        v.layer?.borderWidth = 2
        p.contentView = v
        panel = p
        return p
    }
}
