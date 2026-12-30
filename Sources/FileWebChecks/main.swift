import FileWebCore
import Foundation

// A plain executable rather than XCTest, so it runs with just the Command Line Tools.
var failed = 0
var passed = 0
func check(_ condition: Bool, _ what: String) {
    if condition { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
}

let fm = FileManager.default
let home = fm.temporaryDirectory.appendingPathComponent("fileweb-checks-\(UUID().uuidString)").standardizedFileURL
defer { try? fm.removeItem(at: home) }

// `FileWebChecks --bench`: time searches of your own folders. Read-only; prints counts only.
if CommandLine.arguments.contains("--bench") { bench(); exit(0) }

parserChecks()
try plannerChecks(home.appendingPathComponent("plan"))
try moverChecks(home.appendingPathComponent("move"))

print("\(passed) passed, \(failed) failed")
if failed > 0 { try? fm.removeItem(at: home); exit(1) }
