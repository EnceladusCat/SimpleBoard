import AppKit

struct BrushNode {
    var point: CGPoint
    var radius: CGFloat
    var tangent: CGPoint
}

// Geometry is immutable once input commits it. Fade frames never regroup or
// reshape it, so crossings and round joins cannot pulse during opacity decay.
struct BrushPiece {
    let nodes: [BrushNode]
    let bornAt: TimeInterval
    let path: CGPath
    let bounds: CGRect

    init(nodes: [BrushNode], bornAt: TimeInterval) {
        self.nodes = nodes
        self.bornAt = bornAt
        let path = CGMutablePath()
        if nodes.count == 1, let node = nodes.first {
            path.addEllipse(in: CGRect(x: node.point.x - node.radius, y: node.point.y - node.radius,
                                       width: node.radius * 2, height: node.radius * 2))
        } else if let first = nodes.first, let last = nodes.last {
            func edge(_ node: BrushNode, side: CGFloat) -> CGPoint {
                CGPoint(x: node.point.x - node.tangent.y * node.radius * side,
                        y: node.point.y + node.tangent.x * node.radius * side)
            }
            path.move(to: edge(first, side: 1))
            for node in nodes.dropFirst() { path.addLine(to: edge(node, side: 1)) }
            let endAngle = atan2(last.tangent.y, last.tangent.x)
            path.addArc(center: last.point, radius: last.radius, startAngle: endAngle + .pi / 2,
                        endAngle: endAngle - .pi / 2, clockwise: true)
            for node in nodes.dropLast().reversed() { path.addLine(to: edge(node, side: -1)) }
            let startAngle = atan2(first.tangent.y, first.tangent.x)
            path.addArc(center: first.point, radius: first.radius, startAngle: startAngle - .pi / 2,
                        endAngle: startAngle + .pi / 2, clockwise: true)
            path.closeSubpath()
        }
        self.path = path
        bounds = path.boundingBoxOfPath.insetBy(dx: -1, dy: -1)
    }
}

private struct BrushSample {
    var point: CGPoint
    var radius: CGFloat
    var time: TimeInterval

    func midpoint(_ other: BrushSample) -> BrushSample {
        BrushSample(point: CGPoint(x: (point.x + other.point.x) / 2, y: (point.y + other.point.y) / 2),
                    radius: (radius + other.radius) / 2, time: (time + other.time) / 2)
    }
}

struct BrushStroke {
    let width: CGFloat
    private(set) var pieces: [BrushPiece] = []
    private(set) var provisional: BrushPiece?
    private var previous: BrushSample?
    private var last: BrushSample?
    private var travelled: CGFloat = 0
    private(set) var finished = false

    init(point: CGPoint, time: TimeInterval, width: CGFloat) {
        self.width = width
        let sample = BrushSample(point: point, radius: max(0.35, width * 0.30), time: time)
        last = sample
        provisional = BrushPiece(nodes: [BrushNode(point: point, radius: sample.radius, tangent: CGPoint(x: 1, y: 0))], bornAt: time)
    }

    init(points: [CGPoint], width: CGFloat) {
        self.init(point: points.first ?? .zero, time: 0, width: width)
        for (index, point) in points.dropFirst().enumerated() { append(point, at: Double(index + 1) / 120) }
        finish()
    }

    var allPieces: [BrushPiece] { pieces + (provisional.map { [$0] } ?? []) }
    var bounds: CGRect { allPieces.reduce(.null) { $0.union($1.bounds) } }

    mutating func append(_ point: CGPoint, at time: TimeInterval) {
        guard !finished, let last else { return }
        let distance = hypot(point.x - last.point.x, point.y - last.point.y)
        guard distance >= 0.25 else { return }
        let elapsed = max(1.0 / 240, time - last.time)
        let speed = distance / elapsed
        travelled += distance
        let velocityWidth = 0.62 + 0.48 / (1 + speed / 550)
        let entrance = min(1, 0.6 + travelled / max(12, width * 3) * 0.4)
        let target = max(0.35, width * 0.5 * velocityWidth * entrance)
        let sample = BrushSample(point: point, radius: last.radius * 0.68 + target * 0.32, time: max(last.time, time))
        let middle = last.midpoint(sample)
        if let previous {
            pieces.append(Self.quadratic(from: previous.midpoint(last), control: last, to: middle))
        } else {
            pieces.append(Self.quadratic(from: last, control: last, to: middle))
        }
        provisional = Self.quadratic(from: middle, control: sample, to: sample)
        previous = last
        self.last = sample
    }

