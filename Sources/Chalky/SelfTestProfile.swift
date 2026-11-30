// Development-only checks; not compiled into release builds.
#if DEBUG || CHALKY_TESTS
import AppKit
import Darwin

/// `--profile`: memory and save-size growth for heavy boards (not part of the normal self-test).
@MainActor
enum SelfTestProfile {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    static func run() {
        let pal = BoardStore.palette
        // A typical hand-drawn stroke: ~1.5 s of drawing ≈ 90 points.
        func stroke(_ k: Int, chalk: Bool) -> Item {
            let x0 = CGFloat(k % 40) * 30, y0 = CGFloat(k / 40) * 25
            let pts = (0..<90).map { CGPoint(x: x0 + CGFloat($0) * 2.2, y: y0 + sin(CGFloat($0 + k) / 7) * 12) }
            return Item(kind: .stroke(points: pts), color: pal[k % 8], width: 4, brush: chalk ? .chalk : nil)
        }
        let one = try! JSONEncoder().encode(stroke(1, chalk: false))
        print(String(format: "saved size of one typical stroke (90 points): %.1f KB", Double(one.count) / 1024))

        let store = BoardStore(persists: false)
        let canvas = CanvasView(store: store)
        canvas.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        for (label, count) in [("200", 200), ("2,000", 2000)] {
            let base = footprintMB()
            autoreleasepool {
                store.history.clear()
                var items: [Item] = []
                for k in 0..<count {
                    items.append(stroke(k, chalk: k % 2 == 1))
                    store.items = items
                    store.record(.draw, duration: 1.5)
                }
            }
            store.items.forEach { _ = $0.bounds }   // the live board has already outlined every stroke
            let afterBoard = footprintMB()
            let board = try! JSONEncoder().encode(store.items).count
            let hist = store.history.frames.reduce(0) { $0 + ((try? JSONEncoder().encode($1).count) ?? 0) }
            // Rewind on its own: build the timeline and play through it (what opening Rewind does).
            var tl: Timeline? = nil
            autoreleasepool {
                tl = Timeline(frames: store.history.frames)
                for k in 0..<50 { _ = tl!.moment(at: tl!.total * Double(k) / 50) }
            }
            let afterRewind = footprintMB()
            print(String(format: "%@ strokes: board in memory +%.0f MB | Rewind open +%.0f MB | board.json %.1f MB | history %.1f MB",
                         label, afterBoard - base, afterRewind - afterBoard, Double(board) / 1_048_576, Double(hist) / 1_048_576))
            tl = nil
        }

        // Redraw cost on a heavy board, with the drawing cache.
        func ms(_ block: () -> Void) -> Double {
            let t0 = Date(); block(); return Date().timeIntervalSince(t0) * 1000
        }
        let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
        func frame() { canvas.cacheDisplay(in: canvas.bounds, to: rep) }   // whole window, worst case
        for (label, chalk) in [("pen", false), ("chalk", true)] {
            store.items = (0..<2000).map { stroke($0, chalk: chalk) }
            canvas.itemLayer.invalidate()
            let first = ms { frame() }                                       // one-time full paint
            let idle = (0..<5).map { _ in ms { frame() } }.reduce(0, +) / 5    // nothing changed
            let commit = ms { store.items.append(stroke(7, chalk: chalk)); frame() }   // finish a stroke
            let pan = ms { store.viewOffset.x -= 40; frame() }               // scroll a little
            print(String(format: "2,000 %@ strokes: first paint %.0f ms (once) | window repaint %.0f ms | finish a stroke %.0f ms | pan step %.0f ms",
                         label, first, idle, commit, pan))
        }
        // While drawing, the app repaints only the strip around the newest part of the stroke.
        print("(live drawing repaints only a small rect around the pen; the window figures above are the worst case)")
    }
}
#endif
