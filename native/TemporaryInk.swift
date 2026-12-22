import AppKit

enum PenMode: String, CaseIterable {
    case permanent, temporary
    var title: String { self == .permanent ? "永久画笔" : "临时画笔" }
}

struct TimedInkPoint {
    var point: CGPoint
    var time: TimeInterval
}

struct TemporaryInkStroke {
    static let lifetime: TimeInterval = 5
    var points: [TimedInkPoint]
    let color: NSColor
    let width: CGFloat
    private(set) var brush: BrushStroke

    init(points: [TimedInkPoint], color: NSColor, width: CGFloat) {
        self.points = points
        self.color = color
        self.width = width
        brush = BrushStroke(point: points.first?.point ?? .zero, time: points.first?.time ?? 0, width: width)
        for sample in points.dropFirst() { brush.append(sample.point, at: sample.time) }
    }

    static func opacity(drawnAt time: TimeInterval, now: TimeInterval) -> CGFloat {
        let remaining = CGFloat(max(0, min(1, 1 - (now - time) / lifetime)))
        return remaining * remaining * (3 - 2 * remaining)
    }

    var bounds: CGRect {
        brush.bounds
    }

    mutating func append(_ point: CGPoint, at time: TimeInterval) {
        guard let previous = points.last else {
            points.append(TimedInkPoint(point: point, time: time))
            brush.resume(at: point, time: time)
            return
        }
        let distance = hypot(point.x - previous.point.x, point.y - previous.point.y)
        guard distance >= 0.25 else { return } // Holding still or releasing cannot refresh old ink.
        let endTime = max(previous.time, time)
        // Fill sparse input samples while keeping committed geometry fixed.
        let steps = Int(min(240, max(1, max(ceil(distance / 6), ceil((endTime - previous.time) * 30)))))
        for step in 1...steps {
            let fraction = CGFloat(step) / CGFloat(steps)
            let sample = TimedInkPoint(
                point: CGPoint(x: previous.point.x + (point.x - previous.point.x) * fraction,
                               y: previous.point.y + (point.y - previous.point.y) * fraction),
                time: previous.time + (endTime - previous.time) * Double(fraction))
            points.append(sample)
            brush.append(sample.point, at: sample.time)
        }
    }

    mutating func finish() { brush.finish() }

    mutating func prune(at now: TimeInterval) {
        let cutoff = now - Self.lifetime
        brush.prune(before: cutoff)
        guard let last = points.last else { return }
        guard last.time > cutoff else { points.removeAll(keepingCapacity: true); return }
        guard let firstVisible = points.firstIndex(where: { $0.time > cutoff }), firstVisible > 0 else { return }
        // Retain the exact clipped start of a segment that straddles five seconds.
        points.removeFirst(firstVisible - 1)
        let first = points[0], next = points[1]
        let fraction = CGFloat((cutoff - first.time) / (next.time - first.time))
        points[0] = TimedInkPoint(point: CGPoint(x: first.point.x + (next.point.x - first.point.x) * fraction,
                                               y: first.point.y + (next.point.y - first.point.y) * fraction), time: cutoff)
    }

