import AppKit
import Combine

/// Holds the board contents, tool settings, undo history, and silent persistence.
@MainActor
final class BoardStore: ObservableObject {
    static let palette: [RGBA] = [
        RGBA(hex: 0xF8F9FA), // chalk white
        RGBA(hex: 0xFFE066), // yellow
        RGBA(hex: 0xFF8FAB), // pink
        RGBA(hex: 0x74C0FC), // blue
        RGBA(hex: 0xFFA94D), // orange
        RGBA(hex: 0x8CE99A), // mint
        RGBA(hex: 0xC3A6FF), // lavender
        RGBA(hex: 0xFF6B6B), // red
    ]
    static let widths: [CGFloat] = [2, 4, 8, 14, 24]

    @Published var tool: Tool = .pen { didSet { if tool != oldValue { onToolChange?() } } }
    @Published var color: RGBA = BoardStore.palette[0] { didSet { scheduleSave() } }
    @Published var width: CGFloat = 4 { didSet { scheduleSave(); onChange?() } }
    @Published var fillShapes = false
    @Published var showGrid = false { didSet { onChange?(); scheduleSave() } }
    @Published var lastShape: ShapeKind = .rectangle
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var toast: String?
    /// Non-nil while Rewind mode is open.
    @Published var rewind: RewindController?

    /// Every finished action, for Rewind. Persisted next to the board.
    private(set) var history: BoardHistory!

    var items: [Item] = [] { didSet { changed() } }
    var viewOffset: CGPoint = CGPoint(x: 0, y: 0) { didSet { changed() } }
    var viewScale: CGFloat = 1 { didSet { changed() } }

    var eraserSize: CGFloat { width * 4 }
    var fontSize: CGFloat { 12 + width * 2 }

    var onChange: (() -> Void)?
    var onToolChange: (() -> Void)?
    weak var canvas: CanvasView?

    private var undoStack: [[Item]] = []
    private var redoStack: [[Item]] = []
    private var saveWork: DispatchWorkItem?
    private var toastWork: DispatchWorkItem?

    private let persists: Bool

    init(persists: Bool = true) {
        self.persists = persists
        history = BoardHistory(url: persists ? Self.supportDir.appendingPathComponent("history.jsonl") : nil)
        if persists { load() }
        // Boards drawn before Rewind existed start their history with what's already there.
        if history.isEmpty && !items.isEmpty { record(.other) }
    }

    /// Logs the board's current state for Rewind. Call after each finished action.
    func record(_ kind: FrameKind, duration: Double = 0) {
        history.record(items: items, kind: kind, duration: duration)
    }

    private func changed() {
        onChange?()
        scheduleSave()
    }

    // MARK: Undo

    /// Call before every user-visible mutation of `items`.
    func checkpoint() {
        undoStack.append(items)
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateFlags()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(items)
        items = prev
        updateFlags()
        record(.other)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(items)
        items = next
        updateFlags()
        record(.other)
    }

    func clearAll() {
        guard !items.isEmpty else { return }
        checkpoint()
        items = []
        record(.other)
    }

    private func updateFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func flash(_ message: String) {
        toast = message
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
    }

    // MARK: Persistence (silent, no files for the user to manage)

    private struct Saved: Codable {
        var items: [Item]
        var offset: CGPoint
        var scale: CGFloat
        var color: RGBA
        var width: CGFloat
        var showGrid: Bool? // optional so boards saved before this setting still load
    }

    private static var supportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Chalky", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var fileURL: URL { Self.supportDir.appendingPathComponent("board.json") }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        items = saved.items
        viewOffset = saved.offset
        viewScale = saved.scale
        color = saved.color
        width = saved.width
        showGrid = saved.showGrid ?? false
        saveWork?.cancel()
    }

    func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard persists else { return }
        let saved = Saved(items: items, offset: viewOffset, scale: viewScale, color: color, width: width, showGrid: showGrid)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
