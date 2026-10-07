import AppIntents
import Foundation
import TidyDomain
import TidyUI

/// Lets the app be driven from Shortcuts without leaving the sandbox: only
/// folders the user has already granted access to can be named, because a raw
/// path from a shortcut carries no permission.
struct RememberedFolderEntity: AppEntity {
    let id: String
    let name: String
    let path: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Folder"

    static let defaultQuery = RememberedFolderQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(path)")
    }
}

struct RememberedFolderQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RememberedFolderEntity] {
        await IntentBridge.shared.rememberedFolders().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [RememberedFolderEntity] {
        await IntentBridge.shared.rememberedFolders()
    }
}

/// "Tidy Folder (with confirmation)" — deliberately a *preview*, never an
/// unattended move.
///
/// The confirmation is in the name because it is the whole contract: automation
/// is welcome to decide *when* to tidy, and only the person decides whether the
/// plan is right.
struct TidyFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Tidy Folder (with confirmation)"

    static let description = IntentDescription(
        """
        Opens Sortbot showing exactly what would move. Nothing is moved until \
        you approve the plan.
        """
    )

    /// The whole point is to put the plan in front of someone.
    static let openAppWhenRun = true

    @Parameter(title: "Folder")
    var folder: RememberedFolderEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        switch await IntentBridge.shared.openFolder(id: folder.id) {
        case .shown:
            return .result()
        case .unknown:
            throw TidyFolderIntentError.folderNoLongerAvailable(folder.name)
        case let .notShown(reason):
            throw TidyFolderIntentError.notOpened(folder.name, reason)
        }
    }
}

enum TidyFolderIntentError: Error, CustomLocalizedStringResourceConvertible {
    case folderNoLongerAvailable(String)
    /// The folder is known, and the window said why it could not show it.
    case notOpened(String, String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .folderNoLongerAvailable(name):
            "Sortbot no longer has access to “\(name)”. Open it in Sortbot once to restore access."
        case let .notOpened(name, reason):
            "Sortbot couldn’t open “\(name)”: \(reason)"
        }
    }
}

struct TidyFolderShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TidyFolderIntent(),
            phrases: [
                "Tidy a folder with \(.applicationName)",
                "Tidy \(\.$folder) with \(.applicationName)"
            ],
            shortTitle: "Tidy Folder",
            systemImageName: "wand.and.sparkles"
        )
    }
}

/// The seam between the system-instantiated intents and the running app.
///
/// App Intents are created by the system, so they cannot be handed dependencies
/// through an initialiser; the app registers itself here at launch instead.
@MainActor
final class IntentBridge {
    static let shared = IntentBridge()

    private weak var composition: AppComposition?

    private init() {}

    func register(_ composition: AppComposition) {
        self.composition = composition
    }

    /// The composition root, once the app has built it.
    ///
    /// A shortcut can launch the app, and its intent and query then arrive
    /// while launch is still building the root. Answered at once with what was
    /// there — nothing — a valid folder was "no longer available". Waited for
    /// a while instead; a launch that failed to start at all never registers,
    /// and the wait ends.
    private func readyComposition() async -> AppComposition? {
        for _ in 0 ..< Self.launchWaitSteps {
            if let composition { return composition }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return composition
    }

    /// Ten seconds, in steps of fifty milliseconds.
    private static let launchWaitSteps = 200

    /// How opening a folder for a shortcut ended.
    enum Opening: Equatable {
        case shown
        /// Not a folder the app remembers.
        case unknown
        /// Remembered, and not shown, for the reason the window gives.
        case notShown(String)
    }

    func rememberedFolders() async -> [RememberedFolderEntity] {
        guard let composition = await readyComposition() else { return [] }
        return await composition.rememberedFolders().map {
            RememberedFolderEntity(
                id: $0.id.rawValue.uuidString,
                name: $0.displayName,
                path: $0.path
            )
        }
    }

    /// Opens a remembered folder in the window and says how that went, so
    /// the intent can fail with the window's own reason rather than end as a
    /// success over a screen that says the folder could not be read.
    func openFolder(id: String) async -> Opening {
        guard let uuid = UUID(uuidString: id), let composition = await readyComposition() else {
            return .unknown
        }

        let folderID = FolderID(rawValue: uuid)
        guard await composition.rememberedFolders().contains(where: { $0.id == folderID }) else {
            return .unknown
        }

        NotificationCenter.default.post(name: .sortbotShowMainWindow, object: nil)
        if let reason = await composition.openRecentFolder(id: folderID) {
            return .notShown(reason)
        }
        return .shown
    }
}

extension Notification.Name {
    static let sortbotShowMainWindow = Notification.Name("SortbotShowMainWindow")
}
