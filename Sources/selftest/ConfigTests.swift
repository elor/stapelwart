import Foundation
import StapelwartCore

struct ConfigTests {
    func testDefaultConfigParsesCleanly() {
        let c = Config.parse(Config.defaultText)
        expect(c.errors == [])
        expect(c.hotkeys.count == 31)
        expect(c.ignore == ["System Settings"])
        expect(c.minWidths["Calendar"] == 680)
    }

    func testSkhdSyntax() {
        let c = Config.parse("""
        ctrl + alt - 0x23 : tl   # Kommentar
        ctrl + alt + shift - left : left
        cmd - space : center
        """)
        expect(c.errors == [])
        expect(c.hotkeys[0] == Hotkey(keyCode: 0x23, ctrl: true, alt: true, action: "tl", line: 1))
        expect(c.hotkeys[1].keyCode == 0x7B)
        expect(c.hotkeys[1].shift)
        expect(c.hotkeys[2] == Hotkey(keyCode: 0x31, cmd: true, action: "center", line: 3))
    }

    func testErrorsCarryLineNumbers() {
        let c = Config.parse("ctrl - 0x23 : fliegen\nhyper - p : tl\nctrl - nope : tl\nminw Calendar\n")
        expect(c.hotkeys == [])
        expect(c.errors.map { String($0.prefix(8)) } == ["Zeile 1:", "Zeile 2:", "Zeile 3:", "Zeile 4:"])
    }

    func testPlace() {
        let c = Config.parse("place Signal tr\nplace Microsoft Outlook tl\nplace Foo fliegen\nplace Bar\n")
        expect(c.placements == ["Signal": "tr", "Microsoft Outlook": "tl"])
        expect(c.errors.count == 2)
        // nur das erste Fenster der App (Outlook-Hauptfenster); Termin- und Mailfenster: allgemeine Regel
        expect(c.placement(for: "Microsoft Outlook", otherWindowsOpen: false) == "tl")
        expect(c.placement(for: "Microsoft Outlook", otherWindowsOpen: true) == "new")
        expect(c.placement(for: "Ghostty", otherWindowsOpen: false) == "new")
        // ohne externen Monitor gibt es kein echtes tl: allgemeine Regel
        expect(c.placement(for: "Microsoft Outlook", otherWindowsOpen: false, externalScreen: false) == "new")
    }

    func testDragResizeDefaultOff() {
        expect(!Config.parse("").dragResize && Config.parse("drag-resize on\n").dragResize)
        expect(!Config.parse(Config.defaultText).dragResize)
    }

    func testManageFloating() {
        let c = Config.parse("manage-floating Zoom\nmanage-floating\n")
        expect(c.manageFloating == ["Zoom"] && c.errors.count == 1)
    }

    func testMinwAndIgnoreNew() {
        let c = Config.parse("minw Microsoft Teams 900\nignore-new Finder\n")
        expect(c.minWidths["Microsoft Teams"] == 900)
        expect(c.ignoreNew == ["Finder"])
    }

    func testIgnoreDisplay() {
        let c = Config.parse("""
        ignore-display airplay
        ignore-display inches>=50
        ignore-display name LG dpi<80
        ignore-display uuid ABC-123
        ignore-display Beamer
        ignore-display inches=>50
        ignore-display
        """)
        expect(c.ignoreDisplays == [DisplayRule([.airplay]), DisplayRule([.inches(.ge, 50)]),
                                    DisplayRule([.name("LG"), .dpi(.lt, 80)]), DisplayRule([.uuid("ABC-123")]),
                                    DisplayRule([.name("Beamer")])])
        expect(c.errors.count == 2 && c.errors[0].hasPrefix("Zeile 6") && c.errors[1].hasPrefix("Zeile 7"))

        let r = Rect(x: 0, y: 0, w: 3840, h: 2160)
        let tv = Display(index: 3, uuid: "TV-1", frame: r, name: "LG TV SSCR2", inches: 64.5, dpi: 68)
        let desk = Display(index: 2, uuid: "DESK", frame: r, name: "DELL U3223QE", inches: 31.5, dpi: 140)
        let air = Display(index: 4, uuid: "AIR", frame: r, name: "Wohnzimmer", airplay: true)
        let unknown = Display(index: 5, uuid: "X", frame: r)
        expect(DisplayRule([.inches(.ge, 50)]).matches(tv) && !DisplayRule([.inches(.ge, 50)]).matches(desk))
        expect(DisplayRule([.name("lg"), .dpi(.lt, 80)]).matches(tv) && !DisplayRule([.name("LG"), .dpi(.lt, 60)]).matches(tv))
        expect(DisplayRule([.airplay]).matches(air) && !DisplayRule([.airplay]).matches(tv))
        expect(DisplayRule([.uuid("tv-1")]).matches(tv))
        // unbekannte Größe/DPI und leerer Name treffen nie
        expect(!DisplayRule([.inches(.lt, 100)]).matches(unknown) && !DisplayRule([.name("")]).matches(unknown))
        expect(DisplayRule.excluded([desk, tv, air], by: c.ignoreDisplays) == [3, 4])
    }
}
