public import Foundation
public import TidyApplication
public import TidyDomain
public import TidyPersistence

/// Where a tidy files, and how, as the settings currently stand.
///
/// One function, used by everything that needs the answer. There were two: the
/// interactive path recomputed the dated wrapper per preview and refused a
/// destination it could not find, while the watch path computed the wrapper once
/// at launch and quietly fell back to filing in place. So the menu bar could
/// badge a folder as ready for a tidy the preview would then refuse, and an app
/// left open overnight counted against yesterday's folder.
public struct Filing {
    /// The folder tidies are filed into, or nil when they stay where they are.
    public let destination: FolderReference?
    /// The options a tidy runs with, including today's wrapper directory.
    public let options: TidyOptions

    /// - Parameters:
    ///   - folder: the folder being tidied, whose own destination outranks the
    ///     global one (spec 03 §5.3). Passing `nil` asks for the global answer,
    ///     which is what a caller with no folder in hand should get rather than
    ///     a guess at one.
    ///   - now: read for every preview and every tidy rather than captured
    ///     once — the wrapper folder's name is a date.
    public static func resolve(
        from state: AppState,
        forFolder folder: FolderID? = nil,
        now: Date
    ) throws -> Filing {
        let setting = state.destination(forFolder: folder)

        guard let id = setting.folderID else {
            // Filing in place: no wrapper either, since a dated folder inside
            // the folder being tidied is the archive sweep, which is its own
            // rule.
            return Filing(destination: nil, options: state.options)
        }
        guard let remembered = state.folders.first(where: { $0.id == id }) else {
            // Refused, not quietly replaced with the source folder. Forgetting a
            // folder resets this setting, so reaching here means the state names
            // a destination the app cannot find — and filing in place instead
            // would move a user's files somewhere the visible setting denies.
            throw FolderAccessError.notGranted(id)
        }

        var options = state.options
        options.destinationPrefix = setting.wrapperDirectory(on: now)
        return Filing(
            destination: FolderReference(
                id: id,
                url: URL(fileURLWithPath: remembered.lastKnownPath)
            ),
            options: options
        )
    }
}
