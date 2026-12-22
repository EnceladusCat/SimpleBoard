import AppKit

// Drawings are session-local. Screen color selection is handled by macOS.
enum Tool: Int, CaseIterable {
    case pen, line, rectangle, text, pointer, ruler, arrow, number, spotlight
    var title: String { ["画笔", "直线", "方形", "文字", "选择 / 操作", "像素直尺", "箭头", "编号", "聚光框"][rawValue] }
    var symbol: String { ["pencil", "line.diagonal", "rectangle", "textformat", "cursorarrow", "ruler", "arrow.up.right", "1.circle", "scope"][rawValue] }
    var shortcut: String { ["A", "Q", "W", "T", "V", "", "E", "N", "S"][rawValue] }
}

enum BoardBackground: String, CaseIterable {
    case white, black
    var title: String { self == .white ? "白板" : "黑板" }
    var shortTitle: String { self == .white ? "白" : "黑" }
    var color: NSColor { self == .white ? .white : .black }
}

struct RGBValue: Equatable {
    let r: Int
    let g: Int
    let b: Int
    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        r = Int((min(1, max(0, rgb.redComponent)) * 255).rounded())
        g = Int((min(1, max(0, rgb.greenComponent)) * 255).rounded())
        b = Int((min(1, max(0, rgb.blueComponent)) * 255).rounded())
    }
    var text: String { "rgb(\(r), \(g), \(b))" }
    var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
}

struct PixelMeasurement {
    var start: CGPoint
    var end: CGPoint
    var scale: CGFloat
    var dx: CGFloat { abs(end.x - start.x) * scale }
    var dy: CGFloat { abs(end.y - start.y) * scale }
    var distance: CGFloat { hypot(dx, dy) }
    var text: String {
        String(format: "%.1f px  ·  ΔX %.1f  ΔY %.1f\n%.1f pt · %.0f× 渲染像素", Double(distance),
               Double(dx), Double(dy), Double(distance / scale), Double(scale))
    }
}

struct Mark {
    var tool: Tool
    var points: [CGPoint]
    var text = ""
    var width: CGFloat = 4
    var fontSize: CGFloat = 26
    var color: NSColor = .systemRed
    var number = 0
    var brush: BrushStroke?

    var attributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
         .foregroundColor: color]
    }

    var numberAttributes: [NSAttributedString.Key: Any] {
        var light: Double = 0
        if let rgb = RGBValue(color) {
            let red = Double(rgb.r) * 0.2126
            let green = Double(rgb.g) * 0.7152
            let blue = Double(rgb.b) * 0.0722
            light = red + green + blue
        }
        return [.font: NSFont.monospacedDigitSystemFont(ofSize: max(14, fontSize * 0.65), weight: .semibold),
                .foregroundColor: light > 160 ? NSColor.black : NSColor.white]
    }

    static func arrowHead(from start: CGPoint, to end: CGPoint, width: CGFloat) -> [CGPoint]? {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return nil }
        let ux = dx / length, uy = dy / length
        let headLength = min(max(12, width * 3.5), length * 0.55)
        let halfWidth = headLength * 0.42
        let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
        return [end, CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth),
                CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth)]
    }

    func draw() {
        guard let first = points.first else { return }
        if tool == .pen {
            (brush ?? BrushStroke(points: points, width: width)).draw(color: color)
            return
        }
        color.setStroke()
        color.setFill()
        if tool == .text {
            (text as NSString).draw(at: first, withAttributes: attributes)
            return
        }
        if tool == .number {
            let label = String(number) as NSString
            let attrs = numberAttributes
            let size = label.size(withAttributes: attrs)
            let diameter = max(28, max(size.width + 14, size.height + 8))
            let badge = NSBezierPath(ovalIn: NSRect(x: first.x - diameter / 2, y: first.y - diameter / 2,
                                                    width: diameter, height: diameter))
            badge.fill()
            NSColor.white.withAlphaComponent(0.8).setStroke()
            badge.lineWidth = 1
            badge.stroke()
            label.draw(at: CGPoint(x: first.x - size.width / 2, y: first.y - size.height / 2), withAttributes: attrs)
            return
        }
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        if let last = points.last {
            if tool == .line {
                path.move(to: first)
                path.line(to: last)
            } else if tool == .arrow {
                guard let head = Self.arrowHead(from: first, to: last, width: width) else { return }
                let base = CGPoint(x: (head[1].x + head[2].x) / 2, y: (head[1].y + head[2].y) / 2)
                path.move(to: first)
                path.line(to: base)
                path.stroke()
                let triangle = NSBezierPath()
                triangle.move(to: head[0])
                triangle.line(to: head[1])
                triangle.line(to: head[2])
                triangle.close()
                triangle.fill()
                return
            } else if tool == .rectangle {
                path.appendRect(NSRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                       width: abs(last.x - first.x), height: abs(last.y - first.y)))
            } else { return }
        }
        path.stroke()
    }
}

final class DrawingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// Native backdrop blur follows the windows behind the panel, without capturing
// the screen or reducing the opacity (and readability) of the controls.
final class GlassSurface: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        let tint = NSView(frame: bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(srgbRed: 0.045, green: 0.065, blue: 0.09, alpha: 0.54).cgColor
        addSubview(tint)
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
    }
}

// Native labels remain available for accessibility; the narrow rail shows icons.
final class PaletteButton: NSButton {
    private let captionLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private let symbolView = NSImageView()
    static let accent = NSColor(srgbRed: 0.48, green: 0.93, blue: 0.81, alpha: 1)
    private var hoverArea: NSTrackingArea?
    private var hovered = false { didSet { needsDisplay = true } }
    var onHover: ((Bool) -> Void)?
    var ink: NSColor? { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; onHover?(true) }
    override func mouseExited(with event: NSEvent) { hovered = false; onHover?(false) }
    override func viewDidHide() { super.viewDidHide(); hovered = false }

    var caption = "" { didSet { captionLabel.stringValue = caption } }
    var keyHint = "" {
        didSet {
            hintLabel.stringValue = keyHint
            hintWidth?.constant = keyHint.isEmpty ? 0 : 38
        }
    }
    private var hintWidth: NSLayoutConstraint?
    private var captionLayout: [NSLayoutConstraint] = []
    private var iconCenter: NSLayoutConstraint?
    var iconOnly = false {
        didSet {
            captionLabel.isHidden = iconOnly
            hintLabel.isHidden = iconOnly
            if iconOnly {
                NSLayoutConstraint.deactivate(captionLayout)
                iconCenter?.isActive = true
            } else {
                iconCenter?.isActive = false
                NSLayoutConstraint.activate(captionLayout)
            }
            invalidateIntrinsicContentSize()
        }
    }
    override var intrinsicContentSize: NSSize {
        iconOnly ? NSSize(width: 28, height: 28) : super.intrinsicContentSize
    }
    var symbolName = "" {
        didSet {
            symbolView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
        }
    }
    var destructive = false { didSet { updateAppearance() } }
    var showsSelection = false { didSet { updateAppearance() } }
    override var state: NSControl.StateValue { didSet { updateAppearance() } }
    override var isEnabled: Bool { didSet { updateAppearance() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLabels()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLabels()
    }

    private func configureLabels() {
        // Let AppKit own text layout and font lifetimes. Do not measure NSStrings
        // with temporary font dictionaries in draw(_:); that path crashed in 1.2.
        captionLabel.font = .systemFont(ofSize: 12)
        hintLabel.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        hintLabel.alignment = .right
        for view in [symbolView, captionLabel, hintLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.setAccessibilityElement(false)
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        hintWidth = hintLabel.widthAnchor.constraint(equalToConstant: keyHint.isEmpty ? 0 : 38)
        NSLayoutConstraint.activate([
            symbolView.widthAnchor.constraint(equalToConstant: 19),
            symbolView.heightAnchor.constraint(equalToConstant: 19)
        ])
        iconCenter = symbolView.centerXAnchor.constraint(equalTo: centerXAnchor)
        captionLayout = [
            symbolView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            captionLabel.trailingAnchor.constraint(lessThanOrEqualTo: hintLabel.leadingAnchor, constant: -2),
            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            hintWidth!
        ]
        NSLayoutConstraint.activate(captionLayout)
        updateAppearance()
    }

    private func updateAppearance() {
        let active = showsSelection && state == .on
        let color: NSColor = !isEnabled ? .disabledControlTextColor :
            (active ? NSColor(srgbRed: 0.03, green: 0.18, blue: 0.16, alpha: 1) : .labelColor)
        captionLabel.textColor = color
        hintLabel.textColor = !isEnabled ? .disabledControlTextColor :
            (active ? Self.accent : .secondaryLabelColor)
        symbolView.contentTintColor = color
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    // The labels are decorative: clicking a glyph must still press the button.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = showsSelection && state == .on
        if active || isHighlighted || (hovered && isEnabled) {
            let bg: NSColor = active ? Self.accent : (destructive ? .systemRed : .white)
            bg.withAlphaComponent(active ? (isHighlighted ? 0.75 : 1) : (isHighlighted ? 0.22 : 0.12)).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).fill()
        }
        if let ink {
            let dot = NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 9, y: 1, width: 8, height: 8))
            ink.setFill()
            dot.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke()
            dot.stroke()
        }
    }
}

final class FloatingEntryButton: NSButton {
    var visibleFrames: () -> [NSRect] = { NSScreen.screens.map(\.visibleFrame) }
    var didDrag: ((NSPoint) -> Void)?
    private var press: (pointer: NSPoint, origin: NSPoint)?
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window else { return }
        press = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
        dragging = false
        highlight(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press, let window else { return }
        let pointer = window.convertPoint(toScreen: event.locationInWindow)
        let dx = pointer.x - press.pointer.x, dy = pointer.y - press.pointer.y
        guard dragging || hypot(dx, dy) >= 4 else { return }
        if !dragging {
            dragging = true
            highlight(false)
        }
        let desired = NSPoint(x: press.origin.x + dx, y: press.origin.y + dy)
        let origin = Self.reachableOrigin(desired, size: window.frame.size, in: visibleFrames())
        window.setFrameOrigin(origin)
    }

