internal import Foundation
internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

// The small, recurring pieces of the Workbench plan. What they say and how
// they behave follows the classic preview; only the layout is new.

/// A file's kind, as a quiet monochrome glyph.
struct WorkbenchFileIcon: View {
    let candidate: FileCandidate

    var body: some View {
        Image(systemName: FileIcon.symbol(for: candidate))
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

/// A file's size, set so a column of them lines up.
struct WorkbenchFileSize: View {
    let bytes: Int64

    var body: some View {
        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// A name clash and how it is resolved, as a menu whose label is the choice.
///
/// Replace is offered only where the entry offers it — against a file already
/// in the folder, never against another file in this same tidy — and turns the
/// label red, since it is the one choice that destroys something. The label
/// says "Replace" as well, so the colour is never the only sign.
struct WorkbenchConflictMenu: View {
    @Bindable var viewModel: MainViewModel
    let entry: PlanEntry

    var body: some View {
        Menu {
            Picker(
                module: "When a file of the same name exists",
                selection: Binding(
                    get: { entry.resolution },
                    set: { viewModel.setResolution($0, entryID: entry.id) }
                )
            ) {
                Text(module: "Keep Both").tag(ConflictResolution.keepBoth)
                Text(module: "Skip").tag(ConflictResolution.skip)
            }
            .pickerStyle(.inline)
            if entry.offersReplace {
                Divider()
                Button(module: "Replace", role: .destructive) {
                    viewModel.setResolution(.replace, entryID: entry.id)
                }
            }
        } label: {
            Text(label)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .tint(entry.resolution == .replace ? Theme.danger : Theme.secondaryLabel)
        .menuIndicator(.visible)
        .fixedSize()
        .accessibilityLabel(Text(module: "When a file of the same name exists"))
        .accessibilityValue(Text(label))
    }

    private var label: String {
        switch entry.resolution {
        case .keepBoth: localised("Keep Both")
        case .skip: localised("Skip")
        case .replace: localised("Replace")
        }
    }
}

/// The cloud badge: the file's contents are not on this Mac yet and will be
/// fetched before it moves.
struct WorkbenchCloudBadge: View {
    var showsText = true

    var body: some View {
        Label(module: "Will be downloaded", systemImage: "icloud.and.arrow.down")
            .labelStyle(WorkbenchLabelStyle(showsTitle: showsText))
            .foregroundStyle(.secondary)
            .help(Text(module: "Will be downloaded before it moves"))
    }
}

/// A label that can drop its title where there is no room for it, keeping it
/// for VoiceOver either way.
struct WorkbenchLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        if showsTitle {
            Label(configuration)
        } else {
            Label(configuration).labelStyle(.iconOnly)
        }
    }
}

/// An on-device suggestion, offered rather than applied: hedged wording, the
/// destination spelled out, and both answers one click away.
struct WorkbenchSuggestionLine: View {
    @Bindable var viewModel: MainViewModel
    let suggestion: CategorySuggestion

    var body: some View {
        HStack(spacing: 8) {
            WorkbenchSuggestionText(suggestion: suggestion)
                .layoutPriority(-1)
            WorkbenchSuggestionButtons(viewModel: viewModel, suggestion: suggestion)
        }
        .font(.callout)
    }
}

/// What the app thinks the file is, and where that would send it.
struct WorkbenchSuggestionText: View {
    let suggestion: CategorySuggestion

    var body: some View {
        Label {
            Text(module: "\(suggestion.reading) — move to \(suggestion.destination)/ instead?")
                .foregroundStyle(.secondary)
                .lineLimit(2)
        } icon: {
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.mint)
        }
    }
}

/// Both answers to a suggestion. Nothing is applied until the first is chosen.
struct WorkbenchSuggestionButtons: View {
    @Bindable var viewModel: MainViewModel
    let suggestion: CategorySuggestion

    var body: some View {
        HStack(spacing: 10) {
            Button(module: "Move There") {
                Task { await viewModel.accept(suggestion) }
            }
            .fontWeight(.medium)
            Button(module: "No Thanks") { viewModel.dismiss(suggestion) }
                .tint(Theme.secondaryLabel)
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

/// A caution, not a refusal: said in the content, in words, with a mark that
/// does not depend on colour to be read.
struct WorkbenchCautionBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.caution)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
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
        .accessibilityElement(children: .combine)
    }
}

/// Something the view model wants said about the plan on screen, which the
/// user can clear once read.
struct WorkbenchNoticeBar: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        // A real button, like the classic window's: the one thing a person
        // reading this with VoiceOver needs is to be able to reach it and clear
        // it.
        Button(action: dismiss) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(text)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(module: "Dismisses this message"))
    }
}

/// Why a file was left alone, and what the user could do about it.
enum WorkbenchSkipReason {
    static func describe(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: localised("on the ignore list")
        case .dataless: localised("not downloaded")
        case .alreadyInPlace: localised("already in place")
        }
    }

    static func explain(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded:
            localised(
                "Left alone because it is on the ignore list. Remove it in Settings › Exclusions."
            )
        case .dataless:
            localised(
                "Left where it is because its contents are not on this Mac. Choose “Download, then move” in Settings › General to fetch it first."
            )
        case .alreadyInPlace:
            localised(
                "Already in the folder this rule would file it into, under the name the rule would give it."
            )
        }
    }
}

extension View {
    /// "Never Move This", where the classic preview offers it: on a file the
    /// plan would move. Deselecting keeps a file out of this tidy; this keeps
    /// it out of every tidy.
    func workbenchNeverMove(_ candidate: FileCandidate, viewModel: MainViewModel) -> some View {
        contextMenu {
            Button(module: "Never Move This") {
                Task { await viewModel.neverMove(candidate) }
            }
        }
    }
}
