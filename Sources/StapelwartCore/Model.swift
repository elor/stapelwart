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
    public init(index: Int, uuid: String, frame: Rect) { self.index = index; self.uuid = uuid; self.frame = frame }
}

public struct Space: Equatable, Sendable {
    public var id: UInt64
    public var display: Int
    public var visible: Bool
    public init(id: UInt64, display: Int, visible: Bool) { self.id = id; self.display = display; self.visible = visible }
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
    public init(id: Int, app: String, display: Int, frame: Rect, visible: Bool = true,
                standard: Bool = true, nativeFullscreen: Bool = false, closable: Bool = true) {
        self.id = id; self.app = app; self.display = display; self.frame = frame
        self.visible = visible; self.standard = standard; self.nativeFullscreen = nativeFullscreen
        self.closable = closable
    }
}

/// Gespeicherter Zustand je Space: Spaltenbreiten [links, rechts] (extern) bzw. linke Breite (Laptop, Schlüssel "L<id>")
public enum StateValue: Equatable, Sendable {
    case pair(Int, Int)
    case single(Int)

    public var jsonObject: Any {
        switch self {
        case let .pair(a, b): return [a, b]
        case let .single(a): return a
        }
    }

    public init?(jsonObject: Any) {
        if let a = jsonObject as? [Int], a.count == 2 { self = .pair(a[0], a[1]) }
        else if let n = jsonObject as? Int { self = .single(n) }
        else { return nil }
    }
}

public typealias LayoutState = [String: StateValue]

/// Raster wie yabai `--grid rows:cols:x:y:w:h` auf der nutzbaren Fläche eines Bildschirms
public struct Grid: Equatable, Sendable, CustomStringConvertible {
    public var rows, cols, x, y, w, h: Int
    public init(_ rows: Int, _ cols: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        self.rows = rows; self.cols = cols; self.x = x; self.y = y; self.w = w; self.h = h
    }
    public var description: String { "\(rows):\(cols):\(x):\(y):\(w):\(h)" }

    public func rect(on area: Rect) -> Rect {
        let cw = area.w / Double(cols), rh = area.h / Double(rows)
        return Rect(x: area.x + Double(x) * cw, y: area.y + Double(y) * rh, w: Double(w) * cw, h: Double(h) * rh)
    }
}

public enum Command: Equatable, Sendable, CustomStringConvertible {
    /// Fokusfenster setzen, ggf. auf anderen Bildschirm (yabai: `--display N --grid G --focus`)
    case focus(id: Int, display: Int?, grid: Grid)
    /// anderes Fenster mitziehen (yabai: `--grid G`)
    case move(id: Int, grid: Grid)

    public var id: Int {
        switch self { case let .focus(id, _, _), let .move(id, _): return id }
    }

    /// Ausgabe im Format der yabai-columns-Trockenläufe (für den Paritätstest)
    public var description: String {
        switch self {
        case let .focus(id, display, grid):
            return "yabai -m window \(id)" + (display.map { " --display \($0)" } ?? "") + " --grid \(grid) --focus"
        case let .move(id, grid):
            return "yabai -m window \(id) --grid \(grid)"
        }
    }
}

public struct Decision: Equatable, Sendable {
    public var commands: [Command] = []
    /// geänderter Gesamtzustand (nil = unverändert)
    public var state: LayoutState?
    public init(commands: [Command] = [], state: LayoutState? = nil) { self.commands = commands; self.state = state }
}

public struct Context: Sendable {
    public var displays: [Display]
    public var spaces: [Space]
    public var windows: [Window]
    public var focusID: Int?
    public var state: LayoutState
    /// UUID des eingebauten Bildschirms ("" = unbekannt → Lage 0,0)
    public var builtinUUID: String
    /// Mindestbreiten je App (px), z. B. Calendar 680
    public var minWidths: [String: Double]
    /// automatisches Platzieren (place <App> <Aktion>): nur einsortieren, nie Breiten durchwechseln
    public var placing = false
    /// frei schwebende Fenster (⌃⌥C): gehören zu keiner Spalte, bis eine Taste sie wieder einsortiert
    public var floating: Set<Int> = []
    /// Apps, die nie automatisch verwaltet werden (ignore)
    public var ignored: Set<String> = []

    public init(displays: [Display], spaces: [Space], windows: [Window], focusID: Int?,
                state: LayoutState, builtinUUID: String, minWidths: [String: Double] = ["Calendar": 680]) {
        self.displays = displays; self.spaces = spaces; self.windows = windows; self.focusID = focusID
        self.state = state; self.builtinUUID = builtinUUID; self.minWidths = minWidths
    }
}
