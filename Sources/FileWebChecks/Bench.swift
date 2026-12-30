import FileWebCore
import Foundation

func bench() {
    let library = Library(home: FileManager.default.homeDirectoryForCurrentUser)
    func time<T>(_ label: String, _ work: () -> T, _ describe: (T) -> String) -> T {
        let start = Date()
        let result = work()
        print(String(format: "%@: %.2f s, %@", label, -start.timeIntervalSinceNow, describe(result)))
        return result
    }
    let folders = time("folder index", { library.folders() }) { "\($0.count) folders" }
    let engine = Engine(library: library, folders: folders)
    for text in ["move screenshots into Screenshots", "find resume", "find pdfs added this year", "resume"] {
        _ = time("\"\(text)\"", { engine.plan(Parser().parse(text)) }) { "\($0.items.count) items" }
    }
}
