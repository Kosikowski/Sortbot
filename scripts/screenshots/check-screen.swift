// Refuses to start a screenshot run while something would land in the pictures.
//
// A window capture is the screen inside the window's frame, so anything above
// the window is in it — a crash dialog left from an earlier run sits over even
// a floating window, in the middle of every panel. Checked here rather than
// trusted to whoever starts the run.
//
//   xcrun swift scripts/screenshots/check-screen.swift
import CoreGraphics
import Foundation

let alertOwners: Set<String> = [
    "UserNotificationCenter", "CoreServicesUIAgent", "SecurityAgent",
    "Problem Reporter", "universalAccessAuthWarn", "coreautha"
]
// Modal panels and alerts sit between the floating level the app's windows are
// raised to and the Dock; menus, the menu bar and status items are above that.
let alertLayers = 8 ..< 20

let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []

let blocking = windows.filter { window in
    let layer = window[kCGWindowLayer as String] as? Int ?? 0
    let owner = window[kCGWindowOwnerName as String] as? String ?? ""
    return alertLayers.contains(layer) || alertOwners.contains(owner)
}

guard blocking.isEmpty else {
    let owners = Set(blocking.compactMap { $0[kCGWindowOwnerName as String] as? String }).sorted()
    FileHandle.standardError.write(Data("""
        An alert is on screen (\(owners.joined(separator: ", "))), and it would be in every picture.
        Dismiss it and run again.

        """.utf8))
    exit(1)
}
