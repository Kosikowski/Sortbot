internal import Foundation
internal import TidyDomain

/// Why a file was left alone, in the words every preview uses.
///
/// One place, because four window designs show the same skipped files: each
/// had its own copy of these sentences, and a reason added to one was a reason
/// the other three could not explain.
enum SkipWording {
    /// As it reads beside the file's name, mid-sentence.
    static func phrase(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: localised("on the ignore list")
        case .dataless: localised("not downloaded")
        case .alreadyInPlace: localised("already in place")
        case .settling: localised("still settling")
        case .movedBack: localised("you moved it back")
        }
    }

    /// As it reads on its own, as a label.
    static func title(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: localised("On the ignore list")
        case .dataless: localised("Not downloaded")
        case .alreadyInPlace: localised("Already in place")
        case .settling: localised("Still settling")
        case .movedBack: localised("You moved it back")
        }
    }

    /// What the user could do about it, where there is something.
    ///
    /// The cloud case earns this: "not downloaded" is a fact about the file and
    /// says nothing about the setting that decided to leave it, which is the
    /// part the person can change. A settling file says when it will be offered,
    /// since "later" is not an answer anyone can plan around.
    static func explanation(for skipped: SkippedEntry, calendar: Calendar = .current) -> String {
        switch skipped.reason {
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
        case .settling:
            settlingExplanation(skipped.settlesAt, calendar: calendar)
        // The way to the Forget meant, named step by step as the screens
        // label it: the first Forget in Settings › Folders forgets the whole
        // folder, and that is where "Forget it in Settings › Folders" sent
        // people.
        case .movedBack:
            localised(
                "You moved this back after a tidy, so it stays where you put it. To have it tidied again, click Rules… beside this folder in Settings › Folders, open “Files you moved back” and click Forget beside it."
            )
        }
    }

    private static func settlingExplanation(_ settlesAt: Date?, calendar: Calendar) -> String {
        guard let settlesAt else {
            return localised(
                "This folder is watched, and when this file arrived is not known, so it is left where it is for as long as the folder is watched."
            )
        }
        // The calendar's own locale and zone, as the reminder's description
        // does: `formatted()` alone would quietly use the system's instead.
        let moment = settlesAt.formatted(
            Date.FormatStyle(
                date: .abbreviated,
                time: .shortened,
                locale: calendar.locale ?? .current,
                calendar: calendar,
                timeZone: calendar.timeZone
            )
        )
        return localised(
            "New here, and this folder is watched, so it is left alone for now. It will be offered from \(moment). Change how long new files are left alone in Settings › Folders."
        )
    }
}
