import AppKit
import ImageIO
import ScreenCaptureKit

private final class ActionCounter: NSObject {
    var count = 0
    @objc func clicked(_ sender: Any?) { count += 1 }
}

func runRegressionTests() {
    setbuf(stdout, nil)
    let icon = NSImage(contentsOfFile: "assets/AppIcon.icns")
    precondition(icon?.isValid == true, "The bundled application icon must decode on macOS")
    let artwork = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: "assets/AppIcon.png")))!
    precondition(artwork.pixelsWide == 1024 && artwork.pixelsHigh == 1024 && artwork.hasAlpha)
    precondition(artwork.colorAt(x: 0, y: 0)!.alphaComponent == 0)
    print("PASS: macOS application icon and transparent 1024px artwork")
    NSApp.appearance = NSAppearance(named: .aqua)
    runBrushRegressionTests()
    let delegate = AppDelegate()
    let boardPreferenceDomain = "local.simpleboard.tests.board-background.\(UUID().uuidString)"
    let boardPreferences = UserDefaults(suiteName: boardPreferenceDomain)!
    defer { boardPreferences.removePersistentDomain(forName: boardPreferenceDomain) }
    delegate.styleDefaults = boardPreferences
    delegate.canvas = Canvas(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
    delegate.makePalette(visibleFrame: NSRect(x: 0, y: 0, width: 1280, height: 800))
    precondition(delegate.matchButton.isHidden, "Pairing is offered only after a color is sampled")
    delegate.drawingWindow = DrawingWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
                                            styleMask: [.borderless], backing: .buffered, defer: false)
    for whiteboard in [true, false, true, false, true] {
        delegate.canvas.whiteboard = whiteboard
        delegate.updateWindowLevels()
        precondition(delegate.palette.level.rawValue > delegate.drawingWindow.level.rawValue)
        precondition(delegate.drawingWindow.level == (whiteboard ? .normal : .floating))
    }
    precondition(delegate.styleButton.caption == "样式和工具" && delegate.styleButton.keyHint.isEmpty)
    print("PASS: toolbar stays at a higher window level in whiteboard and transparent modes")
    let root = delegate.palette.contentView!
    root.layoutSubtreeIfNeeded()

    let glass = root as! GlassSurface
    precondition(glass.material == .hudWindow && glass.blendingMode == .behindWindow)
    precondition(glass.state == .active && !delegate.palette.isOpaque)
    precondition(delegate.palette.backgroundColor == .clear && delegate.palette.alphaValue == 1)
    precondition(delegate.palette.titlebarAppearsTransparent)
    precondition(delegate.stylePopover.contentViewController?.view is GlassSurface)
    print("PASS: glass toolbar and styles; native backdrop blur; controls retain full opacity")

    let originalStyleSize = delegate.stylePopover.contentSize
    let originalRailSize = root.bounds.size
    let originalMarkCount = delegate.canvas.marks.count
    delegate.canvas.whiteboard = false
    delegate.mode.selectedSegment = 1
    delegate.boardBackgroundPicker.selectItem(at: 1)
    delegate.changeBoardBackground(delegate.boardBackgroundPicker)
    precondition(delegate.canvas.boardBackground == .black && !delegate.canvas.whiteboard,
                 "Setting blackboard background must not leave transparent mode")
    precondition(delegate.mode.label(forSegment: 0) == "黑" && delegate.mode.selectedSegment == 1)
    precondition(boardPreferences.string(forKey: "boardBackground") == "black")
    delegate.canvas.boardBackground = .white
    delegate.loadBoardBackground()
    precondition(delegate.canvas.boardBackground == .black, "The selected background must load from preferences")
    precondition(delegate.canvas.marks.count == originalMarkCount && root.bounds.size == originalRailSize)
    precondition(delegate.stylePopover.contentSize == originalStyleSize,
                 "Background picker must not enlarge the compact UI")
    let boardPreview = Canvas(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
    boardPreview.boardBackground = .black
    for opaque in [true, false] {
        boardPreview.whiteboard = opaque
        let rep = boardPreview.bitmapImageRepForCachingDisplay(in: boardPreview.bounds)!
        boardPreview.cacheDisplay(in: boardPreview.bounds, to: rep)
        let center = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)!
        precondition(opaque ? RGBValue(center)!.hex == "#000000" && center.alphaComponent > 0.99 : center.alphaComponent < 0.02,
                     "Blackboard must be black, while desktop annotation stays transparent")
    }
    delegate.boardBackgroundPicker.selectItem(at: 0)
    delegate.changeBoardBackground(delegate.boardBackgroundPicker)
    precondition(delegate.canvas.boardBackground == .white && delegate.mode.label(forSegment: 0) == "白")
    boardPreview.whiteboard = true
    boardPreview.boardBackground = .white
    let whiteRep = boardPreview.bitmapImageRepForCachingDisplay(in: boardPreview.bounds)!
    boardPreview.cacheDisplay(in: boardPreview.bounds, to: whiteRep)
    precondition(RGBValue(whiteRep.colorAt(x: whiteRep.pixelsWide / 2, y: whiteRep.pixelsHigh / 2)!)!.hex == "#FFFFFF")
    print("PASS: white/black backgrounds, transparent mode, saved preference and unchanged panel dimensions")

    delegate.penModePicker.selectedSegment = 1
    delegate.changePenMode(delegate.penModePicker)
    precondition(delegate.canvas.penMode == .temporary && boardPreferences.string(forKey: "penMode") == "temporary")
    precondition(delegate.shortToolStatus == "临时笔")
    delegate.penModePicker.selectedSegment = 0
    delegate.changePenMode(delegate.penModePicker)
    precondition(delegate.canvas.penMode == .permanent)

    func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
    let buttons = descendants(root).compactMap { $0 as? PaletteButton }
    print("Rail layout: \(root.bounds.size)")
    precondition(buttons.count == 14)
    precondition(root.bounds.width == 76 && root.bounds.height < 330,
                 "New tools must fit inside a substantially smaller rail")
    precondition(delegate.toolButtons.count == 8 && buttons.allSatisfy(\.iconOnly))
    for button in buttons {
        let rect = button.convert(button.bounds, to: root)
        precondition(rect.width >= 28 && rect.height >= 26 && root.bounds.contains(rect),
                     "Every icon needs a usable hit target inside the rail")
        precondition(!(button.toolTip ?? "").isEmpty && !(button.accessibilityLabel() ?? "").isEmpty,
                     "Names and actions remain discoverable without permanent labels")
    }
    let counter = ActionCounter()
    let clear = buttons.first { $0.caption == "清空" }!
    precondition(clear.keyHint == "C" && clear.action == #selector(AppDelegate.clearDrawing))
    clear.target = counter
    clear.action = #selector(ActionCounter.clicked(_:))
    for expected in 1...12 {
        clear.performClick(nil)
        precondition(counter.count == expected)
        precondition(!clear.isHighlighted && !clear.showsSelection)
    }
    let pen = buttons.first { $0.caption == "画笔" }!
    pen.target = counter
    pen.action = #selector(ActionCounter.clicked(_:))
    pen.state = .off
    pen.performClick(nil)
    precondition(pen.state == .on && pen.showsSelection)

    for button in buttons {
        let labels = button.subviews.compactMap { $0 as? NSTextField }
        precondition(labels.count == 2)
        for label in labels where !label.isHidden {
            precondition(!label.isEditable && !label.isSelectable && !label.drawsBackground)
            precondition(label.frame.minX >= 0 && label.frame.maxX <= button.bounds.width)
            let center = NSPoint(x: label.frame.midX, y: label.frame.midY)
            precondition(button.hitTest(button.convert(center, to: button.superview)) === button)
        }
    }
    print("PASS: clear fires once per click; tools retain selection; labels forward clicks")

    // Render the real palette, including all native labels, not just draw(_:).
    // Alternate tools, appearance, enabled state and hint text under optimization.
    for iteration in 0..<2000 {
        autoreleasepool {
            delegate.canvas.tool = Tool.allCases[iteration % Tool.allCases.count]
            delegate.canvas.lineWidth = [2, 4, 8][iteration % 3]
            delegate.canvas.fontSize = [18, 26, 36, 48, 64][iteration % 5]
            delegate.updateButtons()
            clear.isEnabled = iteration % 7 != 0
            clear.highlight(iteration % 3 == 0)
            if iteration % 100 == 0 {
                root.appearance = NSAppearance(named: iteration % 200 == 0 ? .aqua : .darkAqua)
            }
            root.layoutSubtreeIfNeeded()
            let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
            root.cacheDisplay(in: root.bounds, to: rep)
            precondition(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
        }
    }
    clear.isEnabled = true
    clear.highlight(false)
    root.appearance = NSAppearance(named: .darkAqua)
    delegate.canvas.tool = .pen
    delegate.updateButtons()
    let preview = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
    root.cacheDisplay(in: root.bounds, to: preview)
    try! preview.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/palette-1.9.png"))
    print("PASS: \(Int(root.bounds.width))×\(Int(root.bounds.height))pt rail, eight tools, accessible names and usable hit targets")
    print("PASS: 2,000 complete toolbar renders with tool, style, enabled and appearance changes")

    let canvas = delegate.canvas!
    canvas.append(Mark(tool: .pen, points: [CGPoint(x: 20, y: 20), CGPoint(x: 40, y: 40)]))
    canvas.tool = .pointer
    canvas.clear()
    precondition(canvas.marks.isEmpty)
    canvas.undoAction()
    precondition(canvas.marks.count == 1, "Undo must restore clear while in pointer mode")
    canvas.redoAction()
    precondition(canvas.marks.isEmpty)
    let mouse = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 30, y: 30),
                                  modifierFlags: [], timestamp: 0, windowNumber: 0,
                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    canvas.mouseDown(with: mouse)
    precondition(canvas.draft == nil, "Pointer must never begin a drawing")
    for tool in [Tool.pen, .line, .rectangle, .text] {
        canvas.append(Mark(tool: tool, points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80)],
                           text: "红色等宽文字 ABC 123\n第二行"))
    }
    for whiteboard in [true, false] {
        canvas.whiteboard = whiteboard
        for _ in 0..<100 {
            autoreleasepool {
                let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
                canvas.cacheDisplay(in: canvas.bounds, to: rep)
            }
        }
    }
    print("PASS: pointer, clear/undo/redo and 200 white/transparent canvas renders")

    let annotations = Canvas(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
    func mouseEvent(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
                    modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: annotations.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: modifiers,
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    annotations.tool = .number
    for expected in 1...12 {
        annotations.mouseDown(with: mouseEvent(.leftMouseDown, CGFloat(40 + expected * 30), 60))
        annotations.mouseUp(with: mouseEvent(.leftMouseUp, CGFloat(40 + expected * 30), 60))
        precondition(annotations.marks.last?.number == expected && annotations.nextNumber == expected + 1)
    }
    annotations.undoAction()
    precondition(annotations.nextNumber == 12)
    annotations.redoAction()
    precondition(annotations.nextNumber == 13)
    annotations.undoAction()
    annotations.mouseDown(with: mouseEvent(.leftMouseDown, 400, 100))
    precondition(annotations.marks.last?.number == 12 && annotations.redoSteps.isEmpty)
    annotations.clear()
    precondition(annotations.nextNumber == 1)
    annotations.undoAction()
    precondition(annotations.nextNumber == 13, "Undoing clear restores numbering with the drawings")
    precondition(Mark(tool: .number, points: [.zero], color: .white, number: 1).numberAttributes[.foregroundColor] as? NSColor == .black)

    for end in [CGPoint(x: 150, y: 50), CGPoint(x: 50, y: 150), CGPoint(x: -100, y: -30)] {
        let head = Mark.arrowHead(from: .zero, to: end, width: 4)!
        precondition(head[0] == end && head.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        let center = CGPoint(x: (head[1].x + head[2].x) / 2, y: (head[1].y + head[2].y) / 2)
        precondition(hypot(end.x - center.x, end.y - center.y) < hypot(end.x, end.y))
    }
    precondition(Mark.arrowHead(from: .zero, to: .zero, width: 12) == nil)
    annotations.tool = .arrow
    annotations.mouseDown(with: mouseEvent(.leftMouseDown, 30, 30))
    annotations.mouseDragged(with: mouseEvent(.leftMouseDragged, 150, 45, modifiers: .shift))
    annotations.mouseUp(with: mouseEvent(.leftMouseUp, 150, 45, modifiers: .shift))
    let arrow = annotations.marks.last!
    precondition(arrow.tool == .arrow && arrow.points.first!.y == arrow.points.last!.y,
                 "Arrows follow the existing Shift angle constraint")

    let savedCount = annotations.marks.count, savedHistory = annotations.undoSteps.count
    annotations.tool = .spotlight
    annotations.mouseDown(with: mouseEvent(.leftMouseDown, 300, 220))
    annotations.mouseUp(with: mouseEvent(.leftMouseUp, 100, 100))
    precondition(annotations.spotlight == CGRect(x: 100, y: 100, width: 200, height: 120))
    precondition(!annotations.isSpotlightDragging && annotations.marks.count == savedCount && annotations.undoSteps.count == savedHistory)
    let savedSpotlight = annotations.spotlight
    annotations.mouseDown(with: mouseEvent(.leftMouseDown, 40, 40))
    annotations.mouseUp(with: mouseEvent(.leftMouseUp, 40, 40))
    precondition(annotations.spotlight == savedSpotlight, "An accidental click cannot remove a spotlight")
    annotations.mouseDown(with: mouseEvent(.leftMouseDown, 20, 20))
    annotations.mouseDragged(with: mouseEvent(.leftMouseDragged, 600, 350))
    annotations.tool = .pointer
    precondition(annotations.spotlight == savedSpotlight && !annotations.isSpotlightDragging,
                 "Changing tools cancels an unfinished drag but keeps the completed spotlight")
    annotations.whiteboard = false
    annotations.marks = []
    let spotBitmap = annotations.bitmapImageRepForCachingDisplay(in: annotations.bounds)!
    annotations.cacheDisplay(in: annotations.bounds, to: spotBitmap)
    let pixelScale = CGFloat(spotBitmap.pixelsWide) / annotations.bounds.width
    let holeAlpha = spotBitmap.colorAt(x: Int(200 * pixelScale), y: Int(160 * pixelScale))!.alphaComponent
    let shadeAlpha = spotBitmap.colorAt(x: Int(500 * pixelScale), y: Int(300 * pixelScale))!.alphaComponent
    precondition(holeAlpha < 0.02 && shadeAlpha > 0.5, "Spotlight must leave a transparent hole, not a screenshot")
    try! spotBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/spotlight-1.9.png"))
    annotations.clear()
    precondition(annotations.spotlight == nil && annotations.nextNumber == 1)
    annotations.whiteboard = true
    annotations.append(Mark(tool: .arrow, points: [CGPoint(x: 95, y: 85), CGPoint(x: 260, y: 170)], color: .systemRed))
    annotations.append(Mark(tool: .number, points: [CGPoint(x: 85, y: 75)], color: .systemRed, number: 1))
    annotations.append(Mark(tool: .arrow, points: [CGPoint(x: 500, y: 290), CGPoint(x: 355, y: 225)], color: .systemBlue))
    annotations.append(Mark(tool: .number, points: [CGPoint(x: 515, y: 300)], color: .systemBlue, number: 12))
    let annotationBitmap = annotations.bitmapImageRepForCachingDisplay(in: annotations.bounds)!
    annotations.cacheDisplay(in: annotations.bounds, to: annotationBitmap)
    try! annotationBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/annotations-1.9.png"))
    print("PASS: automatic numbering, undo/redo/clear, contrasting badge text, arrow geometry and Shift, transparent spotlight and cancelled drags")

    let inkCanvas = Canvas(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
    var inkTime: TimeInterval = 100
    inkCanvas.inkClock = { inkTime }
    inkCanvas.penMode = .temporary
    func inkEvent(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: inkCanvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    inkCanvas.mouseDown(with: inkEvent(.leftMouseDown, 30, 50))
    inkTime = 101
    inkCanvas.mouseDragged(with: inkEvent(.leftMouseDragged, 90, 50))
    inkTime = 102
    inkCanvas.mouseUp(with: inkEvent(.leftMouseUp, 150, 50))
    let ink = inkCanvas.temporaryInk!
    precondition(inkCanvas.marks.isEmpty && inkCanvas.undoSteps.isEmpty && !inkCanvas.temporaryStrokeActive)
    precondition(ink.hasInk && ink.isAnimating && ink.strokes.count == 1)
    precondition(ink.hitTest(CGPoint(x: 30, y: 50)) == nil, "Animation cannot intercept drawing or desktop clicks")
    inkTime = 104
    ink.tick()
    let fadeRep = ink.bitmapImageRepForCachingDisplay(in: ink.bounds)!
    ink.cacheDisplay(in: ink.bounds, to: fadeRep)
    let inkScale = CGFloat(fadeRep.pixelsWide) / ink.bounds.width
    let tail = fadeRep.colorAt(x: Int(45 * inkScale), y: Int(50 * inkScale))!.alphaComponent
    let head = fadeRep.colorAt(x: Int(135 * inkScale), y: Int(50 * inkScale))!.alphaComponent
    precondition(tail > 0 && head > tail && head < 0.95, "Older parts must visibly fade before newer parts")
    let combinedRep = inkCanvas.bitmapImageRepForCachingDisplay(in: inkCanvas.bounds)!
    inkCanvas.cacheDisplay(in: inkCanvas.bounds, to: combinedRep)
    let combinedScale = CGFloat(combinedRep.pixelsWide) / inkCanvas.bounds.width
    let combinedHead = combinedRep.colorAt(x: Int(135 * combinedScale), y: Int(50 * combinedScale))!
    let combinedTail = combinedRep.colorAt(x: Int(45 * combinedScale), y: Int(50 * combinedScale))!
    precondition(combinedHead.alphaComponent > 0.99 && combinedTail.alphaComponent > 0.99 &&
                 RGBValue(combinedHead)!.g < RGBValue(combinedTail)!.g,
                 "Fading overlay must blend over the board without erasing its background")
    try! fadeRep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/temporary-pen-1.9.png"))
    inkTime = 105.5
    ink.tick()
    precondition(ink.strokes[0].points[0].time >= inkTime - 5, "Expired leading points must be clipped during the stroke")
    inkTime = 107
    ink.tick()
    precondition(!ink.hasInk && !ink.isAnimating, "Last point disappears at five seconds; idle animation must stop")

    inkTime = 200
    inkCanvas.mouseDown(with: inkEvent(.leftMouseDown, 30, 50))
    inkTime = 206
    ink.tick()
    precondition(!ink.hasInk && !ink.isAnimating && inkCanvas.temporaryStrokeActive)
    inkCanvas.mouseUp(with: inkEvent(.leftMouseUp, 30, 50))
    precondition(!ink.hasInk && !ink.isAnimating, "Releasing a stationary expired stroke must not create fresh ink")

    inkTime = 300
    inkCanvas.mouseDown(with: inkEvent(.leftMouseDown, 20, 50))
    for step in 1...8 {
        inkTime = 300 + Double(step)
        inkCanvas.mouseDragged(with: inkEvent(.leftMouseDragged, CGFloat(20 + step * 20), 50))
    }
    precondition(ink.currentStroke!.points.first!.time >= inkTime - 5,
                 "A long held drag must keep only its five-second tail")
    inkCanvas.penMode = .permanent
    precondition(!inkCanvas.temporaryStrokeActive && ink.hasInk && inkCanvas.marks.isEmpty,
                 "Changing mode must never turn fading ink into permanent marks")
    inkCanvas.mouseDown(with: inkEvent(.leftMouseDown, 40, 100))
    inkCanvas.mouseUp(with: inkEvent(.leftMouseUp, 150, 100))
    precondition(inkCanvas.marks.count == 1 && inkCanvas.undoSteps.count == 1)
    inkTime = 314
    ink.tick()
    precondition(!ink.hasInk && !ink.isAnimating && inkCanvas.marks.count == 1)
    inkCanvas.penMode = .temporary
    inkCanvas.mouseDown(with: inkEvent(.leftMouseDown, 40, 50))
    inkCanvas.clear()
    precondition(!ink.hasInk && !ink.isAnimating && !inkCanvas.temporaryStrokeActive && inkCanvas.marks.isEmpty)
    inkCanvas.undoAction()
    precondition(inkCanvas.marks.count == 1 && !ink.hasInk, "Undo restores permanent marks, never expired temporary ink")
    inkCanvas.tool = .line
    inkCanvas.mouseDown(with: inkEvent(.leftMouseDown, 10, 10))
    inkCanvas.mouseUp(with: inkEvent(.leftMouseUp, 50, 50))
    precondition(inkCanvas.marks.last?.tool == .line && !ink.hasInk, "Temporary mode only applies to the freehand pen")
    let automaticInk = TemporaryInkView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
    var automaticTime: TimeInterval = 500
    automaticInk.clock = { automaticTime }
    automaticInk.begin(at: CGPoint(x: 20, y: 20), color: .systemRed, width: 4)
    automaticInk.end()
    automaticTime += 5.1
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
    precondition(!automaticInk.hasInk && !automaticInk.isAnimating,
                 "The actual run-loop timer must expire ink and shut down without input")
    print("PASS: per-point fade rendering, five-second expiry while dragging/holding, timer shutdown, mode changes, click-through and permanent-only history")

    let pureBlue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    delegate.setStrokeColor(pureBlue)
    precondition(RGBValue(canvas.strokeColor)!.text == "rgb(0, 0, 255)")
    canvas.tool = .pen
    canvas.mouseDown(with: mouse)
    canvas.mouseUp(with: mouse)
    precondition(RGBValue(canvas.marks.last!.color)!.hex == "#0000FF")
    let oldMark = canvas.marks.last!
    delegate.strokeRGBFields[0].stringValue = "256"
    delegate.applyRGB()
    precondition(RGBValue(canvas.strokeColor)!.hex == "#0000FF", "Invalid RGB must not change color")
    delegate.strokeRGBFields[0].stringValue = "255"
    delegate.strokeRGBFields[1].stringValue = "128"
    delegate.strokeRGBFields[2].stringValue = "0"
    delegate.applyRGB()
    precondition(RGBValue(canvas.strokeColor)!.text == "rgb(255, 128, 0)")
    precondition(RGBValue(oldMark.color)!.hex == "#0000FF", "Existing strokes retain their color")
    canvas.beginText(at: CGPoint(x: 30, y: 30))
    canvas.editor!.string = "颜色测试"
    canvas.commitText()
    precondition(RGBValue(canvas.marks.last!.color) == RGBValue(canvas.red), "Text stays red")
    precondition(delegate.recordSample(NSColor(srgbRed: 0.5, green: 1, blue: 0, alpha: 1)))
    precondition(delegate.sampledRGB!.text == "rgb(128, 255, 0)")
    let previousSample = delegate.sampledRGB
    precondition(!delegate.recordSample(nil) && delegate.sampledRGB == previousSample)
    delegate.useSampleColor()
    precondition(RGBValue(canvas.strokeColor) == previousSample)
    precondition(delegate.copyRGBItem.isEnabled && delegate.useSampleItem.isEnabled)
    precondition(!delegate.matchButton.isHidden && delegate.matchButton.action == #selector(AppDelegate.startColorMatch))
    precondition(RGBValue(NSColor(white: 0.5, alpha: 1)) != nil)
    print("PASS: RGB color input, invalid values, immutable strokes, red text, sampling/cancel and use-color")

    let m1 = PixelMeasurement(start: .zero, end: CGPoint(x: 3, y: 4), scale: 1)
    let m2 = PixelMeasurement(start: CGPoint(x: 3, y: 4), end: .zero, scale: 2)
    precondition(m1.distance == 5 && m2.distance == 10 && m2.dx == 6 && m2.dy == 8)
    canvas.tool = .ruler
    let historyCount = canvas.undoSteps.count
    let marksCount = canvas.marks.count
    canvas.mouseDown(with: mouse)
    let measurementStart = canvas.measurement!.start
    canvas.updateMeasurement(to: CGPoint(x: measurementStart.x + 3, y: measurementStart.y + 4))
    precondition(canvas.measurement!.distance == 5)
    canvas.mouseUp(with: mouse)
    precondition(!canvas.measuring && canvas.measurement != nil)
    precondition(canvas.marks.count == marksCount && canvas.undoSteps.count == historyCount)
    let rulerBitmap = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
    canvas.cacheDisplay(in: canvas.bounds, to: rulerBitmap)
    canvas.tool = .pen
    precondition(canvas.measurement == nil)
    canvas.tool = .ruler
    canvas.mouseDown(with: mouse)
    canvas.clear()
    precondition(canvas.measurement == nil && !canvas.measuring)
    print("PASS: 1x/2x pixel distances, reversed drag, ruler rendering, no undo pollution and cleanup")

    delegate.setStrokeColor(canvas.red)
    let toolsRoot = delegate.stylePopover.contentViewController!.view
    toolsRoot.layoutSubtreeIfNeeded()
    precondition(delegate.advancedBody.isHidden && delegate.toolsBody.isHidden)
    precondition(toolsRoot.bounds.width == 264 && toolsRoot.bounds.height < 300, "Default panel must be compact")
    let compactHeight = toolsRoot.bounds.height
    let compactBitmap = toolsRoot.bitmapImageRepForCachingDisplay(in: toolsRoot.bounds)!
    toolsRoot.cacheDisplay(in: toolsRoot.bounds, to: compactBitmap)
    try! compactBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/tools-1.9-compact.png"))
    delegate.toggleAdvanced()
    delegate.toggleTools()
    precondition(delegate.advancedBody.isHidden && !delegate.toolsBody.isHidden)
    delegate.toggleAdvanced()
    precondition(!delegate.advancedBody.isHidden && delegate.toolsBody.isHidden)
    precondition(toolsRoot.bounds.height > compactHeight)
    delegate.hexField.stringValue = "#3366cc"
    delegate.applyHex()
    precondition(RGBValue(canvas.strokeColor)!.text == "rgb(51, 102, 204)")
    delegate.hexField.stringValue = "#12#456"
    delegate.applyHex()
    precondition(RGBValue(canvas.strokeColor)!.hex == "#3366CC" && !delegate.colorMessage.isHidden)
    delegate.widthSlider.doubleValue = 7.7
    delegate.changeWidthSlider(delegate.widthSlider)
    precondition(canvas.lineWidth == 8 && delegate.strokePreview.width == 8)
    for view in descendants(toolsRoot) where view is NSControl && !view.isHiddenOrHasHiddenAncestor {
        let rect = view.convert(view.bounds, to: toolsRoot)
        precondition(rect.minY >= -1 && rect.maxY <= toolsRoot.bounds.height + 1,
                     "Tool controls must fit inside the panel")
    }
    let toolsBitmap = toolsRoot.bitmapImageRepForCachingDisplay(in: toolsRoot.bounds)!
    toolsRoot.cacheDisplay(in: toolsRoot.bounds, to: toolsBitmap)
    try! toolsBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/tools-1.9-expanded.png"))
    print("PASS: collapsed \(Int(compactHeight))pt panel, disclosures, HEX validation and stroke preview")

    let source = try! String(contentsOfFile: "native/main.swift", encoding: .utf8)
    precondition(source.contains("colorSampler.show"))
    let samplingBody = source.components(separatedBy: "@objc func sampleScreenColor()")[1]
        .components(separatedBy: "func showMatchMessage")[0]
    precondition(!samplingBody.contains("ScreenCaptureAccess"), "Native sampling must still be permission-free")
    let matchSource = try! String(contentsOfFile: "native/RegionColorMatch.swift", encoding: .utf8)
    precondition(matchSource.components(separatedBy: "SCScreenshotManager.captureImage(in:").count == 2,
                 "Only one single-shot region capture call site")
    for forbidden in ["SCStream(", "URLSession", "write(to:", "CGWindowListCreateImage", "CGDisplayCreateImage"] {
        precondition(!matchSource.contains(forbidden), "No streams, file writes, networking or full-screen capture")
    }
    print("PASS: native sampling remains permission-free; pairing uses a single region capture with no persistence or upload")

    let pairEntry = source.components(separatedBy: "@objc func startColorMatch()")[1].components(separatedBy: "func prepareSampling")[0]
    precondition(!pairEntry.contains("NSAlert") && !pairEntry.contains("capturePermission"))
    for body in [source, matchSource] {
        precondition(!body.contains("CGPreflightScreenCaptureAccess") && !body.contains("CGRequestScreenCaptureAccess"),
                     "No legacy permission gate or separate authorization request")
    }
    precondition(RegionColorMatch.isPermissionDenial(NSError(domain: SCStreamErrorDomain, code: -3801)))
    precondition(!RegionColorMatch.isPermissionDenial(NSError(domain: "TestFailure", code: -3801)))
    precondition(!RegionColorMatch.isPermissionDenial(NSError(domain: SCStreamErrorDomain, code: -3811)))
    print("PASS: permission preflight cannot block selection; only actual ScreenCaptureKit denial is classified as permission failure")

    let bytes: [UInt8] = [230, 31, 41, 255, 239, 40, 50, 255,
                         0, 180, 220, 255, 230, 31, 41, 255]
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let sampleImage = CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let snapshot = MatchSnapshot(image: sampleImage)!
    precondition(snapshot.width == 2 && snapshot.height == 2 && snapshot.rgba == bytes, "Normalize without changing pixel orientation")
    let rgbTarget = RGBValue(NSColor(srgbRed: 230.0 / 255, green: 31.0 / 255, blue: 41.0 / 255, alpha: 1))!
    // Exercise the real asynchronous capture lifecycle, substituting only the
    // OS read with a controllable completion (no screen access in unit tests).
    var readCount = 0, callbackCount = 0
    var captureCompletion: ((CGImage?, Error?) -> Void)?
    let lifecycle = RegionColorMatch(screenshot: { rect, completion in
        readCount += 1
        precondition(rect.size == CGSize(width: 20, height: 20))
        captureCompletion = completion
    }, primaryTop: { 1080 })
    let testRect = CGRect(x: -49000, y: -49000, width: 20, height: 20)
    lifecycle.regressionSelect(target: rgbTarget, rect: testRect) { _ in callbackCount += 1 }
    lifecycle.regressionResignActive()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    precondition(readCount == 0 && callbackCount == 1, "Switch before the read cancels without reading")
    lifecycle.regressionSelect(target: rgbTarget, rect: testRect) { _ in callbackCount += 1 }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    precondition(readCount == 1 && lifecycle.phase == .capturing,
                 "Capture must be issued once: reads=\(readCount), phase=\(lifecycle.phase), callbacks=\(callbackCount)")
    lifecycle.regressionResignActive()
    precondition(lifecycle.phase == .capturing, "System consent focus loss must not discard an in-flight request")
    captureCompletion?(nil, NSError(domain: SCStreamErrorDomain, code: -3801))
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    precondition(!lifecycle.active && lifecycle.captureDenied && readCount == 1 && callbackCount == 2,
                 "Denied request ends exactly once without retry")
    lifecycle.regressionSelect(target: rgbTarget, rect: testRect) { _ in callbackCount += 1 }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    lifecycle.regressionResignActive()
    captureCompletion?(sampleImage, nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    precondition(lifecycle.phase == .ready || lifecycle.phase == .displaying)
    precondition(!lifecycle.captureDenied && readCount == 2 && callbackCount == 2)
    lifecycle.finish()
    captureCompletion?(sampleImage, nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    precondition(!lifecycle.active && !lifecycle.regressionHasImageState && callbackCount == 3,
                 "Cancelled/late completions cannot resurrect a capture")
    print("PASS: focus loss before/during capture, actual denial, success, no retry, cancellation and stale completion")
    let strictMatch = snapshot.highlight(target: rgbTarget, tolerance: 0)!
    let looseMatch = snapshot.highlight(target: rgbTarget, tolerance: 9)!
    precondition(strictMatch.count == 2 && looseMatch.count == 3)
    precondition(snapshot.highlight(target: rgbTarget, tolerance: 8)!.count == 2)
    precondition(snapshot.highlight(target: RGBValue(.white)!, tolerance: 0)!.count == 0)
    let rendered = MatchSnapshot(image: strictMatch.image)!
    precondition(Array(rendered.rgba[0..<4]) == Array(bytes[0..<4]), "Matched pixels must retain original brightness")
    precondition(rendered.rgba[4] == UInt8((239.0 * 0.22).rounded()) && rendered.rgba[7] == 255)
    precondition(snapshot.rgba == bytes, "Tolerance recomputation must not mutate the snapshot")
    let clipped = MatchSelectionView.selection(from: CGPoint(x: 90, y: 80), to: CGPoint(x: -10, y: 20),
                                               bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
    precondition(clipped == CGRect(x: 0, y: 20, width: 90, height: 60))
    precondition(RegionColorMatch.captureRect(CGRect(x: -500, y: 1200, width: 300, height: 200), primaryTop: 1080)
                 == CGRect(x: -500, y: -320, width: 300, height: 200))
    let idleMatch = RegionColorMatch()
    idleMatch.finish(); idleMatch.finish()
    precondition(!idleMatch.active)
    let selectedFrame = CGRect(x: -49000, y: -49000, width: 210, height: 340)
    let matchHUD = idleMatch.regressionPrepareResult(snapshot: snapshot, target: rgbTarget, rect: selectedFrame)
    precondition(idleMatch.regressionResultFrame == selectedFrame, "Overlay must cover only the selected rectangle")
    precondition(matchHUD.bounds.size == NSSize(width: 310, height: 100))
    let hudBitmap = matchHUD.bitmapImageRepForCachingDisplay(in: matchHUD.bounds)!
    matchHUD.cacheDisplay(in: matchHUD.bounds, to: hudBitmap)
    try! hudBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/match-hud-1.8.png"))
    idleMatch.regressionQueueRender()
    idleMatch.finish()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    precondition(!idleMatch.active && !idleMatch.regressionHasImageState,
                 "A late render callback must not resurrect dismissed pixels or windows")
    idleMatch.finish()
    print("PASS: color tolerance boundaries, zero matches, retained brightness, dim mask, immutable snapshot and multi-screen coordinates")

    // Optional user-supplied file fixture. This never reads the desktop or requests permission.
    if let path = ProcessInfo.processInfo.environment["SIMPLEBOARD_MATCH_FIXTURE"],
       let sourceImage = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
       let image = CGImageSourceCreateImageAtIndex(sourceImage, 0, nil), let fixture = MatchSnapshot(image: image) {
        let x = Int(Double(fixture.width) * 0.431), y = Int(Double(fixture.height) * 0.526)
        let offset = (y * fixture.width + x) * 4
        let target = RGBValue(NSColor(srgbRed: CGFloat(fixture.rgba[offset]) / 255,
            green: CGFloat(fixture.rgba[offset + 1]) / 255, blue: CGFloat(fixture.rgba[offset + 2]) / 255, alpha: 1))!
        let result = fixture.highlight(target: target, tolerance: 12)!
        precondition(result.count > 0 && result.count < fixture.width * fixture.height)
        let png = NSBitmapImageRep(cgImage: result.image)
        try! png.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/color-match-file-fixture.png"))
        print("PASS: supplied file fixture \(fixture.width)×\(fixture.height), \(target.text), \(result.count) matched pixels (not a screen capture)")
    }

    let plist = NSDictionary(contentsOfFile: "native/Info.plist")!
    precondition(plist["LSUIElement"] as? Bool == true)
    precondition(source.contains("setActivationPolicy(.accessory)") && !source.contains("setActivationPolicy(.regular)"))
    precondition(delegate.isCollapsed, "Launch state is collapsed")
    precondition(delegate.palette.styleMask.contains(.nonactivatingPanel))
    let collapseButton = buttons.first { $0.caption == "收起" }!
    precondition(collapseButton.action == #selector(AppDelegate.collapse) && !collapseButton.destructive)
    delegate.makeEdgeEntry(visibleFrame: NSRect(x: -1280, y: 0, width: 1280, height: 800))
    precondition(delegate.edgePanel.frame.size == NSSize(width: 28, height: 52))
    precondition(delegate.edgePanel.frame.minX == -1277)
    precondition(delegate.edgePanel.styleMask.contains(.nonactivatingPanel))
    precondition(delegate.edgePanel.collectionBehavior.contains(.canJoinAllSpaces))
    let edgeRoot = delegate.edgePanel.contentView!
    let floatingEntry = edgeRoot.subviews.compactMap { $0 as? FloatingEntryButton }.first!
    precondition(floatingEntry.action == #selector(AppDelegate.expand))
    let entryClicks = ActionCounter()
    floatingEntry.target = entryClicks
    floatingEntry.action = #selector(ActionCounter.clicked(_:))
    let leftDisplay = NSRect(x: -1280, y: 0, width: 1280, height: 800)
    let mainDisplay = NSRect(x: 0, y: 0, width: 1440, height: 900)
    floatingEntry.visibleFrames = { [leftDisplay, mainDisplay] }
    func entryEvent(_ type: NSEvent.EventType, at screenPoint: NSPoint) -> NSEvent {
        let panel = delegate.edgePanel!
        return NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: screenPoint),
                                  modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    let start = NSPoint(x: delegate.edgePanel.frame.midX, y: delegate.edgePanel.frame.midY)
    let slop = NSPoint(x: start.x + 2, y: start.y)
    floatingEntry.mouseDown(with: entryEvent(.leftMouseDown, at: start))
    floatingEntry.mouseDragged(with: entryEvent(.leftMouseDragged, at: slop))
    floatingEntry.mouseUp(with: entryEvent(.leftMouseUp, at: slop))
    precondition(entryClicks.count == 1 && delegate.edgePanel.frame.minX == -1277,
                 "Small pointer motion must still activate the entry without moving it")
    let destination = NSPoint(x: 470, y: 660)
    floatingEntry.mouseDown(with: entryEvent(.leftMouseDown, at: start))
    floatingEntry.mouseDragged(with: entryEvent(.leftMouseDragged, at: NSPoint(x: -350, y: 500)))
    floatingEntry.mouseDragged(with: entryEvent(.leftMouseDragged, at: destination))
    floatingEntry.mouseUp(with: entryEvent(.leftMouseUp, at: destination))
    let dropped = NSPoint(x: 456, y: 634)
    precondition(entryClicks.count == 1 && delegate.edgePanel.frame.origin == dropped,
                 "Dragging across displays must keep the grab offset and never expand on release")
    let reopened = AppDelegate()
    reopened.styleDefaults = boardPreferences
    precondition(reopened.edgeEntryOrigin(visibleFrame: leftDisplay, screens: [leftDisplay, mainDisplay]) == dropped,
                 "Floating position must persist across launches")
    let clamped = reopened.edgeEntryOrigin(visibleFrame: leftDisplay, screens: [leftDisplay])
    precondition(clamped.x == leftDisplay.maxX - 28 && leftDisplay.contains(NSRect(origin: clamped, size: delegate.edgePanel.frame.size)),
                 "Disconnecting a display must leave the icon fully reachable")
    precondition(reopened.edgeEntryOrigin(visibleFrame: leftDisplay, screens: [leftDisplay, mainDisplay]) == dropped,
                 "Falling back to a connected display must not overwrite the saved position")
    floatingEntry.target = delegate
    floatingEntry.action = #selector(AppDelegate.expand)
    print("PASS: floating entry click threshold, cross-display drag, saved position and display fallback")
    let edgeBitmap = edgeRoot.bitmapImageRepForCachingDisplay(in: edgeRoot.bounds)!
    edgeRoot.cacheDisplay(in: edgeRoot.bounds, to: edgeBitmap)
    try! edgeBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "work/edge-1.7.png"))
    // Exercise resting state without grabbing the user's foreground app.
    delegate.edgeEntryEnabled = false
    let keptMarks = canvas.marks.count
    let keptUndo = canvas.undoSteps.count
    delegate.collapse()
    precondition(delegate.isCollapsed && !delegate.palette.isVisible && !delegate.drawingWindow.isVisible)
    precondition(canvas.marks.count == keptMarks && canvas.undoSteps.count == keptUndo)
    precondition(delegate.drawingWindow.ignoresMouseEvents)
    delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
    delegate.keepPaletteVisible()
    delegate.screenChanged()
    precondition(!delegate.palette.isVisible && !delegate.drawingWindow.isVisible && !delegate.edgePanel.isVisible,
                 "Focus and display changes must never resurrect a collapsed session")
    for whiteboard in [false, true] {
        canvas.whiteboard = whiteboard
        delegate.collapse()
        precondition(canvas.whiteboard == whiteboard && canvas.marks.count == keptMarks)
    }
    // Stale completion after collapse must not reopen a toolbar or canvas.
    delegate.isSampling = true
    delegate.restoreAfterSampling(nil, canvasWasVisible: true)
    precondition(!delegate.isSampling && delegate.isCollapsed && !delegate.palette.isVisible)
    canvas.whiteboard = false
    delegate.drawingWindow.setFrameOrigin(NSPoint(x: -50000, y: -50000))
    delegate.palette.setFrameOrigin(NSPoint(x: -50000, y: -50000))
    let foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    delegate.expand()
    precondition(!delegate.isCollapsed && delegate.palette.isVisible && delegate.drawingWindow.isVisible)
    precondition(delegate.interactingWithDesktop && delegate.drawingWindow.ignoresMouseEvents && canvas.tool == .pointer)
    precondition(canvas.marks.count == keptMarks && canvas.undoSteps.count == keptUndo)
    precondition(NSWorkspace.shared.frontmostApplication?.processIdentifier == foregroundPID,
                 "Expanding desktop tools must not activate the app")
    canvas.tool = .pen
    delegate.drawingWindow.ignoresMouseEvents = false
    delegate.interactingWithDesktop = false
    delegate.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
    precondition(canvas.tool == .pointer && delegate.drawingWindow.ignoresMouseEvents)
    delegate.collapse()
    precondition(!delegate.drawingWindow.isVisible && !delegate.palette.isVisible)
    print("PASS: accessory app, nonactivating edge entry, collapse preserves content and cannot resurrect on focus/screen changes")
    let priorPen = RGBValue(canvas.strokeColor)
    canvas.beginText(at: .zero)
    canvas.editor!.string = "文字调色"
    delegate.setTextInk(.blue)
    precondition(RGBValue(canvas.editor!.textColor!)!.hex == "#0000FF")
    canvas.commitText()
    delegate.recordSample(.green)
    delegate.useSampleText()
    precondition(RGBValue(canvas.marks.last!.color)!.hex == "#0000FF")
    precondition(RGBValue(canvas.textInk)!.hex == "#00FF00" && RGBValue(canvas.strokeColor) == priorPen)
    let sizes = NSPopUpButton()
    sizes.addItems(withTitles: ["18", "26", "36", "48", "64"])
    sizes.selectItem(at: 3)
    delegate.isCollapsed = false
    delegate.drawingWindow.setFrame(NSRect(x: -50000, y: -50000, width: 640, height: 400), display: false)
    delegate.palette.setFrameOrigin(NSPoint(x: -50000, y: -50000))
    delegate.drawingWindow.contentView = canvas
    delegate.changeFont(sizes)
    reopened.canvas = Canvas(frame: canvas.bounds)
    reopened.restoreStyles()
    precondition(reopened.canvas.fontSize == 48 && reopened.canvas.lineWidth == 8)
    precondition(RGBValue(reopened.canvas.strokeColor) == RGBValue(canvas.strokeColor))
    precondition(RGBValue(reopened.canvas.textInk) == RGBValue(canvas.textInk))
    print("PASS: independent text color, live editing, sampled color and saved styles")
    func key(_ code: UInt16) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: delegate.drawingWindow.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        precondition(delegate.routeKey(event, window: delegate.drawingWindow) == nil)
    }
    for board in [true, false] {
        canvas.whiteboard = board
        for (code, next) in [(UInt16(0), Tool.pen), (12, .line), (13, .rectangle)] {
            let before = canvas.tool
            key(8)
            precondition(canvas.tool == before && !delegate.isCollapsed && canvas.marks.isEmpty)
            precondition(delegate.drawingWindow.ignoresMouseEvents == (!board && before == .pointer))
            precondition(delegate.drawingWindow.firstResponder === canvas)
            key(code)
            precondition(canvas.tool == next && !delegate.drawingWindow.ignoresMouseEvents)
        }
        canvas.tool = .pointer
    }
    canvas.beginText(at: .zero)
    canvas.editor!.string = "恢复文字"
    delegate.clearDrawing()
    canvas.undoAction()
    precondition(canvas.marks.last?.text == "恢复文字")
    delegate.collapse()
    print("PASS: repeated clear then A/Q/W, click-through, first responder and undo of active text")

}
