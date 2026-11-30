// Development-only checks; not compiled into release builds.
#if DEBUG || CHALKY_TESTS
import AppKit
import SwiftUI

/// `Chalky --selftest <out.png>`: renders sample content headlessly (no persistence) and exits.
/// Exercises pen, shapes, fill, arrow, text, pixel erase, and moving an erased item.
@MainActor
enum SelfTest {
    static func run(output: String) {
        let store = BoardStore(persists: false)
        let canvas = CanvasView(store: store)
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 560)

        let pal = BoardStore.palette
        var wave: [CGPoint] = []
        for i in 0...120 {
            let x = 60 + CGFloat(i) * 3
            wave.append(CGPoint(x: x, y: 120 + sin(CGFloat(i) / 8) * 40))
        }
        var stroke = Item(kind: .stroke(points: wave), color: pal[1], width: 8)
        // Erase a vertical band through the wave, then move the wave: the gap should move with it.
        stroke.erasures.append(EraseStroke(points: [CGPoint(x: 230, y: 60), CGPoint(x: 230, y: 180)], width: 30))
        stroke.apply(CGAffineTransform(translationX: 40, y: 20), scale: 1)

        let rect = Item(kind: .shape(kind: .rectangle, start: CGPoint(x: 480, y: 70), end: CGPoint(x: 680, y: 200), filled: false),
                        color: pal[3], width: 4)
        var ellipse = Item(kind: .shape(kind: .ellipse, start: CGPoint(x: 700, y: 70), end: CGPoint(x: 860, y: 200), filled: true),
                           color: pal[2], width: 4)
        let arrow = Item(kind: .shape(kind: .arrow, start: CGPoint(x: 80, y: 300), end: CGPoint(x: 380, y: 420), filled: false),
                         color: pal[0], width: 4)
        let line = Item(kind: .shape(kind: .line, start: CGPoint(x: 80, y: 480), end: CGPoint(x: 380, y: 480), filled: false),
                        color: pal[5], width: 2)
        var text = Item(kind: .text(string: "Hello, Chalky!\nSecond line", origin: CGPoint(x: 460, y: 300), fontSize: 36),
                        color: pal[0], width: 1)
        // Resize text 1.2x around its origin.
        let a = CGPoint(x: 460, y: 300)
        text.apply(CGAffineTransform(translationX: a.x, y: a.y).scaledBy(x: 1.2, y: 1.2).translatedBy(x: -a.x, y: -a.y), scale: 1.2)

        let tri = Item(kind: .shape(kind: .triangle, start: CGPoint(x: 440, y: 420), end: CGPoint(x: 560, y: 530), filled: false),
                       color: pal[4], width: 4)
        let triFill = Item(kind: .shape(kind: .triangle, start: CGPoint(x: 600, y: 420), end: CGPoint(x: 720, y: 530), filled: true),
                           color: pal[6], width: 4)
        print("hit filled triangle inside:", triFill.hitTest(CGPoint(x: 660, y: 500), tolerance: 4))
        // Erase through the filled ellipse and the text: a faint chalk ghost should remain.
        ellipse.erasures.append(EraseStroke(points: [CGPoint(x: 700, y: 120), CGPoint(x: 780, y: 140), CGPoint(x: 860, y: 110)], width: 40))
        text.erasures.append(EraseStroke(points: [CGPoint(x: 600, y: 300), CGPoint(x: 700, y: 330), CGPoint(x: 820, y: 320)], width: 34))
        store.items = [stroke, rect, ellipse, arrow, line, text, tri, triFill]
        store.showGrid = false

        // Round-trip through JSON to verify persistence encoding.
        if let data = try? JSONEncoder().encode(store.items),
           let decoded = try? JSONDecoder().decode([Item].self, from: data) {
            print("json roundtrip ok: \(decoded.count) items, \(data.count) bytes")
        } else {
            print("json roundtrip FAILED")
        }

        // Hit testing
        print("hit rect edge:", rect.hitTest(CGPoint(x: 480, y: 130), tolerance: 4))
        print("miss rect inside (unfilled):", !rect.hitTest(CGPoint(x: 580, y: 130), tolerance: 4))
        print("hit ellipse inside (filled):", ellipse.hitTest(CGPoint(x: 780, y: 135), tolerance: 4))

        let avg = ChalkTexture.averageRGB, base = ChalkTexture.baseRGB
        let drift = zip(avg, base).map { abs($0 - $1) }.max() ?? 99
        print("texture average", avg.map { ($0 * 10).rounded() / 10 }, "vs board green", base.map { ($0 * 10).rounded() / 10 },
              "max drift <0.5 levels:", drift < 0.5)

        // Scroll limits
        let probe = CanvasView(store: BoardStore(persists: false))
        probe.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
        probe.store.viewOffset = CGPoint(x: -5000, y: -5000)
        probe.clampView()
        print("empty board can't scroll:", probe.store.viewOffset == .zero)
        probe.store.viewScale = 0.2
        probe.clampView()
        print("empty board zooms out to 50%, centered:", probe.store.viewScale == 0.5,
              probe.store.viewOffset == CGPoint(x: 250, y: 150))
        probe.store.viewScale = 1
        probe.zoom(by: 1.5, at: CGPoint(x: 500, y: 300))
        print("zoom in works:", probe.store.viewScale == 1.5)
        probe.store.viewScale = 1
        probe.store.viewOffset = .zero
        // Drawing reaching the right edge (x up to 980) unlocks scrolling right by about half a screen.
        probe.store.items = [Item(kind: .stroke(points: [CGPoint(x: 500, y: 300), CGPoint(x: 980, y: 300)]),
                                  color: pal[0], width: 4)]
        probe.store.viewOffset = CGPoint(x: -5000, y: -5000)
        probe.clampView()
        let o = probe.store.viewOffset
        print("near-edge drawing unlocks right scroll:", o.x < -450 && o.x > -550, "barely any vertical:", abs(o.y) < 10, o)
        // A drawing in the middle of the screen also allows some scrolling now (half-screen padding).

        // Toolbar render + width
        let host = NSHostingView(rootView: ToolbarView(store: store).background(Color(nsColor: BoardStyle.background)))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        print("toolbar size:", host.fittingSize)
        if let tr = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: tr)
            let tp = (output as NSString).deletingPathExtension + "-toolbar.png"
            try? tr.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: tp))
            print("wrote \(tp)")
        }

        // Picker panels, rendered on the popover's dark background
        let tb = ToolbarView(store: store)
        for (name, view) in [("shapes", AnyView(tb.shapesPicker)), ("widths", AnyView(tb.widthsPicker))] {
            let h = NSHostingView(rootView: view.background(Color(white: 0.17)).environment(\.colorScheme, .dark))
            h.frame = CGRect(origin: .zero, size: h.fittingSize)
            if let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
                h.cacheDisplay(in: h.bounds, to: r)
                let path = (output as NSString).deletingPathExtension + "-\(name).png"
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                print("wrote \(path) \(h.fittingSize)")
            }
        }

        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { exit(1) }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        let png = rep.representation(using: .png, properties: [:])!
        try? png.write(to: URL(fileURLWithPath: output))
        print("wrote \(output)")

        // Same board zoomed to 300%: the surface must stay smooth (no magnified pixels).
        store.viewScale = 3
        store.viewOffset = CGPoint(x: -1200, y: -300)
        if let z = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
            canvas.cacheDisplay(in: canvas.bounds, to: z)
            let zp = (output as NSString).deletingPathExtension + "-zoom3.png"
            try? z.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: zp))
            print("wrote \(zp)")
        }
    }
}
#endif
