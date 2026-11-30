import AppKit

/// The menu bar glyph: a one-color version of the app icon (framed board and chalk loop).
/// Drawn in code so it stays sharp at any scale; as a template image macOS tints it to suit the menu bar.
enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()

            // Board frame
            let frame = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 1.75, width: 15.5, height: 14.5), xRadius: 4, yRadius: 4)
            frame.lineWidth = 1.5
            frame.stroke()

            // Chalk loop, following the shape of the app icon's
            let loop = NSBezierPath()
            loop.move(to: NSPoint(x: 4, y: 5.6))
            loop.curve(to: NSPoint(x: 8.5, y: 12.35), controlPoint1: NSPoint(x: 6.2, y: 6.6), controlPoint2: NSPoint(x: 5.4, y: 12.35))
            loop.curve(to: NSPoint(x: 9.6, y: 7), controlPoint1: NSPoint(x: 12, y: 12.35), controlPoint2: NSPoint(x: 13.2, y: 7.8))
            loop.curve(to: NSPoint(x: 8.4, y: 8.8), controlPoint1: NSPoint(x: 6.8, y: 6.4), controlPoint2: NSPoint(x: 6.4, y: 8.8))
            loop.curve(to: NSPoint(x: 14, y: 9.6), controlPoint1: NSPoint(x: 10.6, y: 8.8), controlPoint2: NSPoint(x: 11.6, y: 6.8))
            loop.lineWidth = 1.3
            loop.lineCapStyle = .round
            loop.lineJoinStyle = .round
            loop.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Chalky"
        return image
    }
}
