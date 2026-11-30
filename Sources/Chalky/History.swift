import AppKit

// MARK: - Recording

/// What a recorded action was, which decides how Rewind animates it.
enum FrameKind: String, Codable {
    case draw   // a new stroke / shape / text appeared: drawn progressively
    case erase  // an eraser pass: wiped progressively along its path
    case other  // move, resize, delete, edit, undo, redo, clear, restore: shown as a cut
}

/// One finished action. Only items that are new or changed since the previous frame are stored.
/// The board's z-order is stored compactly: usually just which items were `added` (on top) or
/// `removed`; the full `order` only when the order changed some other way (undo, restore).
/// (Older history files always have `order`, and still load.)
struct HistoryFrame: Codable {
    var t: Double          // when the action finished (timeIntervalSinceReferenceDate)
    var duration: Double   // how long the action took (drawing / erasing / typing time)
    var kind: FrameKind
    var order: [UUID]?
    var added: [UUID]?
    var removed: [UUID]?
    var changed: [Item]

    /// The board's z-order after this frame, given the order before it.
    func resolveOrder(after prev: [UUID]) -> [UUID] {
        if let order { return order }
        var result = prev
        if let removed, !removed.isEmpty {
            let gone = Set(removed)
            result.removeAll { gone.contains($0) }
        }
        if let added { result.append(contentsOf: added) }
        return result
    }

    /// Picks the smallest description of going from `prev` to `next`.
    static func orderChange(from prev: [UUID], to next: [UUID]) -> (order: [UUID]?, added: [UUID]?, removed: [UUID]?) {
        let nextSet = Set(next)
        let removed = prev.filter { !nextSet.contains($0) }
        let gone = Set(removed)
        let kept = prev.filter { !gone.contains($0) }
        if next.count >= kept.count && next.prefix(kept.count).elementsEqual(kept) {
            let added = Array(next.dropFirst(kept.count))
            return (nil, added.isEmpty ? nil : added, removed.isEmpty ? nil : removed)
        }
        return (next, nil, nil)
    }
}

/// Append-only log of board actions, kept next to the board as JSON Lines (one frame per line),
/// so recording costs one small append per action and nothing is ever rewritten.
@MainActor
final class BoardHistory {
    private(set) var frames: [HistoryFrame] = []
    private struct Signature: Equatable { var rev: Int; var erasures: Int }
    private var known: [UUID: Signature] = [:]
    private var lastOrder: [UUID] = []
    private let url: URL?

    /// `url == nil` keeps history in memory only (used by the self-test).
    init(url: URL?) {
        self.url = url
        load()
    }

    var isEmpty: Bool { frames.isEmpty }

    private func load() {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let decoder = JSONDecoder()
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let f = try? decoder.decode(HistoryFrame.self, from: Data(line.utf8)) else { continue }
            frames.append(f)
            for it in f.changed { known[it.id] = Signature(rev: it.rev, erasures: it.erasures.count) }
            lastOrder = f.resolveOrder(after: lastOrder)
        }
    }

    /// Records the board as it is now. Does nothing if nothing changed since the last frame.
    func record(items: [Item], kind: FrameKind, duration: Double, at date: Date = Date()) {
        let order = items.map(\.id)
        var changed: [Item] = []
        for it in items {
            let sig = Signature(rev: it.rev, erasures: it.erasures.count)
            if known[it.id] != sig {
                changed.append(it)
                known[it.id] = sig
            }
        }
        guard !changed.isEmpty || order != lastOrder else { return }
        let change = HistoryFrame.orderChange(from: lastOrder, to: order)
        lastOrder = order
        let frame = HistoryFrame(t: date.timeIntervalSinceReferenceDate, duration: max(0, duration), kind: kind,
                                 order: change.order, added: change.added, removed: change.removed, changed: changed)
        frames.append(frame)
        append(frame)
    }

    func clear() {
        frames = []
        known = [:]
        lastOrder = []
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func append(_ frame: HistoryFrame) {
        guard let url, var data = try? JSONEncoder().encode(frame) else { return }
        data.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: url)
        }
    }
}

