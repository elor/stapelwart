import Foundation
import StapelwartCore

struct ConfigTests {
    func testDefaultConfigParsesCleanly() {
        let c = Config.parse(Config.defaultText)
        expect(c.errors == [])
        expect(c.hotkeys.count == 24)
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
}
