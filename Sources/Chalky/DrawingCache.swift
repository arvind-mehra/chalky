import AppKit

/// A cached bitmap of the board's finished drawings, so the board doesn't repaint every stroke on
/// every frame. It tracks what it has drawn (each item's revision and bounds) and, when asked to match
/// a new set of items, repaints only the regions that changed. Panning shifts the existing pixels and
/// paints just the newly exposed strips. While a pinch-zoom is in progress the old bitmap is shown
/// scaled (slightly soft) and repainted sharp once the zoom settles.
@MainActor
final class ItemLayer {
    private struct Entry: Equatable {
        var rev: Int
        var erasures: Int
        var bounds: CGRect   // world rect the item can paint into (incl. line width and ghost blur)
    }

    private var ctx: CGContext?
    private var image: CGImage?
    private var pointSize: CGSize = .zero
    private var backing: CGFloat = 2
    private var offset: CGPoint = .zero
    private var scale: CGFloat = 0
    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []

    /// Counters for the profiler / self-test.
    private(set) var fullRepaints = 0
    private(set) var partialRepaints = 0

    func invalidate() { ctx = nil; image = nil }

    /// Makes the cached bitmap show `items` (in z-order) for the given view. With `allowStaleScale`,
    /// a zoom change is not repainted yet (the old bitmap is drawn scaled instead).
    func update(items: [Item], size: CGSize, backing: CGFloat, offset: CGPoint, scale: CGFloat, allowStaleScale: Bool) {
        if ctx == nil || size != pointSize || backing != self.backing {
            repaintAll(items: items, size: size, backing: backing, offset: offset, scale: scale)
            return
        }
        if scale != self.scale {
            if allowStaleScale { return }
            repaintAll(items: items, size: size, backing: backing, offset: offset, scale: scale)
            return
        }
        var dirty: [CGRect] = []   // view-space rects to repaint

        // Pan: move the existing pixels, then repaint the exposed strips.
        if offset != self.offset, let old = image ?? ctx?.makeImage() {
            let dx = offset.x - self.offset.x, dy = offset.y - self.offset.y
            if abs(dx) >= size.width || abs(dy) >= size.height {
                repaintAll(items: items, size: size, backing: backing, offset: offset, scale: scale)
                return
            }
            guard let fresh = makeContext(size: size, backing: backing) else { return }
            fresh.saveGState()
            fresh.translateBy(x: dx, y: dy)
            drawImage(old, in: fresh, size: size)
            fresh.restoreGState()
            ctx = fresh
            image = nil
            if dx > 0 { dirty.append(CGRect(x: 0, y: 0, width: dx, height: size.height)) }
            if dx < 0 { dirty.append(CGRect(x: size.width + dx, y: 0, width: -dx, height: size.height)) }
            if dy > 0 { dirty.append(CGRect(x: 0, y: 0, width: size.width, height: dy)) }
            if dy < 0 { dirty.append(CGRect(x: 0, y: size.height + dy, width: size.width, height: -dy)) }
            self.offset = offset
        }

        // Content: find what changed since the bitmap was drawn.
        var newEntries: [UUID: Entry] = [:]
        newEntries.reserveCapacity(items.count)
        for it in items { newEntries[it.id] = entry(for: it) }
        var changedWorld: [CGRect] = []
        var changedIDs = Set<UUID>()
        for (id, e) in newEntries where entries[id] != e {
            changedIDs.insert(id)
            changedWorld.append(e.bounds)
            if let old = entries[id] { changedWorld.append(old.bounds) }
        }
        for (id, old) in entries where newEntries[id] == nil {
            changedIDs.insert(id)
            changedWorld.append(old.bounds)
        }
        // If unchanged items were reordered (rare: undo can do it), the simplest correct thing is a repaint.
        let newOrder = items.map(\.id)
        if !changedIDs.isEmpty || newOrder.count != order.count {
            let a = order.filter { !changedIDs.contains($0) }
            let b = newOrder.filter { !changedIDs.contains($0) }
            if a != b {
                repaintAll(items: items, size: size, backing: backing, offset: offset, scale: scale)
                return
            }
        }
        for r in changedWorld {
            dirty.append(CGRect(x: r.minX * scale + offset.x, y: r.minY * scale + offset.y,
                                width: r.width * scale, height: r.height * scale).insetBy(dx: -2, dy: -2))
        }
        entries = newEntries
        order = newOrder

        let view = CGRect(origin: .zero, size: size)
        dirty = dirty.compactMap { $0.intersection(view).isNull ? nil : $0.intersection(view).integral }
        guard !dirty.isEmpty else { return }
        let area = dirty.reduce(0) { $0 + $1.width * $1.height }
        if area > size.width * size.height * 0.6 || dirty.count > 24 {
            repaintAll(items: items, size: size, backing: backing, offset: offset, scale: scale)
            return
        }
        guard let ctx else { return }
        for r in dirty { paint(items: items, in: r, ctx: ctx) }
        image = nil
        partialRepaints += 1
    }