// MARK: - Playback timeline

/// Turns recorded frames into a compact time-lapse: each action plays for its real duration
/// (clamped), and idle time between actions is squeezed to at most `maxGap` seconds.
///
/// Memory stays small on long sessions: every item version is stored once (looked up by step), and
/// the board's z-order is snapshotted (as ids only) every `checkpointEvery` steps and replayed
/// forward from the nearest snapshot when needed.
@MainActor
final class Timeline {
    struct Segment {
        var start: Double   // timeline position where this frame's segment begins
        var idle: Double    // compressed pause before the action
        var act: Double     // time the action animates for
    }

    /// The board at a moment: what to draw, and which items are mid-animation (change every frame).
    struct Moment {
        var items: [Item]
        var live: Set<UUID>
    }

    static let maxGap = 0.5
    static let checkpointEvery = 40

    let frames: [HistoryFrame]
    let segments: [Segment]
    let animated: [[UUID]]      // per frame: items to animate (new for draw, erased for erase)
    let total: Double
    let contentBounds: CGRect   // every place anything ever was

    private struct State {
        var index: Int              // order after frames[index]; -1 = empty board
        var order: [UUID]
    }
    /// Every version of every item, oldest first, with the frame it appeared in.
    private var versions: [UUID: [(frame: Int, item: Item)]] = [:]
    private var checkpoints: [Int: [UUID]] = [:]
    private var cursor = State(index: -1, order: [])
    private var cachedStates: (index: Int, before: [Item], after: [Item])?

    init(frames: [HistoryFrame]) {
        self.frames = frames
        var segments: [Segment] = []
        var animated: [[UUID]] = []
        var bounds = CGRect.null
        var timeCursor = 0.0
        var prevEnd: Double?
        var order: [UUID] = []
        var versions: [UUID: [(frame: Int, item: Item)]] = [:]
        var onBoard = Set<UUID>()

        for (i, f) in frames.enumerated() {
            switch f.kind {
            case .draw: animated.append(f.changed.map(\.id).filter { !onBoard.contains($0) })
            case .erase: animated.append(f.changed.map(\.id).filter { onBoard.contains($0) })
            case .other: animated.append([])
            }
            for it in f.changed {
                versions[it.id, default: []].append((i, it))
                bounds = bounds.union(it.bounds)
            }
            order = f.resolveOrder(after: order)
            if f.order != nil {
                onBoard = Set(order)
            } else {
                f.removed?.forEach { onBoard.remove($0) }
                f.added?.forEach { onBoard.insert($0) }
            }
            if i % Timeline.checkpointEvery == Timeline.checkpointEvery - 1 { checkpoints[i] = order }

            let act = f.kind == .other ? 0.25 : min(max(f.duration, 0.15), 4)
            var idle = 0.0
            if let prevEnd { idle = min(max(0, (f.t - f.duration) - prevEnd), Timeline.maxGap) }
            segments.append(Segment(start: timeCursor, idle: idle, act: act))
            timeCursor += idle + act
            prevEnd = f.t
        }
        self.segments = segments
        self.animated = animated
        self.total = timeCursor
        self.contentBounds = bounds
        self.versions = versions
    }

