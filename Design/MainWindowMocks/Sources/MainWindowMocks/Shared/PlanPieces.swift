import SwiftUI

/// The small, recurring pieces of a plan. Each direction lays them out its own
/// way; what they say and how they behave stays the same everywhere.

/// A file's kind, as a quiet monochrome glyph.
struct FileKindIcon: View {
    let kind: FileKind
    var body: some View {
        Image(systemName: kind.symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

/// A name clash and its resolution, as a menu. A text badge, not a coloured
/// chip, except that Replace turns red: it is the one choice that destroys
/// something.
struct ConflictMenu: View {
    @Binding var choice: ConflictChoice
    var showsIcon = true
    @Environment(\.mockStrings) private var s

    var body: some View {
        Menu {
            Picker(s.nameTakenShort, selection: $choice) {
                Text(s.keepBoth).tag(ConflictChoice.keepBoth)
                Text(s.skip).tag(ConflictChoice.skip)
            }
            .pickerStyle(.inline)
            Divider()
            Button(s.replace, role: .destructive) { choice = .replace }
        } label: {
            HStack(spacing: 4) {
                if showsIcon {
                    Image(systemName: "doc.on.doc")
                }
                Text(label)
            }
            .font(.callout)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .tint(choice == .replace ? Theme.danger : Theme.secondaryLabel)
        .menuIndicator(.visible)
        .fixedSize()
        .accessibilityLabel(Text("\(s.nameTakenShort): \(label)"))
    }

    private var label: String {
        switch choice {
        case .keepBoth: s.keepBoth
        case .skip: s.skip
        case .replace: s.replace
        }
    }
}

/// The cloud badge: the file is not on this Mac yet and will be fetched first.
struct CloudBadge: View {
    var showsText = true
    @Environment(\.mockStrings) private var s

    var body: some View {
        Group {
            if showsText {
                Label(s.willDownloadShort, systemImage: "icloud.and.arrow.down")
            } else {
                Label(s.willDownload, systemImage: "icloud.and.arrow.down")
                    .labelStyle(.iconOnly)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .help(s.willDownloadHelp)
    }
}

/// An on-device suggestion, offered rather than applied: hedged wording, the
/// destination spelled out, and both answers one click away.
struct SuggestionLine: View {
    let suggestion: Suggestion
    var compact = false
    @State private var isDismissed = false
    @Environment(\.mockStrings) private var s

    var body: some View {
        if !isDismissed {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.mint)
                    .accessibilityHidden(true)
                // Compact: the reading, then the destination in the button.
                Text(compact ? suggestion.reading : s.suggestion(suggestion.reading, suggestion.destination))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Button(compact ? s.moveTo(suggestion.destination) : s.moveThere) {}
                    .buttonStyle(.borderless)
                    .fontWeight(.medium)
                    .fixedSize()
                if compact {
                    // Icon-only where room is short; the label still says it.
                    Button { isDismissed = true } label: {
                        Label(s.noThanks, systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .tint(Theme.secondaryLabel)
                    .help(s.noThanks)
                } else {
                    Button(s.noThanks) { isDismissed = true }
                        .buttonStyle(.borderless)
                        .tint(Theme.secondaryLabel)
                        .fixedSize()
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A caution, not a refusal: said in the content, in words, with a mark that
/// does not depend on colour to be read.
struct CautionBanner: View {
    let text: String
    var actionTitle: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.caution)
                .accessibilityLabel("Caution")
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let actionTitle {
                Button(actionTitle) {}
                    .buttonStyle(.borderless)
                    .font(.callout.weight(.medium))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.cautionWash)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.caution.opacity(0.28), lineWidth: 0.75)
        }
    }
}

/// Why a file was left alone, with the glyph that says the same thing.
struct SkipReasonLabel: View {
    let reason: SkipReason
    @Environment(\.mockStrings) private var s

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private var text: String {
        switch reason {
        case .ignoreList: s.onIgnoreList
        case let .pattern(p): s.matchesPattern(p)
        case .notDownloaded: s.notDownloaded
        }
    }

    private var symbol: String {
        switch reason {
        case .ignoreList: "nosign"
        case .pattern: "textformat.abc.dottedunderline"
        case .notDownloaded: "icloud.slash"
        }
    }
}

/// A remembered folder as a glass chip: one click to a fresh preview.
struct RecentFolderChip: View {
    let folder: RecentFolder
    var showsStatus = true

    var body: some View {
        Button {} label: {
            HStack(spacing: 6) {
                Image(systemName: folder.symbol)
                    .foregroundStyle(folder.hasLostAccess ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                Text(folder.name)
                    .foregroundStyle(folder.hasLostAccess ? .secondary : .primary)
                if showsStatus, let status = folder.status, folder.isWatched {
                    Text(status)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.mintFill))
                }
            }
            .lineLimit(1)
        }
        .tidyButtonStyle(.secondary)
        .help(folder.status ?? folder.name)
    }
}

/// Words and numbers set in one line, the numbers in the rounded count face.
struct CountSentence: View {
    enum Part { case text(String), number(Int) }
    let parts: [Part]
    var numberFont: Font = .count(.title)
    var textFont: Font = .title3
    var textStyle: HierarchicalShapeStyle = .secondary

    var body: some View {
        parts.reduce(Text(verbatim: "")) { sentence, part in
            switch part {
            case let .text(words):
                Text("\(sentence)\(Text(words).font(textFont).foregroundStyle(textStyle))")
            case let .number(n):
                Text("\(sentence)\(Text(n.formatted()).font(numberFont).foregroundStyle(.primary))")
            }
        }
    }
}
