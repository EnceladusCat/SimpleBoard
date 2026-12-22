import AppKit

final class ColorChipButton: NSButton {
    var color: NSColor = .systemRed { didSet { needsDisplay = true } }
    var isCustom = false
    var selected = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 4, dy: 4)
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        let edge = NSBezierPath(ovalIn: rect)
        edge.lineWidth = 1
        edge.stroke()
        if isCustom, let rgb = RGBValue(color) {
            let light = 299 * rgb.r + 587 * rgb.g + 114 * rgb.b > 145000
            (light ? NSColor.black : NSColor.white).setStroke()
            let plus = NSBezierPath()
            plus.lineCapStyle = .round
            plus.lineWidth = 1.6
            plus.move(to: NSPoint(x: rect.midX - 4, y: rect.midY))
            plus.line(to: NSPoint(x: rect.midX + 4, y: rect.midY))
            plus.move(to: NSPoint(x: rect.midX, y: rect.midY - 4))
            plus.line(to: NSPoint(x: rect.midX, y: rect.midY + 4))
            plus.stroke()
        }
        if selected || isHighlighted {
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 2
            ring.stroke()
        }
    }
}

final class StrokePreview: NSView {
    var color: NSColor = .systemRed { didSet { needsDisplay = true } }
    var width: CGFloat = 4 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 8, y: bounds.midY))
        path.line(to: NSPoint(x: bounds.width - 8, y: bounds.midY))
        path.lineCapStyle = .round
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }
}