    /// The version of an item current after frame `i`.
    private func item(_ id: UUID, after i: Int) -> Item? {
        guard let list = versions[id] else { return nil }
        var lo = 0, hi = list.count - 1, found: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if list[mid].frame <= i { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found.map { list[$0].item }
    }

    /// Board after frame `i` (`-1` = empty), replaying from the nearest snapshot.
    private func state(after i: Int) -> [Item] {
        guard i >= 0 else { return [] }
        if cursor.index > i || i - cursor.index > Timeline.checkpointEvery {
            let k = (i + 1) / Timeline.checkpointEvery * Timeline.checkpointEvery - 1
            if k >= 0, let order = checkpoints[k] { cursor = State(index: k, order: order) }
            else { cursor = State(index: -1, order: []) }
        }
        while cursor.index < i {
            cursor.order = frames[cursor.index + 1].resolveOrder(after: cursor.order)
            cursor.index += 1
        }
        return cursor.order.compactMap { item($0, after: i) }
    }

    /// Boards before and after frame `i`, cached for repeated calls within one step.
    private func states(around i: Int) -> (before: [Item], after: [Item]) {
        if let c = cachedStates, c.index == i { return (c.before, c.after) }
        let before = state(after: i - 1)
        let after = state(after: i)
        cachedStates = (i, before, after)
        return (before, after)
    }

    /// Which recorded step a position falls in (used for scrub detents).
    func stepIndex(at position: Double) -> Int { segments.isEmpty ? 0 : segmentIndex(at: max(0, min(position, total))) }

    private func segmentIndex(at position: Double) -> Int {
        var lo = 0, hi = segments.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if segments[mid].start <= position { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The board at a timeline position, with the in-progress action partially drawn.
    func moment(at position: Double) -> Moment {
        guard !segments.isEmpty else { return Moment(items: [], live: []) }
        if position >= total { return Moment(items: states(around: segments.count - 1).after, live: []) }
        let i = segmentIndex(at: max(0, position))
        let seg = segments[i]
        let (prev, cur) = states(around: i)
        let local = position - seg.start
        if local < seg.idle { return Moment(items: prev, live: []) }
        let p = min(1, max(0, (local - seg.idle) / seg.act))
        let ids = Set(animated[i])
        switch frames[i].kind {
        case .other:
            return Moment(items: p < 0.5 ? prev : cur, live: [])
        case .draw:
            var n = 0
            var live = Set<UUID>()
            let items = cur.map { it -> Item in
                guard ids.contains(it.id) else { return it }
                n += 1
                let partial = it.partiallyDrawn(p, slot: n)
                live.insert(partial.id)
                return partial
            }
            return Moment(items: items, live: live)
        case .erase:
            return Moment(items: cur.map { ids.contains($0.id) ? $0.partiallyErased(p) : $0 }, live: ids)
        }
    }

    func items(at position: Double) -> [Item] { moment(at: position).items }

    /// The last complete board state at or before a position (for "Restore").
    func settledItems(at position: Double) -> [Item] {
        guard !segments.isEmpty else { return [] }
        if position >= total { return states(around: segments.count - 1).after }
        let i = segmentIndex(at: max(0, position))
        let seg = segments[i]
        let (prev, cur) = states(around: i)
        return position - seg.start >= seg.idle + seg.act ? cur : prev
    }
}

// MARK: - Partial items for animation

extension Item {
    /// Stable stand-in ids for items mid-animation, so the geometry cache isn't polluted
    /// with one entry per animation frame.
    private static let animationIDs: [UUID] = (0..<8).map { _ in UUID() }

    /// The item as it looked `p` (0…1) of the way through being drawn.
    func partiallyDrawn(_ p: Double, slot: Int) -> Item {
        var c = self
        c.id = Item.animationIDs[slot % Item.animationIDs.count]
        c.rev = Int(p * 100_000) + 1
        switch kind {
        case .stroke(let pts):
            let n = max(1, Int((Double(pts.count) * p).rounded(.up)))
            c.kind = .stroke(points: Array(pts.prefix(n)))
        case let .shape(k, s, e, f):
            let t = CGFloat(max(0.02, p))
            c.kind = .shape(kind: k, start: s, end: CGPoint(x: s.x + (e.x - s.x) * t, y: s.y + (e.y - s.y) * t), filled: f)
        case let .text(str, o, size):
            let n = Int((Double(str.count) * p).rounded(.up))
            c.kind = .text(string: String(str.prefix(n)), origin: o, fontSize: size)
        }
        return c
    }

    /// The item with its most recent eraser pass only `p` (0…1) of the way along.
    func partiallyErased(_ p: Double) -> Item {
        guard var last = erasures.last else { return self }
        var c = self
        let n = max(1, Int((Double(last.points.count) * p).rounded(.up)))
        last.points = Array(last.points.prefix(n))
        c.erasures[c.erasures.count - 1] = last
        return c
    }
}