    mutating func finish() {
        guard !finished else { return }
        finished = true
        if let provisional { pieces.append(provisional) }
        provisional = nil
        guard travelled > 2 else { return }
        // Taper over a physical distance, not merely over the last input event.
        // Once released these replacement pieces stay fixed for the entire fade.
        let taperLength = min(travelled * 0.55, max(9, width * 3))
        var distanceFromEnd: CGFloat = 0
        for index in pieces.indices.reversed() {
            var nodes = pieces[index].nodes
            for j in nodes.indices.reversed() {
                if j + 1 < nodes.count {
                    distanceFromEnd += hypot(nodes[j + 1].point.x - nodes[j].point.x,
                                             nodes[j + 1].point.y - nodes[j].point.y)
                }
                let t = min(1, distanceFromEnd / max(0.001, taperLength))
                let profile = t * t * (3 - 2 * t)
                nodes[j].radius = max(0.18, nodes[j].radius * (0.13 + 0.87 * profile))
            }
            pieces[index] = BrushPiece(nodes: nodes, bornAt: pieces[index].bornAt)
            if distanceFromEnd >= taperLength { break }
        }
    }

    mutating func prune(before cutoff: TimeInterval) {
        pieces.removeAll { $0.bornAt <= cutoff }
        if let provisional, provisional.bornAt <= cutoff { self.provisional = nil }
        // Only the last two input samples are retained for ongoing smoothing.
        if let last, last.time <= cutoff { previous = nil; self.last = nil }
    }

    mutating func resume(at point: CGPoint, time: TimeInterval) {
        // A mouse held still past expiry starts a new local tail when it moves.
        guard !finished, last == nil else { append(point, at: time); return }
        let sample = BrushSample(point: point, radius: max(0.35, width * 0.30), time: time)
        last = sample
        previous = nil
        travelled = 0
        provisional = BrushPiece(nodes: [BrushNode(point: point, radius: sample.radius, tangent: CGPoint(x: 1, y: 0))], bornAt: time)
    }

    func draw(color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setFillColor(color.cgColor)
        context.beginPath()
        for piece in allPieces { context.addPath(piece.path) }
        context.fillPath(using: .winding)
        context.restoreGState()
    }

    private static func quadratic(from start: BrushSample, control: BrushSample, to end: BrushSample) -> BrushPiece {
        let length = hypot(control.point.x - start.point.x, control.point.y - start.point.y) +
            hypot(end.point.x - control.point.x, end.point.y - control.point.y)
        let steps = max(2, min(512, Int(ceil(length / 1.2))))
        var nodes: [BrushNode] = []
        nodes.reserveCapacity(steps + 1)
        for index in 0...steps {
            let t = CGFloat(index) / CGFloat(steps), s = 1 - t
            let point = CGPoint(x: s * s * start.point.x + 2 * s * t * control.point.x + t * t * end.point.x,
                                y: s * s * start.point.y + 2 * s * t * control.point.y + t * t * end.point.y)
            var dx = s * (control.point.x - start.point.x) + t * (end.point.x - control.point.x)
            var dy = s * (control.point.y - start.point.y) + t * (end.point.y - control.point.y)
            if hypot(dx, dy) < 0.0001 { dx = end.point.x - start.point.x; dy = end.point.y - start.point.y }
            if hypot(dx, dy) < 0.0001 { dx = control.point.x - start.point.x; dy = control.point.y - start.point.y }
            if hypot(dx, dy) < 0.0001 { dx = 1; dy = 0 }
            let magnitude = max(0.0001, hypot(dx, dy))
            let radius = s * s * start.radius + 2 * s * t * control.radius + t * t * end.radius
            nodes.append(BrushNode(point: point, radius: radius, tangent: CGPoint(x: dx / magnitude, y: dy / magnitude)))
        }
        return BrushPiece(nodes: nodes, bornAt: start.time)
    }
}
