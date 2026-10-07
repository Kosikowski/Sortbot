internal import Foundation
internal import Synchronization
internal import TidyDomain

/// What the file system says about a file, read with `stat()` — without
/// opening it, and so without fetching a dataless file's contents.
struct FileStatus: Hashable, Sendable {
    /// The file itself, wherever it is named from: a rename keeps it.
    struct Identity: Hashable, Sendable {
        let device: Int32
        let inode: UInt64
    }

    let identity: Identity
    let flags: UInt32
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let byteSize: Int64

    /// `SF_DATALESS`: the contents are not on this Mac, and reading them
    /// fetches them.
    var isDataless: Bool {
        FileStatus.isDataless(flags: flags)
    }

    static func isDataless(flags: UInt32) -> Bool {
        flags & UInt32(SF_DATALESS) != 0
    }

    /// The status of the file at `url`, following a symbolic link as ImageIO
    /// will, or `nil` when there is nothing there to ask about. The path is
    /// handed over in the file system's own representation, so a name the
    /// volume spells differently from Swift's string still finds the file.
    static func of(_ url: URL) -> FileStatus? {
        var info = stat()
        let found = url.withUnsafeFileSystemRepresentation { path in
            path.map { stat($0, &info) == 0 } ?? false
        }
        guard found else { return nil }
        return FileStatus(
            identity: Identity(device: info.st_dev, inode: info.st_ino),
            flags: info.st_flags,
            modifiedSeconds: info.st_mtimespec.tv_sec,
            modifiedNanoseconds: info.st_mtimespec.tv_nsec,
            byteSize: info.st_size
        )
    }
}

/// The sizes a scanner has read, kept for the next scan of the same files.
///
/// A watched folder is scanned again on every change in it, and reading an
/// image's header costs a millisecond or two — a folder of thirty thousand
/// photos, a minute of reading per refresh. A file that is the same file, with
/// the same modification time to the nanosecond and the same length, is the
/// same picture, so its size is too.
///
/// Keyed by the file's identity on its volume rather than its path: two
/// numbers instead of a string, which is most of what an entry costs, and a
/// file renamed in place is still known. An image that could be read and has
/// no size is remembered, so a damaged one is not opened on every refresh; one
/// that could not be read at all — a volume gone for a moment, access lost —
/// is not, so it is tried again next time.
final class PixelSizeMemory: Sendable {
    private struct Entry {
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let byteSize: Int64
        let size: PixelSize?
        let generation: Int
    }

    private struct State {
        var entries: [FileStatus.Identity: Entry] = [:]
        var generation = 0
        /// The scan in which making room found nothing to give up. Asked once
        /// per scan, not once per file: with the memory full of this scan's
        /// own entries, every further image re-ran the same filter over all
        /// fifty thousand and gave up again — quadratic in what was left.
        var fullDuring: Int?
    }

    /// Fifty thousand files: about 16 MB when full, measured with the
    /// dictionary's own growth included. More images than that in the folders
    /// one person tidies, and the ones beyond are simply read each time.
    let capacity: Int

    private let state = Mutex(State())

    init(capacity: Int = 50_000) {
        self.capacity = capacity
    }

    var count: Int {
        state.withLock { $0.entries.count }
    }

    /// Starts a scan, and returns its number: what a scan touches is kept
    /// ahead of what it did not, when there is no room for both.
    func beginScan() -> Int {
        state.withLock { state in
            state.generation += 1
            return state.generation
        }
    }

    /// The size remembered for this file as it is now, or what `measure`
    /// reads, remembered unless reading failed.
    func size(
        for status: FileStatus,
        scan generation: Int,
        measure: () -> ImageSizeReader.Measurement
    ) -> PixelSize? {
        let remembered = state.withLock { state -> PixelSize?? in
            guard let known = state.entries[status.identity],
                  known.modifiedSeconds == status.modifiedSeconds,
                  known.modifiedNanoseconds == status.modifiedNanoseconds,
                  known.byteSize == status.byteSize
            else { return nil }
            state.entries[status.identity] = Entry(
                modifiedSeconds: known.modifiedSeconds,
                modifiedNanoseconds: known.modifiedNanoseconds,
                byteSize: known.byteSize,
                size: known.size,
                generation: generation
            )
            return .some(known.size)
        }
        if let remembered { return remembered }

        let size: PixelSize?
        switch measure() {
        case let .size(measured): size = measured
        case .noSize: size = nil
        case .failed: return nil
        }

        state.withLock { state in
            if state.entries.count >= capacity, state.entries[status.identity] == nil {
                // Room is made from files this scan has not seen, never from
                // its own; with none to give up, this one is not remembered —
                // nor is any other this scan reads, so it stops asking.
                guard state.fullDuring != generation else { return }
                state.entries = state.entries.filter { $0.value.generation >= generation }
                guard state.entries.count < capacity else {
                    state.fullDuring = generation
                    return
                }
            }
            state.entries[status.identity] = Entry(
                modifiedSeconds: status.modifiedSeconds,
                modifiedNanoseconds: status.modifiedNanoseconds,
                byteSize: status.byteSize,
                size: size,
                generation: generation
            )
        }
        return size
    }
}
