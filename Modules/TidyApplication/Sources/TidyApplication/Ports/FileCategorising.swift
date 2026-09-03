public import Foundation

/// What the app knows about one file when it asks what the file is.
///
/// A name and, where there was any worth reading, the words inside it. Never the
/// file itself: whatever reads the bytes does so once, close to the disk, and
/// hands over text.
public struct FileSummary: Hashable, Sendable, Identifiable {
    public let relativePath: String
    public let fileName: String
    public let pathExtension: String
    public let extractedText: String?

    public var id: String { relativePath }

    public init(
        relativePath: String,
        fileName: String,
        pathExtension: String,
        extractedText: String? = nil
    ) {
        self.relativePath = relativePath
        self.fileName = fileName
        self.pathExtension = pathExtension
        self.extractedText = extractedText
    }
}

/// The kinds of document the app will venture an opinion about.
///
/// A closed list on purpose. Asked for a folder name in its own words the model
/// invents a new one for every file, and a tidy that scatters files across
/// fourteen freshly-invented folders is worse than one that does nothing. These
/// are the readings that earn a suggestion; anything else is `.unknown`, which
/// says nothing rather than guessing.
public enum DocumentCategory: String, CaseIterable, Hashable, Sendable {
    case receipt
    case invoice
    case bankStatement
    case contract
    case ticket
    case manual
    case report
    case letter
    case unknown

    /// Where a file of this kind is proposed to go. Nested so the suggestion
    /// reads as a refinement of the user's filing rather than a competing scheme.
    public var destination: String? {
        switch self {
        case .receipt: "Finance/Receipts"
        case .invoice: "Finance/Invoices"
        case .bankStatement: "Finance/Statements"
        case .contract: "Documents/Contracts"
        case .ticket: "Travel"
        case .manual: "Manuals"
        case .report: "Documents/Reports"
        case .letter: "Documents/Letters"
        case .unknown: nil
        }
    }

    /// How the suggestion is worded in the preview. Hedged deliberately — the
    /// app is reading a document, not knowing it.
    ///
    /// Only the wording is translated. `destination` above stays as it is, for
    /// the same reason the built-in categories do: a folder that renamed itself
    /// when the user changed language would scatter their files.
    public var reading: String? {
        switch self {
        case .receipt: localised("Looks like a receipt")
        case .invoice: localised("Looks like an invoice")
        case .bankStatement: localised("Looks like a bank statement")
        case .contract: localised("Looks like a contract")
        case .ticket: localised("Looks like a ticket or booking")
        case .manual: localised("Looks like a manual")
        case .report: localised("Looks like a report")
        case .letter: localised("Looks like a letter")
        case .unknown: nil
        }
    }
}

/// A proposal about one file, for the user to accept or ignore in the preview.
public struct CategorySuggestion: Hashable, Sendable, Identifiable {
    public let relativePath: String
    public let category: DocumentCategory
    public let destination: String
    public let reading: String

    public var id: String { relativePath }

    /// `nil` for a category with nothing to say, so an empty reading can never
    /// reach the preview as a blank row.
    public init?(relativePath: String, category: DocumentCategory) {
        guard let destination = category.destination, let reading = category.reading else {
            return nil
        }
        self.relativePath = relativePath
        self.category = category
        self.destination = destination
        self.reading = reading
    }
}

/// Reads what a file appears to be.
public protocol FileCategorising: Sendable {
    var availability: IntelligenceAvailability { get }
    /// How much text is worth reading out of a file for this categoriser. Asked
    /// rather than assumed, so whoever does the reading — the expensive half —
    /// does not have to know what the categoriser will do with it.
    var usefulTextLength: Int { get }
    /// Returns only the files it has something to say about, so an empty result
    /// means "no opinion" rather than "failed".
    func suggestCategories(for files: [FileSummary]) async -> [CategorySuggestion]
}

/// Reads the words out of a file, for the categoriser to work from.
///
/// Separate from categorising because it is the only part that touches the disk,
/// and so the only part that has to run inside the folder's sandbox grant.
public protocol DocumentTextExtracting: Sendable {
    /// `nil` when the file holds no readable text, or reading it would cost more
    /// than the answer is worth.
    func extractText(from url: URL, limit: Int) async -> String?
}
