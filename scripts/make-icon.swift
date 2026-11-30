// Draws the Chalky app icon and builds Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift   (from the project root)
import AppKit

let S: CGFloat = 1024
var seed: UInt64 = 0xC4A1_C0FF_EE
func rnd() -> CGFloat {
    seed &+= 0x9E37_79B9_7F4A_7C15
    var z = seed
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return CGFloat((z ^ (z >> 31)) >> 11) / CGFloat(1 << 53)
}
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let space = CGColorSpace(name: CGColorSpace.sRGB)!

// macOS icon grid: 824pt body, centered, with a soft drop shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// 1. Wooden frame
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(color(0xC98B4E)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let wood = CGGradient(colorsSpace: space, colors: [color(0xE2A868), color(0xB9773D)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(wood, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
// wood grain lines
for _ in 0..<70 {
    let y = body.minY + rnd() * body.height
    ctx.setStrokeColor(color(0x7A4A22, 0.06 + rnd() * 0.08))
    ctx.setLineWidth(1 + rnd() * 3)
    ctx.move(to: CGPoint(x: body.minX, y: y))
    ctx.addCurve(to: CGPoint(x: body.maxX, y: y + (rnd() - 0.5) * 30),
                 control1: CGPoint(x: body.minX + 270, y: y + (rnd() - 0.5) * 24),
                 control2: CGPoint(x: body.minX + 560, y: y + (rnd() - 0.5) * 24))
    ctx.strokePath()
}
ctx.restoreGState()

// 2. Board (inset in the frame), with a soft inner shadow and slate grain
let board = body.insetBy(dx: 62, dy: 62).offsetBy(dx: 0, dy: 18)
let boardPath = CGPath(roundedRect: board, cornerWidth: 128, cornerHeight: 128, transform: nil)
ctx.saveGState()
ctx.addPath(boardPath); ctx.clip()
let slate = CGGradient(colorsSpace: space, colors: [color(0x2B5E45), color(0x1C4231)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(slate, start: CGPoint(x: board.minX, y: board.maxY), end: CGPoint(x: board.maxX, y: board.minY), options: [])
for _ in 0..<9000 {
    let p = CGPoint(x: board.minX + rnd() * board.width, y: board.minY + rnd() * board.height)
    ctx.setFillColor(rnd() < 0.5 ? color(0xFFFFFF, 0.05) : color(0x000000, 0.08))
    ctx.fill(CGRect(x: p.x, y: p.y, width: 2, height: 2))
}
// faint eraser haze, upper left
let haze = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.08), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(haze, startCenter: CGPoint(x: board.minX + 230, y: board.maxY - 170), startRadius: 0,
                       endCenter: CGPoint(x: board.minX + 230, y: board.maxY - 170), endRadius: 230, options: [])
// inner shadow along the top edge
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0x000000, 0.55))
ctx.addPath(CGPath(rect: board.insetBy(dx: -60, dy: -60), transform: nil))
ctx.addPath(boardPath)
ctx.setFillColor(color(0x000000))
ctx.fillPath(using: .evenOdd)
ctx.restoreGState()

// 3. Chalk loop: a bold, friendly cursive squiggle in chalk white
let loop = CGMutablePath()
let c = CGPoint(x: board.midX + 6, y: board.midY - 34)
loop.move(to: CGPoint(x: board.minX + 105, y: c.y - 105))
loop.addCurve(to: CGPoint(x: c.x - 40, y: c.y + 175),
              control1: CGPoint(x: board.minX + 205, y: c.y - 55), control2: CGPoint(x: c.x - 185, y: c.y + 175))
loop.addCurve(to: CGPoint(x: c.x + 40, y: c.y - 30),
              control1: CGPoint(x: c.x + 125, y: c.y + 175), control2: CGPoint(x: c.x + 180, y: c.y - 10))
loop.addCurve(to: CGPoint(x: c.x - 20, y: c.y + 40),
              control1: CGPoint(x: c.x - 70, y: c.y - 50), control2: CGPoint(x: c.x - 90, y: c.y + 30))
loop.addCurve(to: CGPoint(x: board.maxX - 100, y: c.y + 75),
              control1: CGPoint(x: c.x + 80, y: c.y + 60), control2: CGPoint(x: board.maxX - 200, y: c.y - 40))
ctx.saveGState()
ctx.addPath(boardPath); ctx.clip()
ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.addPath(loop); ctx.setStrokeColor(color(0xF4F6F2, 0.95)); ctx.setLineWidth(46); ctx.strokePath()
// chalky texture: nick the stroke with tiny board-colored specks
let stroked = loop.copy(strokingWithWidth: 46, lineCap: .round, lineJoin: .round, miterLimit: 10)
ctx.addPath(stroked); ctx.clip()
for _ in 0..<5000 {
    let p = CGPoint(x: board.minX + rnd() * board.width, y: board.minY + rnd() * board.height)
    ctx.setFillColor(color(0x24503B, 0.25 + rnd() * 0.5))
    let r = 1 + rnd() * 2.6
    ctx.fillEllipse(in: CGRect(x: p.x, y: p.y, width: r, height: r))
}
ctx.restoreGState()

// 4. Chalk ledge + a stick of yellow chalk
let ledge = CGRect(x: board.minX + 40, y: body.minY + 34, width: board.width - 80, height: 26)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 8, color: color(0x000000, 0.3))
ctx.addPath(CGPath(roundedRect: ledge, cornerWidth: 13, cornerHeight: 13, transform: nil))
ctx.setFillColor(color(0x9C6232)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.translateBy(x: board.maxX - 190, y: ledge.maxY + 10)
ctx.rotate(by: -0.08)
let stick = CGRect(x: 0, y: 0, width: 150, height: 34)
ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 8, color: color(0x000000, 0.35))
ctx.addPath(CGPath(roundedRect: stick, cornerWidth: 12, cornerHeight: 12, transform: nil))
ctx.setFillColor(color(0xFFE066)); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.setFillColor(color(0xFFF3B0, 0.8))
ctx.fill(CGRect(x: 10, y: 22, width: 128, height: 6))
ctx.restoreGState()

// Export 1024 master + iconset + icns
let master = ctx.makeImage()!
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources")
try? FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
func writePNG(_ img: CGImage, _ url: URL) {
    let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
}
func scaled(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(master, in: CGRect(x: 0, y: 0, width: px, height: px))
    return c.makeImage()!
}
writePNG(master, resources.appendingPathComponent("AppIcon-1024.png"))
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    writePNG(scaled(base), iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(scaled(base * 2), iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")