    override func mouseUp(with event: NSEvent) {
        guard press != nil else { return }
        if dragging { mouseDragged(with: event) }
        let wasDragging = dragging
        press = nil
        dragging = false
        highlight(false)
        if wasDragging, let window { didDrag?(window.frame.origin) }
        else if bounds.contains(convert(event.locationInWindow, from: nil)) { performClick(nil) }
    }

    static func reachableOrigin(_ desired: NSPoint, size: NSSize, in frames: [NSRect]) -> NSPoint {
        // Pick the screen nearest the icon's center, then keep the full icon visible.
        let center = NSPoint(x: desired.x + size.width / 2, y: desired.y + size.height / 2)
        func distance(to frame: NSRect) -> CGFloat {
            let dx = max(frame.minX - center.x, 0, center.x - frame.maxX)
            let dy = max(frame.minY - center.y, 0, center.y - frame.maxY)
            return hypot(dx, dy)
        }
        guard let frame = frames.min(by: { distance(to: $0) < distance(to: $1) }) else { return desired }
        return NSPoint(x: max(frame.minX, min(desired.x, frame.maxX - size.width)),
                       y: max(frame.minY, min(desired.y, frame.maxY - size.height)))
    }
}

final class TextEditor: NSTextView {
    var finish: (() -> Void)?
    var cancel: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel?(); return }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) { finish?(); return }
        super.keyDown(with: event)
    }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
}

