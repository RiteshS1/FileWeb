import Foundation

public enum Action: String, CaseIterable, Sendable {
    case find, move, tag, untag, trash, open

    public var label: String {
        switch self {
        case .find: return "Find"
        case .move: return "Move"
        case .tag: return "Add tag"
        case .untag: return "Remove tag"
        case .trash: return "Move to Trash"
        case .open: return "Open"
        }
    }
}

public enum Order: String, CaseIterable, Sendable {
    case newest, oldest, largest, mostPicked, name

    public var label: String {
        switch self {
        case .newest: return "Newest first"
        case .oldest: return "Oldest first"
        case .largest: return "Largest first"
        case .mostPicked: return "Picked most"
        case .name: return "By name"
        }
    }
}

/// A folder as typed, or one chosen from a menu.
public enum Place: Equatable, Sendable {
    case phrase(String)
    case folder(URL)
}

public struct Target: Equatable, Sendable {
    public var place: Place
    /// "inside screenshots" in "a logo folder inside screenshots".
    public var parent: String?
    public init(_ place: Place, parent: String? = nil) {
        self.place = place
        self.parent = parent
    }
}

/// One request. The slots in the bar edit exactly these fields.
public struct Query: Equatable, Sendable {
    public var action: Action = .find
    public var kinds: Set<FileKind> = []
    /// Each must appear in the file's name or one of its tags.
    public var words: [String] = []
    public var tags: [String] = []
    /// Tags to add or remove.
    public var newTags: [String] = []
    public var addedAfter: Date?
    public var addedBefore: Date?
    public var modifiedAfter: Date?
    public var usedAfter: Date?
    public var unusedSince: Date?
    public var neverOpened = false
    public var minSize: Int64?
    public var maxSize: Int64?
    public var source: Place?
    public var destination: Target?
    /// "them": the files from the last action.
    public var previous = false
    public var everything = false
    /// Folders meant as things in themselves: "the screen recordings folder".
    public var folders: [String] = []
    /// Set when the request is for something FileWeb doesn't do, with why.
    public var unsupported: String?
    /// Said "current" or "existing", so no folder may be made.
    public var existingOnly = false
    /// Chosen after being shown the folders with similar names.
    public var allowNew = false
    public var order: Order?
    public var count: Int?

    public init() {}

    /// False when nothing says which files are meant.
    public var narrows: Bool {
        !kinds.isEmpty || !folders.isEmpty || !words.isEmpty || !tags.isEmpty || addedAfter != nil || addedBefore != nil
            || modifiedAfter != nil || usedAfter != nil || unusedSince != nil || neverOpened
            || minSize != nil || maxSize != nil || count != nil || previous
    }
}
