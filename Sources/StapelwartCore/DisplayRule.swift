import Foundation

/// `ignore-display …`: Bildschirme, die Stapelwart nicht verwaltet (Fernseher, AirPlay). Alle Bedingungen einer
/// Zeile müssen zutreffen; mehrere Zeilen sind ein Oder.
///
///     ignore-display airplay           # jeder AirPlay-Bildschirm
///     ignore-display inches>=50        # große Fernseher
///     ignore-display name LG dpi<80    # Name enthält „LG“ und grobe Pixel
///     ignore-display uuid 1234-…       # genau dieser Bildschirm
public struct DisplayRule: Equatable, Sendable {
    public enum Cmp: String, Sendable, CaseIterable { case ge = ">=", le = "<=", gt = ">", lt = "<" }
    public enum Cond: Equatable, Sendable {
        case name(String), uuid(String), airplay
        case inches(Cmp, Double), dpi(Cmp, Double)
    }
    public var conds: [Cond]
    public init(_ conds: [Cond]) { self.conds = conds }

    /// Wörter nach `ignore-display`; nil = nicht lesbar
    public static func parse(_ words: [String]) -> DisplayRule? {
        var conds: [Cond] = [], i = 0
        while i < words.count {
            let w = words[i], lw = w.lowercased()
            if lw == "airplay" {
                conds.append(.airplay)
            } else if lw == "name" || lw == "uuid" {
                guard i + 1 < words.count else { return nil }
                i += 1
                conds.append(lw == "name" ? .name(words[i]) : .uuid(words[i]))
            } else if let c = comparison(lw) {
                conds.append(c)
            } else if lw.hasPrefix("inches") || lw.hasPrefix("dpi") {
                return nil   // vertippter Vergleich, nicht als Name lesen
            } else {
                conds.append(.name(w))
            }
            i += 1
        }
        return conds.isEmpty ? nil : DisplayRule(conds)
    }

    static func comparison(_ w: String) -> Cond? {
        for field in ["inches", "dpi"] where w.hasPrefix(field) {
            let rest = w.dropFirst(field.count)
            // längere Zeichen zuerst (>= vor >)
            for op in [Cmp.ge, .le, .gt, .lt] where rest.hasPrefix(op.rawValue) {
                guard let v = Double(rest.dropFirst(op.rawValue.count)) else { return nil }
                return field == "inches" ? .inches(op, v) : .dpi(op, v)
            }
        }
        return nil
    }

    public func matches(_ d: Display) -> Bool {
        func cmp(_ x: Double, _ op: Cmp, _ v: Double) -> Bool {
            guard x > 0 else { return false }   // unbekannt: trifft nie
            switch op { case .ge: return x >= v; case .le: return x <= v; case .gt: return x > v; case .lt: return x < v }
        }
        return conds.allSatisfy { c in
            switch c {
            case .name(let n): return !d.name.isEmpty && d.name.range(of: n, options: .caseInsensitive) != nil
            case .uuid(let u): return d.uuid.caseInsensitiveCompare(u) == .orderedSame
            case .airplay: return d.airplay
            case .inches(let op, let v): return cmp(d.inches, op, v)
            case .dpi(let op, let v): return cmp(d.dpi, op, v)
            }
        }
    }

    /// Indizes der Bildschirme, die eine der Regeln trifft
    public static func excluded(_ displays: [Display], by rules: [DisplayRule]) -> Set<Int> {
        Set(displays.filter { d in rules.contains { $0.matches(d) } }.map(\.index))
    }
}
