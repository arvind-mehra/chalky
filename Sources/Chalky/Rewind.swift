import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Drives Rewind mode: playback over the recorded timeline, scrubbing, restoring and exporting.
@MainActor
final class RewindController: ObservableObject {
    static let speeds: [Double] = [1, 2, 4, 8, 16, 32, 64]

    private weak var store: BoardStore?
    private weak var canvas: CanvasView?
    private(set) var timeline: Timeline

    @Published var position: Double = 0 { didSet { show() } }
    @Published var playing = false { didSet { playing ? startTimer() : stopTimer() } }
    @Published var speed: Double
    @Published var watermark = true
    /// Export without the board (drawings on a transparent background).
    @Published var transparent = false
    @Published var exportProgress: Double?   // non-nil while exporting

    var total: Double { timeline.total }

    private var timer: Timer?
    private var lastTick = Date()

    init(store: BoardStore, canvas: CanvasView) {
        self.store = store
        self.canvas = canvas
        timeline = Timeline(frames: store.history.frames)
        // Pick a speed so the whole session plays in about 15 seconds.
        let t = timeline.total
        speed = RewindController.speeds.first { t / $0 <= 15 } ?? RewindController.speeds.last!
        show()
        playing = true
    }

    // MARK: Playback

    private func show() {
        let m = timeline.moment(at: position)
        canvas?.rewindLive = m.live
        canvas?.rewindItems = m.items
    }

    func togglePlay() {
        if !playing && position >= total { position = 0 }
        playing.toggle()
    }

    func seek(to p: Double) {
        position = min(max(0, p), total)
    }

    /// Scrubbing by hand: pauses playback and clicks (haptic detent) at each recorded step.
    func scrub(to p: Double) {
        playing = false
        let before = timeline.stepIndex(at: position)
        seek(to: p)
        if timeline.stepIndex(at: position) != before { Haptics.tap(.alignment, minInterval: 0.015) }
    }

    private func startTimer() {
        lastTick = Date()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        let next = position + dt * speed
        if next >= total {
            position = total
            playing = false
        } else {
            position = next
        }
    }

    /// Makes the board look like the current moment (undoable), then leaves Rewind.
    func restore() {
        guard let store else { return }
        store.checkpoint()
        store.items = timeline.settledItems(at: position)
        store.record(.other)
        store.flash("Board restored, ⌘Z to undo")
        close()
    }

    func clearHistory() {
        guard let store else { return }
        store.history.clear()
        store.record(.other)   // start fresh from the board as it is now
        store.flash("Rewind history cleared")
        close()
    }

    func close() {
        playing = false
        canvas?.rewindLive = []
        canvas?.rewindItems = nil
        store?.rewind = nil
    }

    // MARK: Export

    enum Format {
        case png    // the moment currently shown
        case gif
        case video  // MP4 (H.264); MOV (HEVC with alpha) when transparent, since MP4 can't hold transparency

        func fileType(transparent: Bool) -> UTType {
            switch self {
            case .png: return .png
            case .gif: return .gif
            case .video: return transparent ? .quickTimeMovie : .mpeg4Movie
            }
        }
    }

