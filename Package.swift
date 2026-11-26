// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "stapelwart",
    platforms: [.macOS(.v14)],
    targets: [
        // Reine Layout-Logik + Config-Parser, ohne macOS-Seiteneffekte (testbar)
        .target(name: "StapelwartCore"),
        // App: Fensterliste, Ereignisse, Hotkeys, Verschieben
        .executableTarget(
            name: "stapelwart",
            dependencies: ["StapelwartCore"],
            linkerSettings: [
                .unsafeFlags(["-F/System/Library/PrivateFrameworks", "-framework", "SkyLight"]),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        ),
        // Selbsttest (swift run selftest) – XCTest fehlt ohne Xcode
        .executableTarget(name: "selftest", dependencies: ["StapelwartCore"]),
    ]
)
