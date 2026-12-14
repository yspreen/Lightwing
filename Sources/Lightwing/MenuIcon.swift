import AppKit

enum MenuIcon {
    // Two wings with a full point of clear space between them even at 1x.
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let left = NSBezierPath()
            left.move(to: NSPoint(x: 0, y: 4))
            left.curve(to: NSPoint(x: 2.2, y: 2.9), controlPoint1: NSPoint(x: 0, y: 2.5),
                       controlPoint2: NSPoint(x: 0.9, y: 2.1))
            left.line(to: NSPoint(x: 7.25, y: 5.9))
            left.curve(to: NSPoint(x: 8.25, y: 7.9), controlPoint1: NSPoint(x: 8.1, y: 6.4),
                       controlPoint2: NSPoint(x: 8.25, y: 6.9))
            left.line(to: NSPoint(x: 8.25, y: 14.4))
            left.curve(to: NSPoint(x: 6.9, y: 15.2), controlPoint1: NSPoint(x: 8.25, y: 15.5),
                       controlPoint2: NSPoint(x: 7.65, y: 15.6))
            left.line(to: NSPoint(x: 1.2, y: 12.3))
            left.curve(to: NSPoint(x: 0, y: 10.2), controlPoint1: NSPoint(x: 0.3, y: 11.9),
                       controlPoint2: NSPoint(x: 0, y: 11.3))
            left.close()
            NSColor.black.setFill()
            left.fill()
            left.transform(using: AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: 18, tY: 0))
            left.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Lightwing"
        return image
    }
}
