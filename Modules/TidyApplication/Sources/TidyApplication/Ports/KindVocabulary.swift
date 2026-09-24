public import Foundation

/// The words that mean a kind of file, so a suggested kind can be checked
/// against what the person actually said.
///
/// The model will name a kind whether or not one was asked for — "anything
/// bigger than 100 MB" came back as a rule about text files, which would have
/// moved almost nothing. A kind is kept only when a word for it is in the
/// request. Unlike a name fragment, that cannot be a plain substring test:
/// "screenshots" means images without containing the word, so the mapping has
/// to be written down.
public struct KindVocabulary: Hashable, Sendable {
    public let languageCode: String
    let wordsByKind: [String: Set<String>]

    public init(languageCode: String, wordsByKind: [String: Set<String>]) {
        self.languageCode = languageCode
        self.wordsByKind = wordsByKind
    }

    /// Whether `request` says anything that means `kind`.
    public func request(_ request: String, mentions kind: String) -> Bool {
        guard let words = wordsByKind[kind] else { return false }
        let said = Self.words(in: request)
        return words.contains { word in
            // Matched against whole words, so "documents" counts for text while
            // "document" inside "documentation" does not, and stemmed by prefix
            // so plurals do not each need listing.
            said.contains { $0 == word || $0 == word + "s" || $0 == word + "es" }
        }
    }

    /// The vocabulary for a language, or `nil` where none is written down — in
    /// which case the kind is taken on trust rather than silently dropped.
    public static func forLanguage(_ locale: Locale) -> KindVocabulary? {
        switch locale.language.languageCode?.identifier {
        case "en": english
        default: nil
        }
    }

    public static let english = KindVocabulary(
        languageCode: "en",
        wordsByKind: [
            "image": [
                "image", "photo", "picture", "pic", "screenshot", "screengrab",
                "graphic", "png", "jpg", "jpeg", "gif", "heic", "webp", "wallpaper"
            ],
            "video": [
                "video", "movie", "film", "clip", "recording", "footage",
                "mp4", "mov", "mkv", "avi"
            ],
            "audio": [
                "audio", "music", "song", "sound", "track", "podcast", "recording",
                "voice", "mp3", "wav", "aiff", "m4a", "flac"
            ],
            "pdf": ["pdf"],
            // No extension here whose files macOS does not file under the
            // kind: a kind kept beside it makes a rule those files never fit.
            // "docx" is not text, "woff" not a font, and "html", "css", ".ts"
            // and notebooks are not source code.
            "text": [
                "text", "document", "doc", "note", "letter", "writing", "essay",
                "report", "txt", "rtf", "markdown", "md"
            ],
            "archive": [
                "archive", "zip", "tarball", "backup", "compressed",
                "rar", "tar", "gz", "7z"
            ],
            "font": [
                "font", "typeface", "typography", "ttf", "otf"
            ],
            "code": [
                "code", "source", "programming", "swift", "python", "py",
                "javascript", "js", "java", "kotlin", "kt", "rust", "rs", "cpp"
            ],
            "script": [
                "script", "shell", "bash", "zsh", "sh", "command"
            ],
            "app": [
                "app", "application", "program"
            ]
        ]
    )

    private static func words(in text: String) -> Set<String> {
        Set(
            text.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
        )
    }
}