    func export(_ format: Format) {
        guard exportProgress == nil, let window = canvas?.window else { return }
        playing = false
        let type = format.fileType(transparent: transparent)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = (format == .png ? "Chalky board" : "Chalky rewind")
            + (transparent ? " (transparent)" : "") + "." + (type.preferredFilenameExtension ?? "")
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { @MainActor in await self.runExport(format, to: url) }
            }
        }
    }

    private func runExport(_ format: Format, to url: URL) async {
        exportProgress = 0
        defer { exportProgress = nil }
        let style = ExportStyle(watermark: watermark, transparent: transparent)
        do {
            try? FileManager.default.removeItem(at: url)
            switch format {
            case .png:
                try RewindExporter.writePNG(timeline: timeline, at: position, style: style, to: url)
            case .gif:
                try await RewindExporter.writeGIF(ExportPlan(timeline: timeline, speed: speed, format: .gif),
                                                  style: style, to: url) { self.exportProgress = $0 }
            case .video:
                try await RewindExporter.writeVideo(ExportPlan(timeline: timeline, speed: speed, format: .video),
                                                    style: style, to: url) { self.exportProgress = $0 }
            }
            store?.flash("Saved \(url.lastPathComponent)")
        } catch {
            store?.flash("Export failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Export plan & rendering

struct ExportStyle {
    var watermark = true
    var transparent = false
}

/// Framing, size and timing for an export.
@MainActor
struct ExportPlan {
    let timeline: Timeline
    let world: CGRect          // board area shown, already at the output aspect ratio
    let pixelSize: CGSize
    let fps: Double
    let speed: Double
    let frameCount: Int
    static let holdSeconds = 2.0

    init(timeline: Timeline, speed: Double, format: RewindController.Format) {
        self.timeline = timeline
        // Frame everything that was ever drawn, padded, at an aspect that suits social feeds.
        var r = timeline.contentBounds.isNull ? CGRect(x: 0, y: 0, width: 800, height: 450) : timeline.contentBounds
        r = r.insetBy(dx: -max(40, r.width * 0.06), dy: -max(40, r.height * 0.06))
        let aspect = r.width / max(r.height, 1)
        let target: CGFloat = aspect > 1.25 ? 16.0 / 9.0 : (aspect < 0.85 ? 4.0 / 5.0 : 1)
        if aspect > target {
            let h = r.width / target
            r = CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h)
        } else {
            let w = r.height * target
            r = CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height)
        }
        world = r
        let longest: CGFloat
        switch format {
        case .png: longest = 2048
        case .gif: longest = 720
        case .video: longest = 1280
        }
        let scale = longest / max(r.width, r.height)
        // Even dimensions (required by H.264 / HEVC).
        pixelSize = CGSize(width: (r.width * scale / 2).rounded() * 2, height: (r.height * scale / 2).rounded() * 2)
        fps = format == .gif ? 15 : 30
        // Keep exports shareable: at most ~45s (video) / 25s (GIF) of playback.
        let maxSeconds = format == .gif ? 25.0 : 45.0
        self.speed = max(speed, timeline.total / maxSeconds)
        frameCount = Int(((timeline.total / self.speed) * fps).rounded(.up)) + 1
    }

    func position(ofFrame k: Int) -> Double { min(timeline.total, Double(k) / fps * speed) }
}

@MainActor
enum BoardRenderer {
    /// Draws the board (surface + items) for `world` into a bitmap context of `size` pixels.
    /// With `transparent`, only the drawings are drawn (no green surface).
    static func draw(_ items: [Item], world: CGRect, size: CGSize, style: ExportStyle, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size.height)   // y-down, like the board view
        ctx.scaleBy(x: 1, y: -1)
        if style.transparent {
            ctx.clear(CGRect(origin: .zero, size: size))
        } else {
            ctx.setFillColor(BoardStyle.background.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            if ChalkTexture.enabled, let tex = ChalkTexture.roughness {
                ctx.interpolationQuality = .none
                ctx.draw(tex, in: CGRect(x: 0, y: 0, width: ChalkTexture.pixels, height: ChalkTexture.pixels), byTiling: true)
            }
        }
        ctx.interpolationQuality = .high
        ctx.saveGState()
        let s = size.width / world.width
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -world.minX, y: -world.minY)
        for item in items where item.bounds.intersects(world) { item.draw(in: ctx) }
        ctx.restoreGState()
        if style.watermark {
            let fontSize = max(11, size.height * 0.028)
            let text = NSAttributedString(string: "Chalky", attributes: [
                .font: BoardStyle.font(fontSize),
                .foregroundColor: NSColor.white.withAlphaComponent(style.transparent ? 0.6 : 0.35),
            ])
            let ts = text.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            text.draw(at: CGPoint(x: size.width - ts.width - fontSize, y: size.height - ts.height - fontSize * 0.7))
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.restoreGState()
    }

    static func context(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                  bytesPerRow: Int(size.width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func image(_ items: [Item], world: CGRect, size: CGSize, style: ExportStyle) -> CGImage? {
        guard let ctx = context(size) else { return nil }
        draw(items, world: world, size: size, style: style, in: ctx)
        return ctx.makeImage()
    }

    /// GIF has no partial transparency: each pixel is fully on or off. Snap soft edges at 50%
    /// and un-premultiply the kept pixels, so edges stay their true color instead of a dark halo.
    static func gifImage(_ items: [Item], world: CGRect, size: CGSize, style: ExportStyle) -> CGImage? {
        guard let ctx = context(size) else { return nil }
        draw(items, world: world, size: size, style: style, in: ctx)
        guard style.transparent, let data = ctx.data else { return ctx.makeImage() }
        let p = data.bindMemory(to: UInt8.self, capacity: Int(size.width * size.height) * 4)
        for i in 0..<Int(size.width * size.height) {
            let a = Int(p[i * 4 + 3])
            if a < 128 {
                p[i * 4] = 0; p[i * 4 + 1] = 0; p[i * 4 + 2] = 0; p[i * 4 + 3] = 0
            } else if a < 255 {
                for c in 0..<3 { p[i * 4 + c] = UInt8(min(255, Int(p[i * 4 + c]) * 255 / a)) }
                p[i * 4 + 3] = 255
            }
        }
        return ctx.makeImage()
    }
}

@MainActor
enum RewindExporter {
    struct ExportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// A still image of the moment shown (high resolution, framed like the animated exports).
    static func writePNG(timeline: Timeline, at position: Double, style: ExportStyle, to url: URL) throws {
        let plan = ExportPlan(timeline: timeline, speed: 1, format: .png)
        guard let img = BoardRenderer.image(timeline.items(at: position), world: plan.world, size: plan.pixelSize, style: style),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ExportError(message: "Couldn't create image")
        }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError(message: "Couldn't write image") }
    }

    static func writeGIF(_ plan: ExportPlan, style: ExportStyle, to url: URL,
                         progress: (Double) -> Void) async throws {
        let count = plan.frameCount
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw ExportError(message: "Couldn't create GIF file")
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for k in 0..<count {
            let items = plan.timeline.items(at: plan.position(ofFrame: k))
            guard let img = BoardRenderer.gifImage(items, world: plan.world, size: plan.pixelSize, style: style) else { continue }
            let delay = k == count - 1 ? ExportPlan.holdSeconds : 1 / plan.fps
            CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
            ]] as CFDictionary)
            if k % 5 == 0 { progress(Double(k) / Double(count)); await Task.yield() }
        }
        guard CGImageDestinationFinalize(dest) else { throw ExportError(message: "Couldn't write GIF") }
        if style.transparent {
            // Each frame is a complete picture: clear the previous frame before drawing the next,
            // or erased / moved drawings would keep showing through the transparent areas.
            var data = try Data(contentsOf: url)
            GIFPatch.disposeFramesToBackground(&data)
            try data.write(to: url)
        }
    }

    static func writeVideo(_ plan: ExportPlan, style: ExportStyle, to url: URL,
                           progress: (Double) -> Void) async throws {
        let w = Int(plan.pixelSize.width), h = Int(plan.pixelSize.height)
        // MP4/H.264 has no alpha channel; transparent video is QuickTime HEVC-with-alpha.
        let writer = try AVAssetWriter(outputURL: url, fileType: style.transparent ? .mov : .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: style.transparent ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        guard writer.canAdd(input) else { throw ExportError(message: "Couldn't set up video") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ExportError(message: "Couldn't start video") }
        writer.startSession(atSourceTime: .zero)

        let holdFrames = Int(ExportPlan.holdSeconds * plan.fps)
        let total = plan.frameCount + holdFrames
        for k in 0..<total {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw ExportError(message: "No pixel buffer pool") }
            var buf: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf)
            guard let pb = buf else { throw ExportError(message: "Couldn't allocate frame") }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let items = plan.timeline.items(at: plan.position(ofFrame: min(k, plan.frameCount - 1)))
                BoardRenderer.draw(items, world: plan.world, size: plan.pixelSize, style: style, in: ctx)
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: CMTimeScale(plan.fps)))
            if k % 10 == 0 { progress(Double(k) / Double(total)); await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? ExportError(message: "Video didn't finish") }
    }
}

