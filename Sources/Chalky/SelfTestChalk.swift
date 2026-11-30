// Development-only checks; not compiled into release builds.
#if DEBUG || CHALKY_TESTS
import AppKit

/// Chalk brush checks for `--selftest`: rendering vs pen, and save-file compatibility.
@MainActor
enum SelfTestChalk {
    static func run(dir: String) {
        let pal = BoardStore.palette
        let store = BoardStore(persists: false)
        let canvas = CanvasView(store: store)
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 520)
        func wave(y: CGFloat, x0: CGFloat) -> [CGPoint] {
            (0...70).map { CGPoint(x: x0 + CGFloat($0) * 5.5, y: y + sin(CGFloat($0) / 8) * 26) }
        }
        var items: [Item] = []
        for (row, w) in [CGFloat(2), 4, 8, 14, 24].enumerated() {
            let y = 60 + CGFloat(row) * 95
            items.append(Item(kind: .stroke(points: wave(y: y, x0: 40)), color: pal[row % 2 == 0 ? 0 : 1], width: w))
            items.append(Item(kind: .stroke(points: wave(y: y, x0: 470)), color: pal[row % 2 == 0 ? 0 : 1], width: w, brush: .chalk))
        }
        // chalk dot + chalk in other colors
        items.append(Item(kind: .stroke(points: [CGPoint(x: 445, y: 470)]), color: pal[2], width: 24, brush: .chalk))
        store.items = items
        if let d = canvas.imageData(transparent: false) {
            try? d.write(to: URL(fileURLWithPath: dir).appendingPathComponent("chalk.png"))
            print("wrote chalk.png")
        }

        // Saved boards: brush survives a round-trip, and old items (no brush key) load as pen.
        let data = try! JSONEncoder().encode(items)
        let back = try! JSONDecoder().decode([Item].self, from: data)
        print("brush saved & loaded:", back.filter { $0.brush == .chalk }.count == 6)
        var legacy = String(data: try! JSONEncoder().encode([items[0]]), encoding: .utf8)!
        legacy = legacy.replacingOccurrences(of: ",\"brush\":null", with: "")
        let old = try? JSONDecoder().decode([Item].self, from: Data(legacy.utf8))
        print("old boards still load (as pen):", old?.first?.brush == nil && old?.count == 1)

        // Chalk lets the board show through its grain; pen is solid.
        if let rep = NSBitmapImageRep(data: canvas.imageData(transparent: true)!) {
            func coverage(x0: Int, x1: Int, y0: Int, y1: Int) -> Double {
                var solid = 0, partial = 0
                for y in stride(from: y0, to: y1, by: 1) {
                    for x in stride(from: x0, to: x1, by: 1) {
                        let a = rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
                        if a > 0.9 { solid += 1 } else if a > 0.02 { partial += 1 }
                    }
                }
                return Double(partial) / Double(max(1, solid + partial))
            }
            let s = CGFloat(rep.pixelsWide) / 900
            // thick (24pt) row: pen on the left, chalk on the right
            let y0 = Int((440 - 30) * s), y1 = Int((440 + 30) * s)
            let pen = coverage(x0: Int(60 * s), x1: Int(400 * s), y0: y0, y1: y1)
            let chalk = coverage(x0: Int(490 * s), x1: Int(830 * s), y0: y0, y1: y1)
            print("chalk ~16% see-through, pen solid:", (0.14...0.18).contains(chalk) && pen < 0.05, String(format: "(see-through pixels: pen %.0f%%, chalk %.0f%%)", pen * 100, chalk * 100))
        }
    }
}
#endif
