import AppKit

/// Trackpad haptics (Force Touch trackpads only; silently does nothing elsewhere).
/// macOS only plays these while a finger is on the trackpad and the app is active,
/// which is exactly while you draw on the board.
@MainActor
enum Haptics {
    static let defaultsKey = "haptics"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    /// Taps requested per pattern (lets the self-test verify the feel logic without a trackpad).
    private(set) static var requested: [Int: Int] = [:]
    static var totalRequested: Int { requested.values.reduce(0, +) }
    private static var last = Date.distantPast
    /// Injectable clock so the self-test can simulate event timing.
    static var clock: () -> Date = { Date() }

    /// Plays one tap, at most once per `minInterval` so fast strokes never turn into a buzz.
    static func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .generic, minInterval: TimeInterval = 0.03) {
        guard enabled else { return }
        let now = clock()
        guard now.timeIntervalSince(last) >= minInterval else { return }
        last = now
        requested[Int(pattern.rawValue), default: 0] += 1
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    static func resetForTesting() {
        requested = [:]
        last = .distantPast
    }
}

/// Turns pointer movement into irregular "grain" taps: one tap every `spacing` points of
/// on-screen travel, with each gap randomized so it feels like a rough surface, not a metronome.
struct GrainTracker {
    var spacing: ClosedRange<CGFloat>
    private var travelled: CGFloat = 0
    private var nextGap: CGFloat
    private var last: CGPoint?

    init(spacing: ClosedRange<CGFloat>) {
        self.spacing = spacing
        nextGap = CGFloat.random(in: spacing)
    }

    /// Returns true when the pointer has moved far enough to feel the next grain.
    mutating func move(to p: CGPoint) -> Bool {
        defer { last = p }
        guard let last else { return false }
        travelled += hypot(p.x - last.x, p.y - last.y)
        guard travelled >= nextGap else { return false }
        travelled = 0
        nextGap = CGFloat.random(in: spacing)
        return true
    }
}