    func draw(at now: TimeInterval) {
        guard let last = points.last, now - last.time < Self.lifetime,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds.integral.intersection(context.boundingBoxOfClipPath.integral)
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let transform = context.ctm
        let desiredScale = max(1, min(3, hypot(transform.a, transform.b)))
        let scale = min(desiredScale, sqrt(16_000_000 / (rect.width * rect.height)))
        let w = max(1, Int(ceil(rect.width * scale))), h = max(1, Int(ceil(rect.height * scale)))
        guard let maskContext = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        maskContext.setFillColor(gray: 0, alpha: 1)
        maskContext.fill(CGRect(x: 0, y: 0, width: w, height: h))
        maskContext.scaleBy(x: CGFloat(w) / rect.width, y: CGFloat(h) / rect.height)
        maskContext.translateBy(x: -rect.minX, y: -rect.minY)
        // Max coverage in an opaque grayscale mask prevents overlapping joins
        // from adding opacity. Every fixed pixel can only fade, never brighten.
        maskContext.setBlendMode(.lighten)
        for piece in brush.allPieces {
            let opacity = Self.opacity(drawnAt: piece.bornAt, now: now)
            guard opacity > 0, piece.bounds.intersects(rect) else { continue }
            maskContext.setFillColor(gray: opacity, alpha: 1)
            maskContext.addPath(piece.path)
            maskContext.fillPath()
        }
        guard let coverage = maskContext.makeImage(), let provider = coverage.dataProvider else { return }
        let decode: [CGFloat] = [1, 0]
        let mask = decode.withUnsafeBufferPointer {
            CGImage(maskWidth: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8,
                    bytesPerRow: coverage.bytesPerRow, provider: provider, decode: $0.baseAddress, shouldInterpolate: false)
        }
        guard let mask else { return }
        context.saveGState()
        context.clip(to: rect, mask: mask)
        context.setFillColor(color.cgColor)
        context.fill(rect)
        context.restoreGState()
    }
}

final class TemporaryInkView: NSView {
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private(set) var strokes: [TemporaryInkStroke] = []
    private(set) var currentStroke: TemporaryInkStroke?
    private var lastInputPoint: CGPoint?
    private var timer: Timer?
    var hasInk: Bool { currentStroke?.points.isEmpty == false || !strokes.isEmpty }
    var isAnimating: Bool { timer != nil }
    private var inkBounds: CGRect {
        strokes.reduce(currentStroke?.bounds ?? .null) { $0.union($1.bounds) }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.actions = ["contents": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.drawsAsynchronously = false
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { timer?.invalidate() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func begin(at point: CGPoint, color: NSColor, width: CGFloat) {
        end()
        tick()
        currentStroke = TemporaryInkStroke(points: [TimedInkPoint(point: point, time: clock())], color: color, width: width)
        lastInputPoint = point
        setNeedsDisplay(currentStroke!.bounds)
        startAnimation()
    }

    func append(_ point: CGPoint) {
        guard currentStroke != nil else { return }
        if let last = lastInputPoint, hypot(point.x - last.x, point.y - last.y) < 0.25 { return }
        let previous = currentStroke!.bounds
        currentStroke?.prune(at: clock())
        currentStroke?.append(point, at: clock())
        lastInputPoint = point
        setNeedsDisplay(previous.union(currentStroke!.bounds))
        startAnimation()
    }

    func end() {
        let previous = inkBounds
        if var stroke = currentStroke, !stroke.points.isEmpty {
            stroke.finish()
            strokes.append(stroke)
        }
        currentStroke = nil
        lastInputPoint = nil
        if !previous.isNull { setNeedsDisplay(previous.union(inkBounds)) }
        tick()
    }

    func clear() {
        let previous = inkBounds
        strokes.removeAll()
        currentStroke = nil
        lastInputPoint = nil
        timer?.invalidate(); timer = nil
        if !previous.isNull { setNeedsDisplay(previous) }
    }

    func tick() {
        let previous = inkBounds, now = clock()
        for index in strokes.indices { strokes[index].prune(at: now) }
        strokes.removeAll { $0.points.isEmpty }
        currentStroke?.prune(at: now)
        let dirty = previous.union(inkBounds)
        if !dirty.isNull { setNeedsDisplay(dirty) }
        if !hasInk { timer?.invalidate(); timer = nil }
    }

    private func startAnimation() {
        guard timer == nil, hasInk else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.003
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func draw(_ dirtyRect: NSRect) {
        // AppKit clears this nonopaque layer's backing store. Never clear the
        // supplied context: during view compositing it may contain the board.
        let now = clock()
        for stroke in strokes where stroke.bounds.intersects(dirtyRect) { stroke.draw(at: now) }
        currentStroke?.draw(at: now)
    }
}