final class Canvas: NSView {
    var tool: Tool = .pen {
        didSet {
            window?.invalidateCursorRects(for: self)
            if oldValue != tool { draft = nil; finishTemporaryStroke(); cancelSpotlightDrag(); clearMeasurement() }
        }
    }
    var whiteboard = true { didSet { needsDisplay = true } }
    var boardBackground: BoardBackground = .white { didSet { needsDisplay = true } }
    var penMode: PenMode = .permanent {
        didSet { if oldValue != penMode { finishTemporaryStroke() } }
    }
    var inkClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private(set) var temporaryInk: TemporaryInkView?
    private(set) var temporaryStrokeActive = false
    var lineWidth: CGFloat = 4
    var fontSize: CGFloat = 26
    var strokeColor = NSColor(srgbRed: 0.90, green: 0.12, blue: 0.16, alpha: 1)
    var measurement: PixelMeasurement?
    var measuring = false
    var spotlight: CGRect?
    private var spotlightStart: CGPoint?
    private var previousSpotlight: CGRect?
    var isSpotlightDragging: Bool { spotlightStart != nil }
    var nextNumber: Int { (marks.filter { $0.tool == .number }.map(\.number).max() ?? 0) + 1 }
    var measurementChanged: ((String) -> Void)?
    private let measurementLabel = NSTextField(wrappingLabelWithString: "")
    var marks: [Mark] = []
    var undoSteps: [[Mark]] = []
    var redoSteps: [[Mark]] = []
    var draft: Mark?
    var editor: TextEditor?
    var editorFrame: NSView?
    var editingPoint: CGPoint?
    var changed: (() -> Void)?
    var say: ((String) -> Void)?
    var textInk = NSColor(srgbRed: 0.90, green: 0.12, blue: 0.16, alpha: 1) {
        didSet {
            editor?.textColor = textInk
            editor?.insertionPointColor = textInk
            editorFrame?.layer?.borderColor = textInk.cgColor
        }
    }
    let red = NSColor(srgbRed: 0.90, green: 0.12, blue: 0.16, alpha: 1)

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // A nearly transparent fill keeps the desktop visible while accepting drawing clicks.
        (whiteboard ? boardBackground.color : NSColor.black.withAlphaComponent(0.002)).setFill()
        bounds.fill()
        for mark in marks { mark.draw() }
        draft?.draw()
        if let rect = spotlight, !rect.isEmpty {
            let mask = NSBezierPath(rect: bounds)
            mask.appendRect(rect)
            mask.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.62).setFill()
            mask.fill()
            NSColor.white.withAlphaComponent(0.85).setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            border.stroke()
        }
        if let m = measurement {
            let line = NSBezierPath()
            line.move(to: m.start)
            line.line(to: m.end)
            line.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.8).setStroke()
            line.lineWidth = 5
            line.stroke()
            NSColor.white.setStroke()
            line.lineWidth = 2
            line.stroke()
            for p in [m.start, m.end] {
                NSColor.systemTeal.setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)).fill()
            }
        }
    }

    func clearMeasurement() {
        measurement = nil
        measuring = false
        measurementLabel.removeFromSuperview()
        needsDisplay = true
    }

    private func beginTemporaryStroke(at point: CGPoint) {
        if temporaryInk == nil {
            let ink = TemporaryInkView(frame: bounds)
            ink.autoresizingMask = [.width, .height]
            ink.clock = { [weak self] in self?.inkClock() ?? ProcessInfo.processInfo.systemUptime }
            addSubview(ink, positioned: .below, relativeTo: subviews.first)
            temporaryInk = ink
        }
        temporaryStrokeActive = true
        temporaryInk?.begin(at: point, color: strokeColor, width: lineWidth)
    }

    func finishTemporaryStroke() {
        guard temporaryStrokeActive else { return }
        temporaryStrokeActive = false
        temporaryInk?.end()
    }

    func clearTemporaryInk() {
        temporaryStrokeActive = false
        temporaryInk?.clear()
    }

    func clearSpotlight() {
        spotlight = nil
        spotlightStart = nil
        previousSpotlight = nil
        needsDisplay = true
    }

    func cancelSpotlightDrag() {
        guard spotlightStart != nil else { return }
        spotlight = previousSpotlight
        spotlightStart = nil
        previousSpotlight = nil
        needsDisplay = true
    }

    func moveSpotlight(to point: CGPoint) {
        guard let start = spotlightStart else { return }
        spotlight = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(point.x - start.x), height: abs(point.y - start.y)).intersection(bounds)
        needsDisplay = true
    }

    func updateMeasurement(to point: CGPoint) {
        guard var m = measurement else { return }
        m.end = point
        m.scale = window?.backingScaleFactor ?? m.scale
        measurement = m
        measurementLabel.stringValue = m.text
        measurementLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        measurementLabel.appearance = NSAppearance(named: .darkAqua)
        measurementLabel.textColor = .white
        measurementLabel.drawsBackground = true
        measurementLabel.backgroundColor = NSColor.black.withAlphaComponent(0.85)
        measurementLabel.isSelectable = false
        let width = min(330, bounds.width)
        measurementLabel.frame = NSRect(x: max(0, min(point.x + 14, bounds.width - width)),
                                        y: max(0, min(point.y + 18, bounds.height - 44)),
                                        width: width, height: 44)
        if measurementLabel.superview == nil { addSubview(measurementLabel) }
        needsDisplay = true
        measurementChanged?(m.text)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === measurementLabel ? self : hit
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: tool == .pointer ? .arrow : tool == .text ? .iBeam : .crosshair)
    }

    func checkpoint() {
        undoSteps.append(marks)
        if undoSteps.count > 80 { undoSteps.removeFirst() }
        redoSteps.removeAll()
    }

    func update() {
        needsDisplay = true
        changed?()
    }

    func append(_ mark: Mark) {
        checkpoint()
        marks.append(mark)
        update()
    }

    func undoAction() {
        if editor != nil { commitText() }
        guard let previous = undoSteps.popLast() else { return }
        redoSteps.append(marks)
        marks = previous
        update()
    }

    func redoAction() {
        if editor != nil { commitText() }
        guard let next = redoSteps.popLast() else { return }
        undoSteps.append(marks)
        marks = next
        update()
    }

    @discardableResult func clear() -> Bool {
        commitText()
        clearTemporaryInk()
        clearMeasurement()
        clearSpotlight()
        draft = nil
        guard !marks.isEmpty else { return false }
        checkpoint()
        marks.removeAll()
        update()
        return true
    }

    func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if editor != nil { commitText() }
        if tool == .pointer { return }
        if tool == .pen && penMode == .temporary {
            beginTemporaryStroke(at: point(event))
            return
        }
        if tool == .spotlight {
            previousSpotlight = spotlight
            spotlightStart = point(event)
            return
        }
        if tool == .number {
            append(Mark(tool: .number, points: [point(event)], fontSize: fontSize,
                        color: strokeColor, number: nextNumber))
            return
        }
        if tool == .ruler {
            let p = point(event)
            measurement = PixelMeasurement(start: p, end: p, scale: window?.backingScaleFactor ?? 1)
            measuring = true
            updateMeasurement(to: p)
            return
        }
        if tool == .text {
            beginText(at: point(event))
            return
        }
        let p = point(event)
        draft = Mark(tool: tool, points: [p], width: lineWidth, color: strokeColor,
                     brush: tool == .pen ? BrushStroke(point: p, time: inkClock(), width: lineWidth) : nil)
        needsDisplay = true
    }

    func moveDraft(_ event: NSEvent) {
        if temporaryStrokeActive { temporaryInk?.append(point(event)); return }
        if tool == .spotlight { moveSpotlight(to: point(event)); return }
        if tool == .ruler {
            if measuring { updateMeasurement(to: point(event)) }
            return
        }
        if draft?.tool == .pen {
            let p = point(event)
            if let last = draft?.points.last, hypot(p.x - last.x, p.y - last.y) >= 0.25 {
                draft?.points.append(p)
                draft?.brush?.append(p, at: inkClock())
            }
            needsDisplay = true
            return
        }
        guard var shape = draft, let first = shape.points.first else { return }
        var p = point(event)
        if event.modifierFlags.contains(.shift) {
            let dx = p.x - first.x, dy = p.y - first.y
            if shape.tool == .rectangle {
                let side = max(abs(dx), abs(dy))
                p = CGPoint(x: first.x + (dx < 0 ? -side : side),
                            y: first.y + (dy < 0 ? -side : side))
            } else {
                let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
                let length = hypot(dx, dy)
                p = CGPoint(x: first.x + cos(angle) * length, y: first.y + sin(angle) * length)
            }
        }
        shape.points = [first, p]
        draft = shape
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) { moveDraft(event) }

    override func mouseUp(with event: NSEvent) {
        if temporaryStrokeActive {
            temporaryInk?.append(point(event))
            finishTemporaryStroke()
            return
        }
        if tool == .spotlight {
            guard spotlightStart != nil else { return }
            moveSpotlight(to: point(event))
            if let spotlight, spotlight.width >= 6, spotlight.height >= 6 {
                spotlightStart = nil
                previousSpotlight = nil
                update()
                say?("聚光框 · V 操作页面 · Esc 关闭")
            } else { cancelSpotlightDrag() }
            return
        }
        if tool == .ruler {
            if measuring { updateMeasurement(to: point(event)) }
            measuring = false
            return
        }
        guard draft != nil else { return }
        moveDraft(event)
        draft?.brush?.finish()
        if let shape = draft, let first = shape.points.first, let last = shape.points.last {
            let length = hypot(last.x - first.x, last.y - first.y)
            if shape.tool == .pen || length > 1 { append(shape) }
        }
        draft = nil
        needsDisplay = true
    }

    func beginText(at point: CGPoint) {
        commitText()
        let width = min(440, max(200, bounds.width - 40))
        let height: CGFloat = 180
        let origin = CGPoint(x: max(12, min(point.x, bounds.width - width - 12)),
                             y: max(12, min(point.y, bounds.height - height - 12)))
        let frame = NSView(frame: NSRect(origin: origin, size: NSSize(width: width, height: height)))
        frame.wantsLayer = true
        frame.layer?.backgroundColor = NSColor.clear.cgColor
        frame.layer?.borderWidth = 2
        frame.layer?.borderColor = textInk.cgColor
        frame.layer?.cornerRadius = 8
        let input = TextEditor(frame: NSRect(x: 8, y: 33, width: width - 16, height: height - 42))
        input.isRichText = false
        input.allowsUndo = true
        input.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        input.textColor = textInk
        input.insertionPointColor = textInk
        input.drawsBackground = false
        input.backgroundColor = .clear
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isVerticallyResizable = true
        input.textContainer?.widthTracksTextView = true
        input.textContainerInset = .zero
        input.textContainer?.lineFragmentPadding = 0
        input.setAccessibilityLabel("输入等宽文字")
        let finish = NSButton(title: "完成 ⌘↩", target: self, action: #selector(finishEditing))
        finish.bezelStyle = .rounded
        finish.frame = NSRect(x: width - 108, y: 3, width: 100, height: 28)
        let hint = NSTextField(labelWithString: "Enter 换行 · Esc 取消")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 10, y: 8, width: 220, height: 17)
        frame.addSubview(input)
        frame.addSubview(hint)
        frame.addSubview(finish)
        addSubview(frame)
        editor = input
        editorFrame = frame
        editingPoint = CGPoint(x: origin.x + 8, y: origin.y + 9)
        input.finish = { [weak self] in self?.commitText() }
        input.cancel = { [weak self] in self?.cancelText() }
        window?.makeFirstResponder(input)
        say?("文字输入中 · ⌘Enter 完成")
    }

    @objc func finishEditing() { commitText() }

    func commitText() {
        guard let input = editor, let p = editingPoint else { return }
        let text = input.string
        cancelText()
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(Mark(tool: .text, points: [p], text: text, fontSize: fontSize, color: textInk))
        }
    }

    func cancelText() {
        editor = nil
        editorFrame?.removeFromSuperview()
        editorFrame = nil
        editingPoint = nil
        window?.makeFirstResponder(self)
    }

    func pasteText() {
        guard let raw = NSPasteboard.general.string(forType: .string),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            say?("剪贴板没有可粘贴的文字")
            return
        }
        guard let window else { return }
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
                      .replacingOccurrences(of: "\r", with: "\n")
        let location = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let mark = Mark(tool: .text, points: [], text: text, fontSize: fontSize, color: textInk)
        let size = (text as NSString).size(withAttributes: mark.attributes)
        let x = max(12, min(location.x, bounds.width - min(size.width, bounds.width - 24) - 12))
        let y = max(12, min(location.y, bounds.height - min(size.height, bounds.height - 24) - 12))
        append(Mark(tool: .text, points: [CGPoint(x: x, y: y)], text: text,
                    fontSize: fontSize, color: textInk))
        say?("已粘贴等宽文字 · ⌘Z 撤销")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
    var drawingWindow: DrawingWindow!
    var palette: NSPanel!
    var canvas: Canvas!
    var mode: NSSegmentedControl!
    var boardBackgroundPicker: NSPopUpButton!
    var penModePicker: NSSegmentedControl!
    var styleDefaults = UserDefaults.standard
    var toolButtons: [NSButton] = []
    var status: NSTextField!
    var undoButton: NSButton!
    var redoButton: NSButton!
    var styleButton: PaletteButton!
    var stylePopover: NSPopover!
    var strokeRGBFields: [NSTextField] = []
    var colorMessage: NSTextField!
    var rulerResult: NSTextField!
    var sampleResult: NSTextField!
    var copyRGBItem: NSMenuItem!
    var useSampleItem: NSMenuItem!
    var styleStack: NSStackView!
    var advancedBody: NSStackView!
    var toolsBody: NSStackView!
    var advancedToggle: NSButton!
    var toolsToggle: NSButton!
    var sampleRow: NSStackView!
    var matchButton: NSButton!
    var matchMessage: NSTextField!
    var permissionControls: NSStackView!
    let regionMatch = RegionColorMatch()
    var textChip: ColorChipButton!
    var colorPreview: ColorChipButton!
    var presetButtons: [ColorChipButton] = []
    var presetColors: [NSColor] { [canvas.red, .systemBlue, .systemGreen, .black, .white] }
    var hexField: NSTextField!
    var editingHex = false
    var widthSlider: NSSlider!
    var widthValue: NSTextField!
    var strokePreview: StrokePreview!
    var helpPanel: NSPanel!
    var sampledColor: NSColor?
    var sampledRGB: RGBValue?
    var isSampling = false
    private let colorSampler = NSColorSampler()
    var interactingWithDesktop = false
    var eventMonitor: Any?
    var isCollapsed = true
    var edgePanel: NSPanel!
    var statusItem: NSStatusItem?
    var edgeEntryEnabled = UserDefaults.standard.object(forKey: "showEdgeEntry") as? Bool ?? true
    var previousApplication: NSRunningApplication?

    func rememberPreviousApplication() {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication = app
        }
    }

    func returnToPreviousApplication() {
        guard NSApp.isActive, let app = previousApplication, !app.isTerminated else { return }
        app.activate(options: [])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .aqua)
        rememberPreviousApplication()
        makeMenu()
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
        drawingWindow = DrawingWindow(contentRect: screen.visibleFrame, styleMask: [.borderless],
                                      backing: .buffered, defer: false)
        drawingWindow.title = "简笔白板 · 绘图画布"
        drawingWindow.isOpaque = false
        drawingWindow.backgroundColor = .clear
        drawingWindow.hasShadow = false
        drawingWindow.level = .floating
        drawingWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        drawingWindow.isReleasedWhenClosed = false
        drawingWindow.delegate = self
        canvas = Canvas(frame: NSRect(origin: .zero, size: screen.visibleFrame.size))
        canvas.whiteboard = false
        canvas.tool = .pointer
        canvas.autoresizingMask = [.width, .height]
        drawingWindow.contentView = canvas
        canvas.changed = { [weak self] in self?.updateButtons() }
        canvas.say = { [weak self] message in self?.showStatus(message) }
        canvas.measurementChanged = { [weak self] text in self?.showMeasurement(text) }
        makePalette(visibleFrame: screen.visibleFrame)
        makeEdgeEntry(visibleFrame: screen.visibleFrame)
        makeStatusItem()
        drawingWindow.ignoresMouseEvents = true
        interactingWithDesktop = true
        updateEdgeEntry()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func makeMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "简笔白板")
        appMenu.addItem(withTitle: "关于简笔白板", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "收起（保留批注）", action: #selector(collapse), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出简笔白板", action: #selector(exitApp), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        for (title, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"),
                                     ("复制", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"),
                                     ("全选", #selector(NSText.selectAll(_:)), "a")] {
            editMenu.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        editItem.submenu = editMenu
        menu.addItem(editItem)
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "视图")
        viewMenu.addItem(withTitle: "切换画板 / 透明模式", action: #selector(toggleMode), keyEquivalent: "b")
        viewMenu.addItem(withTitle: "显示工具面板", action: #selector(showPalette), keyEquivalent: ",")
        viewMenu.addItem(withTitle: "帮助与快捷键", action: #selector(showHelp), keyEquivalent: "/")
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)
        NSApp.mainMenu = menu
    }

    func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "pencil.tip.crop.circle", accessibilityDescription: "简笔白板")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "简笔白板 · 随手批注"
        let menu = NSMenu()
        for (title, action) in [("展开工具条", #selector(expand)),
                                ("收起（保留批注）", #selector(collapse)),
                                ("显示悬浮图标", #selector(toggleEdgeEntry(_:)))] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            if action == #selector(toggleEdgeEntry(_:)) { entry.state = edgeEntryEnabled ? .on : .off }
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        for (title, action) in [("帮助与快捷键", #selector(showHelp)),
                                ("关于简笔白板", #selector(showAbout)),
                                ("退出简笔白板", #selector(exitApp))] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }
        item.menu = menu
        statusItem = item
    }

    func makeEdgeEntry(visibleFrame: NSRect) {
        let frame = NSRect(origin: edgeEntryOrigin(visibleFrame: visibleFrame), size: NSSize(width: 28, height: 52))
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "简笔白板 · 悬浮图标"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let root = GlassSurface(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = root
        let button = FloatingEntryButton(frame: root.bounds)
        button.image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "展开简笔白板")
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(expand)
        button.autoresizingMask = [.width, .height]
        button.isBordered = false
        button.contentTintColor = .white
        button.toolTip = "单击展开批注工具，拖动移动图标"
        button.setAccessibilityLabel("展开简笔白板")
        button.setAccessibilityHelp("单击展开，拖动移动图标")
        button.didDrag = { [weak self] origin in
            self?.styleDefaults.set([Double(origin.x), Double(origin.y)], forKey: "floatingEntryPosition")
        }
        root.addSubview(button)
        edgePanel = panel
    }

    func edgeEntryOrigin(visibleFrame: NSRect, screens: [NSRect] = NSScreen.screens.map(\.visibleFrame)) -> NSPoint {
        let fallback = NSPoint(x: visibleFrame.minX + 3, y: visibleFrame.midY - 26)
        guard let coordinates = styleDefaults.array(forKey: "floatingEntryPosition") as? [Double],
              coordinates.count == 2, coordinates.allSatisfy(\.isFinite) else { return fallback }
        let desired = NSPoint(x: coordinates[0], y: coordinates[1])
        return FloatingEntryButton.reachableOrigin(desired, size: NSSize(width: 28, height: 52),
                                                   in: screens.isEmpty ? [visibleFrame] : screens)
    }

    func updateEdgeEntry() {
        if isCollapsed && edgeEntryEnabled && !isSampling { edgePanel?.orderFrontRegardless() }
        else { edgePanel?.orderOut(nil) }
    }

    @objc func toggleEdgeEntry(_ sender: NSMenuItem) {
        edgeEntryEnabled.toggle()
        UserDefaults.standard.set(edgeEntryEnabled, forKey: "showEdgeEntry")
        sender.state = edgeEntryEnabled ? .on : .off
        updateEdgeEntry()
    }

    @objc func expand() {
        if regionMatch.active { regionMatch.resume(); return }
        guard !isSampling else { return }
        rememberPreviousApplication()
        guard isCollapsed else {
            if canvas.whiteboard || canvas.tool != .pointer { focusCanvas() }
            keepPaletteVisible()
            return
        }
        if let screen = (edgePanel?.isVisible == true ? edgePanel?.screen : nil) ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            drawingWindow.setFrame(screen.visibleFrame, display: true)
            placePalette(in: screen.visibleFrame)
        }
        isCollapsed = false
        updateEdgeEntry()
        // Expanding is not entering drawing mode. In desktop mode all clicks
        // outside the nonactivating toolbar continue to the foreground app.
        canvas.tool = .pointer
        updateWindowLevels()
        if canvas.whiteboard { focusCanvas() }
        else { setDesktopInteraction(true) }
        keepPaletteVisible()
    }

    @objc func collapse() {
        if regionMatch.active { regionMatch.finish(notify: false); isSampling = false }
        guard !isSampling else { return }
        // Set state first so focus/window notifications cannot resurrect the canvas.
        isCollapsed = true
        canvas.commitText()
        canvas.draft = nil
        canvas.cancelSpotlightDrag()
        canvas.clearMeasurement()
        canvas.tool = .pointer
        stylePopover.performClose(nil)
        helpPanel?.orderOut(nil)
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        drawingWindow.ignoresMouseEvents = true
        drawingWindow.orderOut(nil)
        palette.orderOut(nil)
        updateButtons()
        updateEdgeEntry()
        returnToPreviousApplication()
    }

    static let fontSizes: [CGFloat] = [18, 26, 36, 48, 64]

    func restoreStyles() {
        let width = styleDefaults.integer(forKey: "inkWidth")
        if (1...12).contains(width) { canvas.lineWidth = CGFloat(width) }
        let size = CGFloat(styleDefaults.integer(forKey: "textSize"))
        if Self.fontSizes.contains(size) { canvas.fontSize = size }
        func savedColor(_ key: String) -> NSColor? {
            guard let rgb = styleDefaults.array(forKey: key) as? [Int], rgb.count == 3,
                  rgb.allSatisfy({ (0...255).contains($0) }) else { return nil }
            return NSColor(srgbRed: CGFloat(rgb[0])/255, green: CGFloat(rgb[1])/255,
                           blue: CGFloat(rgb[2])/255, alpha: 1)
        }
        canvas.strokeColor = savedColor("inkRGB") ?? canvas.red
        canvas.textInk = savedColor("textRGB") ?? canvas.red
    }

    func placePalette(in frame: NSRect) {
        let size = palette.frame.size
        var origin = NSPoint(x: frame.minX + 16, y: frame.maxY - size.height - 20)
        if let offset = styleDefaults.array(forKey: "paletteOffset") as? [Double],
           offset.count == 2, offset.allSatisfy(\.isFinite) {
            origin = NSPoint(x: frame.minX + offset[0], y: frame.maxY - size.height - offset[1])
        }
        palette.setFrameOrigin(FloatingEntryButton.reachableOrigin(origin, size: size, in: [frame]))
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === palette,
              panel.isVisible, !isCollapsed, let frame = panel.screen?.visibleFrame else { return }
        styleDefaults.set([Double(panel.frame.minX - frame.minX), Double(frame.maxY - panel.frame.maxY)], forKey: "paletteOffset")
    }

    func makePalette(visibleFrame: NSRect) {
        restoreStyles()
        loadBoardBackground()
        canvas.penMode = PenMode(rawValue: styleDefaults.string(forKey: "penMode") ?? "") ?? .permanent
        let size = NSSize(width: 76, height: 312)
        let frame = NSRect(x: visibleFrame.minX + 16,
                           y: visibleFrame.maxY - size.height - 20,
                           width: size.width, height: size.height)
        palette = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        palette.title = "简笔白板"
        palette.appearance = NSAppearance(named: .darkAqua)
        palette.titlebarAppearsTransparent = true
        palette.isOpaque = false
        palette.backgroundColor = .clear
        palette.hasShadow = true
        palette.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        palette.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        palette.isFloatingPanel = true
        palette.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        palette.hidesOnDeactivate = false
        palette.isReleasedWhenClosed = false
        palette.isMovableByWindowBackground = true
        let root = GlassSurface(frame: NSRect(origin: .zero, size: size))
        palette.contentView = root
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 6)
        ])
        let grip = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)!)
        grip.contentTintColor = .tertiaryLabelColor
        grip.imageScaling = .scaleProportionallyDown
        grip.toolTip = "拖动此处移动工具条"
        addWide(grip, to: stack, height: 10)
        mode = NSSegmentedControl(labels: [canvas.boardBackground.shortTitle, "透"], trackingMode: .selectOne,
                                  target: self, action: #selector(changeMode))
        mode.controlSize = .small
        mode.segmentDistribution = .fillEqually
        mode.setWidth(28, forSegment: 0)
        mode.setWidth(28, forSegment: 1)
        mode.selectedSegment = canvas.whiteboard ? 0 : 1
        syncBoardBackgroundControls()
        addWide(mode, to: stack, height: 24)

        let toolStack = NSStackView()
        toolStack.orientation = .vertical
        toolStack.spacing = 4
        for tools in [[Tool.pointer, .pen], [.line, .arrow], [.rectangle, .number], [.text, .spotlight]] {
            let row = NSStackView()
            row.distribution = .fillEqually
            row.spacing = 4
            for tool in tools {
                let button = compactButton(tool == .pointer ? "选择" : tool.title,
                                       symbol: tool.symbol, key: tool.shortcut,
                                       action: #selector(changeTool(_:)))
                button.iconOnly = true
                button.tag = tool.rawValue
                button.setButtonType(.toggle)
                button.showsSelection = true
                button.setAccessibilityLabel(tool.title + " " + tool.shortcut)
                button.toolTip = tool == .pointer ? "选择 / 操作（V）：透明模式下点击穿透至其他应用" :
                    tool == .spotlight ? "聚光框（S）：拖动框选；V 操作页面，Esc 关闭聚光" :
                    "\(tool.title)（\(tool.shortcut)）"
                toolButtons.append(button)
                row.addArrangedSubview(button)
            }
            addWide(row, to: toolStack, height: 30)
        }
        addWide(toolStack, to: stack)
        addSeparator(to: stack)

        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.distribution = .fillEqually
        actions.spacing = 4
        undoButton = compactButton("撤销", symbol: "arrow.uturn.backward", action: #selector(undoDrawing))
        redoButton = compactButton("重做", symbol: "arrow.uturn.forward", action: #selector(redoDrawing))
        for (button, label) in [(undoButton!, "撤销（⌘Z）"), (redoButton!, "重做（⌘⇧Z）")] {
            (button as? PaletteButton)?.iconOnly = true
            button.setAccessibilityLabel(label)
            button.toolTip = label
            actions.addArrangedSubview(button)
        }
        addWide(actions, to: stack, height: 26)
        let paste = compactButton("贴文字", symbol: "doc.on.clipboard", key: "Z", action: #selector(pasteText))
        paste.toolTip = "贴文字（Z）：在鼠标位置粘贴等宽文字"
        paste.iconOnly = true
        let clear = compactButton("清空", symbol: "trash", key: "C", action: #selector(clearDrawing))
        clear.toolTip = "清空画布（C），保留当前工具，⌘Z 恢复永久批注"
        clear.setAccessibilityLabel("清空画布 C，不退出")
        clear.iconOnly = true
        clear.destructive = true
        let editRow = NSStackView(views: [paste, clear])
        editRow.distribution = .fillEqually
        editRow.spacing = 4
        addWide(editRow, to: stack, height: 28)

        styleButton = compactButton("样式和工具", symbol: "paintpalette",
                                    action: #selector(showStyles))
        styleButton.setAccessibilityLabel("样式和工具：颜色、线宽、字号、像素直尺、屏幕取色")
        styleButton.iconOnly = true
        styleButton.toolTip = "样式和工具：颜色、粗细、字号、直尺和吸色"
        makeStylePopover()
        let hide = compactButton("收起", symbol: "chevron.up", action: #selector(collapse))
        hide.toolTip = "隐藏工具条和批注，保留内容；单击悬浮图标恢复。退出请用菜单栏，或前台按 X。"
        hide.setAccessibilityLabel("收起，保留批注")
        hide.iconOnly = true
        let moreRow = NSStackView(views: [styleButton!, hide])
        moreRow.distribution = .fillEqually
        moreRow.spacing = 4
        addWide(moreRow, to: stack, height: 28)
        status = NSTextField(labelWithString: "选择")
        status.font = .systemFont(ofSize: 10, weight: .medium)
        status.textColor = PaletteButton.accent
        status.alignment = .center
        addWide(status, to: stack, height: 14)
        root.layoutSubtreeIfNeeded()
        palette.setContentSize(NSSize(width: size.width, height: stack.fittingSize.height + 12))
        placePalette(in: visibleFrame)
        palette.delegate = self
        updateWindowLevels()
        updateButtons()
    }

    func compactButton(_ caption: String, symbol: String, key: String = "",
                       action: Selector) -> PaletteButton {
        let button = PaletteButton(title: caption, target: self, action: action)
        button.onHover = { [weak self] inside in
            guard let self, let status = self.status else { return }
            self.statusReset?.cancel()
            let label = caption == "样式和工具" ? "样式" : caption
            status.stringValue = inside ? label + (key.isEmpty ? "" : "  " + key) : self.shortToolStatus
        }
        button.caption = caption
        button.symbolName = symbol
        button.keyHint = key
        button.setButtonType(.momentaryPushIn)
        button.isBordered = false
        button.setAccessibilityLabel(caption + (key.isEmpty ? "" : " " + key))
        return button
    }

    func addSeparator(to stack: NSStackView) {
        let separator = NSBox()
        separator.boxType = .separator
        addWide(separator, to: stack, height: 1)
    }

    func makeStylePopover() {
        let controller = NSViewController()
        controller.view = GlassSurface(frame: NSRect(x: 0, y: 0, width: 264, height: 270))
        let stack = NSStackView()
        styleStack = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 12)
        ])
        let header = NSStackView()
        header.spacing = 6
        let heading = NSTextField(labelWithString: "样式和工具")
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        header.addArrangedSubview(heading)
        header.addArrangedSubview(NSView())
        boardBackgroundPicker = NSPopUpButton()
        boardBackgroundPicker.addItems(withTitles: BoardBackground.allCases.map(\.title))
        boardBackgroundPicker.controlSize = .small
        boardBackgroundPicker.target = self
        boardBackgroundPicker.action = #selector(changeBoardBackground(_:))
        boardBackgroundPicker.widthAnchor.constraint(equalToConstant: 72).isActive = true
        boardBackgroundPicker.setAccessibilityLabel("白板底色：白板或黑板")
        boardBackgroundPicker.toolTip = "白板模式的背景颜色；透明模式保持透明，设置会自动记住。"
        header.addArrangedSubview(boardBackgroundPicker)
        let help = NSButton(image: NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "帮助")!,
                            target: self, action: #selector(showHelp))
        help.isBordered = false
        help.toolTip = "帮助与快捷键（⌘/）"
        help.setAccessibilityLabel("帮助与快捷键")
        header.addArrangedSubview(help)
        addWide(header, to: stack, height: 24)

        penModePicker = NSSegmentedControl(labels: ["永久画笔", "临时 · 5 秒"], trackingMode: .selectOne,
                                           target: self, action: #selector(changePenMode(_:)))
        penModePicker.segmentStyle = .texturedRounded
        penModePicker.segmentDistribution = .fillEqually
        penModePicker.selectedSegment = canvas.penMode == .permanent ? 0 : 1
        penModePicker.setAccessibilityLabel("画笔模式")
        penModePicker.toolTip = "临时画笔逐段淡出，每段最多保留 5 秒"
        addWide(penModePicker, to: stack, height: 28)

        let colors = NSStackView()
        colors.spacing = 7
        colors.addArrangedSubview(NSTextField(labelWithString: "颜色"))
        colorPreview = ColorChipButton(title: "", target: self, action: #selector(openColorPanel))
        colorPreview.isCustom = true
        colorPreview.color = canvas.strokeColor
        colorPreview.setAccessibilityLabel("当前画笔颜色；点击打开调色盘")
        colorPreview.toolTip = "选择画笔颜色，不改变已有笔迹或文字"
        colorPreview.widthAnchor.constraint(equalToConstant: 30).isActive = true
        colorPreview.heightAnchor.constraint(equalToConstant: 30).isActive = true
        colors.addArrangedSubview(NSView())
        for (index, name) in ["红", "蓝", "绿", "黑", "白"].enumerated() {
            let button = ColorChipButton(title: "", target: self, action: #selector(selectPreset(_:)))
            button.tag = index
            button.color = presetColors[index]
            button.toolTip = name
            button.setAccessibilityLabel("画笔颜色：" + name)
            button.widthAnchor.constraint(equalToConstant: 23).isActive = true
            button.heightAnchor.constraint(equalToConstant: 23).isActive = true
            presetButtons.append(button)
            colors.addArrangedSubview(button)
        }
        colors.addArrangedSubview(colorPreview)
        addWide(colors, to: stack, height: 30)
        advancedToggle = disclosure("精确颜色", action: #selector(toggleAdvanced))
        advancedBody = NSStackView()
        advancedBody.orientation = .vertical
        advancedBody.spacing = 8
        let rgbRow = NSStackView()
        rgbRow.spacing = 6
        let rgb = RGBValue(canvas.strokeColor)!
        for (index, name) in ["R", "G", "B"].enumerated() {
            rgbRow.addArrangedSubview(NSTextField(labelWithString: name))
            let field = NSTextField(string: String([rgb.r, rgb.g, rgb.b][index]))
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.widthAnchor.constraint(equalToConstant: 43).isActive = true
            field.target = self
            field.action = #selector(applyRGB)
            field.delegate = self
            field.setAccessibilityLabel(name + "，0 到 255；回车应用")
            strokeRGBFields.append(field)
            rgbRow.addArrangedSubview(field)
        }
        addWide(rgbRow, to: advancedBody, height: 26)
        let hexRow = NSStackView()
        hexRow.addArrangedSubview(NSTextField(labelWithString: "HEX"))
        hexField = NSTextField(string: rgb.hex)
        hexField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        hexField.target = self
        hexField.action = #selector(applyHex)
        hexField.delegate = self
        hexField.setAccessibilityLabel("HEX 六位颜色；回车应用")
        hexRow.addArrangedSubview(hexField)
        let apply = smallButton("应用", action: #selector(applyExactColor))
        apply.toolTip = "应用正在编辑的 RGB 或 HEX"
        hexRow.addArrangedSubview(apply)
        addWide(hexRow, to: advancedBody, height: 28)
        colorMessage = NSTextField(labelWithString: "")
        colorMessage.font = .systemFont(ofSize: 11)
        colorMessage.textColor = .systemOrange
        addWide(colorMessage, to: advancedBody)
        colorMessage.isHidden = true
        advancedBody.isHidden = true

        let widthRow = NSStackView()
        widthRow.spacing = 8
        widthRow.addArrangedSubview(NSTextField(labelWithString: "粗细"))
        widthSlider = NSSlider(value: Double(canvas.lineWidth), minValue: 1, maxValue: 12,
                               target: self, action: #selector(changeWidthSlider(_:)))
        widthSlider.trackFillColor = PaletteButton.accent
        widthSlider.isContinuous = true
        widthSlider.setAccessibilityLabel("画笔粗细，1 到 12 点")
        widthRow.addArrangedSubview(widthSlider)
        strokePreview = StrokePreview(frame: .zero)
        strokePreview.widthAnchor.constraint(equalToConstant: 36).isActive = true
        strokePreview.heightAnchor.constraint(equalToConstant: 24).isActive = true
        widthRow.addArrangedSubview(strokePreview)
        widthValue = NSTextField(labelWithString: "4")
        widthValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        widthValue.widthAnchor.constraint(equalToConstant: 18).isActive = true
        widthRow.addArrangedSubview(widthValue)
        addWide(widthRow, to: stack, height: 28)

        let textRow = NSStackView()
        textRow.spacing = 10
        textRow.addArrangedSubview(NSTextField(labelWithString: "文字"))
        textChip = ColorChipButton(title: "", target: self, action: #selector(openTextPanel))
        textChip.color = canvas.textInk
        textChip.isCustom = true
        textChip.widthAnchor.constraint(equalToConstant: 28).isActive = true
        textChip.heightAnchor.constraint(equalToConstant: 28).isActive = true
        textChip.toolTip = "选择文字颜色，适用于输入和粘贴"
        textChip.setAccessibilityLabel("选择文字颜色")
        textRow.addArrangedSubview(textChip)
        textRow.addArrangedSubview(NSView())
        let sizes = NSPopUpButton()
        sizes.addItems(withTitles: Self.fontSizes.map { "\(Int($0)) pt" })
        sizes.selectItem(at: Self.fontSizes.firstIndex(of: canvas.fontSize) ?? 1)
        sizes.target = self
        sizes.action = #selector(changeFont(_:))
        sizes.setAccessibilityLabel("文字字号")
        sizes.widthAnchor.constraint(equalToConstant: 110).isActive = true
        textRow.addArrangedSubview(sizes)
        addWide(textRow, to: stack, height: 28)

        toolsToggle = disclosure("更多工具", action: #selector(toggleTools))
        addSeparator(to: stack)
        let disclosures = NSStackView(views: [advancedToggle!, toolsToggle!])
        disclosures.distribution = .fillEqually
        disclosures.spacing = 12
        addWide(disclosures, to: stack, height: 24)
        addWide(advancedBody, to: stack)
        toolsBody = NSStackView()
        toolsBody.orientation = .vertical
        toolsBody.spacing = 10
        let toolRow = NSStackView()
        toolRow.distribution = .fillEqually
        toolRow.spacing = 8
        let ruler = smallButton("直尺", action: #selector(startRuler))
        ruler.image = NSImage(systemSymbolName: "ruler", accessibilityDescription: nil)
        ruler.imagePosition = .imageLeading
        ruler.toolTip = "拖动测量渲染像素距离；Esc 取消"
        let sampler = smallButton("吸色", action: #selector(sampleScreenColor))
        sampler.image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)
        sampler.imagePosition = .imageLeading
        sampler.toolTip = "系统放大镜取色；单击后显示 RGB，Esc 取消"
        toolRow.addArrangedSubview(ruler)
        toolRow.addArrangedSubview(sampler)
        addWide(toolRow, to: toolsBody, height: 30)
        rulerResult = NSTextField(wrappingLabelWithString: "")
        rulerResult.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        rulerResult.isSelectable = true
        rulerResult.isHidden = true
        addWide(rulerResult, to: toolsBody, height: 36)
        sampleRow = NSStackView()
        sampleRow.spacing = 6
        sampleResult = NSTextField(labelWithString: "")
        sampleResult.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        sampleResult.isSelectable = true
        sampleRow.addArrangedSubview(sampleResult)
        sampleRow.addArrangedSubview(NSView())
        let actions = NSPopUpButton(frame: .zero, pullsDown: true)
        actions.addItem(withTitle: "•••")
        copyRGBItem = NSMenuItem(title: "复制 RGB", action: #selector(copyRGB), keyEquivalent: "")
        useSampleItem = NSMenuItem(title: "用于画笔", action: #selector(useSampleColor), keyEquivalent: "")
        let hex = NSMenuItem(title: "复制 HEX", action: #selector(copyHex), keyEquivalent: "")
        let useText = NSMenuItem(title: "用于文字", action: #selector(useSampleText), keyEquivalent: "")
        for item in [copyRGBItem!, hex, useSampleItem!, useText] { item.target = self; actions.menu?.addItem(item) }
        actions.menu?.autoenablesItems = false
        copyRGBItem.isEnabled = false
        useSampleItem.isEnabled = false
        actions.setAccessibilityLabel("取色结果操作")
        sampleRow.addArrangedSubview(actions)
        addWide(sampleRow, to: toolsBody, height: 28)
        sampleRow.isHidden = true
        matchButton = smallButton("框选配对", action: #selector(startColorMatch))
        matchButton.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        matchButton.imagePosition = .imageLeading
        matchButton.toolTip = "框选后仅读取一次选区，保留匹配颜色、压暗其余部分；Esc 退出。首次需屏幕读取授权。"
        matchButton.isHidden = true
        addWide(matchButton, to: toolsBody, height: 28)
        matchMessage = NSTextField(wrappingLabelWithString: "")
        matchMessage.font = .systemFont(ofSize: 11)
        matchMessage.textColor = .secondaryLabelColor
        matchMessage.isHidden = true
        addWide(matchMessage, to: toolsBody)
        permissionControls = NSStackView()
        permissionControls.distribution = .fillEqually
        permissionControls.spacing = 6
        permissionControls.addArrangedSubview(smallButton("打开设置", action: #selector(openCaptureSettings)))
        permissionControls.isHidden = true
        addWide(permissionControls, to: toolsBody, height: 28)
        addWide(toolsBody, to: stack)
        toolsBody.isHidden = true

        stylePopover = NSPopover()
        stylePopover.appearance = NSAppearance(named: .darkAqua)
        stylePopover.behavior = .transient
        stylePopover.contentViewController = controller
        refreshStyleSize()
        syncColorControls()
        syncBoardBackgroundControls()
    }

    func smallButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .regular
        return button
    }

    func disclosure(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: "› " + title, target: self, action: action)
        button.isBordered = false
        button.alignment = .left
        button.font = .systemFont(ofSize: 12)
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(title + "，展开或收起")
        return button
    }

    func refreshStyleSize() {
        guard let root = stylePopover?.contentViewController?.view, let styleStack else { return }
        root.layoutSubtreeIfNeeded()
        let size = NSSize(width: 264, height: styleStack.fittingSize.height + 24)
        stylePopover.contentSize = size
        root.setFrameSize(size)
        root.layoutSubtreeIfNeeded()
    }

    @objc func toggleAdvanced() {
        advancedBody.isHidden.toggle()
        if !advancedBody.isHidden && !toolsBody.isHidden { toggleTools() }
        advancedToggle.title = (advancedBody.isHidden ? "› " : "⌄ ") + "精确颜色"
        refreshStyleSize()
    }

    @objc func toggleTools() {
        toolsBody.isHidden.toggle()
        if !advancedBody.isHidden && !toolsBody.isHidden { toggleAdvanced() }
        toolsToggle.title = (toolsBody.isHidden ? "› " : "⌄ ") + "更多工具"
        refreshStyleSize()
    }

    func showMeasurement(_ text: String) {
        rulerResult.stringValue = text
        rulerResult.isHidden = false
        if stylePopover.isShown { refreshStyleSize() }
    }

    func syncColorControls() {
        guard let rgb = RGBValue(canvas.strokeColor) else { return }
        colorPreview?.color = canvas.strokeColor
        colorPreview?.setAccessibilityLabel("当前画笔颜色 " + rgb.hex + "；点击打开调色盘")
        hexField?.stringValue = rgb.hex
        strokePreview?.color = canvas.strokeColor
        for button in presetButtons { button.selected = RGBValue(button.color) == rgb }
    }

    @objc func openColorPanel() { presentColors(forText: false) }
    @objc func openTextPanel() { presentColors(forText: true) }

    func presentColors(forText: Bool) {
        stylePopover.performClose(nil)
        let panel = NSColorPanel.shared
        panel.setAction(nil)
        panel.title = forText ? "文字颜色" : "画笔颜色"
        panel.color = forText ? canvas.textInk : canvas.strokeColor
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.setTarget(self)
        panel.setAction(forText ? #selector(changeTextPanel(_:)) : #selector(changeColorPanel(_:)))
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: palette.level.rawValue + 1)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc func changeTextPanel(_ sender: NSColorPanel) { setTextInk(sender.color) }

    func setTextInk(_ color: NSColor) {
        guard let rgb = RGBValue(color) else { return }
        canvas.textInk = NSColor(srgbRed: CGFloat(rgb.r)/255, green: CGFloat(rgb.g)/255,
                                 blue: CGFloat(rgb.b)/255, alpha: 1)
        textChip.color = canvas.textInk
        styleDefaults.set([rgb.r, rgb.g, rgb.b], forKey: "textRGB")
    }

    @objc func changeColorPanel(_ sender: NSColorPanel) { setStrokeColor(sender.color) }

    @objc func applyExactColor() {
        if editingHex { applyHex() } else { applyRGB() }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        editingHex = notification.object as? NSTextField === hexField
    }

    @objc func applyHex() {
        var text = hexField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, text.allSatisfy({ $0.isHexDigit }), let value = UInt32(text, radix: 16) else {
            colorMessage.stringValue = "请输入六位 HEX"
            colorMessage.isHidden = false
            refreshStyleSize()
            return
        }
        setStrokeColor(NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                               green: CGFloat((value >> 8) & 255) / 255,
                               blue: CGFloat(value & 255) / 255, alpha: 1))
    }

    @objc func changeWidthSlider(_ sender: NSSlider) {
        canvas.lineWidth = CGFloat(sender.doubleValue.rounded())
        styleDefaults.set(Int(canvas.lineWidth), forKey: "inkWidth")
        sender.doubleValue = Double(canvas.lineWidth)
        updateButtons()
    }

    @objc func showHelp() {
        guard !isSampling else { return }
        rememberPreviousApplication()
        stylePopover.performClose(nil)
        if helpPanel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 480),
                                styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            panel.title = "帮助与快捷键"
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = true
            panel.appearance = NSAppearance(named: .darkAqua)
            let view = GlassSurface(frame: NSRect(x: 0, y: 0, width: 360, height: 480))
            panel.contentView = view
            let scroll = NSScrollView(frame: view.bounds)
            scroll.autoresizingMask = [.width, .height]
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
            text.isEditable = false
            text.isSelectable = true
            text.isRichText = false
            text.drawsBackground = false
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            text.textContainerInset = NSSize(width: 16, height: 16)
            text.textContainer?.widthTracksTextView = true
            text.string = "拖动工具条顶部移动位置；悬停图标查看名称与快捷键。收起保留内容，菜单栏可展开或退出。\n\nV 选择 · A 画笔 · Q 直线 · E 箭头\nW 方形 · N 编号 · T 文字 · S 聚光框\nZ 贴文字 · C 清空 · X 清空并退出\n⌘Z 撤销 · ⌘⇧Z 重做 · ⌘H 收起 · ⌘/ 帮助\nShift 约束形状 · ⌘↩ 完成文字 · Esc 取消\n\n箭头与编号\nE 拖动绘制箭头，Shift 约束角度。N 单击依次放置编号；撤销后自动补号，清空后从 1 开始。颜色随画笔，大小随字号。\n\n聚光框\nS 拖动框选，周围压暗；V 操作下方页面，聚光保留。Esc 或 C 关闭聚光，收起时隐藏、展开恢复。无需读取屏幕，框内画面实时显示。聚光不计入笔迹撤销历史。\n\n颜色\n点击文字旁的色块单独调色，适用于输入和粘贴。已有批注保持原色。精确颜色中可输入 RGB / HEX，回车应用。\n\n直尺\n拖动测量距离。px 为逻辑点 × 屏幕倍率，不是网页 CSS px。\n\n吸色\n系统放大镜，单击后显示 RGB，Esc 取消。结果菜单可复制 RGB、HEX 或用于画笔及文字，悬停看 HEX。普通吸色无需录屏权限。\n\n框选配对（macOS 15.2+）\n吸色后框选，匹配颜色保留亮度，其余压暗。需屏幕读取授权，仅读取一次选区，不保存、不上传。容差仅重算快照；Esc、右键、关闭或切换应用结束高亮。\n\n仅展开工具条不接管键盘。绘图激活后快捷键生效；输入文字时字母正常输入。"
            text.string = "画笔模式\n样式面板中选择永久 / 临时画笔。临时轨迹逐段淡出，每段最多停留 5 秒；Esc 或 C 清除，不进入撤销记录。仅自由画笔受影响。\n\n" + text.string
            text.font = .systemFont(ofSize: 12)
            text.textColor = .labelColor
            scroll.documentView = text
            view.addSubview(scroll)
            helpPanel = panel
        }
        helpPanel.level = NSWindow.Level(rawValue: palette.level.rawValue + 1)
        helpPanel.center()
        NSApp.activate(ignoringOtherApps: true)
        helpPanel.makeKeyAndOrderFront(nil)
    }

    func setStrokeColor(_ color: NSColor) {
        guard let rgb = RGBValue(color) else { return }
        canvas.strokeColor = NSColor(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255,
                                    blue: CGFloat(rgb.b) / 255, alpha: 1)
        styleDefaults.set([rgb.r, rgb.g, rgb.b], forKey: "inkRGB")
        for (field, value) in zip(strokeRGBFields, [rgb.r, rgb.g, rgb.b]) { field.stringValue = String(value) }
        colorMessage.stringValue = ""
        colorMessage.isHidden = true
        syncColorControls()
        refreshStyleSize()
        updateButtons()
    }

    @objc func applyRGB() {
        let values = strokeRGBFields.compactMap { Int($0.stringValue.trimmingCharacters(in: .whitespaces)) }
        guard values.count == 3, values.allSatisfy({ (0...255).contains($0) }) else {
            colorMessage.stringValue = "请输入 0–255 的整数，颜色未更改"
            colorMessage.isHidden = false
            refreshStyleSize()
            return
        }
        setStrokeColor(NSColor(srgbRed: CGFloat(values[0]) / 255, green: CGFloat(values[1]) / 255,
                               blue: CGFloat(values[2]) / 255, alpha: 1))
    }

    @objc func selectPreset(_ sender: NSButton) {
        let colors: [NSColor] = [canvas.red, .systemBlue, .systemGreen, .black, .white]
        guard colors.indices.contains(sender.tag) else { return }
        setStrokeColor(colors[sender.tag])
    }

    @objc func startRuler() {
        stylePopover.performClose(nil)
        select(.ruler)
    }

    @discardableResult func recordSample(_ color: NSColor?) -> Bool {
        guard let color, let rgb = RGBValue(color) else { return false }
        sampledColor = color
        sampledRGB = rgb
        sampleResult.stringValue = rgb.text
        sampleResult.toolTip = rgb.hex
        sampleRow.isHidden = false
        matchButton.isHidden = false
        matchMessage.isHidden = true
        permissionControls.isHidden = true
        copyRGBItem.isEnabled = true
        useSampleItem.isEnabled = true
        refreshStyleSize()
        return true
    }

    @objc func copyHex() {
        guard let rgb = sampledRGB else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rgb.hex, forType: .string)
    }

    @objc func copyRGB() {
        guard let rgb = sampledRGB else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rgb.text, forType: .string)
    }

    @objc func useSampleText() {
        if let sampledColor { setTextInk(sampledColor) }
    }

    @objc func useSampleColor() {
        guard let color = sampledColor else { return }
        setStrokeColor(color)
    }

    @objc func sampleScreenColor() {
        guard !isSampling else { return }
        let wasVisible = prepareSampling()
        colorSampler.show { [weak self] color in
            self?.restoreAfterSampling(color, canvasWasVisible: wasVisible)
        }
    }

    func showMatchMessage(_ message: String) {
        matchMessage.stringValue = message
        matchMessage.isHidden = false
        refreshStyleSize()
    }

    @objc func openCaptureSettings() {
        guard !isSampling else { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    @objc func startColorMatch() {
        guard !isSampling, let rgb = sampledRGB else { return }
        guard #available(macOS 15.2, *) else {
            showMatchMessage("区域配对需要 macOS 15.2 或更新版本。"); return
        }
        matchMessage.isHidden = true
        permissionControls.isHidden = true
        let wasVisible = prepareSampling()
        edgePanel?.orderOut(nil)
        regionMatch.begin(target: rgb) { [weak self] error in
            guard let self else { return }
            self.restoreAfterSampling(nil, canvasWasVisible: wasVisible)
            if let error {
                self.permissionControls.isHidden = !self.regionMatch.captureDenied
                self.showMatchMessage(error)
            }
        }
    }

    func prepareSampling() -> Bool {
        canvas.commitText()
        canvas.finishTemporaryStroke()
        canvas.draft = nil
        canvas.cancelSpotlightDrag()
        canvas.measuring = false
        let canvasWasVisible = drawingWindow.isVisible
        isSampling = true
        stylePopover.performClose(nil)
        helpPanel?.orderOut(nil)
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        drawingWindow.orderOut(nil)
        palette.orderOut(nil)
        return canvasWasVisible
    }

    func restoreAfterSampling(_ color: NSColor?, canvasWasVisible: Bool) {
        isSampling = false
        recordSample(color)
        toolsBody.isHidden = false
        advancedBody.isHidden = true
        advancedToggle.title = "› 精确颜色"
        toolsToggle.title = "⌄ 更多工具"
        guard !isCollapsed else { updateEdgeEntry(); return }
        if NSApp.isActive {
            if canvasWasVisible { drawingWindow.orderFrontRegardless() }
            showStyles()
        } else {
            if interactingWithDesktop && canvasWasVisible { drawingWindow.orderFrontRegardless() }
            keepPaletteVisible()
        }
    }

    func updateWindowLevels() {
        guard let drawingWindow, let palette else { return }
        // isFloatingPanel can reset a panel's level: set the explicit level last.
        drawingWindow.level = canvas.whiteboard ? .normal : .floating
        palette.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    }

    func keepPaletteVisible() {
        guard !isSampling, !isCollapsed, let palette else { return }
        updateWindowLevels()
        palette.orderFrontRegardless()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if notification.object as? NSWindow === drawingWindow { keepPaletteVisible() }
    }

    @objc func showStyles() {
        if stylePopover.isShown { stylePopover.performClose(nil); return }
        refreshStyleSize()
        showPalette()
        stylePopover.show(relativeTo: styleButton.bounds, of: styleButton, preferredEdge: .maxX)
    }

    private var statusReset: DispatchWorkItem?
    func showStatus(_ message: String) {
        statusReset?.cancel()
        status.toolTip = message
        if message.contains("剪贴板没有") { status.stringValue = "无文字" }
        else if message.contains("已粘贴") { status.stringValue = "已贴文字" }
        else if message.contains("已清空") { status.stringValue = "已清空" }
        else if message.contains("输入中") { status.stringValue = "输入中" }
        else {
            status.stringValue = shortToolStatus
            return
        }
        let reset = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.status.stringValue = self.shortToolStatus
            self.status.toolTip = self.shortToolStatus
        }
        statusReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: reset)
    }

    var shortToolStatus: String {
        if canvas.tool == .pen && canvas.penMode == .temporary { return "临时笔" }
        if canvas.tool == .pointer { return "选择" }
        if canvas.tool == .number { return "编号 \(canvas.nextNumber)" }
        if canvas.tool == .ruler { return "直尺" }
        return canvas.tool.title
    }

    func addWide(_ view: NSView, to stack: NSStackView, height: CGFloat? = nil) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        if let height { view.heightAnchor.constraint(equalToConstant: height).isActive = true }
    }

    func focusCanvas(keepKeyboard: Bool = false) {
        guard !isSampling else { return }
        rememberPreviousApplication()
        isCollapsed = false
        updateEdgeEntry()
        if canvas.tool == .pointer && !canvas.whiteboard {
            if !keepKeyboard { setDesktopInteraction(true); return }
            interactingWithDesktop = true
            drawingWindow.ignoresMouseEvents = true
        } else {
            setDesktopInteraction(false)
        }
        NSApp.activate(ignoringOtherApps: true)
        drawingWindow.makeKeyAndOrderFront(nil)
        drawingWindow.makeFirstResponder(canvas)
        keepPaletteVisible()
    }

    func updateButtons() {
        syncBoardBackgroundControls()
        penModePicker?.selectedSegment = canvas.penMode == .permanent ? 0 : 1
        for b in toolButtons {
            b.state = b.tag == canvas.tool.rawValue ? .on : .off
            if b.tag == Tool.number.rawValue {
                b.toolTip = "编号（N）：单击放置 \(canvas.nextNumber)；撤销后自动补号，清空后从 1 开始"
            }
            if b.tag == Tool.pen.rawValue {
                b.toolTip = "\(canvas.penMode.title)（A）" + (canvas.penMode == .temporary ? "：轨迹逐段淡出，最多停留 5 秒" : "：笔迹保留至清空或退出")
                b.setAccessibilityLabel("\(canvas.penMode.title) A")
            }
            b.needsDisplay = true
        }
        status?.stringValue = shortToolStatus
        undoButton?.isEnabled = !canvas.undoSteps.isEmpty
        redoButton?.isEnabled = !canvas.redoSteps.isEmpty
        widthSlider?.doubleValue = Double(canvas.lineWidth)
        widthValue?.stringValue = "\(Int(canvas.lineWidth))"
        strokePreview?.width = canvas.lineWidth
        styleButton?.toolTip = "样式和工具：白板 / 黑板、颜色、线宽 \(Int(canvas.lineWidth)) pt、字号 \(Int(canvas.fontSize)) pt、像素直尺、RGB 取色"
        styleButton?.setAccessibilityLabel("样式和工具：白板 / 黑板、颜色、线宽、字号、像素直尺、RGB 取色")
        styleButton?.ink = canvas.strokeColor
    }

    func select(_ tool: Tool) {
        canvas.commitText()
        canvas.tool = tool
        updateButtons()
        showStatus(tool.title)
        if tool == .pointer {
            if canvas.whiteboard { focusCanvas() }
            else { setDesktopInteraction(true) }
        } else { focusCanvas() }
    }

    @objc func changeTool(_ sender: NSButton) { select(Tool(rawValue: sender.tag)!) }
    func loadBoardBackground() {
        canvas.boardBackground = BoardBackground(rawValue: styleDefaults.string(forKey: "boardBackground") ?? "") ?? .white
    }

    func syncBoardBackgroundControls() {
        let background = canvas.boardBackground
        mode?.setLabel(background.shortTitle, forSegment: 0)
        mode?.setAccessibilityLabel("画布模式：\(background.title)或透明")
        mode?.toolTip = "\(background.title)：\(background == .white ? "白色" : "黑色")背景；透明：在桌面上批注，选择 V 可操作其他应用。"
        boardBackgroundPicker?.selectItem(at: background == .white ? 0 : 1)
    }

    @objc func changeBoardBackground(_ sender: NSPopUpButton) {
        guard BoardBackground.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        canvas.boardBackground = BoardBackground.allCases[sender.indexOfSelectedItem]
        styleDefaults.set(canvas.boardBackground.rawValue, forKey: "boardBackground")
        updateButtons()
    }

    @objc func changePenMode(_ sender: NSSegmentedControl) {
        guard PenMode.allCases.indices.contains(sender.selectedSegment) else { return }
        canvas.penMode = PenMode.allCases[sender.selectedSegment]
        styleDefaults.set(canvas.penMode.rawValue, forKey: "penMode")
        updateButtons()
    }

    @objc func changeMode() {
        canvas.commitText()
        canvas.whiteboard = mode.selectedSegment == 0
        showStatus(canvas.whiteboard ? canvas.boardBackground.title : "透明画布")
        if canvas.whiteboard { focusCanvas() }
        else { setDesktopInteraction(true) }
    }
    func setDesktopInteraction(_ enabled: Bool) {
        updateWindowLevels()
        interactingWithDesktop = enabled && !canvas.whiteboard
        drawingWindow.ignoresMouseEvents = interactingWithDesktop
        palette.hidesOnDeactivate = false
        if interactingWithDesktop {
            canvas.tool = .pointer
            canvas.commitText()
            canvas.draft = nil
            canvas.needsDisplay = true
            if !isCollapsed {
                drawingWindow.orderFrontRegardless()
                palette.orderFrontRegardless()
            }
            returnToPreviousApplication()
        }
        updateButtons()
        showStatus(interactingWithDesktop ? "点击穿透 · 网页可正常点击、滚动" : "批注中")
    }
    @objc func toggleMode() {
        mode.selectedSegment = canvas.whiteboard ? 1 : 0
        changeMode()
    }
    @objc func showPalette() {
        guard !isSampling else { return }
        rememberPreviousApplication()
        if isCollapsed { expand() }
        updateWindowLevels()
        NSApp.activate(ignoringOtherApps: true)
        palette.makeKeyAndOrderFront(nil)
    }
    @objc func changeWidth(_ sender: NSSegmentedControl) {
        canvas.lineWidth = [2, 4, 8][sender.selectedSegment]
        updateButtons()
        if !stylePopover.isShown { focusCanvas() }
    }
    @objc func changeFont(_ sender: NSPopUpButton) {
        canvas.commitText()
        guard Self.fontSizes.indices.contains(sender.indexOfSelectedItem) else { return }
        canvas.fontSize = Self.fontSizes[sender.indexOfSelectedItem]
        styleDefaults.set(Int(canvas.fontSize), forKey: "textSize")
        updateButtons()
        if !stylePopover.isShown { focusCanvas() }
    }
    @objc func undoDrawing() { canvas.undoAction(); focusCanvas() }
    @objc func redoDrawing() { canvas.redoAction(); focusCanvas() }
    @objc func clearDrawing() {
        if stylePopover.isShown { stylePopover.performClose(nil) }
        let undoable = canvas.clear()
        updateButtons()
        focusCanvas(keepKeyboard: true)
        showStatus(undoable ? "已清空 · ⌘Z 可撤销" : "已清空")
    }
    @objc func pasteText() { canvas.commitText(); canvas.pasteText(); focusCanvas() }
    @objc func exitApp() {
        regionMatch.finish(notify: false)
        canvas.clearTemporaryInk()
        isCollapsed = true
        canvas.cancelText()
        canvas.marks.removeAll()
        canvas.undoSteps.removeAll()
        canvas.redoSteps.removeAll()
        canvas.draft = nil
        canvas.display()
        drawingWindow.orderOut(nil)
        palette.orderOut(nil)
        edgePanel?.orderOut(nil)
        NSApp.terminate(nil)
    }
    @objc func showAbout() {
        guard !isSampling else { return }
        rememberPreviousApplication()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "简笔白板",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            .credits: NSAttributedString(string: "画笔 · 箭头 · 编号 · 聚光框 · 等宽文字\nZ 粘贴文字，C 清空，X 清空并退出。\n本地运行，不联网，不要求辅助功能权限。\n原生吸色与聚光框无需录屏权限；区域配对需授权，仅读取一次选区，不保存、不上传。")
        ])
    }

    func handleKey(_ event: NSEvent) -> NSEvent? {
        routeKey(event, window: NSApp.keyWindow)
    }

    func routeKey(_ event: NSEvent, window: NSWindow?) -> NSEvent? {
        guard !isSampling, !isCollapsed else { return event }
        guard window === drawingWindow || window === palette else { return event }
        // Text responders retain normal letters, cut/paste, undo, and IME composition.
        if window?.firstResponder is NSTextView { return event }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods.contains(.command) {
            if mods.contains(.option) || mods.contains(.control) { return event }
            if event.keyCode == 6 { // ANSI Z, independent of the current input method.
                mods.contains(.shift) ? canvas.redoAction() : canvas.undoAction()
                return nil
            }
            if event.keyCode == 9 { pasteText(); return nil } // Cmd V
            return event
        }
        if mods.contains(.option) || mods.contains(.control) { return event }
        if event.characters == "?" { showHelp(); return nil }
        if event.isARepeat { return event }
        switch event.keyCode {
        case 8: clearDrawing(); return nil // C; text input and Cmd-C are handled above.
        case 7: exitApp(); return nil // X
        case 6: pasteText(); return nil // Z
        case 0: select(.pen); return nil // A
        case 12: select(.line); return nil // Q
        case 13: select(.rectangle); return nil // W
        case 14: select(.arrow); return nil // E
        case 45: select(.number); return nil // N
        case 1: select(.spotlight); return nil // S
        case 17: select(.text); return nil
        case 9: select(.pointer); return nil
        case 53:
            if canvas.draft == nil && canvas.spotlight == nil && canvas.measurement == nil &&
                !canvas.temporaryStrokeActive && canvas.temporaryInk?.hasInk != true {
                select(.pointer)
                return nil
            }
            canvas.draft = nil
            canvas.clearTemporaryInk()
            canvas.clearMeasurement()
            canvas.clearSpotlight()
            updateButtons()
            return nil
        default: return event
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard !isSampling, !isCollapsed else { return }
        // Switching apps restores normal desktop interaction without losing drawings.
        canvas.draft = nil
        canvas.finishTemporaryStroke()
        canvas.cancelSpotlightDrag()
        canvas.measuring = false
        if !canvas.whiteboard {
            // Leaving drawing mode must never leave an invisible click-blocking layer.
            canvas.commitText()
            setDesktopInteraction(true)
            return
        }
        drawingWindow.orderOut(nil)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard drawingWindow != nil, palette != nil, !isSampling, !isCollapsed else { return }
        updateWindowLevels()
        if interactingWithDesktop {
            drawingWindow.orderFrontRegardless()
            palette.orderFrontRegardless()
            return
        }
        drawingWindow.makeKeyAndOrderFront(nil)
        keepPaletteVisible()
        drawingWindow.makeFirstResponder(canvas.editor ?? canvas)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if regionMatch.active { regionMatch.resume(); return true }
        if isSampling { return true }
        expand()
        return true
    }
    @objc func screenChanged() {
        if regionMatch.active { regionMatch.finish() }
        if isSampling { return }
        guard let screen = drawingWindow.screen ?? NSScreen.main else { return }
        drawingWindow.setFrame(screen.visibleFrame, display: true)
        placePalette(in: screen.visibleFrame)
        edgePanel?.setFrameOrigin(edgeEntryOrigin(visibleFrame: screen.visibleFrame))
        canvas.clearMeasurement()
        canvas.clearSpotlight()
        canvas.clearTemporaryInk()
        keepPaletteVisible()
        updateEdgeEntry()
    }
    func applicationWillTerminate(_ notification: Notification) {
        regionMatch.finish(notify: false)
        canvas?.clearTemporaryInk()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
    }
}

let app = NSApplication.shared
#if REGRESSION_TESTS
runRegressionTests()
#else
let delegate = AppDelegate()
app.delegate = delegate
app.run()
#endif
