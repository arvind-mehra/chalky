// Development-only checks; not compiled into release builds.
#if DEBUG || CHALKY_TESTS
import AppKit
import AVFoundation
import ImageIO
import SwiftUI

/// Rewind checks for `--selftest`: timeline math, persistence round-trip, playback frames, exports.
@MainActor
enum SelfTestRewind {
    static func run(dir: String) {
        let pal = BoardStore.palette
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let histURL = URL(fileURLWithPath: dir).appendingPathComponent("rewind-history.jsonl")
        try? FileManager.default.removeItem(at: histURL)
        let h = BoardHistory(url: histURL)

        // Scripted session
        var wavePts: [CGPoint] = []
        for i in 0...90 { wavePts.append(CGPoint(x: 80 + CGFloat(i) * 6, y: 160 + sin(CGFloat(i) / 9) * 60)) }
        var wave = Item(kind: .stroke(points: wavePts), color: pal[1], width: 8)
        var rect = Item(kind: .shape(kind: .rectangle, start: CGPoint(x: 120, y: 300), end: CGPoint(x: 420, y: 470), filled: false),
                        color: pal[3], width: 5)
        let text = Item(kind: .text(string: "Rewind!", origin: CGPoint(x: 470, y: 330), fontSize: 64), color: pal[0], width: 1)
        h.record(items: [wave], kind: .draw, duration: 2, at: t0.addingTimeInterval(2))
        h.record(items: [wave, rect], kind: .draw, duration: 0.8, at: t0.addingTimeInterval(5))
        h.record(items: [wave, rect, text], kind: .draw, duration: 3, at: t0.addingTimeInterval(9))
        wave.erasures.append(EraseStroke(points: (0...20).map { CGPoint(x: 300 + CGFloat($0) * 4, y: 60 + CGFloat($0) * 10) }, width: 50))
        h.record(items: [wave, rect, text], kind: .erase, duration: 1, at: t0.addingTimeInterval(12))
        rect.apply(CGAffineTransform(translationX: 0, y: 60), scale: 1)
        h.record(items: [wave, rect, text], kind: .other, duration: 0, at: t0.addingTimeInterval(100))
        h.record(items: [wave, rect, text], kind: .other, duration: 0, at: t0.addingTimeInterval(101)) // no change → skipped

        print("frames recorded (5 expected, unchanged one skipped):", h.frames.count == 5, h.frames.count)
        let reloaded = BoardHistory(url: histURL)
        print("history file round-trip:", reloaded.frames.count == 5,
              "changed-only storage:", reloaded.frames.map(\.changed.count) == [1, 1, 1, 1, 1])

        let tl = Timeline(frames: reloaded.frames)
        // 2 + (0.5+0.8) + (0.5+3) + (0.5+1) + (0.5+0.25): the 88s idle gap is squeezed to 0.5s
        print("timeline total 9.05s:", abs(tl.total - 9.05) < 0.001, tl.total)
        let mid = tl.items(at: 1.0)
        if mid.count == 1, case .stroke(let pts) = mid[0].kind {
            print("stroke half-drawn at 1s:", pts.count > 30 && pts.count < 60, pts.count, "of", wavePts.count)
        } else { print("stroke half-drawn at 1s: false") }
        print("text typing at 5.5s:", tl.items(at: 5.5).contains { if case .text(let s, _, _) = $0.kind { return s.count > 0 && s.count < 7 }; return false })
        print("final state matches board:", tl.items(at: tl.total).count == 3)
        print("restore mid-action uses last finished state:", tl.settledItems(at: 1.0).isEmpty, tl.settledItems(at: 3.5).count == 2)

        // Contact sheet of playback moments
        let plan = ExportPlan(timeline: tl, speed: 1, format: .video)
        print("export framing:", plan.pixelSize, "frames:", plan.frameCount)
        let moments: [Double] = [0.6, 1.4, 2.9, 4.4, 5.6, 7.6, 8.1, tl.total]
        let thumb = CGSize(width: plan.pixelSize.width / 2, height: plan.pixelSize.height / 2)
        let cols = 4, rows = 2
        if let sheet = CGContext(data: nil, width: Int(thumb.width) * cols, height: Int(thumb.height) * rows, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) {
            for (n, m) in moments.enumerated() {
                if let img = BoardRenderer.image(tl.items(at: m), world: plan.world, size: plan.pixelSize, style: ExportStyle()) {
                    let col = n % cols, row = rows - 1 - n / cols
                    sheet.draw(img, in: CGRect(x: CGFloat(col) * thumb.width, y: CGFloat(row) * thumb.height,
                                               width: thumb.width, height: thumb.height))
                }
            }
            if let img = sheet.makeImage(), let dest = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: dir).appendingPathComponent("rewind-sheet.png") as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, img, nil)
                CGImageDestinationFinalize(dest)
                print("wrote rewind-sheet.png")
            }
        }

        // Rewind bar render
        do {
            let st = BoardStore(persists: false)
            st.items = [wave, rect, text]
            st.record(.other)
            let cv = CanvasView(store: st)
            cv.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
            cv.openRewind()
            st.rewind?.playing = false
            st.rewind?.seek(to: 0.4)
            let host = NSHostingView(rootView: ToolbarView(store: st).background(Color(nsColor: BoardStyle.background)))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            print("rewind bar size:", host.fittingSize, "canvas shows rewind:", cv.isRewinding)
            if let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("rewind-bar.png"))
            }
            st.rewind?.close()
            print("closing rewind restores live board:", !cv.isRewinding && st.rewind == nil)
        }

        // Settings window render
        do {
            let host = NSHostingView(rootView: SettingsView().background(Color(white: 0.16)).environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            if let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("settings.png"))
                print("settings size:", host.fittingSize)
            }
        }

        // Copy Transparent Image (canvas path), without touching the real clipboard
        do {
            let st = BoardStore(persists: false)
            st.items = [rect]
            let cv = CanvasView(store: st)
            cv.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
            if let data = cv.imageData(transparent: true), let rep = NSBitmapImageRep(data: data),
               let opaqueData = cv.imageData(transparent: false), let opaqueRep = NSBitmapImageRep(data: opaqueData) {
                let corner = rep.colorAt(x: 3, y: 3)?.alphaComponent ?? -1
                let edge = rep.colorAt(x: Int(120 * CGFloat(rep.pixelsWide) / 600), y: Int(420 * CGFloat(rep.pixelsHigh) / 600))?.alphaComponent ?? -1
                let opaqueCorner = opaqueRep.colorAt(x: 3, y: 3)?.alphaComponent ?? -1
                print("copy transparent: corner clear:", corner == 0, "| drawing kept:", edge > 0.9, "| normal copy still opaque:", opaqueCorner == 1)
            }
        }

        // Real exports (opaque + transparent), decoded back to verify
        var done = false
        Task { @MainActor in
            let d = URL(fileURLWithPath: dir)
            func fileKB(_ u: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0) / 1024 }
            /// RGBA of pixel (x, y) from the top-left, after drawing `img` into a known RGBA layout.
            func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
                let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
                let p = ctx.data!.bindMemory(to: UInt8.self, capacity: img.width * img.height * 4)
                let o = (y * img.width + x) * 4   // bitmap memory rows run top-down
                return Array(UnsafeBufferPointer(start: p + o, count: 4))
            }
            do {
                // --- Opaque (for X) ---
                let gifURL = d.appendingPathComponent("rewind.gif"), mp4URL = d.appendingPathComponent("rewind.mp4")
                try? FileManager.default.removeItem(at: gifURL); try? FileManager.default.removeItem(at: mp4URL)
                try await RewindExporter.writeGIF(ExportPlan(timeline: tl, speed: 1, format: .gif), style: ExportStyle(), to: gifURL) { _ in }
                let n = CGImageSourceCreateWithURL(gifURL as CFURL, nil).map { CGImageSourceGetCount($0) } ?? 0
                print("GIF:", n, "frames,", fileKB(gifURL), "KB")
                try await RewindExporter.writeVideo(plan, style: ExportStyle(), to: mp4URL) { _ in }
                let asset = AVURLAsset(url: mp4URL)
                let dur = try await asset.load(.duration).seconds
                print("MP4:", String(format: "%.2fs", dur), fileKB(mp4URL), "KB")

                // --- Transparent PNG of the final moment ---
                let clear = ExportStyle(watermark: false, transparent: true)
                let pngURL = d.appendingPathComponent("rewind-transparent.png")
                try RewindExporter.writePNG(timeline: tl, at: tl.total, style: clear, to: pngURL)
                if let src = CGImageSourceCreateWithURL(pngURL as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                    let corner = pixel(img, 2, 2)
                    // a point on the rectangle's left edge in its final position (world x=120, y≈385)
                    let pp = ExportPlan(timeline: tl, speed: 1, format: .png)
                    let s = pp.pixelSize.width / pp.world.width
                    let edge = pixel(img, Int((120 - pp.world.minX) * s), Int((420 - pp.world.minY) * s))
                    print("PNG transparent corner (alpha 0):", corner[3] == 0, "| drawing opaque:", edge[3] == 255, edge, "| size:", img.width, "x", img.height)
                    // scan a vertical line across the rect's left edge to find the drawn pixels
                    let cx = Int((120 - pp.world.minX) * s)
                    print("  PNG column alphas around left edge:", (cx-6...cx+6).map { pixel(img, $0, Int((420 - pp.world.minY) * s))[3] })
                }

                // --- Transparent GIF: alpha + frames don't pile up ---
                let tgifURL = d.appendingPathComponent("rewind-transparent.gif")
                let gplan = ExportPlan(timeline: tl, speed: 1, format: .gif)
                try await RewindExporter.writeGIF(gplan, style: clear, to: tgifURL) { _ in }
                var raw = try Data(contentsOf: tgifURL)
                let frames = CGImageSourceCreateWithURL(tgifURL as CFURL, nil).map { CGImageSourceGetCount($0) } ?? 0
                let disposalOK = GIFPatch.disposeFramesToBackground(&raw) == frames  // all frames carry the setting
                if let src = CGImageSourceCreateWithURL(tgifURL as CFURL, nil),
                   let last = CGImageSourceCreateImageAtIndex(src, frames - 1, nil) {
                    let s = gplan.pixelSize.width / gplan.world.width
                    // the rectangle's ORIGINAL top edge (world y=300) — it was moved down by 60,
                    // so this spot must be empty in the last frame, not left over from earlier frames
                    let oldEdge = pixel(last, Int((270 - gplan.world.minX) * s), Int((300 - gplan.world.minY) * s))
                    let newEdge = pixel(last, Int((270 - gplan.world.minX) * s), Int((360 - gplan.world.minY) * s))
                    let ny = Int((360 - gplan.world.minY) * s), nx = Int((270 - gplan.world.minX) * s)
                    print("  GIF row alphas around new top edge:", (ny-4...ny+4).map { pixel(last, nx, $0)[3] })
                    print("GIF transparent corner:", pixel(last, 2, 2)[3] == 0, "| moved drawing leaves no trail:", oldEdge[3] == 0,
                          "| new position drawn:", newEdge[3] == 255, newEdge, "| disposal on all \(frames) frames:", disposalOK, "|", fileKB(tgifURL), "KB")
                }

                // --- Transparent video (MOV, HEVC with alpha) ---
                let movURL = d.appendingPathComponent("rewind-transparent.mov")
                try? FileManager.default.removeItem(at: movURL)
                try await RewindExporter.writeVideo(plan, style: clear, to: movURL) { _ in }
                let mov = AVURLAsset(url: movURL)
                let track = try await mov.loadTracks(withMediaType: .video).first!
                let reader = try AVAssetReader(asset: mov)
                let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                reader.add(out)
                reader.startReading()
                var lastBuf: CMSampleBuffer?
                while let sb = out.copyNextSampleBuffer() { lastBuf = sb }
                if let sb = lastBuf, let pb = CMSampleBufferGetImageBuffer(sb) {
                    CVPixelBufferLockBaseAddress(pb, .readOnly)
                    let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
                    let bpr = CVPixelBufferGetBytesPerRow(pb)
                    let cornerA = base[2 * bpr + 2 * 4 + 3]
                    let s = plan.pixelSize.width / plan.world.width
                    let ex = Int((120 - plan.world.minX) * s), ey = Int((420 - plan.world.minY) * s)
                    let edgeA = base[ey * bpr + ex * 4 + 3]
                    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                    print("MOV transparent corner (alpha 0):", cornerA == 0, "| drawing visible:", edgeA > 200,
                          "|", String(format: "%.2fs", try await mov.load(.duration).seconds), fileKB(movURL), "KB")
                }
            } catch {
                print("export FAILED:", error)
            }
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
#endif
