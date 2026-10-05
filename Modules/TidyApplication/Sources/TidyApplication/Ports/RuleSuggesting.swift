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
    /// Limits on an image's size in pixels, as displayed: "smaller than
    /// 800x600" is narrower than 800 and shorter than 600.
    public var narrowerThanPixels: Int?
    public var widerThanPixels: Int?
    public var shorterThanPixels: Int?
    public var tallerThanPixels: Int?
    public var destination: String

    public init(
        fileKind: String? = nil,
        nameContains: String? = nil,
        fileExtensions: [String] = [],
        olderThanDays: Int? = nil,
        largerThanMegabytes: Int? = nil,
        narrowerThanPixels: Int? = nil,
        widerThanPixels: Int? = nil,
        shorterThanPixels: Int? = nil,
        tallerThanPixels: Int? = nil,
        destination: String = ""
    ) {
        self.fileKind = fileKind
        self.nameContains = nameContains
        self.fileExtensions = fileExtensions
        self.olderThanDays = olderThanDays
        self.largerThanMegabytes = largerThanMegabytes
        self.narrowerThanPixels = narrowerThanPixels
        self.widerThanPixels = widerThanPixels
        self.shorterThanPixels = shorterThanPixels
        self.tallerThanPixels = tallerThanPixels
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
            || narrowerThanPixels != nil
            || widerThanPixels != nil
            || shorterThanPixels != nil
            || tallerThanPixels != nil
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

        // A size in pixels is kept only when the request talks about that
        // side of a picture and the number was typed as a size. Asked about
        // one side, a model fills in the other three with whatever it likes —
        // and the number it likes best is one already in the sentence: "older
        // than 30 days" came back "shorter than 30 px" as readily as not.
        let sizes = PixelWording(haystack)
        let keep = { (limit: Int?, side: PixelWording.Side, bound: PixelWording.Bound) in
            limit.flatMap { $0 > 0 && sizes.allows($0, on: side, bound: bound) ? $0 : nil }
        }
        grounded.narrowerThanPixels = keep(narrowerThanPixels, .width, .below)
        grounded.widerThanPixels = keep(widerThanPixels, .width, .above)
        grounded.shorterThanPixels = keep(shorterThanPixels, .height, .below)
        grounded.tallerThanPixels = keep(tallerThanPixels, .height, .above)

        return grounded
    }

    /// Every whole number written in the text. Digits run into letters count:
    /// "800x600" is 800 and 600, and "800px" is 800. A number grouped in
    /// thousands — "1,920", "1.920", "1 920" — counts whole as well as in its
    /// parts, since only membership is asked: a part that was not meant
    /// cannot add a limit the model did not also propose. A group is a whole
    /// run of digits, so "2023 100" is not read as 23100.
    static func numbers(in text: String) -> Set<Int> {
        var numbers: Set<Int> = []
        for match in text.matches(of: /\d+/) {
            if let number = Int(match.output) { numbers.insert(number) }
        }
        // Started at the beginning or after something that is not a digit —
        // the group's own first digit — since Swift's regexes cannot look
        // behind.
        for match in text.matches(of: /(?:^|[^\d])(\d{1,3}(?:[,. \u{00A0}\u{202F}]\d{3})+)(?!\d)/) {
            let digits = match.output.1.filter(\.isNumber)
            if let number = Int(digits) { numbers.insert(number) }
        }
        return numbers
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

/// What a request says about the size of a picture, for deciding which of a
/// model's pixel limits it bears out.
///
/// A limit is kept when three things are in the request: its number, typed as
/// a size; its side — width or height, or pixels and resolutions, which speak
/// for both; and its direction — below or above. The last is what stops a
/// model asked for "smaller than 800x600" adding "wider than 800" beside
/// "narrower than 800": a rule that would match nothing.
struct PixelWording {
    enum Side { case width, height }
    /// Which way a limit points: "narrower" and "shorter" are below it,
    /// "wider" and "taller" above.
    enum Bound { case below, above }

    /// Numbers written as sizes: every number, less those that belong to
    /// something else — "30 days", "10 MB", "50%".
    private let numbers: Set<Int>
    private let mentionsPixels: Bool
    private let mentionsWidth: Bool
    private let mentionsHeight: Bool
    /// Words that point one way for either side: "smaller", "at least".
    private let pointsBelow: Bool
    private let pointsAbove: Bool
    /// Words that name a side and a way at once: "narrower", "taller".
    private let widthBelow: Bool
    private let widthAbove: Bool
    private let heightBelow: Bool
    private let heightAbove: Bool

    init(_ request: String) {
        let text = request.lowercased()
        // A number — grouped in thousands or not, with a decimal part or not —
        // and the unit straight after it, in English or Polish, whatever its
        // ending: "30 dni" and "30 dniach" are both days.
        let otherUnits = /(?:^|[^\d])(?:\d{1,3}(?:[,. \u{00A0}\u{202F}]\d{3})+|\d+)(?:[.,]\d+)?\s*(?:days?|weeks?|months?|years?|yrs?|hours?|hrs?|minutes?|mins?|seconds?|secs?|[kmgt]b|[kmgt]ib|bytes?|kilobytes?|megabytes?|gigabytes?|terabytes?|%|percent|dni\w*|dzie[nń]|tydzie[nń]|tygodni\w*|miesi[aą]c\w*|miesięc\w*|lat\w*|rok\w*|godzin\w*|minut\w*|sekund\w*|bajt\w*)(?!\w)/
        numbers = RuleSuggestion.numbers(in: text.replacing(otherUnits, with: " "))

        // Either side: pixels, a resolution, or one written as 800x600, 800 by
        // 600 or, in Polish, 800 na 600.
        mentionsPixels = text.contains(/\bpx\b|\d\s*px|\bpixel|\bpiksel|\bresolution|\brozdzielczo|\d\s*(?:x|×|\*|by|na)\s*\d/)
        // Whole words only: "tall" is in "install", "wide" in "worldwide".
        mentionsWidth = text.contains(/\b(?:wide|wider|widest|width|narrow\w*|szerok\w*|szersz\w*|w[aą]sk\w*|w[eę][zż]sz\w*)\b/)
        mentionsHeight = text.contains(/\b(?:tall\w*|height|high|higher|short\w*|wysok\w*|wy[zż]sz\w*|nisk\w*|ni[zż]sz\w*)\b/)

        pointsBelow = text.contains(/\b(?:smaller|smallest|less|lower|under|below|beneath|at most|up to|max\w*|mniejsz\w*|poni[zż]ej|co najwy[zż]ej|nie wi[eę]cej|maks\w*)\b/)
        pointsAbove = text.contains(/\b(?:larger|largest|bigger|biggest|greater|more|over|above|at least|min\w*|wi[eę]ksz\w*|powy[zż]ej|ponad|co najmniej|nie mniej)\b/)
        widthBelow = text.contains(/\b(?:narrow\w*|w[eę][zż]sz\w*|w[aą]sk\w*)\b/)
        widthAbove = text.contains(/\b(?:wider|widest|szersz\w*)\b/)
        heightBelow = text.contains(/\b(?:short\w*|ni[zż]sz\w*|nisk\w*)\b/)
        heightAbove = text.contains(/\b(?:tall\w*|higher|wy[zż]sz\w*)\b/)
    }

    /// Whether a limit of this many pixels, on this side and pointing this
    /// way, was asked for.
    ///
    /// The number typed, or the one beside it that an inclusive phrasing needs:
    /// a limit is strict, so "at least 1920 wide" is wider than 1919 and "at
    /// most 800 wide" narrower than 801. Only that one step, and only in the
    /// direction the limit points — a "wider than 1921" is not borne out by
    /// "1920", since nothing inclusive makes it.
    func allows(_ pixels: Int, on side: Side, bound: Bound) -> Bool {
        let inclusive = bound == .above ? pixels + 1 : pixels - 1
        guard numbers.contains(pixels) || numbers.contains(inclusive) else { return false }

        let sideNamed = switch side {
        case .width: mentionsPixels || mentionsWidth
        case .height: mentionsPixels || mentionsHeight
        }
        let wayNamed = switch (side, bound) {
        case (.width, .below): pointsBelow || widthBelow
        case (.width, .above): pointsAbove || widthAbove
        case (.height, .below): pointsBelow || heightBelow
        case (.height, .above): pointsAbove || heightAbove
        }
        return sideNamed && wayNamed
    }
}
