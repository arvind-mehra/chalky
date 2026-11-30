// Development-only checks; not compiled into release builds.
#if DEBUG || CHALKY_TESTS
import AppKit

/// Haptics checks for `--selftest`: drives real mouse events through the board and counts taps.
@MainActor
enum SelfTestHaptics {
    static func run() {
        var now = Date(timeIntervalSinceReferenceDate: 900_000_000)
        Haptics.clock = { now }
        let saved = UserDefaults.standard.object(forKey: Haptics.defaultsKey)
        UserDefaults.standard.set(true, forKey: Haptics.defaultsKey)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: Haptics.defaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: Haptics.defaultsKey) }
            Haptics.clock = { Date() }
        }

        let store = BoardStore(persists: false)
        let canvas = CanvasView(store: store)
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 600)

        func ev(_ type: NSEvent.EventType, _ p: CGPoint, shift: Bool = false) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: shift ? [.shift] : [], timestamp: 0,
                               windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        /// Drags along `points`, one event per ~16ms (60Hz), like a real trackpad.
        func drag(_ points: [CGPoint], shift: Bool = false) {
            canvas.mouseDown(with: ev(.leftMouseDown, points[0], shift: shift))
            for p in points.dropFirst() {
                now += 0.016
                canvas.mouseDragged(with: ev(.leftMouseDragged, p, shift: shift))
            }
            canvas.mouseUp(with: ev(.leftMouseUp, points[points.count - 1], shift: shift))
            now += 1
        }
        let generic = Int(NSHapticFeedbackManager.FeedbackPattern.generic.rawValue)
        let level = Int(NSHapticFeedbackManager.FeedbackPattern.levelChange.rawValue)
        let align = Int(NSHapticFeedbackManager.FeedbackPattern.alignment.rawValue)

        // 1. Pen: 600pt stroke in 100 events (6pt/event) → grain every 10–18pt ≈ 33–60 taps.
        store.tool = .pen
        Haptics.resetForTesting()
        drag((0...100).map { CGPoint(x: 100 + CGFloat($0) * 6, y: 300) })
        let penTaps = Haptics.requested[generic] ?? 0
        print("pen grain taps for 600pt (33–60 expected):", (33...60).contains(penTaps), penTaps,
              "| stroke drawn:", store.items.count == 1)

        // 2. Slow pen stroke: same 600pt over 300 events — grain follows distance, not event count.
        Haptics.resetForTesting()
        drag((0...300).map { CGPoint(x: 100 + CGFloat($0) * 2, y: 360) })
        let slowTaps = Haptics.requested[generic] ?? 0
        print("grain tracks distance, not speed (similar count):", abs(slowTaps - penTaps) <= 15, slowTaps)

        // 3. Eraser across both strokes → one contact bump per drawing, plus denser rub grain.
        store.tool = .eraser
        Haptics.resetForTesting()
        drag((0...40).map { CGPoint(x: 400, y: 260 + CGFloat($0) * 3) })
        print("eraser contact bumps (2 drawings):", Haptics.requested[level] == 2, Haptics.requested[level] ?? 0,
              "| rub taps:", Haptics.requested[generic] ?? 0, "| erased:", store.items.allSatisfy { !$0.erasures.isEmpty })

        // 4. ⇧ line swept through 180°: one click per newly snapped 45° angle (0°,45°,90°,135°,180° → 5).
        store.tool = .shape(.line)
        Haptics.resetForTesting()
        let c = CGPoint(x: 450, y: 300)
        drag([c] + (0...90).map { i -> CGPoint in
            let a = CGFloat(i) / 90 * .pi
            return CGPoint(x: c.x + cos(a) * 150, y: c.y + sin(a) * 150)
        }, shift: true)
        print("snap clicks across 180° (5 expected):", Haptics.requested[align] == 5, Haptics.requested[align] ?? 0)

        // 5. Without ⇧: no snap clicks.
        Haptics.resetForTesting()
        drag([c, CGPoint(x: 600, y: 200), CGPoint(x: 500, y: 100)])
        print("no snap clicks without shift:", (Haptics.requested[align] ?? 0) == 0)

        // 6. Rewind scrub detents: one click per recorded step crossed.
        canvas.openRewind()
        if let rw = store.rewind {
            rw.playing = false
            rw.seek(to: 0)
            Haptics.resetForTesting()
            var p = 0.0
            while p < rw.total { p += 0.01; now += 0.02; rw.scrub(to: p) }
            let steps = rw.timeline.segments.count
            print("scrub detents (\(steps - 1) step boundaries):", Haptics.requested[align] == steps - 1, Haptics.requested[align] ?? 0)
            rw.close()
        }

        // Board texture switch: off → plain green on screen; on → grit returns.
        do {
            let savedTex = UserDefaults.standard.object(forKey: ChalkTexture.defaultsKey)
            let tcv = CanvasView(store: BoardStore(persists: false))
            tcv.frame = NSRect(x: 0, y: 0, width: 200, height: 120)
            func distinctColors() -> Int {
                guard let d = tcv.imageData(transparent: false), let rep = NSBitmapImageRep(data: d) else { return -1 }
                var seen = Set<UInt32>()
                for y in stride(from: 0, to: rep.pixelsHigh, by: 3) {
                    for x in stride(from: 0, to: rep.pixelsWide, by: 3) {
                        if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                            seen.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255))
                        }
                    }
                }
                return seen.count
            }
            UserDefaults.standard.set(false, forKey: ChalkTexture.defaultsKey)
            let off = distinctColors()
            UserDefaults.standard.set(true, forKey: ChalkTexture.defaultsKey)
            let on = distinctColors()
            print("texture off → plain green:", off == 1, "| on → grit:", on > 50, "(\(off) vs \(on) shades)")
            if let savedTex { UserDefaults.standard.set(savedTex, forKey: ChalkTexture.defaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: ChalkTexture.defaultsKey) }
        }

        // 7. Turned off in Settings → silent.
        UserDefaults.standard.set(false, forKey: Haptics.defaultsKey)
        store.tool = .pen
        Haptics.resetForTesting()
        drag((0...100).map { CGPoint(x: 100 + CGFloat($0) * 6, y: 450) })
        print("haptics off → no taps:", Haptics.totalRequested == 0)
    }
}
#endif
