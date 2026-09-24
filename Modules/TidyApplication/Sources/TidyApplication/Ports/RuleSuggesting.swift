internal import Foundation
internal import TidyDomain

/// Whether the app can turn a sentence into a rule on this machine.
public enum IntelligenceAvailability: Hashable, Sendable {
    case available
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case languageNotSupported(languageCode: String)
    case unknown

    public var isAvailable: Bool { self == .available }

    /// The language's own name rather than its code: "isn't available in pl yet"
    /// tells the reader nothing, and they are the one being told no.
    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)
            ?? (code.isEmpty ? localised("this language") : code)
    }

    /// What to tell the user, when there is anything to tell. Written so the
    /// manual rule builder never looks like a lesser option — it is the one that
    /// always works.
    public var explanation: String? {
        switch self {
        case .available:
            nil
        case .deviceNotEligible:
            localised("This Mac can't run Apple Intelligence, so rules are written by hand here.")
        case .notEnabled:
            localised(
                "Turn on Apple Intelligence in System Settings to describe rules in your own words."
            )
        case .modelNotReady:
            localised(
                "Apple Intelligence is still getting ready. You can write the rule by hand in the meantime."
            )
        case let .languageNotSupported(languageCode):
            localised(
                "Describing rules in words isn't available in \(Self.languageName(languageCode)) yet, so rules are written by hand here."
            )
        case .unknown:
            localised(
                "Describing rules in words isn't available right now, so rules are written by hand here."
            )
        }
    }
}

/// A rule the model proposed, in the same vocabulary the editor already uses.
///
/// Deliberately not a `TidyRule`: what comes back is a *draft* for the user to
/// read and change. The rule is only ever made by a person pressing the button.
public struct RuleSuggestion: Hashable, Sendable {
    public var fileKind: String?
    public var nameContains: String?
    public var fileExtensions: [String]
    public var olderThanDays: Int?
    public var largerThanMegabytes: Int?
    public var destination: String

    public init(
        fileKind: String? = nil,
        nameContains: String? = nil,
        fileExtensions: [String] = [],
        olderThanDays: Int? = nil,
        largerThanMegabytes: Int? = nil,
        destination: String = ""
    ) {
        self.fileKind = fileKind
        self.nameContains = nameContains
        self.fileExtensions = fileExtensions
        self.olderThanDays = olderThanDays
        self.largerThanMegabytes = largerThanMegabytes
        self.destination = destination
    }

    /// A suggestion with no conditions would match every file, so it is never
    /// made into a rule by itself; only a folder for files whose clauses the
    /// editor already has.
    public var hasAnyCondition: Bool {
        fileKind != nil
            || !(nameContains ?? "").isEmpty
            || !fileExtensions.isEmpty
            || olderThanDays != nil
            || largerThanMegabytes != nil
    }

    public var isUsable: Bool {
        hasAnyCondition && RelativePath.sanitisedDirectory(destination) != nil
    }

    /// Drops text conditions the person never actually typed.
    ///
    /// A model asked to fill in a form fills in the whole form. Asked for a rule
    /// about size, it also volunteered a name fragment and a list of file types
    /// that appeared nowhere in the request — plausible, confidently wrong, and
    /// the sort of thing someone accepts without reading. A word or an extension
    /// is only kept when it is there in the request to point at.
    ///
    /// The destination is cut out of the evidence first. "Anything bigger than
    /// 100 MB goes to Large Files" names the folder, not the files, and matching
    /// against the whole sentence let "Large Files" back in as a name condition —
    /// a rule that would then move almost nothing.
    ///
    /// A kind needs a vocabulary rather than a substring test, since a word can
    /// mean a kind without containing its name. Without one — a language nobody
    /// has written the words down for — the kind is taken on trust.
    public func grounded(
        in request: String,
        kinds vocabulary: KindVocabulary? = .english
    ) -> RuleSuggestion {
        let haystack = Self.evidence(in: request, ignoring: destination)
        var grounded = self

        if let vocabulary, let kind = fileKind, !vocabulary.request(haystack, mentions: kind) {
            grounded.fileKind = nil
        }

        if let word = nameContains?.trimmingCharacters(in: .whitespacesAndNewlines),
           word.isEmpty || !haystack.contains(word.lowercased()) {
            grounded.nameContains = nil
        }

        grounded.fileExtensions = fileExtensions
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .map { String($0.drop { $0 == "." }) }
            .filter { !$0.isEmpty && haystack.contains($0) }

        return grounded
    }

    /// The request with the place the folder is named struck out, so a folder
    /// name cannot be read back as a condition on the files going into it.
    ///
    /// Only that one mention goes. "Put invoices in a folder called Invoices"
    /// still says "invoices" about the files, and it would be a poor rule that
    /// threw that away because the folder happens to share the word.
    private static func evidence(in request: String, ignoring destination: String) -> String {
        let evidence = request.lowercased()
        let folder = destination
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !folder.isEmpty,
              let mention = evidence.range(of: folder, options: .backwards)
        else {
            return evidence
        }
        return evidence.replacingCharacters(in: mention, with: " ")
    }
}

public enum RuleSuggestionError: Error, Equatable, Sendable {
    case unavailable(IntelligenceAvailability)
    /// The model answered, but with nothing that could be turned into a rule.
    case notUnderstood
}

public protocol RuleSuggesting: Sendable {
    var availability: IntelligenceAvailability { get }
    func suggestRule(describedBy text: String) async throws -> RuleSuggestion
}