    /// Draws the cached bitmap into a y-down view context. If the view's zoom has moved on since the
    /// bitmap was painted (zoom in progress), it's drawn scaled to match.
    func draw(in viewCtx: CGContext, size: CGSize, offset: CGPoint, scale: CGFloat) {
        guard let ctx else { return }
        if image == nil { image = ctx.makeImage() }
        guard let image else { return }
        viewCtx.saveGState()
        if scale != self.scale || offset != self.offset {
            let k = scale / self.scale
            viewCtx.translateBy(x: offset.x, y: offset.y)
            viewCtx.scaleBy(x: k, y: k)
            viewCtx.translateBy(x: -self.offset.x, y: -self.offset.y)
            viewCtx.interpolationQuality = .medium
        }
        drawImage(image, in: viewCtx, size: size)
        viewCtx.restoreGState()
    }

    // MARK: Internals

    private func entry(for it: Item) -> Entry {
        let pad = it.width * 0.6 + 3   // line caps, chalk edges and the eraser ghost's blur
        return Entry(rev: it.rev, erasures: it.erasures.count, bounds: it.bounds.insetBy(dx: -pad, dy: -pad))
    }

    private func repaintAll(items: [Item], size: CGSize, backing: CGFloat, offset: CGPoint, scale: CGFloat) {
        pointSize = size
        self.backing = backing
        self.offset = offset
        self.scale = scale
        ctx = makeContext(size: size, backing: backing)
        entries = Dictionary(uniqueKeysWithValues: items.map { ($0.id, entry(for: $0)) })
        order = items.map(\.id)
        if let ctx { paint(items: items, in: CGRect(origin: .zero, size: size), ctx: ctx) }
        image = nil
        fullRepaints += 1
    }

    private func makeContext(size: CGSize, backing: CGFloat) -> CGContext? {
        let w = Int((size.width * backing).rounded(.up)), h = Int((size.height * backing).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        // Work in view points, y-down, like the board view.
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: backing, y: -backing)
        return c
    }

    /// Clears `rect` (view points) and repaints every item that reaches into it.
    private func paint(items: [Item], in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.clear(rect)
        ctx.translateBy(x: offset.x, y: offset.y)
        ctx.scaleBy(x: scale, y: scale)
        let world = CGRect(x: (rect.minX - offset.x) / scale, y: (rect.minY - offset.y) / scale,
                           width: rect.width / scale, height: rect.height / scale)
        for it in items where (entries[it.id]?.bounds ?? it.bounds).intersects(world) {
            it.draw(in: ctx)
        }
        ctx.restoreGState()
    }

    /// Draws a bitmap made by `makeContext` into a y-down context at view size.
    private func drawImage(_ img: CGImage, in c: CGContext, size: CGSize) {
        c.saveGState()
        c.translateBy(x: 0, y: size.height)
        c.scaleBy(x: 1, y: -1)
        c.draw(img, in: CGRect(origin: .zero, size: size))
        c.restoreGState()
    }
}
