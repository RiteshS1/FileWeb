import Foundation

/// What a file is, judged from its name and extension only. Contents are never read.
public enum FileKind: String, CaseIterable, Sendable, Codable {
    case screenshot, recording, image, video, audio, pdf, document, spreadsheet
    case presentation, archive, installer, code, app, folder, other

    public var label: String {
        switch self {
        case .screenshot: return "screenshots"
        case .recording: return "screen recordings"
        case .image: return "images"
        case .video: return "videos"
        case .audio: return "audio"
        case .pdf: return "PDFs"
        case .document: return "documents"
        case .spreadsheet: return "spreadsheets"
        case .presentation: return "presentations"
        case .archive: return "archives"
        case .installer: return "installers"
        case .code: return "code files"
        case .app: return "apps"
        case .folder: return "folders"
        case .other: return "other files"
        }
    }

    /// Words a person might type for this kind.
    var words: [String] {
        switch self {
        case .screenshot: return ["screenshot", "screenshots", "screengrab", "screengrabs"]
        case .recording: return ["recording", "recordings", "screenrecording", "screenrecordings"]
        case .image: return ["image", "images", "photo", "photos", "picture", "pictures", "pics"]
        case .video: return ["video", "videos", "movie", "movies", "clips"]
        case .audio: return ["audio", "songs", "music", "mp3s"]
        case .pdf: return ["pdf", "pdfs"]
        case .document: return ["document", "documents", "docs"]
        case .spreadsheet: return ["spreadsheet", "spreadsheets", "excel", "csvs"]
        case .presentation: return ["presentation", "presentations", "slides", "decks"]
        case .archive: return ["archive", "archives", "zips", "zip"]
        case .installer: return ["installer", "installers", "dmg", "dmgs", "pkg", "pkgs"]
        case .code: return ["code", "scripts"]
        case .app: return ["apps", "applications"]
        case .folder: return ["folders", "directories"]
        case .other: return []
        }
    }

    static let extensions: [FileKind: Set<String>] = [
        .image: ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "svg", "raw", "cr2", "nef", "dng", "psd", "ai"],
        .video: ["mov", "mp4", "m4v", "mkv", "avi", "webm"],
        .audio: ["mp3", "m4a", "wav", "aac", "flac", "aiff", "ogg"],
        .pdf: ["pdf"],
        .document: ["doc", "docx", "pages", "txt", "rtf", "md", "odt", "epub"],
        .spreadsheet: ["xls", "xlsx", "numbers", "csv", "tsv", "ods"],
        .presentation: ["ppt", "pptx", "key", "odp"],
        .archive: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"],
        .installer: ["dmg", "pkg", "iso", "xip"],
        .code: ["swift", "py", "js", "ts", "tsx", "jsx", "java", "c", "cpp", "h", "go", "rs", "rb", "php", "sh", "html", "css", "json", "yaml", "yml", "toml", "sql", "ipynb"],
        .app: ["app"],
    ]

    /// Every kind a file belongs to: a screenshot is also an image.
    public static func kinds(name: String, isFolder: Bool, isScreenCapture: Bool) -> Set<FileKind> {
        if isFolder { return [.folder] }
        let ext = (name as NSString).pathExtension.lowercased()
        let lower = name.precomposedStringWithCanonicalMapping.lowercased()
        var found = Set(extensions.filter { $0.value.contains(ext) }.map(\.key))
        if found.contains(.image), isScreenCapture || lower.hasPrefix("screenshot") || lower.hasPrefix("screen shot") {
            found.insert(.screenshot)
        }
        if found.contains(.video), lower.hasPrefix("screen recording") { found.insert(.recording) }
        return found.isEmpty ? [.other] : found
    }
}

public struct FileItem: Identifiable, Equatable, Sendable {
    public var url: URL
    public var kinds: Set<FileKind>
    public var size: Int64
    public var added: Date
    public var modified: Date
    /// Nil when macOS has no record of the file being opened.
    public var lastUsed: Date?
    public var tags: [String]
    public var picks: Int

    public var id: URL { url }
    public var name: String { url.lastPathComponent }
    public var isFolder: Bool { kinds.contains(.folder) }

    public init(url: URL, kinds: Set<FileKind>, size: Int64 = 0, added: Date = .distantPast,
                modified: Date = .distantPast, lastUsed: Date? = nil, tags: [String] = [], picks: Int = 0) {
        self.url = url
        self.kinds = kinds
        self.size = size
        self.added = added
        self.modified = modified
        self.lastUsed = lastUsed
        self.tags = tags
        self.picks = picks
    }
}
