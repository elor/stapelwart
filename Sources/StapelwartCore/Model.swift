import Foundation

/// Rechteck in globalen Koordinaten, Ursprung oben links (wie CGWindowList/AX).
public struct Rect: Equatable, Sendable {
    public var x, y, w, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
}

public struct Display: Equatable, Sendable {
    public var index: Int
    public var uuid: String
    /// Nutzbare Fläche (ohne Menüleiste/Dock), Ursprung oben links
    public var frame: Rect
    /// Name (NSScreen.localizedName), Diagonale in Zoll, Pixel je Zoll (0 = unbekannt)
    public var name = "", inches = 0.0, dpi = 0.0
    /// kein physischer Anschluss: AirPlay (oder Sidecar)
    public var airplay = false
    public init(index: Int, uuid: String, frame: Rect, name: String = "", inches: Double = 0, dpi: Double = 0, airplay: Bool = false) {
        self.index = index; self.uuid = uuid; self.frame = frame
        self.name = name; self.inches = inches; self.dpi = dpi; self.airplay = airplay
    }
    /// fürs Log und --status
    public var summary: String {
        var p = ["\"\(name)\""]
        if inches > 0 { p.append(String(format: "%.0f″", inches)) }
        if dpi > 0 { p.append(String(format: "%.0f dpi", dpi)) }
        p.append("\(Int(frame.w))×\(Int(frame.h))")
        if airplay { p.append("AirPlay") }
        return p.joined(separator: ", ") + " [\(uuid)]"
    }
}

public struct Space: Equatable, Sendable {
    public var id: UInt64
    public var display: Int
    public var visible: Bool
    /// stabiler Schlüssel „<Bildschirm-UUID>#<n>“ (n-ter Schreibtisch dieses Bildschirms): überlebt Abstecken und
    /// Neustarts, anders als die Space-ID; nil = unbekannt (dann gilt die ID)
    public var key: String?
    /// Space eines Fensters im nativen Vollbild
    public var fullscreen = false
    public init(id: UInt64, display: Int, visible: Bool, key: String? = nil, fullscreen: Bool = false) {
        self.id = id; self.display = display; self.visible = visible; self.key = key; self.fullscreen = fullscreen
    }
    /// Schlüssel für Layouts
    public var layoutKey: String { key ?? String(id) }
}

public struct Window: Equatable, Sendable {
    public var id: Int
    public var app: String
    public var display: Int
    public var frame: Rect
    /// sichtbar, nicht minimiert, App nicht ausgeblendet
    public var visible: Bool
    /// AXStandardWindow
    public var standard: Bool
    public var nativeFullscreen: Bool
    /// hat einen Schließen-Knopf – Hover-/Popover-Fenster (z. B. Kalender-Termindetails) haben keinen
    public var closable: Bool
    /// Größe lässt sich ändern – Kopier- und Fortschrittsfenster (Finder „Kopieren“) nicht; solche Fenster
    /// sortiert Stapelwart nie automatisch ein, nur per Taste
    public var resizable: Bool
    public init(id: Int, app: String, display: Int, frame: Rect, visible: Bool = true,
                standard: Bool = true, nativeFullscreen: Bool = false, closable: Bool = true, resizable: Bool = true) {
        self.id = id; self.app = app; self.display = display; self.frame = frame
        self.visible = visible; self.standard = standard; self.nativeFullscreen = nativeFullscreen
        self.closable = closable; self.resizable = resizable
    }
}
