import AppKit

// MARK: - Basic value types

struct RGBA: Codable, Equatable {
    var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat

    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32) {
        self.init(r: CGFloat((hex >> 16) & 0xFF) / 255,
                  g: CGFloat((hex >> 8) & 0xFF) / 255,
                  b: CGFloat(hex & 0xFF) / 255)
    }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .white
        self.init(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent)
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var cgColor: CGColor { nsColor.cgColor }

    func isClose(to o: RGBA) -> Bool {
        abs(r - o.r) < 0.01 && abs(g - o.g) < 0.01 && abs(b - o.b) < 0.01
    }
}

enum ShapeKind: String, Codable, CaseIterable, Identifiable {
    case line, arrow, rectangle, ellipse, triangle
    var id: String { rawValue }

    /// Closed shapes can be filled.
    var isClosed: Bool { self == .rectangle || self == .ellipse || self == .triangle }

    var symbol: String {
        switch self {
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .triangle: return "triangle"
        }
    }

    var label: String { rawValue.capitalized }
}

enum Tool: Equatable {
    case select, pen, chalk, eraser, shape(ShapeKind), text
}

/// A pixel-eraser pass, stored on each item it touched (in world coordinates),
/// so the erased area travels with the item when it is moved or resized.
struct EraseStroke: Codable {
    var points: [CGPoint]
    var width: CGFloat

    var bounds: CGRect {
        guard let f = points.first else { return .null }
        var minX = f.x, minY = f.y, maxX = f.x, maxY = f.y
        for p in points {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -width / 2, dy: -width / 2)
    }

    func touches(_ rect: CGRect) -> Bool {
        let r = rect.insetBy(dx: -width / 2, dy: -width / 2)
        if points.contains(where: { r.contains($0) }) { return true }
        // Fast segments may skip over small items; check segment midpoints too.
        for i in points.indices.dropFirst() {
            let a = points[i - 1], b = points[i]
            let steps = Int(hypot(b.x - a.x, b.y - a.y) / max(width / 2, 1))
            if steps > 0 {
                for s in 1...steps {
                    let t = CGFloat(s) / CGFloat(steps + 1)
                    if r.contains(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) { return true }
                }
            }
        }
        return false
    }
}

enum ItemKind: Codable {
    case stroke(points: [CGPoint])
    case shape(kind: ShapeKind, start: CGPoint, end: CGPoint, filled: Bool)
    case text(string: String, origin: CGPoint, fontSize: CGFloat)
}

/// How a freehand stroke is drawn. `nil` on an item means the original smooth pen.
enum Brush: String, Codable {
    case pen    // smooth, solid line
    case chalk  // dry, grainy, ragged-edged chalk
}

struct Item: Codable, Identifiable {
    var id = UUID()
    var kind: ItemKind
    var color: RGBA
    var width: CGFloat
    var erasures: [EraseStroke] = []
    /// Bumped whenever geometry changes; used to invalidate cached paths.
    var rev = 0
    /// Freehand strokes only; optional so boards saved before brushes existed still load.
    var brush: Brush? = nil
}

// MARK: - Geometry & drawing

enum BoardStyle {
    static let background = NSColor(srgbRed: 0.095, green: 0.205, blue: 0.15, alpha: 1) // deep slate green

    static func font(_ size: CGFloat) -> NSFont {
        NSFont(name: "Chalkboard SE", size: size) ?? .systemFont(ofSize: size, weight: .medium)
    }

    static func textAttributes(size: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: font(size), .foregroundColor: color]
    }
}

@MainActor
private final class GeometryCache {
    static var entries: [UUID: (rev: Int, path: CGPath, bounds: CGRect)] = [:]
}

extension Item {
    static func smoothPath(_ pts: [CGPoint]) -> CGMutablePath {
        let p = CGMutablePath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count < 3 {
            for q in pts.dropFirst() { p.addLine(to: q) }
            if pts.count == 1 { p.addLine(to: first) }
            return p
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            p.addQuadCurve(to: mid, control: pts[i])
        }
        p.addLine(to: pts[pts.count - 1])
        return p
    }

