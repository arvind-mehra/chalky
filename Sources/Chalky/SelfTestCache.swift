// Development-only checks; not compiled into release builds.
#if DEBUG || CHALKY_TESTS
import AppKit

/// Drawing-cache checks for `--selftest`: after each kind of change, the cached (partially
/// repainted) board must match a fresh full repaint pixel for pixel (within rounding).
@MainActor
enum SelfTestCache {
    static func run() {
        let pal = BoardStore.palette
        let store = BoardStore(persists: false)
        let canvas = CanvasView(store: store)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 500)
        func stroke(_ k: Int, chalk: Bool) -> Item {
            let x0 = CGFloat(k % 10) * 75 + 20, y0 = CGFloat(k / 10) * 45 + 30
            return Item(kind: .stroke(points: (0..<40).map { CGPoint(x: x0 + CGFloat($0) * 1.6, y: y0 + sin(CGFloat($0 + k) / 5) * 10) }),
                        color: pal[k % 8], width: CGFloat([2, 4, 8, 14][k % 4]), brush: chalk ? .chalk : nil)
        }
        store.items = (0..<100).map { stroke($0, chalk: $0 % 2 == 0) }
        store.items.append(Item(kind: .text(string: "Cache", origin: CGPoint(x: 300, y: 200), fontSize: 40), color: pal[0], width: 1))

        func render() -> NSBitmapImageRep {
            let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
            canvas.cacheDisplay(in: canvas.bounds, to: rep)
            return rep
        }
        /// Largest per-channel difference between the cached render and a fresh full repaint.
        func mismatch() -> Int {
            let cached = render()
            canvas.itemLayer.invalidate()
            let fresh = render()
            guard let a = cached.bitmapData, let b = fresh.bitmapData else { return 999 }
            var worst = 0
            for i in 0..<(cached.bytesPerRow * cached.pixelsHigh) { worst = max(worst, abs(Int(a[i]) - Int(b[i]))) }
            return worst
        }
        func check(_ label: String, _ change: () -> Void) {
            let before = (canvas.itemLayer.fullRepaints, canvas.itemLayer.partialRepaints)
            change()
            let m = mismatch()
            let partial = canvas.itemLayer.partialRepaints > before.1 && canvas.itemLayer.fullRepaints == before.0 + 1
            print("cache matches full repaint after \(label):", m <= 2, "(max diff \(m))", partial ? "| repainted only the changed part" : "")
        }
        _ = render()   // first full paint

        check("new stroke") { store.items.append(stroke(55, chalk: true)) }
        check("eraser pass") {
            let e = EraseStroke(points: (0...30).map { CGPoint(x: 100 + CGFloat($0) * 8, y: 120) }, width: 26)
            for i in store.items.indices where e.touches(store.items[i].bounds) { store.items[i].erasures.append(e) }
        }
        check("move") { store.items[10].apply(CGAffineTransform(translationX: 60, y: 40), scale: 1) }
        check("delete") { store.items.remove(at: 20) }
        check("text edit") {
            if let i = store.items.firstIndex(where: { $0.isText }) {
                store.items[i].kind = .text(string: "Cached!", origin: CGPoint(x: 300, y: 200), fontSize: 40)
                store.items[i].rev += 1
            }
        }
        check("pan") { store.viewOffset = CGPoint(x: store.viewOffset.x + 37, y: store.viewOffset.y - 23) }
        check("undo-style reorder") {
            let it = store.items.remove(at: 5)
            store.items.insert(it, at: 40)
        }
    }
}
#endif
