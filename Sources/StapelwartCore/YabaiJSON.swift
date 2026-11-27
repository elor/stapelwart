import Foundation

/// Liest Szenen im JSON-Format von `yabai -m query` (Trockenlauf-Dateien für `stapelwart --simulate`).
public enum YabaiJSON {
    static func rect(_ o: Any?) -> Rect {
        let d = o as? [String: Any] ?? [:]
        func v(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
        return Rect(x: v("x"), y: v("y"), w: v("w"), h: v("h"))
    }

    public static func scene(displays: Data, spaces: Data, windows: Data, builtinUUID: String) throws -> Scene {
        let ds = try JSONSerialization.jsonObject(with: displays) as? [[String: Any]] ?? []
        let ss = try JSONSerialization.jsonObject(with: spaces) as? [[String: Any]] ?? []
        let ws = try JSONSerialization.jsonObject(with: windows) as? [[String: Any]] ?? []
        let displays = ds.map { Display(index: $0["index"] as? Int ?? 0, uuid: $0["uuid"] as? String ?? "", frame: rect($0["frame"])) }
        let spaces = ss.map { Space(id: ($0["id"] as? NSNumber)?.uint64Value ?? 0, display: $0["display"] as? Int ?? 0,
                                    visible: $0["is-visible"] as? Bool ?? false) }
        var focus: Int?
        let windows: [Window] = ws.map { w in
            if w["has-focus"] as? Bool == true { focus = w["id"] as? Int }
            let visible = (w["is-visible"] as? Bool ?? false) && !(w["is-minimized"] as? Bool ?? false) && !(w["is-hidden"] as? Bool ?? false)
            return Window(id: w["id"] as? Int ?? 0, app: w["app"] as? String ?? "", display: w["display"] as? Int ?? 0,
                          frame: rect(w["frame"]), visible: visible,
                          standard: (w["subrole"] as? String) == "AXStandardWindow",
                          nativeFullscreen: w["is-native-fullscreen"] as? Bool ?? false)
        }
        return Scene(displays: displays, spaces: spaces, windows: windows, focusID: focus, builtinUUID: builtinUUID)
    }
}
