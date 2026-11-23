import AppKit

/// The menu bar battery: real fill level, a notch at the charge limit, and a
/// badge for what the charger is doing. Optionally the percentage sits inside
/// the battery, cut out of the fill. Template-rendered so it follows the menu
/// bar's colour, except when the battery is low.
public enum MenuBarGlyph {
    public enum Badge: Sendable, Equatable { case none, charging, paused }

    public struct Key: Hashable, Sendable {
        public var percent: Int
        public var limit: Int?
        public var badge: Badge
        public var low: Bool
        /// Draw the number inside the battery.
        public var inside: Bool
        public init(percent: Int, limit: Int?, badge: Badge, low: Bool, inside: Bool = false) {
            self.percent = percent; self.limit = limit; self.badge = badge; self.low = low; self.inside = inside
        }
    }

    @MainActor private static var cache: [Key: NSImage] = [:]

    @MainActor
    public static func image(_ key: Key) -> NSImage {
        if let hit = cache[key] { return hit }
        if cache.count > 64 { cache.removeAll() }
        let img = draw(key)
        cache[key] = img
        return img
    }

    static let height: CGFloat = 13
    static let bodySize = NSSize(width: 24, height: 12)
    /// Room for the badge beside the battery when the number is inside.
    static let sideBadge: CGFloat = 8

    static func size(_ k: Key) -> NSSize {
        NSSize(width: bodySize.width + 2.6 + (k.inside && k.badge != .none ? sideBadge : 0), height: height)
    }

    static func draw(_ k: Key) -> NSImage {
        let img = NSImage(size: size(k), flipped: false) { _ in
            let ink: NSColor = k.low ? .labelColor : .black
            let body = NSRect(x: 0.6, y: (height - bodySize.height) / 2, width: bodySize.width, height: bodySize.height)
            let ctx = NSGraphicsContext.current

            // Outline and a rounded terminal cap.
            ink.withAlphaComponent(0.42).setStroke()
            let outline = NSBezierPath(roundedRect: body, xRadius: 3.8, yRadius: 3.8)
            outline.lineWidth = 1.2
            outline.stroke()
            ink.withAlphaComponent(0.42).setFill()
            let cap = NSBezierPath()
            let capRect = NSRect(x: body.maxX + 1, y: body.midY - 2.2, width: 1.6, height: 4.4)
            cap.appendRoundedRect(capRect, xRadius: 0.8, yRadius: 0.8)
            cap.fill()

            // Fill.
            let inner = body.insetBy(dx: 1.9, dy: 1.9)
            let level = max(0, min(100, k.percent))
            let w = max(level > 0 ? 2 : 0, inner.width * CGFloat(level) / 100)
            let fill = NSRect(x: inner.minX, y: inner.minY, width: w, height: inner.height)
            // With the number inside, a soft fill keeps the digits readable.
            (k.low ? NSColor.systemRed : ink).withAlphaComponent(k.inside ? (k.low ? 0.75 : 0.32) : 1).setFill()
            NSBezierPath(roundedRect: fill, xRadius: 2.1, yRadius: 2.1).fill()

            // Limit notch: a gap through the fill, or a short tick in the empty part.
            if let lim = k.limit, lim < 100, lim > 0, !k.inside, k.badge != .paused {
                let x = (inner.minX + inner.width * CGFloat(lim) / 100).rounded() + 0.5
                let notch = NSBezierPath()
                notch.move(to: NSPoint(x: x, y: inner.minY - 0.4))
                notch.line(to: NSPoint(x: x, y: inner.maxY + 0.4))
                notch.lineWidth = 1.2
                if fill.maxX > x - 0.5 {
                    ctx?.compositingOperation = .clear
                    notch.stroke()
                    ctx?.compositingOperation = .sourceOver
                } else {
                    ink.withAlphaComponent(0.85).setStroke()
                    notch.stroke()
                }
            }

            if k.inside {
                drawNumber(k, in: inner, fill: fill, ink: ink)
                if let path = badgePath(k.badge, center: NSPoint(x: capRect.maxX + sideBadge / 2 + 0.6, y: body.midY), scale: 0.95) {
                    ink.setFill()
                    path.fill()
                }
            } else if let path = badgePath(k.badge, center: NSPoint(x: body.midX, y: body.midY), scale: k.badge == .paused ? 0.8 : 1) {
                // Knocked out of whatever is under it so it reads on any fill.
                ctx?.compositingOperation = .clear
                path.lineWidth = k.badge == .paused ? 1.8 : 2.4
                path.lineJoinStyle = .round
                path.stroke()
                path.fill()
                ctx?.compositingOperation = .sourceOver
                ink.setFill()
                path.fill()
            }
            return true
        }
        img.isTemplate = !k.low
        img.accessibilityDescription = "Battery \(k.percent)%"
        return img
    }

    /// The percentage, solid over a soft fill.
    static func drawNumber(_ k: Key, in inner: NSRect, fill: NSRect, ink: NSColor) {
        let font = NSFont.systemFont(ofSize: k.percent >= 100 ? 8.4 : 9.2, weight: .bold)
        let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: font.pointSize) } ?? font
        let text = NSAttributedString(string: "\(k.percent)", attributes: [.font: rounded, .foregroundColor: ink, .kern: -0.2])
        let size = text.size()
        text.draw(at: NSPoint(x: inner.midX - size.width / 2 + 0.2, y: inner.midY - size.height / 2 + 0.3))
    }

    static func badgePath(_ b: Badge, center c: NSPoint, scale s: CGFloat) -> NSBezierPath? {
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: c.x + x * s, y: c.y + y * s) }
        switch b {
        case .none:
            return nil
        case .charging:
            let path = NSBezierPath()
            path.move(to: p(1.5, 5.8))
            path.line(to: p(-3.3, -0.5))
            path.line(to: p(-0.1, -0.5))
            path.line(to: p(-1.5, -5.8))
            path.line(to: p(3.3, 0.5))
            path.line(to: p(0.1, 0.5))
            path.close()
            return path
        case .paused:
            // A plug: cord, body, two prongs.
            let path = NSBezierPath()
            path.appendRoundedRect(NSRect(origin: p(-6, -0.6), size: NSSize(width: 3 * s, height: 1.2 * s)), xRadius: 0.5, yRadius: 0.5)
            path.appendRoundedRect(NSRect(origin: p(-3.4, -3), size: NSSize(width: 4.6 * s, height: 6 * s)), xRadius: 1.4, yRadius: 1.4)
            path.appendRoundedRect(NSRect(origin: p(1, 0.9), size: NSSize(width: 3.4 * s, height: 1.3 * s)), xRadius: 0.4, yRadius: 0.4)
            path.appendRoundedRect(NSRect(origin: p(1, -2.2), size: NSSize(width: 3.4 * s, height: 1.3 * s)), xRadius: 0.4, yRadius: 0.4)
            return path
        }
    }
}
