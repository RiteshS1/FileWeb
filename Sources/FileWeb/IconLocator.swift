import AppKit

/// Asks Finder where the desktop icons are. Any failure just means a scattered start.
enum IconLocator {
    private static let script = """
    tell application "Finder"
        set theNames to name of every item of desktop
        set thePlaces to desktop position of every item of desktop
    end tell
    set out to {}
    repeat with i from 1 to count of theNames
        set p to item i of thePlaces
        set end of out to (item i of theNames) & tab & (item 1 of p) & tab & (item 2 of p)
    end repeat
    set AppleScript's text item delimiters to linefeed
    return out as text
    """

    /// With Stacks on, stored positions don't match what is on screen.
    static var stacksOn: Bool {
        let settings = UserDefaults(suiteName: "com.apple.finder")?.dictionary(forKey: "DesktopViewSettings")
        let group = settings?["GroupBy"] as? String
        return group != nil && group != "None"
    }

    static func positions(_ completion: @escaping ([String: CGPoint]) -> Void) {
        guard !stacksOn else { return completion([:]) }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            var found: [String: CGPoint] = [:]
            if (try? process.run()) != nil {
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                for line in text.split(separator: "\n") {
                    let parts = line.split(separator: "\t")
                    guard parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]), x >= 0, y >= 0
                    else { continue }
                    found[String(parts[0]).precomposedStringWithCanonicalMapping] = CGPoint(x: x, y: y)
                }
            }
            DispatchQueue.main.async { completion(found) }
        }
    }
}
