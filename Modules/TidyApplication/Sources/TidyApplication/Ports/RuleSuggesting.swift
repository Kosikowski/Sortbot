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
                "If Apple Intelligence is available for this Mac, turn it on in System Settings to describe rules in your own words. You can also write rules by hand."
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

    /// Drops conditions the person never actually asked for.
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

        // Whole words, as a kind's are: a substring let "ts" through on
        // "documents", "md" on "receipts" and "h" on "photos".
        let said = Self.words(in: haystack)
        grounded.fileExtensions = fileExtensions
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .map { String($0.drop { $0 == "." }) }
            .filter { !$0.isEmpty && Self.words(said, say: $0) }

        // An age or a size in megabytes is kept only when the request gives
        // one that comes to that number and says which way it points, as a
        // size in pixels is below. A model fills the form in whatever it was
        // asked, with the numbers it likes best — those already in the
        // sentence — and "files from the last week" has nowhere to go but
        // "older than 7 days", which is the opposite.
        let age = AgeWording(haystack)
        grounded.olderThanDays = olderThanDays.flatMap { $0 > 0 && age.allows($0) ? $0 : nil }
        let size = SizeWording(haystack)
        grounded.largerThanMegabytes = largerThanMegabytes.flatMap { $0 > 0 && size.allows($0) ? $0 : nil }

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

    /// The words of `text`, in order, split as `KindVocabulary` splits them:
    /// at anything that is neither a letter nor a digit.
    static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// Whether `words` say `phrase` in words of its own.
    ///
    /// A phrase of several words — an extension like "code-off-snippet" —
    /// has to be said as all of them, in order. Its last word may carry a
    /// plural, as "PDFs" and "mp3s" do, matched the way `KindVocabulary`
    /// matches its words.
    static func words(_ words: [String], say phrase: String) -> Bool {
        let wanted = Self.words(in: phrase)
        guard !wanted.isEmpty, words.count >= wanted.count else { return false }
        let last = wanted.count - 1
        return (0 ... words.count - wanted.count).contains { start in
            wanted.indices.allSatisfy { offset in
                let word = words[start + offset]
                let target = wanted[offset]
                return word == target
                    || (offset == last && (word == target + "s" || word == target + "es"))
            }
        }
    }

    /// The parts of a request that say one thing each, so that a word
    /// pointing one way is taken only for the quantity said with it.
    ///
    /// Split where a sentence goes on to something else — a comma, semicolon
    /// or full stop with a space after it, "and", "but", "or", and their
    /// Polish — and never inside a number: "1,5 GB" and "1,000 MB" have no
    /// space after the comma.
    static func clauses(in text: String) -> [Substring] {
        text.split(separator: /[,;.]\s+|\s+(?:and|but|or|while|whereas|i|oraz|ale|lub|albo)\s+/)
    }

    /// The text with typographic apostrophes made plain, as the patterns
    /// spell them: "haven’t" arrives curled from anything pasted or typed
    /// with Smart Quotes on.
    static func plainApostrophes(_ text: String) -> String {
        text.replacing("\u{2019}", with: "'")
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

/// Why a description did not become a draft.
///
/// One case per thing the person could do differently. Every failure used to
/// be `notUnderstood`, so a description too long for the model, or one its
/// safety checks stopped, told the person to reword a sentence that was not
/// the problem. Cancellation is not among them: a suggestion nobody is
/// waiting for any more throws `CancellationError`, which needs no wording.
public enum RuleSuggestionError: Error, Equatable, Sendable {
    case unavailable(IntelligenceAvailability)
    /// The model answered, but with nothing that could be turned into a rule.
    case notUnderstood
    /// The description was more than the model can read at once. Its limit
    /// is counted in tokens rather than characters, so a description well
    /// inside the character cut can still be too long — one in a script that
    /// costs several tokens a character, say.
    case tooLong
    /// The model's safety checks stopped it answering, or it declined to.
    case declined
    /// The description is in a language the model does not read, whatever
    /// language the Mac is set to.
    case unsupportedLanguage
    /// The model is answering too many requests just now; asking again later
    /// may work where rewording would not.
    case busy
}

public protocol RuleSuggesting: Sendable {
    var availability: IntelligenceAvailability { get }
    /// A draft of the rule `text` describes.
    ///
    /// Throws `RuleSuggestionError`, or `CancellationError` once the task
    /// asking has been cancelled — whichever the model happened to fail with
    /// on the way out.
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

/// What a request says about how old files are, for deciding whether a
/// model's "older than so many days" is borne out.
///
/// Kept when one part of the request gives an age that comes to that many
/// days — "30 days", "a month", "2 weeks", "starsze niż rok" — and says the
/// files are older than it rather than newer: "older", "ago", "starsze",
/// "temu", or that they have not been opened in that long. The model has
/// only "older than" to fill in, so "files from the last week" can only come
/// back as older than seven days, which would move every file but those.
///
/// The direction is read in the same part of the request as the age, and a
/// word pointing the other way there undoes it: in "not older than 30 days"
/// the "older" is the wrong way round, and in "under 10 MB, more than a month
/// old" the "under" belongs to the size, not the age.
struct AgeWording {
    /// Every age the request gives the right way round, in days. A month is
    /// anything from 28 to 31 days and a year 365 or 366, since a model turns
    /// "a month" into either.
    private let spans: [ClosedRange<Int>]

    init(_ request: String) {
        let text = RuleSuggestion.plainApostrophes(request.lowercased())
        spans = RuleSuggestion.clauses(in: text)
            .filter(Self.pointsOlder)
            .flatMap { clause in clause.matches(of: Self.age).flatMap(Self.spans) }
    }

    func allows(_ days: Int) -> Bool {
        spans.contains { $0.contains(days) }
    }

    private static func spans(
        of match: Regex<(Substring, Substring?, Substring?, Substring)>.Match
    ) -> [ClosedRange<Int>] {
        let (whole, digits, word, unit) = match.output
        guard let days = days(per: unit) else { return [] }
        guard digits != nil || word != nil else {
            // A unit on its own is one of it — "starsze niż miesiąc" gives no
            // number at all — but not one spelt after a number this pattern
            // did not take, nor an abbreviation, which is only ever written
            // after one: "d" alone is no day.
            let before = whole[..<unit.startIndex].last { !$0.isWhitespace }
            guard !isAbbreviation(unit), !(before.map { $0.isNumber || "-+".contains($0) } ?? false) else {
                return []
            }
            return WrittenQuantity.span(of: 1, per: days).map { [$0] } ?? []
        }
        return WrittenQuantity.values(digits: digits, word: word)
            .compactMap { WrittenQuantity.span(of: $0, per: days) }
    }

    private static func pointsOlder(_ clause: Substring) -> Bool {
        // Not opened in so long is older than so long, whatever else is said:
        // "haven't been opened in the last 90 days" is old files, though
        // "last" on its own points the other way.
        if clause.contains(unused) { return true }
        return clause.contains(older) && !clause.contains(newer)
    }

    private static func isAbbreviation(_ unit: Substring) -> Bool {
        ["d", "w", "mo", "mos", "y"].contains(unit)
    }

    private static func days(per unit: Substring) -> ClosedRange<Double>? {
        switch unit {
        case "d": return 1 ... 1
        case "w": return 7 ... 7
        case "mo", "mos": return 28 ... 31
        case "y": return 365 ... 366
        default: break
        }
        if unit.hasPrefix("day") || unit.hasPrefix("dzie") || unit.hasPrefix("dni") { return 1 ... 1 }
        if unit.hasPrefix("week") || unit.hasPrefix("wk") || unit.hasPrefix("tydzie") || unit.hasPrefix("tygod") {
            return 7 ... 7
        }
        if unit.hasPrefix("fortnight") { return 14 ... 14 }
        if unit.hasPrefix("month") || unit.hasPrefix("miesi") { return 28 ... 31 }
        if unit.hasPrefix("year") || unit.hasPrefix("yr") || unit.hasPrefix("rok") || unit.hasPrefix("lat") {
            return 365 ... 366
        }
        return nil
    }

    /// A number, or one written as a word, and a unit of time after it, in
    /// English or Polish, whatever its ending. The number may be joined to
    /// the unit — "30d", "30-day" — or carry a plus, and one word may stand
    /// between them: "90+ days", "30 full days".
    ///
    /// Made afresh where it is used, like every pattern here: a `Regex` is not
    /// `Sendable`, so it cannot be a constant every caller shares.
    private static var age: Regex<(Substring, Substring?, Substring?, Substring)> { /(?:^|[^\p{L}\d])(?:(\d+(?:[.,]\d+)?)\+?[\s\-]*(?:(?:full|whole|calendar|complete|pełn\w*|cał\w*)\s+)?|(a|an|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|jeden|jedna|jedno|jednego|jedną|dwa|dwie|dwóch|dwu|trzy|trzech|cztery|czterech|pięć|pięciu|sześć|sześciu|siedem|siedmiu|osiem|ośmiu|dziewięć|dziewięciu|dziesięć|dziesięciu|jedenaście|dwanaście)[\s\-]+(?:(?:full|whole|calendar|complete|pełn\w*|cał\w*)\s+)?)?(days?|d|weeks?|wks?|w|fortnights?|months?|mos?|years?|yrs?|y|dzie[nń]|dni|dnia|dniach|tydzie[nń]|tygodni(?:e|a|ach)?|miesi[aą]c(?:e|a|u|ach)?|miesięcy|rok|roku|lata|lat|latach)(?![\p{L}\d])/ }

    /// Words that say the files are older than the age.
    private static var older: Regex<Substring> { /\b(?:older|oldest|old|ago|before|earlier|prior|stale|starsz\w*|star(?:e|y|ych|ego|ej|a)|temu|sprzed|przed|wcześniej)\b/ }

    /// Words that say the files have not been opened or changed in that long,
    /// which is older than it however the rest is put.
    private static var unused: Regex<Substring> { /(?:\bnot|\bnever|n't)\s+(?:been\s+|ever\s+)?(?:\w+\s+)?(?:open|touch|use|modif|chang|edit|access|look)\w*|\b(?:untouched|unopened|unused|unmodified|nieotwieran\w*|nieużywan\w*|nieruszan\w*|niezmienian\w*)\b|\bnie\s+(?:\w+\s+)?(?:otwier|otwar|używ|użyt|zmieni|rusz|modyfik)\w*/ }

    /// Words that point the other way — newer, within, not older — and so
    /// undo an "older" said beside them.
    private static var newer: Regex<Substring> { /\b(?:newer|newest|new|recent|recently|within|last|past|since|younger|youngest|less|fewer|under|nie|now(?:e|y|ych|a|sz\w*)|młodsz\w*|ostatni\w*|niedawn\w*|mniej|poniżej)\b|\bw\s+ciągu\b|(?:\bnot|\bno|n't)\s+(?:older|more)\b/ }
}

/// What a request says about how big files are, for deciding whether a
/// model's "larger than so many megabytes" is borne out.
///
/// Kept, as an age is, when one part of the request gives a size that comes
/// to that many megabytes — "100 MB", "1.5 GB", "a gigabyte" — and says the
/// files are larger than it, with nothing there pointing the other way:
/// "not larger than 100 MB" and "under 10 MB" are the opposite of the rule
/// the model can write. A gigabyte is 1,000 or 1,024 megabytes, whichever the
/// model counted in. Kilobytes are not read: no whole number of megabytes is
/// what "larger than 500 KB" says.
struct SizeWording {
    private let spans: [ClosedRange<Int>]

    init(_ request: String) {
        let text = RuleSuggestion.plainApostrophes(request.lowercased())
        spans = RuleSuggestion.clauses(in: text)
            .filter(Self.pointsLarger)
            .flatMap { clause in
                clause.matches(of: Self.size).flatMap { match in
                    let (_, digits, word, unit) = match.output
                    guard let megabytes = Self.megabytes(per: unit) else { return [ClosedRange<Int>]() }
                    return WrittenQuantity.values(digits: digits, word: word)
                        .compactMap { WrittenQuantity.span(of: $0, per: megabytes) }
                }
            }
    }

    func allows(_ megabytes: Int) -> Bool {
        spans.contains { $0.contains(megabytes) }
    }

    private static func pointsLarger(_ clause: Substring) -> Bool {
        // "No less than" and "nie mniej niż" are "at least", and their "no"
        // and "less" must not undo it.
        let clause = clause.replacing(atLeast, with: " at least ")
        return clause.contains(larger) && !clause.contains(smaller)
    }

    private static func megabytes(per unit: Substring) -> ClosedRange<Double>? {
        if unit.hasPrefix("m") { return 1 ... 1 }
        if unit.hasPrefix("g") { return 1_000 ... 1_024 }
        if unit.hasPrefix("t") { return 1_000_000 ... 1_048_576 }
        return nil
    }

    /// A number — grouped in thousands or not, with a decimal part or not —
    /// or one written as a word, and a unit of size after it.
    private static var size: Regex<(Substring, Substring?, Substring?, Substring)> { /(?:^|[^\p{L}\d])(?:(\d{1,3}(?:[,. \u{00A0}\u{202F}]\d{3})+|\d+(?:[.,]\d+)?)\+?\s*|(a|an|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|jeden|jedna|jedno|jednego|jedną|dwa|dwie|dwóch|dwu|trzy|trzech|cztery|czterech|pięć|pięciu|sześć|sześciu|siedem|siedmiu|osiem|ośmiu|dziewięć|dziewięciu|dziesięć|dziesięciu|jedenaście|dwanaście)\s+)(mb|mib|megabytes?|megabajt\w*|gb|gib|gigabytes?|gigs?|gigabajt\w*|tb|tib|terabytes?|terabajt\w*)(?![\p{L}\d])/ }

    /// Words that say the files are larger than the size.
    private static var larger: Regex<Substring> { /\b(?:larger|largest|large|bigger|biggest|big|greater|more|over|above|exceed\w*|huge|heavy|heavier|at least|większ\w*|duż\w*|ogromn\w*|ponad|powyżej|przekracz\w*|co najmniej)\b/ }

    /// "At least" said with a negative in it, in English and Polish.
    private static var atLeast: Regex<Substring> { /\b(?:not|no)\s+(?:less|smaller|fewer)\s+than\b|\bnie\s+mniej\w*(?:\s+niż)?/ }

    /// Words that point the other way — smaller, under, not larger — and so
    /// undo a "larger" said beside them.
    private static var smaller: Regex<Substring> { /\b(?:not|no|never|under|below|less|lesser|smaller|smallest|fewer|tiny|little|max|maximum|within|nie|mniejsz\w*|poniżej|mał\w*|maks\w*|najwyżej)\b|\bat\s+most\b|\bup\s+to\b|n't/ }
}

/// A number as a request writes it, and the whole units it may come to.
enum WrittenQuantity {
    /// Numbers written as words, in English and Polish, as far as anyone
    /// writes them in a sentence about files.
    private static let words: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "jeden": 1, "jedna": 1, "jedno": 1, "jednego": 1, "jedną": 1,
        "dwa": 2, "dwie": 2, "dwóch": 2, "dwu": 2, "trzy": 3, "trzech": 3,
        "cztery": 4, "czterech": 4, "pięć": 5, "pięciu": 5, "sześć": 6, "sześciu": 6,
        "siedem": 7, "siedmiu": 7, "osiem": 8, "ośmiu": 8, "dziewięć": 9, "dziewięciu": 9,
        "dziesięć": 10, "dziesięciu": 10, "jedenaście": 11, "dwanaście": 12
    ]

    /// What the number may mean. "1,000" is a thousand in English and one in
    /// Polish, and both are offered: only membership is asked, so a reading
    /// that was not meant cannot keep a number the model did not also
    /// propose.
    static func values(digits: Substring?, word: Substring?) -> [Double] {
        if let word { return words[String(word)].map { [$0] } ?? [] }
        guard let digits else { return [] }

        var values: [Double] = []
        let groups = digits.split(whereSeparator: { !$0.isNumber })
        if groups.count > 1, groups.dropFirst().allSatisfy({ $0.count == 3 }) {
            values += Double(groups.joined()).map { [$0] } ?? []
        }
        if groups.count <= 2 {
            values += Double(String(digits).replacing(",", with: ".")).map { [$0] } ?? []
        }
        return values
    }

    /// The whole units `value` of something comes to, when one of it is
    /// `per` of them — rounded outwards, so "1.5 years" allows 547 to 549
    /// days. `nil` for a number too large to be a rule.
    static func span(of value: Double, per: ClosedRange<Double>) -> ClosedRange<Int>? {
        let lower = (value * per.lowerBound).rounded(.down)
        let upper = (value * per.upperBound).rounded(.up)
        guard lower.isFinite, upper.isFinite, lower >= 0, upper < 1e15 else { return nil }
        return Int(lower) ... Int(upper)
    }
}
