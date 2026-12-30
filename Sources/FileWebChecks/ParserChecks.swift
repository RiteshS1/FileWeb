import FileWebCore
import Foundation

func parserChecks() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
    let parser = Parser(now: now, calendar: calendar)
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }

    func expect(_ input: String, _ change: (inout Query) -> Void) {
        var wanted = Query()
        change(&wanted)
        let got = parser.parse(input)
        check(got == wanted, "\"\(input)\"\n   got    \(got)\n   wanted \(wanted)")
    }
    func to(_ name: String, _ parent: String? = nil) -> Target { Target(.phrase(name), parent: parent) }
    func from(_ name: String) -> Place { .phrase(name) }

    // The sentences this was built for.
    expect("move logos to a separate logo folder inside screenshots") {
        $0.action = .move; $0.words = ["logo"]; $0.destination = to("logo", "screenshots") }
    expect("create a separate folder called client in projects and move them there") {
        $0.action = .move; $0.previous = true; $0.destination = to("client", "projects") }
    expect("create a logo folder inside screenshots") {
        $0.action = .move; $0.destination = to("logo", "screenshots") }
    expect("search for these scattered screenshots on this desktop and put them all together in folder named Screenshots") {
        $0.action = .move; $0.kinds = [.screenshot]; $0.source = from("desktop")
        $0.destination = to("Screenshots"); $0.everything = true }

    // A folder itself, against what is in it.
    expect("put the screen recordings folder into the screenshots folder") {
        $0.action = .move; $0.folders = ["screen recordings"]; $0.destination = to("screenshots") }
    expect("move folder projects to documents") {
        $0.action = .move; $0.folders = ["projects"]; $0.destination = to("documents") }
    expect("move the folder named Old into Archive") {
        $0.action = .move; $0.folders = ["Old"]; $0.destination = to("Archive") }
    expect("move all files of the screen recordings folder into screenshots") {
        $0.action = .move; $0.everything = true; $0.source = from("screen recordings"); $0.destination = to("screenshots") }
    expect("move everything from screen recordings folder to screenshots") {
        $0.action = .move; $0.everything = true; $0.source = from("screen recordings"); $0.destination = to("screenshots") }
    expect("move everything inside clips into archive") {
        $0.action = .move; $0.everything = true; $0.source = from("clips"); $0.destination = to("archive") }
    expect("move folders into Archive") { $0.action = .move; $0.kinds = [.folder]; $0.destination = to("Archive") }
    expect("move old invoices to the trash") { $0.action = .trash; $0.words = ["old", "invoice"] }
    for text in ["rename notes to ideas", "copy pdfs to backup", "delete these forever", "empty the trash",
                 "move screenshots from trash to desktop"] {
        check(parser.parse(text).unsupported != nil, "says why it can't: \(text)")
    }
    for text in ["copy", "find copy of invoice", "share certificate"] {
        check(parser.parse(text).unsupported == nil, "still a search: \(text)")
    }

    // Moving
    expect("screenshots") { $0.kinds = [.screenshot] }
    expect("gather screen shots into My Shots") { $0.action = .move; $0.kinds = [.screenshot]; $0.destination = to("My Shots") }
    expect("move pdfs from downloads to Old Papers") {
        $0.action = .move; $0.kinds = [.pdf]; $0.source = from("downloads"); $0.destination = to("Old Papers") }
    expect("move screenshots in downloads") { $0.action = .move; $0.kinds = [.screenshot]; $0.source = from("downloads") }
    expect("put them in projects/brand") { $0.action = .move; $0.previous = true; $0.destination = to("projects/brand") }
    expect("move invoice pdfs into \"Tax 2026\"") {
        $0.action = .move; $0.kinds = [.pdf]; $0.words = ["invoice"]; $0.destination = to("Tax 2026") }
    expect("move all files from downloads to archive") {
        $0.action = .move; $0.everything = true; $0.source = from("downloads"); $0.destination = to("archive") }

    // Finding
    expect("find resumes") { $0.words = ["resume"] }
    expect("where is my aadhaar") { $0.words = ["aadhaar"] }
    expect("show pdfs added last week bigger than 5mb") {
        $0.kinds = [.pdf]; $0.minSize = 5_000_000
        $0.addedAfter = day(2026, 12, 20); $0.addedBefore = day(2026, 12, 27) }
    expect("find images from october") {
        $0.kinds = [.image]; $0.addedAfter = day(2026, 10, 1); $0.addedBefore = day(2026, 11, 1) }
    expect("find sept resume") { $0.words = ["sept", "resume"] }
    expect("videos downloaded today") { $0.kinds = [.video]; $0.addedAfter = day(2026, 12, 30) }
    expect("installers older than 3 months") {
        $0.kinds = [.installer]; $0.addedBefore = calendar.date(byAdding: .month, value: -3, to: now) }
    expect("files not opened in 6 months") { $0.unusedSince = calendar.date(byAdding: .month, value: -6, to: now) }
    expect("never opened dmgs") { $0.kinds = [.installer]; $0.neverOpened = true }
    expect("5 biggest videos in downloads") {
        $0.kinds = [.video]; $0.order = .largest; $0.count = 5; $0.source = from("downloads") }
    expect("most used documents") { $0.kinds = [.document]; $0.order = .mostPicked }

    // Tags
    expect("#college pdfs") { $0.kinds = [.pdf]; $0.tags = ["college"] }
    expect("find files tagged College") { $0.tags = ["College"] }
    expect("tag invoice pdfs as finance, tax") {
        $0.action = .tag; $0.kinds = [.pdf]; $0.words = ["invoice"]; $0.newTags = ["finance", "tax"] }
    expect("add tag college to pdfs") { $0.action = .tag; $0.kinds = [.pdf]; $0.newTags = ["college"] }
    expect("tag them as brand") { $0.action = .tag; $0.previous = true; $0.newTags = ["brand"] }
    expect("remove tag college from them") {
        $0.action = .untag; $0.previous = true; $0.newTags = ["college"]; $0.tags = ["college"] }

    // Trash is explicit; unknown words are searched, never dropped.
    expect("delete old installers") { $0.action = .trash; $0.kinds = [.installer]; $0.words = ["old"] }
    expect("zzqq") { $0.words = ["zzqq"] }
    expect("") { _ in }
    expect("screnshots") { $0.kinds = [.screenshot] }

    // Nothing typed may crash it.
    let bits = ["", "to", "in", "from", "move", "them", "folder", "tag", "as", "#", "\"", "older", "than", "3",
                "months", "last", "new", "inside", "/", "..", "bigger", "not", "used"]
    var generator = SystemRandomNumberGenerator()
    for _ in 0..<3000 {
        let input = (0..<Int.random(in: 1...9, using: &generator)).map { _ in bits.randomElement()! }.joined(separator: " ")
        _ = parser.parse(input)
    }
    check(true, "random input parses")
}
