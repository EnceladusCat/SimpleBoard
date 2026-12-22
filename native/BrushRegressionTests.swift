import AppKit

func runBrushRegressionTests() {
    func sampleBrush(stepTime: TimeInterval) -> BrushStroke {
        var brush = BrushStroke(point: CGPoint(x: 10, y: 40), time: 0, width: 10)
        for index in 1...100 { brush.append(CGPoint(x: 10 + index, y: 40), at: Double(index) * stepTime) }
        return brush
    }
    var slow = sampleBrush(stepTime: 0.1)
    let fast = sampleBrush(stepTime: 0.001)
    let slowPeak = slow.allPieces.flatMap(\.nodes).map(\.radius).max()!
    let fastPeak = fast.allPieces.flatMap(\.nodes).map(\.radius).max()!
    precondition(slowPeak > fastPeak + 0.3, "Slow handwriting should be thicker than a fast sweep")
    slow.finish()
    precondition(slow.pieces.last!.nodes.last!.radius < slowPeak * 0.3, "Release needs a tapered tip")
    let savedTip = slow.pieces.last!.bounds
    slow.finish()
    precondition(slow.pieces.last!.bounds == savedTip, "Repeated finalization must not reshape a finished stroke")

    for points in [[CGPoint(x: 10, y: 10)],
                   [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 80), CGPoint(x: 90, y: 10)],
                   [CGPoint(x: 10, y: 10), CGPoint(x: 70, y: 10), CGPoint(x: 10, y: 10)]] {
        let brush = BrushStroke(points: points, width: 8)
        precondition(!brush.bounds.isNull && !brush.bounds.isInfinite)
        for node in brush.allPieces.flatMap(\.nodes) {
            precondition(node.point.x.isFinite && node.point.y.isFinite && node.radius.isFinite && node.radius >= 0.18)
            precondition(hypot(node.tangent.x, node.tangent.y) > 0.99, "Taps and sharp reversals must have valid brush normals")
        }
        if points.count == 3 && points[1].y == 80 {
            let peak = brush.allPieces.flatMap(\.nodes).map { $0.point.y }.max()!
            precondition(peak > 50 && peak < 80, "A sparse corner must become a smooth curve, not a sharp polyline")
        }
    }

    var samples: [TimedInkPoint] = []
    for index in 0...180 {
        let t = Double(index) / 180
        samples.append(TimedInkPoint(point: CGPoint(x: 160 + 110 * sin(t * .pi * 2),
            y: 105 + 65 * sin(t * .pi * 4)), time: 99 + t))
    }
    var fading = TemporaryInkStroke(points: samples, color: .systemRed, width: 12)
    fading.finish()
    var previous: [UInt8]?
    var brightening = 0, maxJump = 0, firstVisible = 0, lastVisible = 0
    for frame in 0...300 {
        autoreleasepool {
            let now = 100 + Double(frame) / 60
            fading.prune(at: now)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 210,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 1280, bitsPerPixel: 32)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.current!.cgContext.clear(CGRect(x: 0, y: 0, width: 320, height: 210))
            fading.draw(at: now)
            NSGraphicsContext.restoreGraphicsState()
            let data = Array(UnsafeBufferPointer(start: rep.bitmapData!, count: rep.bytesPerRow * rep.pixelsHigh))
            let alphaOffset = rep.bitmapFormat.contains(.alphaFirst) ? 0 : 3
            var visible = 0
            for index in stride(from: alphaOffset, to: data.count, by: 4) {
                if data[index] > 0 { visible += 1 }
                if let previous {
                    let jump = Int(data[index]) - Int(previous[index])
                    if jump > 2 { brightening += 1; maxJump = max(maxJump, jump) }
                }
            }
            if frame == 0 { firstVisible = visible }
            lastVisible = visible
            previous = data
        }
    }
    precondition(firstVisible > 1000 && lastVisible == 0, "Fade regression must render real ink and reach complete transparency")
    precondition(brightening == 0, "Stationary ink must never brighten during fading: \(brightening) events, \(maxJump)/255 jump")

    let preview = Canvas(frame: NSRect(x: 0, y: 0, width: 640, height: 280))
    var gesture: [CGPoint] = []
    for index in 0...120 {
        let t = Double(index) / 120
        gesture.append(CGPoint(x: 35 + 565 * t, y: 100 + 32 * sin(t * .pi * 6)))
    }
    var brush = BrushStroke(point: gesture[0], time: 0, width: 10)
    for (index, point) in gesture.dropFirst().enumerated() { brush.append(point, at: Double(index + 1) / 120) }
    brush.finish()
    preview.marks = [Mark(tool: .text, points: [CGPoint(x: 24, y: 22)], text: "平滑曲线 · 速度粗细 · 自然收笔", fontSize: 18, color: .black),
                    Mark(tool: .pen, points: gesture, width: 10, color: .systemRed, brush: brush)]
    let flourish = [CGPoint(x: 40, y: 220), CGPoint(x: 90, y: 168), CGPoint(x: 130, y: 232),
                    CGPoint(x: 195, y: 162), CGPoint(x: 245, y: 232), CGPoint(x: 330, y: 180),
                    CGPoint(x: 430, y: 222), CGPoint(x: 585, y: 178)]
    preview.marks.append(Mark(tool: .pen, points: flourish, width: 8, color: .systemBlue))
    let image = preview.bitmapImageRepForCachingDisplay(in: preview.bounds)!
    preview.cacheDisplay(in: preview.bounds, to: image)
    try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/brush-natural-1.9.png"))
    print("PASS: smooth brush geometry, speed response, tapered tips, reversals and 301 fade frames with \(brightening) brightening events")
}
