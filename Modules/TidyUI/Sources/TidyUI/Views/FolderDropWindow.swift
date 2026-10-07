public import AppKit

/// The main window, taking folders dropped anywhere on it.
///
/// AppKit rather than SwiftUI's `dropDestination`, for two faults that one
/// cannot avoid. It answers every drag with "copy", and a folder dragged out of
/// the Finder's sidebar does not offer a copy: the drop was refused, and the
/// Finder — seeing its sidebar item let go somewhere that would not take it —
/// removed the item from the sidebar. And its "no longer over the window" call
/// never came for that refused drop, so the window stayed lit, asking for a
/// folder it had already been given. Here the answer is one the drag offers,
/// and the light goes out whenever the drag ends, however it ends.
///
/// The window is the destination rather than a view in it: a drag over any
/// part of the content that does not take files itself reaches the window, so
/// the whole window is the target without a view laid over the content.
public final class FolderDropWindow: NSWindow, NSDraggingDestination {
    /// Told whether a drag of something it can take is over the window.
    public var onTargetedChange: @MainActor (Bool) -> Void = { _ in }
    /// Handed the dropped URLs, in the order the drag carried them.
    public var onDrop: @MainActor ([URL]) -> Void = { _ in }
    /// Told the operations a drag of files allowed, when none of them was one
    /// the window could answer with — the one case worth a line in the log,
    /// since the person sees only a drop that did nothing.
    public var onRefused: @MainActor (NSDragOperation) -> Void = { _ in }
    /// Asked on every move of a drag whether a folder may be dropped now.
    ///
    /// No while files are moving: a folder taken then could only be let go
    /// again, and a window lit up for a drop it will not act on promises
    /// something it cannot do.
    public var acceptsDrops: @MainActor () -> Bool = { true }

    private var isTargeted = false {
        didSet {
            guard isTargeted != oldValue else { return }
            onTargetedChange(isTargeted)
        }
    }

    override public init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        registerForDraggedTypes([.fileURL])
    }

    public func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = answer(sender)
        if operation.isEmpty, acceptsDrops(), FolderDrop.hasFileURLs(on: sender.draggingPasteboard) {
            onRefused(sender.draggingSourceOperationMask)
        }
        return operation
    }

    public func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        answer(sender)
    }

    public func draggingExited(_ sender: (any NSDraggingInfo)?) {
        isTargeted = false
    }

    /// Asked of the pasteboard's types, never of its URLs. The URLs are read
    /// once, when the drop is performed: reading them is what hands the
    /// sandbox's access to the app, and inspecting a dropped URL before the
    /// drop is accepted has voided that access before (docs/TODO.md, traps).
    public func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        acceptsDrops() && FolderDrop.hasFileURLs(on: sender.draggingPasteboard)
    }

    public func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isTargeted = false
        let urls = FolderDrop.fileURLs(on: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }

    public func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        isTargeted = false
    }

    /// Sent however the drag ended — dropped here, dropped elsewhere, or let
    /// go over nothing — which is what keeps the window from staying lit.
    public func draggingEnded(_ sender: any NSDraggingInfo) {
        isTargeted = false
    }

    private func answer(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = acceptsDrops() && FolderDrop.hasFileURLs(on: sender.draggingPasteboard)
            ? FolderDrop.operation(allowedBy: sender.draggingSourceOperationMask)
            : []
        isTargeted = !operation.isEmpty
        return operation
    }
}

/// What the main window makes of a drag, apart from the window.
public enum FolderDrop {
    /// The operation to answer a drag with: one the source allows, and one that
    /// leaves what was dragged where it is.
    ///
    /// Generic first, then link, then copy — any of them says "taken" without
    /// asking the source to do anything to the original. Never move, and never
    /// delete: a Finder sidebar item dropped with "delete" is the sidebar item
    /// removed. A drag that allows none of the three is refused rather than
    /// answered with an operation it did not offer.
    public static func operation(allowedBy mask: NSDragOperation) -> NSDragOperation {
        for candidate: NSDragOperation in [.generic, .link, .copy] where mask.contains(candidate) {
            return candidate
        }
        return []
    }

    /// Whether the pasteboard carries anything the window can take, asked
    /// without reading it: this is asked on every move of the pointer.
    public static func hasFileURLs(on pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLsOnly)
    }

    /// The file URLs on the pasteboard, in the order they were dragged.
    public static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: fileURLsOnly) as? [URL]) ?? []
    }

    private static var fileURLsOnly: [NSPasteboard.ReadingOptionKey: Any] {
        [.urlReadingFileURLsOnly: true]
    }
}