/// Minimal GIF block walker used to set every frame's disposal method.
enum GIFPatch {
    /// Sets each frame's disposal to "restore to background" (2), so transparent areas
    /// show nothing from earlier frames. Returns how many frames were patched.
    @discardableResult
    static func disposeFramesToBackground(_ data: inout Data) -> Int {
        var b = [UInt8](data)
        guard b.count > 13, b[0] == 0x47 else { return 0 } // "G"
        var i = 13
        if b[10] & 0x80 != 0 { i += 3 * (1 << ((Int(b[10]) & 7) + 1)) }
        var patched = 0
        func skipSubBlocks() {
            while i < b.count {
                let n = Int(b[i]); i += 1
                if n == 0 { return }
                i += n
            }
        }
        loop: while i < b.count {
            switch b[i] {
            case 0x21: // extension
                guard i + 3 < b.count else { break loop }
                if b[i + 1] == 0xF9 && b[i + 2] == 4 {
                    b[i + 3] = (b[i + 3] & ~0x1C) | (2 << 2)
                    patched += 1
                }
                i += 2
                skipSubBlocks()
            case 0x2C: // image descriptor
                guard i + 9 < b.count else { break loop }
                let packed = b[i + 9]
                i += 10
                if packed & 0x80 != 0 { i += 3 * (1 << ((Int(packed) & 7) + 1)) }
                i += 1 // LZW minimum code size
                skipSubBlocks()
            default: // 0x3B trailer, or anything unexpected
                break loop
            }
        }
        data = Data(b)
        return patched
    }
}
