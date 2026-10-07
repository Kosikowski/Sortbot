/// Lets one picture be read at a time, in the whole process.
///
/// Vision's text recogniser is not safe to run twice at once. The accurate
/// recogniser keeps the configuration of the last request in a process-wide
/// cache that it swaps without a lock
/// (`+[CRMultiLocaleRecognizerConfiguration
/// cachedConfigurationWithImageReaderOptions:error:]` in TextRecognition), and
/// every request brings a new set of options, so every request swaps it. Two
/// requests swapping together can release the same configuration twice, and
/// the next to use it crashes on a freed object: a dozen pictures read at once
/// lost the test process about one run in ten, and NSZombie caught the freed
/// configuration being retained. The app could do the same when a folder's
/// reading was cancelled with a recognition already running and the next
/// folder's reading started beside it.
///
/// Taking turns costs the app nothing: a preview reads its files one after
/// another anyway.
///
/// An actor alone would not do: it lets the next caller in at every `await`,
/// and recognising text is one long `await`.
actor RecognitionLane {
    /// The one lane every recognition in the process takes turns on.
    static let shared = RecognitionLane()

    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// How many are waiting their turn.
    var queued: Int { waiting.count }

    /// Returns once no other picture is being read, holding the lane until
    /// `leave()`.
    ///
    /// Not cancellable while it waits: a caller that wakes into a lane it no
    /// longer wants must still hand it on, and checks for itself whether to
    /// read at all.
    func enter() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the lane to whoever has waited longest, or frees it.
    func leave() {
        if waiting.isEmpty {
            isBusy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
