import AppKit


/// The infinite board. World coordinates are y-down; view = world * scale + offset.
final class CanvasView: NSView, NSTextViewDelegate {
    let store: BoardStore

    private(set) var selection: Set<UUID> = []
    private var current: Item?
    /// When the current action started (for Rewind's playback timing).
    private var actionStart = Date()
    private var editStart = Date()
    /// While Rewind is open: the board as it looked at the scrubbed moment. Editing is paused.
    var rewindItems: [Item]? { didSet { needsDisplay = true } }
    /// Rewind items that change every animation frame (drawn live, not cached).
    var rewindLive: Set<UUID> = []
    var isRewinding: Bool { rewindItems != nil }

    /// Cached bitmap of the finished drawings (see DrawingCache.swift).
    let itemLayer = ItemLayer()
    private var zoomingUntil = Date.distantPast
    private var zoomSettle: DispatchWorkItem?

    // Haptics state for the current drag
    private var grain = GrainTracker(spacing: 10...18)
    private var erasedThisPass = Set<UUID>()
    private var snapKey: Int?
    private var currentErase: EraseStroke?
    private var mouseView: CGPoint?
    private var exporting = false
    private var exportingTransparent = false

    private enum Drag {
        case none
        case drawing
        case shaping(start: CGPoint)
        case erasing
        case moving(last: CGPoint, moved: Bool)
        case resizing(anchor: CGPoint, size: CGSize, originals: [UUID: Item])
        case marquee(start: CGPoint, current: CGPoint, base: Set<UUID>)
        case panning(last: CGPoint)
    }
    private var drag: Drag = .none

    // Text editing
    private var textEditor: NSTextView?
    private var editingID: UUID?
    private var editingOrigin: CGPoint = .zero
    private var editingFontSize: CGFloat = 20
    private var editingColor = RGBA(hex: 0xFFFFFF)

    var onHide: (() -> Void)?

