import AppKit

/// Board surface like fine sandpaper, baked into the flat green: densely packed grit, each grain a
/// small raised bump lit from the top-left (bright face, shadowed face), plus slight per-grain tint.
/// It's drawn at a fixed one screen pixel per texel and never zooms or pans.
@MainActor
enum ChalkTexture {
    /// Tile size in device pixels.
    static let pixels = 512

    /// Settings switch: when off, the board is plain green (on screen, in copies and exports).
    static let defaultsKey = "boardTexture"
    static var enabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
    private static var cache: CGImage?

    static var roughness: CGImage? {
        if cache == nil { cache = make() }
        return cache
    }

    private struct RNG {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func signed() -> Float { Float(next() >> 40) / Float(1 << 24) * 2 - 1 }
        mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    }

    private static func make() -> CGImage? {
        let n = pixels
        let area = Float(n * n)
        var rng = RNG(state: 0x7361_6E64_7061_7072)  // "sandpapr"
        var height = [Float](repeating: 0, count: n * n)  // grit relief
        var tint = [Float](repeating: 0, count: n * n)    // per-grain brightness (some grains lighter/darker)

        // 1. Grit: densely packed, slightly elongated bumps of varied size, at any sub-pixel position.
        for _ in 0..<Int(area * 0.5) {
            let cx = rng.unit() * Float(n), cy = rng.unit() * Float(n)
            let r = 0.2 + pow(rng.unit(), 4) * 0.22            // finest grit: nearly all grains under a pixel
            let stretch = 1 + rng.unit() * 0.3                  // irregular, not perfectly round
            let angle = rng.unit() * .pi
            let ca = cos(angle), sa = sin(angle)
            let h = 0.6 + rng.unit() * 0.6
            let shade = rng.signed() * 2.2
            let inv = 1 / (2 * r * r)
            let reach = Int((r * stretch * 2.4).rounded(.up))
            for dy in -reach...reach {
                for dx in -reach...reach {
                    let px = Int(cx) + dx, py = Int(cy) + dy
                    let ox = Float(px) + 0.5 - cx, oy = Float(py) + 0.5 - cy
                    let u = (ox * ca + oy * sa) / stretch, v = -ox * sa + oy * ca
                    var w = exp(-(u * u + v * v) * inv)
                    if w < 0.03 { continue }
                    w = min(1, w * 1.35)                            // harder-edged, flat-topped grit
                    let i = ((py % n + n) % n) * n + ((px % n + n) % n)
                    height[i] = max(height[i], h * w)           // grains sit side by side, not summed into mush
                    tint[i] += shade * w
                }
            }
        }

        // Mineral glints: a few grit tops catch the light hard, like real sandpaper.
        for _ in 0..<Int(area * 0.0025) {
            let i = Int(rng.unit() * area) % (n * n)
            tint[i] += 5 + rng.unit() * 5
        }

        // 2. Light from the top-left: a face rising toward the light is bright, the far side is in shadow.
        var d = [Float](repeating: 0, count: n * n)
        // Compare each pixel with its immediate neighbour, so single-pixel grit keeps its edge.
        let relief: Float = 12
        for y in 0..<n {
            let yd = (y + 1) % n
            for x in 0..<n {
                let xr = (x + 1) % n
                let slope = height[yd * n + xr] - height[y * n + x]
                d[y * n + x] = slope * relief + tint[y * n + x]
            }
        }

        // 3. Keep the board's overall color exactly: remove any average shift.
        let mean = d.reduce(0, +) / area
        for i in d.indices { d[i] -= mean }

        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        let base = baseRGB
        let p = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        for i in 0..<(n * n) {
            for c in 0..<3 {
                p[i * 4 + c] = UInt8(max(0, min(255, (base[c] + d[i]).rounded())))
            }
            p[i * 4 + 3] = 255
        }
        return ctx.makeImage()
    }

    /// The board green in sRGB 0–255.
    static var baseRGB: [Float] {
        let c = BoardStyle.background.usingColorSpace(.sRGB) ?? BoardStyle.background
        return [Float(c.redComponent * 255), Float(c.greenComponent * 255), Float(c.blueComponent * 255)]
    }

    /// Average sRGB color of the texture tile (for verification).
    static var averageRGB: [Float] {
        guard let img = roughness, let d = img.dataProvider?.data, let ptr = CFDataGetBytePtr(d) else { return [] }
        var s: [Double] = [0, 0, 0]
        let n = img.width * img.height
        for i in 0..<n { for c in 0..<3 { s[c] += Double(ptr[i * 4 + c]) } }
        return s.map { Float($0 / Double(n)) }
    }
}

/// Grain masks for the Chalk brush: soft-edged holes knocked out of chalk strokes.
/// Tiled in board coordinates (so strokes skip at the same "tooth" of the board).
@MainActor
enum ChalkBrush {
    /// Tile size in board points; 2 texels per point keeps holes fine on Retina.
    static let tileSize: CGFloat = 128
    static let core: CGImage? = mask(seed: 0x63_6F72_65, holes: 0.12)  // sparse skips across the stroke
    static let edge: CGImage? = mask(seed: 0x65_6467_65, holes: 0.38)  // ragged edges

    /// Alpha mask: opaque where chalk is knocked out. `holes` ≈ fraction of area removed.
    private static func mask(seed: UInt64, holes: Float) -> CGImage? {
        let n = Int(tileSize * 2)
        var state = seed
        func rnd() -> Float {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
        }
        // Smooth noise ~2–3 texels across, plus per-texel noise for a crumbly edge.
        let cells = n / 3
        let grid = (0..<(cells * cells)).map { _ in rnd() }
        var v = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            let fy = Float(y) / 3, y0 = Int(fy) % cells, y1 = (y0 + 1) % cells
            var ty = fy - Float(Int(fy)); ty = ty * ty * (3 - 2 * ty)
            for x in 0..<n {
                let fx = Float(x) / 3, x0 = Int(fx) % cells, x1 = (x0 + 1) % cells
                var tx = fx - Float(Int(fx)); tx = tx * tx * (3 - 2 * tx)
                let a = grid[y0 * cells + x0], b = grid[y0 * cells + x1]
                let c = grid[y1 * cells + x0], d = grid[y1 * cells + x1]
                let top = a + (b - a) * tx, bottom = c + (d - c) * tx
                v[y * n + x] = (top + (bottom - top) * ty) * 0.65 + rnd() * 0.35
            }
        }
        // Threshold so about `holes` of the area is knocked out, with a soft edge.
        let sorted = v.sorted()
        let t = sorted[min(sorted.count - 1, Int(Float(sorted.count) * (1 - holes)))]
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        let p = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        for i in 0..<(n * n) {
            let a = UInt8(max(0, min(1, (v[i] - t) / 0.06 + 0.5)) * 255)
            p[i * 4] = a; p[i * 4 + 1] = a; p[i * 4 + 2] = a; p[i * 4 + 3] = a
        }
        return ctx.makeImage()
    }
}
