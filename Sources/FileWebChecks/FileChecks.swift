import FileWebCore
import Foundation


private func make(_ home: URL, _ path: String, _ text: String = "x") throws {
    let url = home.appendingPathComponent(path)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
}
private func read(_ home: URL, _ path: String) -> String? {
    try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)
}
private func exists(_ home: URL, _ path: String) -> Bool {
    fm.fileExists(atPath: home.appendingPathComponent(path).path)
}

func plannerChecks(_ home: URL) throws {
    for path in ["Desktop/Screenshot 1.png", "Desktop/Screenshot 2.png", "Desktop/notes.txt",
                 "Desktop/Screenshots/acme-logo.png", "Desktop/Screenshots/Logo final.png",
                 "Desktop/Screenshots/holiday.png", "Desktop/Projects/client/brief.pdf",
                 "Desktop/Projects/app/package.json", "Desktop/Projects/app/logo.png",
                 "Downloads/invoice march.pdf", "Downloads/setup.dmg"] {
        try make(home, path)
    }
    try fm.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
    let library = Library(home: home)
    let engine = Engine(library: library, folders: library.folders())
    let parser = Parser()
    func plan(_ text: String, previous: [URL] = []) -> Plan { engine.plan(parser.parse(text), previous: previous) }
    func names(_ p: Plan) -> [String] { p.items.map(\.name).sorted() }
    func into(_ p: Plan) -> String { p.destination.map(library.display) ?? "-" }

    var p = plan("move logos to a logo folder inside screenshots")
    check(names(p) == ["Logo final.png", "acme-logo.png"], "logos inside Screenshots: \(names(p))")
    check(into(p) == "Desktop/Screenshots/logo" && p.destinationIsNew, "new logo folder: \(into(p))")

    p = plan("gather screenshots into Screenshots")
    check(names(p) == ["Screenshot 1.png", "Screenshot 2.png"] && into(p) == "Desktop/Screenshots" && !p.destinationIsNew,
          "uses the folder that exists: \(into(p)) \(names(p))")

    let them = plan("find logo in screenshots").items.map(\.url)
    p = plan("create a folder called brand in projects and move them there", previous: them)
    check(p.items.count == 2 && into(p) == "Desktop/Projects/brand", "follow-up into Projects: \(into(p)) \(names(p))")
    p = plan("put them in proj client", previous: them)
    check(into(p) == "Desktop/Projects/client", "partial folder names: \(into(p))")
    p = plan("move them to projects/brand/2026", previous: them)
    check(into(p) == "Desktop/Projects/brand/2026", "nested new folder: \(into(p))")
    check(plan("move them to x").problem != nil, "no previous files is said, not guessed")

    p = plan("find logo")
    check(!p.items.contains { $0.url.path.contains("/app/") }, "code projects are not searched")
    check(p.items.count >= 2, "finds logos anywhere")
    check(names(plan("find invoice")) == ["invoice march.pdf"], "finds by name")
    p = plan("move invoice into Bills")
    check(names(p) == ["invoice march.pdf"] && !p.notes.isEmpty, "widens the search and says so: \(names(p))")
    check(names(plan("move installers to Apps")) == ["setup.dmg"], "installers come from Downloads")
    check(plan("move screenshots from nowhere to x").problem != nil, "unknown folder is not guessed")
    check(plan("move screenshots").problem != nil, "asks where to")
    check(plan("trash all files").problem != nil, "won't trash without a filter")
    p = plan("move screenshots into ../../..")
    check(p.destination == nil || p.destination!.path.hasPrefix(home.path + "/"), "no path traversal: \(into(p))")
    check(plan("").problem == nil, "empty is fine")

    try make(home, "Desktop/Screen Recording 2026-12-30 at 10.40.24\u{202F}PM.mov")
    try make(home, "Downloads/my resume old.pdf")
    try make(home, "Downloads/resume.pdf")
    p = plan("gather screenshots into Screenshots")
    check(p.alsoHere?.kind == .recording && p.alsoHere?.count == 1 && p.items.count == 2, "offers recordings, doesn't take them")
    check(plan("gather screenshots and screen recordings into Shots").items.count == 3, "both when asked")
    check(plan("move screenrecordings into Clips").items.count == 1, "one-word screenrecordings")
    check(plan("find \"10.40.24 pm\"").items.count == 1, "an ordinary space finds macOS's narrow one")
    p = plan("find resmue")
    check(p.items.count == 2 && !p.notes.isEmpty, "close spellings when finding: \(names(p))")
    check(plan("move resmue to Old").items.isEmpty, "never guesses when moving")
    check(names(plan("trash resmue")).isEmpty, "never guesses when trashing")
    check(plan("find resume").items.first?.name == "resume.pdf", "exact name first")

    try make(home, "Desktop/Screen Recordings/clip.mov")
    try make(home, "Desktop/Screenshots/inner/a.txt")
    try make(home, "Desktop/old/a.txt")
    try make(home, "Documents/old/a.txt")
    let after = Engine(library: library, folders: library.folders())
    func ask(_ text: String) -> Plan { after.plan(parser.parse(text)) }
    func why(_ text: String, _ part: String) {
        let got = ask(text).problem ?? "nothing"
        check(got.contains(part), "\"\(text)\" should say \(part), said: \(got)")
    }
    p = ask("put the screen recordings folder into the screenshots folder")
    check(names(p) == ["Screen Recordings"] && into(p) == "Desktop/Screenshots" && p.problem == nil,
          "moves the folder itself: \(names(p)) \(into(p)) \(p.problem ?? "")")
    p = ask("move all files of screen recordings folder into screenshots")
    check(names(p) == ["clip.mov"], "moves what is inside: \(names(p))")
    p = ask("move screen recordings into Clips")
    check(p.folderInstead?.lastPathComponent == "Screen Recordings", "offers the folder itself")
    why("move screenshots folder into screenshots folder", "inside itself")
    why("move screenshots folder into inner", "inside itself")
    why("move screenshots folder to desktop", "already in")
    why("move files in screenshots to screenshots", "both")
    why("move files from screenshots folder to screenshots folder", "both")
    why("move desktop folder into Archive", "stays where it is")
    why("trash downloads folder", "stays where it is")
    why("move nonsense folder into Archive", "no folder called")
    why("move old folder into Archive", "folders called")
    why("move screenshots into notes.txt", "is a file")
    why("rename notes to ideas", "rename")
    why("move sceen recordings folder into Archive", "no folder called")
    check(ask("move sceen recordings folder into Archive").choices.first?.lastPathComponent == "Screen Recordings",
          "offers the folder that was meant")
    for text in ["move screenshots into screen recordngs",
                 "move screenshots folder into current screen recordings folfer",
                 "move screenshots into Screen Recoring"] {
        p = ask(text)
        check(into(p).hasSuffix("Screen Recordings") && p.problem == nil
              || p.problem != nil && p.choices.contains { $0.lastPathComponent == "Screen Recordings" },
              "\"\(text)\" uses or offers the real folder, never a new one: \(into(p)) \(p.problem ?? "")")
    }
    p = ask("move screenshots into existing Holiday")
    check(p.problem != nil && p.confirmNew == nil, "\"existing\" never makes a folder")
    var yes = parser.parse("move screenshots into Screen Recoring")
    yes.allowNew = true
    check(after.plan(yes).problem == nil, "a new folder after saying so")
    check(ask("move screenshots into Holiday 2026").problem == nil, "a plainly new name needs no question")
    check(after.search("scre rec").first?.lastPathComponent == "Screen Recordings", "picker search")
    check(after.search("scren").contains { $0.lastPathComponent == "Screenshots" }, "picker forgives a slip")
    var picked = parser.parse("move into Archive")
    picked.folders = [home.appendingPathComponent("Desktop/Screen Recordings").path]
    check(after.plan(picked).items.map(\.name) == ["Screen Recordings"], "a picked folder is the item")
}