    init(store: BoardStore) {
        self.store = store
        super.init(frame: .zero)
        store.canvas = self
        store.onChange = { [weak self] in self?.needsDisplay = true }
        store.onToolChange = { [weak self] in self?.toolChanged() }
        // Redraw when a Settings switch (e.g. Board texture) changes.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    // MARK: Coordinates

    private var scale: CGFloat { store.viewScale }
    private func toWorld(_ v: CGPoint) -> CGPoint {
        CGPoint(x: (v.x - store.viewOffset.x) / scale, y: (v.y - store.viewOffset.y) / scale)
    }
    private func toView(_ w: CGPoint) -> CGPoint {
        CGPoint(x: w.x * scale + store.viewOffset.x, y: w.y * scale + store.viewOffset.y)
    }
    private func viewPoint(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private func worldPoint(_ e: NSEvent) -> CGPoint { toWorld(viewPoint(e)) }
    private func worldRect(_ r: CGRect) -> CGRect {
        let a = toWorld(r.origin)
        return CGRect(x: a.x, y: a.y, width: r.width / scale, height: r.height / scale)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // Nothing to paint while the board's window is hidden (keeps memory low in the menu bar).
        if let window, !window.isVisible, !exporting { return }
        if exportingTransparent {
            ctx.clear(dirtyRect)
        } else {
            ctx.setFillColor(BoardStyle.background.cgColor)
            ctx.fill(dirtyRect)
            drawSurface(in: ctx, dirtyRect: dirtyRect)
        }

        ctx.saveGState()
        ctx.translateBy(x: store.viewOffset.x, y: store.viewOffset.y)
        ctx.scaleBy(x: scale, y: scale)

        let visible = worldRect(dirtyRect)
        if store.showGrid && !exporting { drawGrid(in: ctx, visible: visible) }


        // Finished drawings come from the cached bitmap; anything changing right now is drawn live on top.
        let liveIDs = liveItemIDs()
        var cached: [Item] = [], live: [Item] = []
        for item in (rewindItems ?? store.items) where item.id != editingID {
            if liveIDs.contains(item.id) { live.append(item) } else { cached.append(item) }
        }
        let backing = window?.backingScaleFactor ?? 2
        itemLayer.update(items: cached, size: bounds.size, backing: backing, offset: store.viewOffset,
                         scale: scale, allowStaleScale: Date() < zoomingUntil, for: ctx)
        ctx.saveGState()
        ctx.scaleBy(x: 1 / scale, y: 1 / scale)
        ctx.translateBy(x: -store.viewOffset.x, y: -store.viewOffset.y)   // back to view space
        if let erase = currentErase {
            // Live eraser preview: wipe the cached drawings along the eraser's path (ghost appears on release).
            ctx.beginTransparencyLayer(in: dirtyRect, auxiliaryInfo: nil)
            itemLayer.draw(in: ctx, size: bounds.size, offset: store.viewOffset, scale: scale)
            ctx.translateBy(x: store.viewOffset.x, y: store.viewOffset.y)
            ctx.scaleBy(x: scale, y: scale)
            ctx.setBlendMode(.clear)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(erase.width)
            if erase.points.count == 1, let p = erase.points.first {
                ctx.fillEllipse(in: CGRect(x: p.x - erase.width / 2, y: p.y - erase.width / 2, width: erase.width, height: erase.width))
            } else {
                ctx.addPath(Item.smoothPath(erase.points))
                ctx.strokePath()
            }
            ctx.endTransparencyLayer()
        } else {
            itemLayer.draw(in: ctx, size: bounds.size, offset: store.viewOffset, scale: scale)
        }
        ctx.restoreGState()
        for item in live where item.bounds.intersects(visible) { item.draw(in: ctx) }
        current?.draw(in: ctx)

        if !exporting && !isRewinding {
            drawSelection(in: ctx)
            if case let .marquee(s, c, _) = drag {
                let r = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
                ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
                ctx.fill(r)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(1 / scale)
                ctx.setLineDash(phase: 0, lengths: [4 / scale, 3 / scale])
                ctx.stroke(r)
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
        ctx.restoreGState()

        if !exporting, store.tool == .eraser, let m = mouseView {
            let d = store.eraserSize
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: CGRect(x: m.x - d / 2, y: m.y - d / 2, width: d, height: d))
        }
    }

    /// Dotted square grid in board coordinates (so drawings line up with it). Dots stay the same
    /// size on screen, land exactly on every intersection, and the grid thins out when zoomed far out.
    private func drawGrid(in ctx: CGContext, visible: CGRect) {
        var spacing: CGFloat = 40
        while spacing * scale < 16 { spacing *= 5 }
        let screenSpacing = spacing * scale
        let dotsPerCell = max(1, (screenSpacing / 6).rounded())
        let period = spacing / dotsPerCell          // world units between dots
        let x0 = floor(visible.minX / spacing) * spacing
        let y0 = floor(visible.minY / spacing) * spacing
        let x1 = visible.maxX, y1 = visible.maxY

        ctx.saveGState()
        ctx.setLineCap(.round)
        for major in [false, true] {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(major ? 0.22 : 0.13).cgColor)
            ctx.setLineWidth((major ? 1.8 : 1.3) / scale)
            // Zero-length dashes + round caps = dots, one exactly on each grid intersection.
            ctx.setLineDash(phase: 0, lengths: [0, period])
            var x = x0
            while x <= x1 {
                if (Int((x / spacing).rounded()) % 5 == 0) == major {
                    ctx.move(to: CGPoint(x: x, y: y0)); ctx.addLine(to: CGPoint(x: x, y: y1 + period))
                }
                x += spacing
            }
            var y = y0
            while y <= y1 {
                if (Int((y / spacing).rounded()) % 5 == 0) == major {
                    ctx.move(to: CGPoint(x: x0, y: y)); ctx.addLine(to: CGPoint(x: x1 + period, y: y))
                }
                y += spacing
            }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Board roughness: a fine matte grain fixed to the screen (one texel per device pixel),
    /// so it never zooms or pans and never looks pixelated.
    private func drawSurface(in ctx: CGContext, dirtyRect: CGRect) {
        guard ChalkTexture.enabled, let tex = ChalkTexture.roughness else { return }
        let backing = window?.backingScaleFactor ?? 2
        let side = CGFloat(ChalkTexture.pixels) / backing
        ctx.saveGState()
        ctx.clip(to: dirtyRect)
        ctx.interpolationQuality = .none
        ctx.draw(tex, in: CGRect(x: 0, y: 0, width: side, height: side), byTiling: true)
        ctx.restoreGState()
    }

    /// Items drawn live instead of from the cache: whatever is being dragged right now, and
    /// Rewind's animating items.
    private func liveItemIDs() -> Set<UUID> {
        if isRewinding { return rewindLive }
        switch drag {
        case .moving(_, true), .resizing: return selection
        default: return []
        }
    }

    private var selectionBounds: CGRect? {
        let rects = store.items.filter { selection.contains($0.id) }.map(\.bounds)
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    private var handleRect: CGRect? {
        guard let b = selectionBounds?.insetBy(dx: -4 / scale, dy: -4 / scale) else { return nil }
        let h = 10 / scale
        return CGRect(x: b.maxX - h / 2, y: b.maxY - h / 2, width: h, height: h)
    }

    private func drawSelection(in ctx: CGContext) {
        guard let b = selectionBounds?.insetBy(dx: -4 / scale, dy: -4 / scale) else { return }
        let accent = NSColor(srgbRed: 0.45, green: 0.75, blue: 1, alpha: 1)
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(1.2 / scale)
        ctx.setLineDash(phase: 0, lengths: [5 / scale, 3 / scale])
        ctx.stroke(b)
        ctx.setLineDash(phase: 0, lengths: [])
        if let h = handleRect {
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(h)
            ctx.stroke(h)
        }
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        // Clicking back onto the board after using another app re-enables pinch-to-zoom.
        BoardPanel.activateApp()
        if isRewinding { return }   // the board is read-only while rewinding
        actionStart = Date()
        if textEditor != nil {
            commitText()
            return
        }
        window?.makeFirstResponder(self)
        let p = worldPoint(e)
        let shift = e.modifierFlags.contains(.shift)

        switch store.tool {
        case .pen, .chalk:
            current = Item(kind: .stroke(points: [p]), color: store.color, width: store.width,
                           brush: store.tool == .chalk ? .chalk : nil)
            // haptic grain: pen is smooth and sparse, chalk is grittier and denser
            grain = GrainTracker(spacing: store.tool == .chalk ? 6...11 : 10...18)
            _ = grain.move(to: viewPoint(e))
            drag = .drawing
        case .shape(let k):
            snapKey = nil
            current = Item(kind: .shape(kind: k, start: p, end: p, filled: store.fillShapes),
                           color: store.color, width: store.width)
            drag = .shaping(start: p)
        case .eraser:
            currentErase = EraseStroke(points: [p], width: store.eraserSize / scale)
            grain = GrainTracker(spacing: 5...9)            // eraser: denser, rougher rub
            _ = grain.move(to: viewPoint(e))
            erasedThisPass = []
            feelEraserContact(at: p)
            drag = .erasing
        case .text:
            if let hit = topItem(at: p), hit.isText {
                beginText(editing: hit)
            } else {
                beginText(at: p)
            }
        case .select:
            if e.clickCount == 2, let hit = topItem(at: p), hit.isText {
                beginText(editing: hit)
                return
            }
            if let h = handleRect, h.insetBy(dx: -4 / scale, dy: -4 / scale).contains(p),
               let b = selectionBounds {
                store.checkpoint()
                var originals: [UUID: Item] = [:]
                for it in store.items where selection.contains(it.id) { originals[it.id] = it }
                drag = .resizing(anchor: b.origin, size: b.size, originals: originals)
            } else if let hit = topItem(at: p) {
                if shift {
                    if selection.contains(hit.id) { selection.remove(hit.id) } else { selection.insert(hit.id) }
                } else if !selection.contains(hit.id) {
                    selection = [hit.id]
                }
                drag = .moving(last: p, moved: false)
            } else {
                if !shift { selection = [] }
                drag = .marquee(start: p, current: p, base: selection)
            }
        }
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        if isRewinding { return }
        let p = worldPoint(e)
        let previousMouse = mouseView
        mouseView = viewPoint(e)
        switch drag {
        case .drawing:
            guard var c = current, case .stroke(var pts) = c.kind else { return }
            if let last = pts.last, hypot(p.x - last.x, p.y - last.y) < 0.8 / scale { return }
            pts.append(p)
            c.kind = .stroke(points: pts)
            if grain.move(to: viewPoint(e)) { Haptics.tap(.generic) }
            c.rev += 1
            current = c
            // Only the end of the stroke changed (the smoothing curve reaches back a few points).
            let tail = pts.suffix(4)
            invalidateWorld(boundingRect(tail), pad: c.width / 2 + 3)
            return
        case .shaping(let start):
            guard var c = current, case let .shape(k, _, _, f) = c.kind else { return }
            let shift = e.modifierFlags.contains(.shift)
            let end = constrained(start, p, kind: k, shift: shift)
            feelSnap(kind: k, start: start, end: end, shift: shift)
            let before = c.bounds
            c.kind = .shape(kind: k, start: start, end: end, filled: f)
            c.rev += 1
            current = c
            invalidateWorld(before.union(c.bounds), pad: c.width + 16)   // arrowheads reach a bit further
            return
        case .erasing:
            currentErase?.points.append(p)
            if grain.move(to: viewPoint(e)) { Haptics.tap(.generic, minInterval: 0.02) }
            feelEraserContact(at: p)
            if let erase = currentErase {
                invalidateWorld(boundingRect(erase.points.suffix(4)), pad: erase.width / 2 + 3)
            }
            invalidateRing(at: previousMouse)
            invalidateRing(at: mouseView)
            return
        case let .moving(last, moved):
            if !moved { store.checkpoint() }
            let t = CGAffineTransform(translationX: p.x - last.x, y: p.y - last.y)
            var arr = store.items
            for i in arr.indices where selection.contains(arr[i].id) { arr[i].apply(t, scale: 1) }
            store.items = arr
            drag = .moving(last: p, moved: true)
        case let .resizing(anchor, size, originals):
            let sx = (p.x - anchor.x) / max(size.width, 1)
            let sy = (p.y - anchor.y) / max(size.height, 1)
            let s = max(0.05, max(sx, sy))
            let t = CGAffineTransform(translationX: anchor.x, y: anchor.y)
                .scaledBy(x: s, y: s)
                .translatedBy(x: -anchor.x, y: -anchor.y)
            var arr = store.items
            for i in arr.indices {
                if var o = originals[arr[i].id] {
                    o.apply(t, scale: s)
                    o.rev = arr[i].rev + 1
                    arr[i] = o
                }
            }
            store.items = arr
        case let .marquee(start, _, base):
            drag = .marquee(start: start, current: p, base: base)
            let r = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            selection = base.union(store.items.filter { $0.bounds.intersects(r) }.map(\.id))
        case .panning, .none:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        let took = Date().timeIntervalSince(actionStart)
        switch drag {
        case .drawing:
            if let c = current { store.checkpoint(); store.items.append(c); store.record(.draw, duration: took) }
        case .shaping(let start):
            if let c = current, case let .shape(_, _, end, _) = c.kind,
               hypot(end.x - start.x, end.y - start.y) > 2 / scale {
                store.checkpoint()
                store.items.append(c)
                store.record(.draw, duration: took)
            }
        case .erasing:
            if let erase = currentErase {
                var arr = store.items
                var touched = false
                for i in arr.indices where erase.touches(arr[i].bounds) {
                    arr[i].erasures.append(erase)
                    touched = true
                }
                if touched { store.checkpoint(); store.items = arr; store.record(.erase, duration: took) }
            }
        case .moving(_, let moved):
            if moved { store.record(.other) }
        case .resizing:
            store.record(.other)
        default:
            break
        }
        current = nil
        currentErase = nil
        drag = .none
        needsDisplay = true
    }

    // Middle-mouse drag pans, for mouse users without a trackpad.
    override func otherMouseDown(with e: NSEvent) { drag = .panning(last: viewPoint(e)) }
    override func otherMouseDragged(with e: NSEvent) {
        guard case .panning(let last) = drag else { return }
        let v = viewPoint(e)
        store.viewOffset = CGPoint(x: store.viewOffset.x + v.x - last.x, y: store.viewOffset.y + v.y - last.y)
        clampView()
        drag = .panning(last: v)
    }
    override func otherMouseUp(with e: NSEvent) { drag = .none }

    override func mouseMoved(with e: NSEvent) {
        let previous = mouseView
        mouseView = viewPoint(e)
        updateCursor()
        if store.tool == .eraser {
            invalidateRing(at: previous)
            invalidateRing(at: mouseView)
        }
    }

    // MARK: Partial repaint

    private func boundingRect<S: Sequence>(_ pts: S) -> CGRect where S.Element == CGPoint {
        var r = CGRect.null
        for p in pts { r = r.union(CGRect(origin: p, size: .zero)) }
        return r
    }

    /// Marks a world-space rect (plus `pad` world points) for repaint.
    private func invalidateWorld(_ r: CGRect, pad: CGFloat) {
        guard !r.isNull else { return }
        let w = r.insetBy(dx: -pad, dy: -pad)
        setNeedsDisplay(CGRect(x: w.minX * scale + store.viewOffset.x, y: w.minY * scale + store.viewOffset.y,
                               width: w.width * scale, height: w.height * scale).insetBy(dx: -2, dy: -2))
    }

    /// Marks the eraser's outline ring (screen space) at a point for repaint.
    private func invalidateRing(at v: CGPoint?) {
        guard let v else { return }
        let d = store.eraserSize + 4
        setNeedsDisplay(CGRect(x: v.x - d / 2, y: v.y - d / 2, width: d, height: d))
    }

    override func mouseExited(with e: NSEvent) {
        mouseView = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }

    private func updateCursor() {
        switch store.tool {
        case .select: NSCursor.arrow.set()
        case .text: NSCursor.iBeam.set()
        case .pen, .chalk, .shape, .eraser: NSCursor.crosshair.set()
        }
    }

    /// A firmer bump the first time this eraser pass touches each drawing.
    private func feelEraserContact(at p: CGPoint) {
        let r = store.eraserSize / scale / 2
        let probe = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        for item in store.items where !erasedThisPass.contains(item.id) && item.bounds.intersects(probe) {
            if item.hitTest(p, tolerance: r) {
                erasedThisPass.insert(item.id)
                Haptics.tap(.levelChange, minInterval: 0)
                return
            }
        }
    }

    /// With ⇧ held, click each time the shape locks into a new snapped angle (lines/arrows)
    /// or when the proportion lock engages (rectangles, ellipses, triangles).
    private func feelSnap(kind: ShapeKind, start: CGPoint, end: CGPoint, shift: Bool) {
        guard shift else { snapKey = nil; return }
        let key: Int
        switch kind {
        case .line, .arrow:
            key = Int((atan2(end.y - start.y, end.x - start.x) / (.pi / 4)).rounded())
        default:
            key = 0
        }
        if key != snapKey {
            snapKey = key
            Haptics.tap(.alignment, minInterval: 0)
        }
    }

    private func topItem(at p: CGPoint) -> Item? {
        store.items.last { $0.hitTest(p, tolerance: 4 / scale) }
    }

    private func constrained(_ s: CGPoint, _ e: CGPoint, kind: ShapeKind, shift: Bool) -> CGPoint {
        guard shift else { return e }
        let dx = e.x - s.x, dy = e.y - s.y
        switch kind {
        case .triangle:
            // Equilateral: height = width × √3/2
            let h = abs(dx) * sqrt(3) / 2
            return CGPoint(x: e.x, y: s.y + (dy < 0 ? -h : h))
        case .rectangle, .ellipse:
            let d = max(abs(dx), abs(dy))
            return CGPoint(x: s.x + (dx < 0 ? -d : d), y: s.y + (dy < 0 ? -d : d))
        case .line, .arrow:
            let step = CGFloat.pi / 4
            let ang = (atan2(dy, dx) / step).rounded() * step
            let len = hypot(dx, dy)
            return CGPoint(x: s.x + cos(ang) * len, y: s.y + sin(ang) * len)
        }
    }

    // MARK: Pan & zoom

    override func scrollWheel(with e: NSEvent) {
        if textEditor != nil { commitText() }
        let precise = e.hasPreciseScrollingDeltas
        if e.modifierFlags.contains(.command) {
            let f = exp(e.scrollingDeltaY * (precise ? 0.01 : 0.1))
            zoom(by: f, at: viewPoint(e))
        } else {
            let m: CGFloat = precise ? 1 : 10
            store.viewOffset = CGPoint(x: store.viewOffset.x + e.scrollingDeltaX * m,
                                       y: store.viewOffset.y + e.scrollingDeltaY * m)
            clampView()
        }
    }

    override func magnify(with e: NSEvent) {
        if textEditor != nil { commitText() }
        zoom(by: 1 + e.magnification, at: viewPoint(e))
    }

    func zoom(by factor: CGFloat, at v: CGPoint) {
        // While zooming, show the cached drawings scaled; repaint them sharp once zooming pauses.
        zoomingUntil = Date().addingTimeInterval(0.2)
        zoomSettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in self?.needsDisplay = true }
        zoomSettle = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: settle)
        let w = toWorld(v)
        let s = min(8, max(0.1, scale * factor))
        store.viewScale = s
        store.viewOffset = CGPoint(x: v.x - w.x * s, y: v.y - w.y * s)
        clampView()
    }

    func resetView() {
        if textEditor != nil { commitText() }
        store.viewScale = 1
        store.viewOffset = .zero
        clampView()
    }

    /// The navigable board: the starting screen, plus the drawings padded by half a screen.
    /// It only grows past the starting screen once drawings get near an edge, so you can
    /// never scroll off into empty space and lose your sketches.
    private var navigableRegion: CGRect {
        let home = CGRect(origin: .zero, size: bounds.size)
        let rects = store.items.map(\.bounds)
        guard let first = rects.first else { return home }
        let content = rects.dropFirst().reduce(first) { $0.union($1) }
        return home.union(content.insetBy(dx: -bounds.width * 0.5, dy: -bounds.height * 0.5))
    }

    /// Keeps the viewport inside `navigableRegion` (and zoom-out from showing past it).
    func clampView() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let r = navigableRegion
        // Zoom out until the whole board fits, and always at least down to 50%.
        // When zoomed out further than the board, it is centered and panning stops,
        // so sketches still can't be lost.
        let minScale = min(0.5, max(bounds.width / r.width, bounds.height / r.height))
        let s = min(8, max(minScale, scale))
        let vw = bounds.width / s, vh = bounds.height / s
        var x = -store.viewOffset.x / s, y = -store.viewOffset.y / s
        x = vw >= r.width ? r.midX - vw / 2 : min(max(x, r.minX), r.maxX - vw)
        y = vh >= r.height ? r.midY - vh / 2 : min(max(y, r.minY), r.maxY - vh)
        let offset = CGPoint(x: -x * s, y: -y * s)
        if s != store.viewScale { store.viewScale = s }
        if offset != store.viewOffset { store.viewOffset = offset }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        clampView()
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if let rw = store.rewind {
            switch e.keyCode {
            case 53: rw.close()                                   // Esc leaves Rewind
            case 49: rw.togglePlay()                              // Space
            case 123: rw.scrub(to: rw.position - rw.speed * 2)    // ←
            case 124: rw.scrub(to: rw.position + rw.speed * 2)    // →
            default: break
            }
            return
        }
        switch e.keyCode {
        case 53: // Esc
            if !selection.isEmpty { selection = []; needsDisplay = true }
            onHide?()
            return
        case 51, 117: // Delete / Forward delete
            deleteSelection()
            return
        default:
            break
        }
        guard flags.isDisjoint(with: [.command, .control, .option]),
              let ch = e.charactersIgnoringModifiers?.lowercased() else {
            super.keyDown(with: e); return
        }
        switch ch {
        case "v": store.tool = .select
        case "p": store.tool = .pen
        case "c": store.tool = .chalk
        case "e": store.tool = .eraser
        case "t": store.tool = .text
        case "s":
            if case .shape(let k) = store.tool {
                let all = ShapeKind.allCases
                let next = all[(all.firstIndex(of: k)! + 1) % all.count]
                store.lastShape = next
                store.tool = .shape(next)
            } else {
                store.tool = .shape(store.lastShape)
            }
        case "f": store.fillShapes.toggle()
        case "g": store.showGrid.toggle()
        case "r": openRewind()
        case "[": stepWidth(-1)
        case "]": stepWidth(1)
        case "1", "2", "3", "4", "5", "6", "7", "8":
            store.color = BoardStore.palette[Int(ch)! - 1]
        default:
            super.keyDown(with: e)
        }
    }

    private func stepWidth(_ d: Int) {
        let ws = BoardStore.widths
        let i = ws.firstIndex { $0 >= store.width } ?? (ws.count - 1)
        store.width = ws[min(ws.count - 1, max(0, i + d))]
        needsDisplay = true
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard textEditor == nil, !isRewinding else { return super.performKeyEquivalent(with: e) }
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let key = e.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: e)
        }
        let shift = flags.contains(.shift)
        switch key {
        case "z": shift ? store.redo() : store.undo(); pruneSelection()
        case "y": store.redo(); pruneSelection()
        case "c" where shift: copyImage(transparent: flags.contains(.option))
        case "a": store.tool = .select; selection = Set(store.items.map(\.id)); needsDisplay = true
        case "0": resetView()
        case "=", "+": zoom(by: 1.25, at: CGPoint(x: bounds.midX, y: bounds.midY))
        case "-": zoom(by: 0.8, at: CGPoint(x: bounds.midX, y: bounds.midY))
        case "w": onHide?()
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }

    private func deleteSelection() {
        guard !selection.isEmpty else { return }
        store.checkpoint()
        store.items.removeAll { selection.contains($0.id) }
        selection = []
        store.record(.other)
    }

    private func pruneSelection() {
        let ids = Set(store.items.map(\.id))
        selection = selection.intersection(ids)
        needsDisplay = true
    }

    private func toolChanged() {
        if textEditor != nil { commitText() }
        if store.tool != .select { selection = [] }
        if case .shape(let k) = store.tool { store.lastShape = k }
        updateCursor()
        needsDisplay = true
    }

    // MARK: Actions

    /// Opens Rewind (toolbar button or R).
    func openRewind() {
        if textEditor != nil { commitText() }
        guard store.rewind == nil else { return }
        guard !store.history.isEmpty else { store.flash("Nothing to rewind yet"); return }
        selection = []
        store.rewind = RewindController(store: store, canvas: self)
    }

    /// PNG of the visible board, without selection or grid. With `transparent`, drawings only.
    func imageData(transparent: Bool) -> Data? {
        if textEditor != nil { commitText() }
        exporting = true
        exportingTransparent = transparent
        defer { exporting = false; exportingTransparent = false; needsDisplay = true }
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    func copyImage(transparent: Bool = false) {
        guard let png = imageData(transparent: transparent) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        store.flash(transparent ? "Copied with transparent background" : "Copied to clipboard")
    }

    func confirmClear() {
        if textEditor != nil { commitText() }
        guard !store.items.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Clear the whole board?"
        alert.informativeText = "You can undo this with ⌘Z."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let self else { return }
            self.selection = []
            self.store.clearAll()
            self.clampView()
        }
    }

    // MARK: Text

    private func beginText(at p: CGPoint) {
        editingID = nil
        editingOrigin = p
        editingFontSize = store.fontSize
        editingColor = store.color
        showEditor(text: "")
    }

    private func beginText(editing item: Item) {
        guard case let .text(str, origin, size) = item.kind else { return }
        editingID = item.id
        editingOrigin = origin
        editingFontSize = size
        editingColor = item.color
        selection = []
        showEditor(text: str)
    }

    private func showEditor(text: String) {
        let tv = NSTextView(frame: .zero)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = BoardStyle.font(editingFontSize * scale)
        tv.textColor = editingColor.nsColor
        tv.insertionPointColor = editingColor.nsColor
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.minSize = CGSize(width: 24, height: editingFontSize * scale * 1.3)
        tv.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.delegate = self
        tv.string = text
        editStart = Date()
        tv.frame = CGRect(origin: toView(editingOrigin), size: tv.minSize)
        tv.sizeToFit()
        addSubview(tv)
        textEditor = tv
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    func textDidChange(_ notification: Notification) {
        textEditor?.sizeToFit()
    }

    func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(cancelOperation(_:)) {
            commitText()
            return true
        }
        return false
    }

    func commitText() {
        guard let tv = textEditor else { return }
        let str = tv.string
        textEditor = nil
        tv.removeFromSuperview()
        let empty = str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if let id = editingID, let idx = store.items.firstIndex(where: { $0.id == id }) {
            if case .text(let old, _, _) = store.items[idx].kind, old == str {
                // unchanged
            } else {
                store.checkpoint()
                if empty {
                    store.items.remove(at: idx)
                } else {
                    store.items[idx].kind = .text(string: str, origin: editingOrigin, fontSize: editingFontSize)
                    store.items[idx].rev += 1
                }
                store.record(.other)
            }
        } else if !empty {
            store.checkpoint()
            store.items.append(Item(kind: .text(string: str, origin: editingOrigin, fontSize: editingFontSize),
                                    color: editingColor, width: 1))
            store.record(.draw, duration: Date().timeIntervalSince(editStart))
        }
        editingID = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}
