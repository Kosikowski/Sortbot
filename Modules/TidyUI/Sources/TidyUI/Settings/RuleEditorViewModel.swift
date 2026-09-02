public import Foundation
public import Observation
public import TidyDomain

/// One clause of the sentence the user is building.
public struct RuleConditionDraft: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case fileKind
        case nameContains
        case fileExtension
        case olderThan
        case newerThan
        case largerThan
        case hasTag

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .fileKind: "is a"
            case .nameContains: "whose name contains"
            case .fileExtension: "with extension"
            case .olderThan: "older than"
            case .newerThan: "newer than"
            case .largerThan: "larger than"
            case .hasTag: "tagged"
            }
        }

        var usesText: Bool {
            self == .nameContains || self == .fileExtension || self == .hasTag
        }

        var usesNumber: Bool {
            self == .olderThan || self == .newerThan || self == .largerThan
        }

        var usesFileKind: Bool {
            self == .fileKind
        }
    }

    public let id: UUID
    public var kind: Kind
    public var text: String
    public var number: Int
    public var fileKind: RuleFileKind
    public var dateField: DateField

    public init(
        id: UUID = UUID(),
        kind: Kind = .fileKind,
        text: String = "",
        number: Int = 30,
        fileKind: RuleFileKind = .image,
        dateField: DateField = .modified
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.number = number
        self.fileKind = fileKind
        self.dateField = dateField
    }

    /// `nil` when the clause is incomplete — an empty "name contains" would
    /// otherwise match every file in the folder.
    func makeCondition() -> FileCondition? {
        switch kind {
        case .fileKind:
            return .conformsToType(fileKind.typeIdentifier)
        case .nameContains:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .nameContains(trimmed)
        case .fileExtension:
            // ".pdf, .docx" is the natural way to type these, but a candidate's
            // extension never carries the dot — keeping it would build a rule
            // that silently matches nothing.
            let extensions = Set(
                text.split(whereSeparator: { $0 == "," || $0 == " " })
                    .map {
                        $0.trimmingCharacters(in: .whitespaces)
                            .lowercased()
                            .drop { $0 == "." }
                    }
                    .map(String.init)
                    .filter { !$0.isEmpty }
            )
            return extensions.isEmpty ? nil : .pathExtensionIn(extensions)
        case .olderThan:
            return number > 0 ? .olderThan(days: number, field: dateField) : nil
        case .newerThan:
            return number > 0 ? .newerThan(days: number, field: dateField) : nil
        case .largerThan:
            return number > 0 ? .largerThan(bytes: Int64(number) * 1_048_576) : nil
        case .hasTag:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .hasTag(trimmed)
        }
    }
}

/// The file kinds offered in the sentence builder, in the vocabulary people use
/// rather than uniform type identifiers.
public enum RuleFileKind: String, CaseIterable, Sendable, Identifiable {
    case image
    case movie
    case audio
    case pdf
    case text
    case archive

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .image: "image"
        case .movie: "video"
        case .audio: "audio file"
        case .pdf: "PDF"
        case .text: "text file"
        case .archive: "archive"
        }
    }

    var typeIdentifier: String {
        switch self {
        case .image: "public.image"
        case .movie: "public.movie"
        case .audio: "public.audio"
        case .pdf: "com.adobe.pdf"
        case .text: "public.text"
        case .archive: "public.archive"
        }
    }
}

@MainActor
@Observable
public final class RuleEditorViewModel: Identifiable {
    public let id = UUID()
    public var name: String = ""
    public var destination: String = ""
    /// Renaming is off unless asked for: a file's name is the user's, and
    /// changing it is a bigger liberty than moving it.
    public var renameStyle: RenameStyle = .keepOriginal
    public private(set) var conditions: [RuleConditionDraft] = [RuleConditionDraft()]
    public private(set) var validationMessage: String?

    private let store: any SettingsStoring
    private let onSaved: @MainActor () async -> Void
    /// When set, the rule applies to that folder alone rather than everywhere.
    private let folderID: FolderID?
    private let folderName: String?

