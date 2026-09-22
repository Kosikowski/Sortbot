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
///
/// Automation is welcome to decide *when* to tidy; only the person decides
/// whether the plan is right.
struct TidyFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Tidy Folder (with confirmation)"

    static let description = IntentDescription(
        """
        Opens Tidy Folders showing exactly what would move. Nothing is moved until \
        you approve the plan.
        """
    )

    /// The whole point is to put the plan in front of someone.
    static let openAppWhenRun = true

    @Parameter(title: "Folder")
    var folder: RememberedFolderEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await IntentBridge.shared.openFolder(id: folder.id) else {
            throw TidyFolderIntentError.folderNoLongerAvailable(folder.name)
        }
        return .result()
    }
}

enum TidyFolderIntentError: Error, CustomLocalizedStringResourceConvertible {
    case folderNoLongerAvailable(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .folderNoLongerAvailable(name):
            "Tidy Folders no longer has access to “\(name)”. Open it in Tidy Folders once to restore access."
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

    func rememberedFolders() async -> [RememberedFolderEntity] {
        guard let composition else { return [] }
        return await composition.rememberedFolders().map {
            RememberedFolderEntity(
                id: $0.id.rawValue.uuidString,
                name: $0.displayName,
                path: $0.path
            )
        }
    }

    /// Returns false when the folder is no longer known, so the intent can say
    /// so rather than silently doing nothing.
    func openFolder(id: String) async -> Bool {
        guard let composition,
              let uuid = UUID(uuidString: id) else { return false }

        let folderID = FolderID(rawValue: uuid)
        guard await composition.rememberedFolders().contains(where: { $0.id == folderID }) else {
            return false
        }

        NotificationCenter.default.post(name: .tidyFolderShowMainWindow, object: nil)
        await composition.openRecentFolder(id: folderID)
        return true
    }
}

extension Notification.Name {
    static let tidyFolderShowMainWindow = Notification.Name("TidyFolderShowMainWindow")
}
