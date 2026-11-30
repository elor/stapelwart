// Selbsttest ohne XCTest/swift-testing (nur Kommandozeilen-Toolchain): swift run selftest
import Foundation
import StapelwartCore

var failures = 0, checks = 0
func expect(_ ok: @autoclosure () -> Bool, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !ok() { failures += 1; print("✗ \(file):\(line)") }
}

/// Grenzen ungefähr gleich (Anteile aus Brüchen sind nicht bitgenau)
func approx(_ a: [Double]?, _ b: [Double]) -> Bool {
    guard let a, a.count == b.count else { return false }
    return zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 }
}