func moverChecks(_ home: URL) throws {
    var mover = Mover(home: home, journalURL: home.appendingPathComponent(".state/history.json"))
    let bin = home.appendingPathComponent("fake-trash")
    mover.trash = { url in
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let to = bin.appendingPathComponent(url.lastPathComponent)
        try fm.moveItem(at: url, to: to)
        return to
    }
    func url(_ path: String) -> URL { home.appendingPathComponent(path) }

    try make(home, "Desktop/a.png", "new")
    try make(home, "Desktop/b.png", "two")
    try make(home, "Desktop/Shots/a.png", "old")

    var report = try mover.move([url("Desktop/a.png"), url("Desktop/b.png")], into: url("Desktop/Shots"))
    check(report.done.count == 2 && report.failures.isEmpty, "moves two")
    check(read(home, "Desktop/Shots/a.png") == "old" && read(home, "Desktop/Shots/a 2.png") == "new", "never overwrites")

    report = try mover.move([url("Desktop/Shots/b.png")], into: url("Desktop/Deep/er/est"))
    check(report.done.count == 1 && exists(home, "Desktop/Deep/er/est/b.png"), "creates nested folders")
    check(mover.history.count == 2, "keeps history")
    _ = try mover.undo()
    check(exists(home, "Desktop/Shots/b.png") && !exists(home, "Desktop/Deep"), "undo removes the folders it made")
    _ = try mover.undo()
    check(read(home, "Desktop/a.png") == "new" && read(home, "Desktop/b.png") == "two", "second undo goes further back")
    check(exists(home, "Desktop/Shots/a.png"), "older folder kept")

    // A blocked file stays undoable.
    _ = try mover.move([url("Desktop/a.png")], into: url("Desktop/Fresh"))
    try make(home, "Desktop/a.png", "squatter")
    report = try mover.undo()
    check(report.failures.count == 1 && read(home, "Desktop/a.png") == "squatter", "undo never overwrites")
    try fm.removeItem(at: url("Desktop/a.png"))
    _ = try mover.undo()
    check(read(home, "Desktop/a.png") == "new" && !exists(home, "Desktop/Fresh"), "retried undo restores")

    report = try mover.moveToTrash([url("Desktop/b.png")])
    check(report.done.count == 1 && !exists(home, "Desktop/b.png"), "moves to Trash")
    _ = try mover.undo()
    check(read(home, "Desktop/b.png") == "two", "undo takes it back out of the Trash")

    try Tags.write(["Keep"], to: url("Desktop/a.png"))
    _ = try mover.tag([url("Desktop/a.png")], add: ["college", "keep"])
    check(Tags.read(url("Desktop/a.png")) == ["Keep", "college"], "adds tags once: \(Tags.read(url("Desktop/a.png")))")
    let library = Library(home: home)
    check(library.item(at: url("Desktop/a.png"))?.tags.contains("college") == true, "scan sees tags")
    _ = try mover.tag([url("Desktop/a.png")], remove: ["KEEP"])
    check(Tags.read(url("Desktop/a.png")) == ["college"], "removes a tag")
    _ = try mover.undo()
    _ = try mover.undo()
    check(Tags.read(url("Desktop/a.png")) == ["Keep"], "tag changes undo")

    // The log keeps what was undone, and any older action can be undone on its own.
    let before = mover.history.count
    try make(home, "Desktop/one.txt", "1")
    try make(home, "Desktop/two.txt", "2")
    _ = try mover.move([url("Desktop/one.txt")], into: url("Desktop/First"))
    _ = try mover.move([url("Desktop/two.txt")], into: url("Desktop/Second"))
    let older = mover.history[mover.history.count - 2]
    _ = try mover.undo(older.id)
    check(exists(home, "Desktop/one.txt") && exists(home, "Desktop/Second/two.txt"), "undoes an older action only")
    check(mover.history.count == before + 2 && mover.history[before].undoneAt != nil, "undone actions stay in the log")
    check((try? mover.undo(older.id)) == nil, "can't undo twice")
    _ = try mover.undo()
    check(exists(home, "Desktop/two.txt") && mover.history.count == before + 2, "latest undo skips undone ones")
    _ = try mover.tag([url("Desktop/one.txt")], add: ["first"])
    let tagged = mover.latest!.id
    _ = try mover.tag([url("Desktop/one.txt")], add: ["second"])
    check(try mover.undo(tagged).failures.count == 1 && Tags.read(url("Desktop/one.txt")) == ["first", "second"],
          "older tag undo won't wipe a newer one")
    _ = try mover.undo()
    _ = try mover.undo()
    check(Tags.read(url("Desktop/one.txt")).isEmpty, "then both undo in order")
    try "not json".write(to: mover.journalURL, atomically: true, encoding: .utf8)
    _ = try mover.move([url("Desktop/one.txt")], into: url("Desktop/First"))
    let aside = (try fm.contentsOfDirectory(atPath: mover.journalURL.deletingLastPathComponent().path))
        .contains { $0.contains("unreadable") }
    check(aside && mover.history.count == 1, "an unreadable log is kept, not overwritten")
    _ = try mover.undo()

    // Refusals
    try fm.createDirectory(at: url("Library/Prefs"), withIntermediateDirectories: true)
    try make(home, "Desktop/.secret")
    for path in ["Desktop", "Library/Prefs", "Desktop/.secret"] {
        check(mover.refusal(for: url(path)) != nil, "refuses to move \(path)")
    }
    check(mover.refusal(for: home) != nil && mover.refusal(for: URL(fileURLWithPath: "/etc/hosts")) != nil, "refuses outside home")
    for target in [url("Library/x"), URL(fileURLWithPath: "/tmp/x"), url("Desktop/.hidden"), url("Desktop/Foo.app/x")] {
        check((try? mover.move([url("Desktop/b.png")], into: target)) == nil, "refuses destination \(target.path)")
    }
    try fm.createSymbolicLink(at: url("Desktop/escape"), withDestinationURL: URL(fileURLWithPath: "/private/tmp"))
    check((try? mover.move([url("Desktop/b.png")], into: url("Desktop/escape/x"))) == nil, "a symlink can't lead outside")
    try make(home, "Desktop/Box/in.txt")
    report = try mover.move([url("Desktop/Box")], into: url("Desktop/Box/inner"))
    check(report.done.isEmpty && !exists(home, "Desktop/Box/inner"), "folder not into itself")
    check((try? mover.move([url("Desktop/b.png")], into: url("Desktop/a.png"))) == nil, "file as destination fails")
    check(read(home, "Desktop/b.png") == "two", "refused moves leave the file")
}