    public init(
        store: any SettingsStoring,
        folderID: FolderID? = nil,
        folderName: String? = nil,
        onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        self.store = store
        self.folderID = folderID
        self.folderName = folderName
        self.onSaved = onSaved
    }

    /// Says plainly how far the rule reaches, so a folder-only rule is never
    /// mistaken for a global one.
    public var scopeDescription: String {
        guard let folderName else { return "Applies to every folder you tidy." }
        return "Applies to \(folderName) only."
    }

    /// The sentence as it currently reads, so the user sees the rule they are
    /// building rather than a form they must imagine the effect of.
    public var sentence: String {
        let clauses = conditions.compactMap(Self.describe)
        let subject = clauses.isEmpty ? "files" : clauses.joined(separator: ", and ")
        let target = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let move = "Move \(subject) to \(target.isEmpty ? "…" : target)"
        return renameStyle.isRenaming ? "\(move), renaming them \(Self.describe(renameStyle))" : move
    }

    public var canSave: Bool {
        !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !conditions.compactMap { $0.makeCondition() }.isEmpty
    }

    public func addCondition() {
        conditions.append(RuleConditionDraft())
    }

    public func removeCondition(id: RuleConditionDraft.ID) {
        // Always leave one clause: a rule with no conditions would claim every file.
        guard conditions.count > 1 else { return }
        conditions.removeAll { $0.id == id }
    }

    public func update(_ condition: RuleConditionDraft) {
        guard let index = conditions.firstIndex(where: { $0.id == condition.id }) else { return }
        conditions[index] = condition
    }

    public func save() async -> Bool {
        let usable = conditions.compactMap { $0.makeCondition() }
        let destination = destination.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !destination.isEmpty else {
            validationMessage = "Choose a folder to move matching files into."
            return false
        }
        guard !usable.isEmpty else {
            validationMessage = "Add at least one condition, so the rule cannot match everything."
            return false
        }

        guard let destination = Self.sanitisedDestination(destination) else {
            validationMessage = "A folder name can't step outside the folder being tidied."
            return false
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = TidyRule(
            id: RuleID("custom.\(UUID().uuidString)"),
            name: trimmedName.isEmpty ? destination : trimmedName,
            destinationSubpath: destination,
            condition: usable.count == 1 ? usable[0] : .all(usable),
            renameStyle: renameStyle
        )

        do {
            if let folderID {
                try await store.addFolderRule(rule, to: folderID)
            } else {
                try await store.addCustomRule(rule)
            }
            validationMessage = nil
            await onSaved()
            return true
        } catch {
            validationMessage = error.localizedDescription
            return false
        }
    }

    /// Rejects a destination that would climb out of the folder being tidied.
    /// The sandbox would refuse the move anyway, but the preview must not
    /// promise a destination the app cannot honour.
    static func sanitisedDestination(_ destination: String) -> String? {
        RelativePath.sanitisedDirectory(destination)
    }

    static func describe(_ style: RenameStyle) -> String {
        switch style {
        case .keepOriginal: "as they are"
        case .datePrefix: "with the date in front"
        case .sortableDate: "date first, tidied up"
        }
    }

    /// The renaming choices offered, in the order they read as increasingly
    /// opinionated.
    public static let offeredRenameStyles: [RenameStyle] = [
        .keepOriginal,
        .datePrefix(field: .created),
        .sortableDate(field: .created)
    ]

    private static func describe(_ draft: RuleConditionDraft) -> String? {
        guard draft.makeCondition() != nil else { return nil }

        switch draft.kind {
        case .fileKind:
            return "\(draft.fileKind.label)s"
        case .nameContains:
            return "files whose name contains “\(draft.text)”"
        case .fileExtension:
            return "files with extension \(draft.text)"
        case .olderThan:
            return "files \(draft.dateField.rawValue) more than \(draft.number) days ago"
        case .newerThan:
            return "files \(draft.dateField.rawValue) in the last \(draft.number) days"
        case .largerThan:
            return "files larger than \(draft.number) MB"
        case .hasTag:
            return "files tagged “\(draft.text)”"
        }
    }
}
