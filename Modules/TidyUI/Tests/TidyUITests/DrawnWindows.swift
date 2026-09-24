import Testing

/// Every suite that hosts a window. Each one passes on its own, but two drawn
/// at once share the main actor and interleave at every await: a press or a
/// read of the accessibility tree meant for one window lands while another is
/// being laid out, and the first one's expectations fail. Nested here, they run
/// one after another.
@Suite("Windows, drawn offscreen", .serialized)
@MainActor
enum DrawnWindows {}