    private func buildPath() -> CGPath {
        switch kind {
        case .stroke(let pts):
            return Item.smoothPath(pts)
        case let .shape(k, s, e, _):
            let p = CGMutablePath()
            let rect = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
            switch k {
            case .line:
                p.move(to: s); p.addLine(to: e)
            case .arrow:
                p.move(to: s); p.addLine(to: e)
                let ang = atan2(e.y - s.y, e.x - s.x)
                let len = max(14, width * 3.5)
                for d in [CGFloat.pi * 0.83, -CGFloat.pi * 0.83] {
                    p.move(to: e)
                    p.addLine(to: CGPoint(x: e.x + cos(ang + d) * len, y: e.y + sin(ang + d) * len))
                }
            case .rectangle:
                p.addRect(rect)
            case .ellipse:
                p.addEllipse(in: rect)
            case .triangle:
                // Apex at the top of the drag box, base along the bottom.
                p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                p.closeSubpath()
            }
            return p
        case let .text(str, origin, size):
            return CGPath(rect: Item.textRect(str, origin: origin, size: size), transform: nil)
        }
    }

    static func textRect(_ str: String, origin: CGPoint, size: CGFloat) -> CGRect {
        let s = NSAttributedString(string: str.isEmpty ? " " : str,
                                   attributes: BoardStyle.textAttributes(size: size, color: .white))
        let r = s.boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin])
        return CGRect(origin: origin, size: CGSize(width: ceil(r.width) + 2, height: ceil(r.height)))
    }

    @MainActor private var cached: (path: CGPath, bounds: CGRect) {
        if let c = GeometryCache.entries[id], c.rev == rev { return (c.path, c.bounds) }
        let path = buildPath()
        var b = path.boundingBoxOfPath
        if case .text = kind {} else { b = b.insetBy(dx: -width / 2 - 1, dy: -width / 2 - 1) }
        GeometryCache.entries[id] = (rev, path, b)
        return (path, b)
    }

    @MainActor var path: CGPath { cached.path }
    @MainActor var bounds: CGRect { cached.bounds }

    var isText: Bool { if case .text = kind { return true }; return false }

    @MainActor func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p) else { return false }
        switch kind {
        case .text:
            return true
        case let .shape(k, _, _, filled) where filled && k.isClosed:
            if path.contains(p) { return true }
        default:
            break
        }
        let hit = path.copy(strokingWithWidth: width + tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return hit.contains(p)
    }

    mutating func apply(_ t: CGAffineTransform, scale s: CGFloat) {
        switch kind {
        case .stroke(let pts):
            kind = .stroke(points: pts.map { $0.applying(t) })
        case let .shape(k, a, b, f):
            kind = .shape(kind: k, start: a.applying(t), end: b.applying(t), filled: f)
        case let .text(str, o, size):
            kind = .text(string: str, origin: o.applying(t), fontSize: max(6, size * s))
        }
        width = max(0.5, width * s)
        erasures = erasures.map { EraseStroke(points: $0.points.map { $0.applying(t) }, width: $0.width * s) }
        rev += 1
    }

    @MainActor func draw(in ctx: CGContext, extraErase: EraseStroke? = nil) {
        var erases = erasures
        if let e = extraErase { erases.append(e) }
        let layered = !erases.isEmpty
        if layered {
            ctx.saveGState()
            ctx.beginTransparencyLayer(in: bounds.insetBy(dx: -2, dy: -2), auxiliaryInfo: nil)
        }
        drawContent(in: ctx)
        if layered {
            ctx.setBlendMode(.clear)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for e in erases {
                ctx.setLineWidth(e.width)
                if e.points.count == 1, let p = e.points.first {
                    ctx.fillEllipse(in: CGRect(x: p.x - e.width / 2, y: p.y - e.width / 2, width: e.width, height: e.width))
                } else {
                    ctx.addPath(Item.smoothPath(e.points))
                    ctx.strokePath()
                }
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
            drawGhost(in: ctx, erases: erases)
        }
    }

    /// Chalk ghost: erasing chalk never fully cleans the board. Inside the erased areas, draw a
    /// faint, smudged copy of the item (a ring of slightly offset low-alpha copies acts as a
    /// soft blur). Because it's derived from the item's own erase strokes, it moves with the item.
    @MainActor private func drawGhost(in ctx: CGContext, erases: [EraseStroke]) {
        let clip = CGMutablePath()
        for e in erases {
            if e.points.count == 1, let p = e.points.first {
                clip.addEllipse(in: CGRect(x: p.x - e.width / 2, y: p.y - e.width / 2, width: e.width, height: e.width))
            } else {
                clip.addPath(Item.smoothPath(e.points).copy(strokingWithWidth: e.width, lineCap: .round,
                                                             lineJoin: .round, miterLimit: 10))
            }
        }
        ctx.saveGState()
        ctx.addPath(clip)
        ctx.clip()
        let r: CGFloat
        if case let .text(_, _, size) = kind { r = max(1.5, size * 0.06) } else { r = max(1.5, width * 0.45) }
        ctx.setAlpha(Item.ghostAlpha)
        var offsets = [CGPoint.zero]
        for k in 0..<8 {
            let a = CGFloat(k) * .pi / 4
            offsets.append(CGPoint(x: cos(a) * r, y: sin(a) * r))
        }
        // Leftover chalk is dusty: lighten the color toward chalk white so the ghost reads as
        // faint residue rather than a darker band (e.g. pink over green would otherwise go gray).
        var dusty = self
        dusty.color = RGBA(r: color.r + (1 - color.r) * 0.4, g: color.g + (1 - color.g) * 0.4,
                           b: color.b + (1 - color.b) * 0.4, a: color.a)
        for o in offsets {
            ctx.saveGState()
            ctx.translateBy(x: o.x, y: o.y)
            dusty.drawContent(in: ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// Per-copy alpha of the ghost; 9 overlapping copies build up to roughly 3.5% at the core.
    static let ghostAlpha: CGFloat = 0.004

    /// Chalk: a slightly translucent stroke with tiny grain holes knocked out of it (where chalk skips
    /// the board's tooth), and extra holes along the edges so they look ragged. The grain pattern is
    /// fixed to the board, so overlapping strokes skip in the same spots, like on a real board.
    @MainActor private func drawChalk(in ctx: CGContext, single: CGPoint?) {
        let region = bounds.insetBy(dx: -2, dy: -2)
        let tile = CGRect(x: 0, y: 0, width: ChalkBrush.tileSize, height: ChalkBrush.tileSize)
        ctx.saveGState()
        ctx.beginTransparencyLayer(in: region, auxiliaryInfo: nil)
        ctx.setAlpha(0.94)
        if let p = single {
            ctx.fillEllipse(in: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width))
        } else {
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.setAlpha(1)
        ctx.setBlendMode(.destinationOut)
        if let core = ChalkBrush.core {
            // Thin chalk skips less (a 2pt line shouldn't turn into dots); full grain from ~7pt up.
            ctx.setAlpha(min(1, 0.3 + width / 10))
            ctx.draw(core, in: tile, byTiling: true)
            ctx.setAlpha(1)
        }
        if let edge = ChalkBrush.edge, width >= 3, single == nil {
            let outer = path.copy(strokingWithWidth: width + 1, lineCap: .round, lineJoin: .round, miterLimit: 10)
            let inner = path.copy(strokingWithWidth: width * 0.5, lineCap: .round, lineJoin: .round, miterLimit: 10)
            ctx.addPath(outer)
            ctx.addPath(inner)
            ctx.clip(using: .evenOdd)
            ctx.draw(edge, in: tile, byTiling: true)
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    @MainActor private func drawContent(in ctx: CGContext) {
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch kind {
        case .stroke(let pts) where brush == .chalk:
            drawChalk(in: ctx, single: pts.count == 1 ? pts.first : nil)
        case .stroke(let pts):
            if pts.count == 1, let p = pts.first {
                ctx.fillEllipse(in: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width))
            } else {
                ctx.addPath(path)
                ctx.strokePath()
            }
        case let .shape(k, _, _, filled):
            ctx.addPath(path)
            if filled && k.isClosed {
                ctx.drawPath(using: .fillStroke)
            } else {
                ctx.strokePath()
            }
        case let .text(str, _, size):
            let s = NSAttributedString(string: str, attributes: BoardStyle.textAttributes(size: size, color: color.nsColor))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            s.draw(with: bounds, options: [.usesLineFragmentOrigin])
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
