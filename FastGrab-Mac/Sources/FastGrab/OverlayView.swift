import AppKit
import Carbon.HIToolbox
import CoreImage

/// Covers one screen: dims the frozen screenshot, manages the selection frame,
/// the drawing tools, and the toolbars around the selection.
final class OverlayView: NSView, NSTextFieldDelegate {
    enum Handle: CaseIterable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }

    /// A grab point on a selected drawing.
    private enum ElementHandle {
        case endpoint(Int)
        case box(Handle)
    }

    private enum Drag {
        case none
        case creating(anchor: NSPoint)
        case moving(offset: NSPoint)
        case resizing(Handle, NSRect)
        case drawing
        case movingElement(last: NSPoint)
        case resizingElement(ElementHandle, Annotation, grab: NSPoint)
    }

    weak var controller: CaptureController?
    let shot: CGImage
    let displayID: UInt32

    private(set) var selection: NSRect?
    private(set) var preset: SizePreset?
    private var annotations: [Annotation] = []
    private var inProgress: Annotation?
    private var tool: Tool?
    private var strokeWidth = Prefs.strokeWidth
    private var color = Prefs.color
    private var lineStyle = Prefs.lineStyle
    private var effect = Prefs.effect
    private var drag: Drag = .none
    private var previousSelection: NSRect?
    private var mousePoint: NSPoint?

    // Editing drawings that already exist.
    private var selectedIndex: Int?
    private var undoStack: [[Annotation]] = []
    private var pendingSnapshot: [Annotation]?
    private var lastCoalescedEdit: (key: String, time: TimeInterval)?

    // Text tool.
    private var textField: NSTextField?
    private var textTopLeft: NSPoint = .zero
    private var editingFontSize: CGFloat = 16
    private var reeditIndex: Int?

    private let toolsBar = ChromeBar(vertical: true)
    private let actionsBar = ChromeBar(vertical: false)
    private var bars: [ChromeBar] { [toolsBar, actionsBar] }
    /// Where each bar sits, in the order of `bars`.
    private var placements = [Prefs.toolsBarPlacement, Prefs.actionsBarPlacement]
    private var draggingBar: Int?
    private let sizePill = SizePill()
    private var toolButtons: [Tool: ToolButton] = [:]
    private var pointerButton: ToolButton!
    private var colorButton: ToolButton!
    private var styleButton: ToolButton!
    private var effectButton: ToolButton!

    private static let palette: [(String, NSColor)] = [
        ("Red", NSColor(hex: "FF2D21")!), ("Orange", NSColor(hex: "FF9500")!),
        ("Yellow", NSColor(hex: "FFD60A")!), ("Green", NSColor(hex: "30B94D")!),
        ("Blue", NSColor(hex: "0A7AFF")!), ("Purple", NSColor(hex: "AF52DE")!),
        ("Black", NSColor(hex: "000000")!), ("White", NSColor(hex: "FFFFFF")!),
    ]

    private static let fontSizeRange: ClosedRange<CGFloat> = 8...240

    // MARK: Setup

    init(frame: NSRect, shot: CGImage, displayID: UInt32) {
        self.shot = shot
        self.displayID = displayID
        super.init(frame: frame)
        buildChrome()
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var scale: CGFloat { bounds.width > 0 ? CGFloat(shot.width) / bounds.width : 2 }

    private func buildChrome() {
        pointerButton = ToolButton(symbol: "cursorarrow",
                                   tooltip: "Select — click a drawing to move, resize or recolour it",
                                   target: self, action: #selector(pointerClicked))
        pointerButton.isOn = true
        toolsBar.add(pointerButton)
        toolsBar.addSeparator()
        for t in Tool.allCases {
            let b = ToolButton(symbol: t.symbol, tooltip: t.tooltip, target: self, action: #selector(toolClicked(_:)))
            b.tag = t.rawValue
            toolButtons[t] = b
            toolsBar.add(b)
        }
        colorButton = ToolButton(symbol: "circle.fill", tooltip: "Colour", target: self, action: #selector(showColorMenu(_:)))
        colorButton.image = Swatch.image(color: color)
        toolsBar.add(colorButton)
        styleButton = ToolButton(symbol: "line.3.horizontal", tooltip: "Line style",
                                 target: self, action: #selector(showStyleMenu(_:)))
        styleButton.image = LineStyleImage.toolbarIcon
        toolsBar.add(styleButton)
        effectButton = ToolButton(symbol: "square.on.square", tooltip: "Effects: shadow and outline",
                                  target: self, action: #selector(showEffectMenu(_:)))
        effectButton.image = EffectImage.toolbarIcon
        toolsBar.add(effectButton)
        toolsBar.addSeparator()
        toolsBar.add(ToolButton(symbol: "arrow.uturn.backward", tooltip: "Undo (⌘Z)", target: self, action: #selector(undoClicked)))

        actionsBar.add(ToolButton(symbol: "printer", tooltip: "Print (⌘P)", target: self, action: #selector(printClicked)))
        actionsBar.add(ToolButton(symbol: "doc.on.doc", tooltip: "Copy (⌘C or Return)", target: self, action: #selector(copyClicked)))
        actionsBar.add(ToolButton(symbol: "square.and.arrow.down", tooltip: "Save (⌘S)", target: self, action: #selector(saveClicked)))
        actionsBar.addSeparator()
        actionsBar.add(ToolButton(symbol: "xmark", tooltip: "Close (Esc)", target: self, action: #selector(closeClicked)))

        sizePill.onClick = { [weak self] in self?.showPresetMenu() }
        sizePill.toolTip = "Selection size — click for print sizes"

        for v in [toolsBar, actionsBar, sizePill] as [NSView] {
            v.isHidden = true
            addSubview(v)
        }
        wireGrips()
    }

    // MARK: Selection API

    func setSelection(_ rect: NSRect?, preset: SizePreset? = nil) {
        self.preset = preset
        selection = rect.map { rounded($0) }
        layoutChrome()
        needsDisplay = true
    }

    func clearSelection() {
        discardText()
        selection = nil
        resetDrawings()
        inProgress = nil
        layoutChrome()
        needsDisplay = true
    }

    var hasSelection: Bool { selection != nil }

    private func resetDrawings() {
        annotations.removeAll()
        undoStack.removeAll()
        selectedIndex = nil
        pendingSnapshot = nil
    }

    // MARK: Undo

    private func pushUndo() {
        undoStack.append(annotations)
        if undoStack.count > 200 { undoStack.removeFirst() }
        lastCoalescedEdit = nil
    }

    /// One undo step for a burst of small edits of the same kind (scrolling, nudging, colour dragging).
    private func pushUndoCoalesced(_ key: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastCoalescedEdit, last.key == key, now - last.time < 0.8 {
            lastCoalescedEdit = (key, now)
            return
        }
        pushUndo()
        lastCoalescedEdit = (key, now)
    }

    private func pushPendingSnapshot() {
        guard let snap = pendingSnapshot else { return }
        undoStack.append(snap)
        pendingSnapshot = nil
        lastCoalescedEdit = nil
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        if let sel = selection {
            dim.appendRect(sel)
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.45).setFill()
        dim.fill()

        guard let sel = selection else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: sel).addClip()
        let all = annotations + [inProgress].compactMap { $0 }
        drawBlurs(all)
        Annotation.drawSpotlights(all, in: sel)
        for a in annotations { a.draw() }
        inProgress?.draw()
        // Text still being typed sits in a text field; draw its shadow and outline underneath.
        typingPreview?.drawEffects()
        NSGraphicsContext.restoreGraphicsState()

        // Frame: a solid line in the accent colour, just outside the area that gets captured,
        // with a faint dark edge so it also shows on a background of the same colour.
        let accent = NSColor.controlAccentColor
        let edge = NSBezierPath(rect: sel.insetBy(dx: -Self.frameLine - 0.5, dy: -Self.frameLine - 0.5))
        edge.lineWidth = 1
        NSColor.black.withAlphaComponent(0.35).setStroke()
        edge.stroke()
        let frame = NSBezierPath(rect: sel.insetBy(dx: -Self.frameLine / 2, dy: -Self.frameLine / 2))
        frame.lineWidth = Self.frameLine
        accent.setStroke()
        frame.stroke()

        // While a bar is being dragged onto a side of the frame, light that side up.
        if let i = draggingBar, case .docked(let edge) = placements[i] {
            let line = NSBezierPath()
            switch edge {
            case .right: line.move(to: NSPoint(x: sel.maxX, y: sel.minY)); line.line(to: NSPoint(x: sel.maxX, y: sel.maxY))
            case .left: line.move(to: NSPoint(x: sel.minX, y: sel.minY)); line.line(to: NSPoint(x: sel.minX, y: sel.maxY))
            case .top: line.move(to: NSPoint(x: sel.minX, y: sel.maxY)); line.line(to: NSPoint(x: sel.maxX, y: sel.maxY))
            case .bottom: line.move(to: NSPoint(x: sel.minX, y: sel.minY)); line.line(to: NSPoint(x: sel.maxX, y: sel.minY))
            }
            line.lineWidth = 4
            NSColor.controlAccentColor.setStroke()
            line.stroke()
        }

        if sel.width > 24, sel.height > 24 {
            for h in Handle.allCases {
                // Round handles: accent colour with a white rim.
                let c = handleCentre(h, in: sel)
                let d = Self.handleDiameter
                let dot = NSBezierPath(ovalIn: NSRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d))
                accent.setFill()
                dot.fill()
                dot.lineWidth = 1.5
                NSColor.white.setStroke()
                dot.stroke()
            }
        }

        if let i = selectedIndex, annotations.indices.contains(i) { drawElementSelection(annotations[i]) }
        if let a = inProgress, a.tool.isScreenEffect, a.points.count == 2 { drawRedactGuide(Annotation.rect(a.points[0], a.points[1])) }
        drawSizeCursor(in: sel)
    }

    /// Thickness of the frame's line and the size of its round handles.
    static let frameLine: CGFloat = 2
    static let handleDiameter: CGFloat = 10

    /// Outline and round grab handles around the selected drawing.
    private func drawElementSelection(_ a: Annotation) {
        let accent = NSColor.controlAccentColor
        if a.tool != .line, a.tool != .arrow {
            let outline = NSBezierPath(rect: displayBox(a))
            outline.lineWidth = 1
            NSColor.white.withAlphaComponent(0.9).setStroke()
            outline.stroke()
            outline.setLineDash([4, 3], count: 2, phase: 0)
            accent.setStroke()
            outline.stroke()
        }
        for (_, c) in elementHandles(for: a) {
            let dot = NSBezierPath(ovalIn: NSRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9))
            NSColor.white.setFill()
            dot.fill()
            dot.lineWidth = 2
            accent.setStroke()
            dot.stroke()
        }
    }

    /// While a redact box is being dragged: a dashed edge, so it shows even over a blank
    /// area, and its size in pixels above it.
    private func drawRedactGuide(_ r: NSRect) {
        let edge = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
        edge.lineWidth = 1
        NSColor.white.withAlphaComponent(0.9).setStroke()
        edge.stroke()
        edge.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        edge.stroke()
        let label = " \(Int((r.width * scale).rounded())) × \(Int((r.height * scale).rounded())) " as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.7)]
        let size = label.size(withAttributes: attrs)
        let y = r.maxY + 4 + size.height <= bounds.maxY ? r.maxY + 4 : r.minY - size.height - 4
        label.draw(at: NSPoint(x: r.minX, y: y), withAttributes: attrs)
    }

    /// The circle that follows the cursor and shows the current line/text size.
    private func drawSizeCursor(in sel: NSRect) {
        guard let tool, !tool.isScreenEffect, let p = mousePoint, textField == nil, sel.contains(p), !isOverChrome(p) else { return }
        switch drag {
        case .none, .drawing: break
        default: return
        }
        let d = max(4, Annotation.cursorDiameter(tool: tool, width: strokeWidth))
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
        ring.lineWidth = 3
        NSColor.white.withAlphaComponent(0.7).setStroke()
        ring.stroke()
        ring.lineWidth = 1.5
        color.setStroke()
        ring.stroke()
    }

    // MARK: Geometry helpers

    private func rounded(_ r: NSRect) -> NSRect {
        NSRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
    }

    private func clampPoint(_ p: NSPoint) -> NSPoint {
        NSPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    private func point(for h: Handle, in r: NSRect) -> NSPoint {
        switch h {
        case .topLeft: return NSPoint(x: r.minX, y: r.maxY)
        case .top: return NSPoint(x: r.midX, y: r.maxY)
        case .topRight: return NSPoint(x: r.maxX, y: r.maxY)
        case .right: return NSPoint(x: r.maxX, y: r.midY)
        case .bottomRight: return NSPoint(x: r.maxX, y: r.minY)
        case .bottom: return NSPoint(x: r.midX, y: r.minY)
        case .bottomLeft: return NSPoint(x: r.minX, y: r.minY)
        case .left: return NSPoint(x: r.minX, y: r.midY)
        }
    }

    private func opposite(_ h: Handle) -> Handle {
        switch h {
        case .topLeft: return .bottomRight
        case .top: return .bottom
        case .topRight: return .bottomLeft
        case .right: return .left
        case .bottomRight: return .topLeft
        case .bottom: return .top
        case .bottomLeft: return .topRight
        case .left: return .right
        }
    }

    /// Where a frame handle is drawn. On a side of the frame that runs along the edge of the
    /// screen the handle is pulled in, so it stays in view instead of being cut in half.
    private func handleCentre(_ h: Handle, in sel: NSRect) -> NSPoint {
        let c = point(for: h, in: sel)
        let inner = bounds.insetBy(dx: Self.handleDiameter / 2 + 1, dy: Self.handleDiameter / 2 + 1)
        return NSPoint(x: min(max(c.x, inner.minX), inner.maxX), y: min(max(c.y, inner.minY), inner.maxY))
    }

    /// The part of the frame under `p`: one of the eight handles, or anywhere along a side.
    /// A side lying on the edge of the screen has a wider band just inside it, so a frame
    /// that fills the whole screen can still be grabbed and pulled in.
    private func handle(at p: NSPoint) -> Handle? {
        guard let sel = selection, sel.width > 24, sel.height > 24 else { return nil }
        if let h = Handle.allCases.first(where: { h in
            let c = handleCentre(h, in: sel)
            return abs(c.x - p.x) <= 7 && abs(c.y - p.y) <= 7
        }) { return h }

        let b = bounds, out: CGFloat = 5
        func band(_ onScreenEdge: Bool) -> CGFloat { onScreenEdge ? 12 : 4 }
        if p.x >= sel.minX - out, p.x <= sel.maxX + out {
            if p.y <= sel.maxY + out, p.y >= sel.maxY - band(sel.maxY >= b.maxY - 1) { return .top }
            if p.y >= sel.minY - out, p.y <= sel.minY + band(sel.minY <= b.minY + 1) { return .bottom }
        }
        if p.y >= sel.minY - out, p.y <= sel.maxY + out {
            if p.x <= sel.maxX + out, p.x >= sel.maxX - band(sel.maxX >= b.maxX - 1) { return .right }
            if p.x >= sel.minX - out, p.x <= sel.minX + band(sel.minX <= b.minX + 1) { return .left }
        }
        return nil
    }

    private func isOverChrome(_ p: NSPoint) -> Bool {
        [toolsBar, actionsBar, sizePill].contains { !$0.isHidden && $0.frame.contains(p) }
    }

    /// Rectangle from `anchor` towards `p` with a fixed width/height ratio, kept inside the screen.
    private func constrained(anchor a: NSPoint, to p: NSPoint, ratio: CGFloat) -> NSRect {
        let b = bounds
        let right = p.x >= a.x, up = p.y >= a.y
        var w = max(abs(p.x - a.x), abs(p.y - a.y) * ratio)
        let availW = right ? b.maxX - a.x : a.x - b.minX
        let availH = up ? b.maxY - a.y : a.y - b.minY
        w = min(w, availW, availH * ratio)
        let h = w / ratio
        return NSRect(x: right ? a.x : a.x - w, y: up ? a.y : a.y - h, width: w, height: h)
    }

    /// Move the edges that `handle` controls to `p`.
    private static func freeResize(_ start: NSRect, handle: Handle, to p: NSPoint) -> NSRect {
        var minX = start.minX, maxX = start.maxX, minY = start.minY, maxY = start.maxY
        switch handle {
        case .topLeft: minX = p.x; maxY = p.y
        case .top: maxY = p.y
        case .topRight: maxX = p.x; maxY = p.y
        case .right: maxX = p.x
        case .bottomRight: maxX = p.x; minY = p.y
        case .bottom: minY = p.y
        case .bottomLeft: minX = p.x; minY = p.y
        case .left: minX = p.x
        }
        return NSRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
    }

    private func resized(_ start: NSRect, handle: Handle, to raw: NSPoint) -> NSRect {
        let b = bounds
        let p = clampPoint(raw)
        if let ratio = preset?.ratio {
            switch handle {
            case .topLeft: return constrained(anchor: NSPoint(x: start.maxX, y: start.minY), to: p, ratio: ratio)
            case .topRight: return constrained(anchor: NSPoint(x: start.minX, y: start.minY), to: p, ratio: ratio)
            case .bottomLeft: return constrained(anchor: NSPoint(x: start.maxX, y: start.maxY), to: p, ratio: ratio)
            case .bottomRight: return constrained(anchor: NSPoint(x: start.minX, y: start.maxY), to: p, ratio: ratio)
            case .left, .right:
                let ax = handle == .left ? start.maxX : start.minX
                let cy = start.midY
                var w = abs(p.x - ax)
                w = min(w, 2 * min(cy - b.minY, b.maxY - cy) * ratio)
                let h = w / ratio
                return NSRect(x: p.x < ax ? ax - w : ax, y: cy - h / 2, width: w, height: h)
            case .top, .bottom:
                let ay = handle == .top ? start.minY : start.maxY
                let cx = start.midX
                var h = abs(p.y - ay)
                h = min(h, 2 * min(cx - b.minX, b.maxX - cx) / ratio)
                let w = h * ratio
                return NSRect(x: cx - w / 2, y: p.y < ay ? ay - h : ay, width: w, height: h)
            }
        }
        return Self.freeResize(start, handle: handle, to: p)
    }

    /// Reshape `r` to `ratio`, keeping its centre and roughly its area.
    private func reshaped(_ r: NSRect, ratio: CGFloat) -> NSRect {
        let b = bounds
        var w = sqrt(max(1, r.width * r.height) * ratio)
        var h = w / ratio
        let k = min(1, b.width / w, b.height / h)
        w *= k
        h *= k
        let x = min(max(r.midX - w / 2, b.minX), b.maxX - w)
        let y = min(max(r.midY - h / 2, b.minY), b.maxY - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    // MARK: Selected-drawing geometry

    /// Box drawn around a selected drawing: its geometry padded by the stroke.
    private func displayBox(_ a: Annotation) -> NSRect {
        let pad = a.tool == .text || a.tool == .blur ? 3 : a.drawnWidth / 2 + 3
        return a.box.insetBy(dx: -pad, dy: -pad)
    }

    private func elementHandles(for a: Annotation) -> [(ElementHandle, NSPoint)] {
        switch a.tool {
        case .line, .arrow:
            guard a.points.count == 2 else { return [] }
            return [(.endpoint(0), a.points[0]), (.endpoint(1), a.points[1])]
        case .step:
            // A step number is moved by dragging and sized with the scroll wheel.
            return []
        case .text:
            let r = displayBox(a)
            return [Handle.topLeft, .topRight, .bottomLeft, .bottomRight].map { (.box($0), point(for: $0, in: r)) }
        default:
            let r = displayBox(a)
            return Handle.allCases.map { (.box($0), point(for: $0, in: r)) }
        }
    }

    private func elementHandle(at p: NSPoint, for a: Annotation) -> (ElementHandle, NSPoint)? {
        elementHandles(for: a).first { abs($0.1.x - p.x) <= 7 && abs($0.1.y - p.y) <= 7 }
    }

    /// Topmost drawing under `p`; the already-selected one wins so it can be dragged from under others.
    private func elementIndex(at p: NSPoint) -> Int? {
        if let i = selectedIndex, annotations.indices.contains(i), annotations[i].hitTest(p) { return i }
        // A spotlight covers a wide area, so anything drawn inside it is picked first.
        return annotations.indices.reversed().first { annotations[$0].tool != .spotlight && annotations[$0].hitTest(p) }
            ?? annotations.indices.reversed().first { annotations[$0].hitTest(p) }
    }

    private func resizedElement(_ original: Annotation, handle: ElementHandle, to p: NSPoint, shift: Bool) -> Annotation {
        var a = original
        switch handle {
        case .endpoint(let k):
            guard original.points.count == 2 else { return original }
            a.points[k] = snapped(from: original.points[1 - k], to: p, tool: a.tool, shift: shift)
        case .box(let h):
            let old = original.box
            if original.tool == .text {
                // Corner drag scales the text, keeping the opposite corner in place.
                guard old.width > 1, old.height > 1 else { return original }
                let anchor = point(for: opposite(h), in: old)
                let k0 = max(abs(p.x - anchor.x) / old.width, abs(p.y - anchor.y) / old.height)
                a.fontSize = min(max(original.fontSize * k0, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
                let w = ceil(old.width * a.fontSize / original.fontSize)
                let ht = a.textHeight(forWidth: w)
                let left = h == .topLeft || h == .bottomLeft
                let bottom = h == .bottomLeft || h == .bottomRight
                a.textRect = CGRect(x: left ? anchor.x - w : anchor.x, y: bottom ? anchor.y - ht : anchor.y,
                                    width: w, height: ht)
            } else {
                var new = Self.freeResize(old, handle: h, to: p)
                new.size.width = max(new.width, 1)
                new.size.height = max(new.height, 1)
                if a.tool.isBox {
                    a.points = [new.origin, CGPoint(x: new.maxX, y: new.maxY)]
                } else {
                    a.remap(from: old, to: new)
                }
            }
        }
        return a
    }

    // MARK: Toolbar layout

    private static let barGap: CGFloat = 6
    private static let pillGap: CGFloat = 5

    private func layoutChrome() {
        var creating = false
        if case .creating = drag { creating = true }
        guard let sel = selection, !creating else {
            for bar in bars { bar.isHidden = true }
            sizePill.isHidden = selection == nil
            if let sel = selection { _ = layoutPill(sel) }
            return
        }
        // Room already taken at each spot round the frame, so two bars docked to one side sit
        // side by side and a bar above the frame clears the size pill.
        var used: [String: CGFloat] = [:]
        let pillOutside = layoutPill(sel)
        used[pillOutside ? "top" : "top-in"] = sizePill.frame.height + Self.pillGap
        sizePill.isHidden = false

        // The pill can be wider than a small frame, so the bars keep clear of it as well as of each other.
        var docked: [NSRect] = [sizePill.frame]
        for (i, bar) in bars.enumerated() {
            switch placements[i] {
            case .docked(let edge):
                bar.isVertical = edge.barIsVertical
                let frame = dockedFrame(size: bar.fittingSize, edge: edge, sel: sel, used: &used, others: docked)
                bar.frame = frame
                docked.append(frame)
            case .floating(let x, let y, let vertical):
                bar.isVertical = vertical
                let size = bar.fittingSize
                bar.frame = keptOnScreen(NSRect(x: bounds.minX + x * bounds.width - size.width / 2,
                                                y: bounds.minY + y * bounds.height - size.height / 2,
                                                width: size.width, height: size.height))
            }
            bar.isHidden = false
        }
    }

    private func keptOnScreen(_ r: NSRect) -> NSRect {
        let b = bounds
        return NSRect(x: (min(max(r.minX, b.minX + 2), b.maxX - r.width - 2)).rounded(),
                      y: (min(max(r.minY, b.minY + 2), b.maxY - r.height - 2)).rounded(),
                      width: r.width, height: r.height)
    }

    /// Where a bar docked to `edge` goes: centred on that side of the frame, just outside it.
    /// With no room there it goes outside the opposite side, and failing that inside its own side.
    private func dockedFrame(size: NSSize, edge: DockEdge, sel: NSRect, used: inout [String: CGFloat], others: [NSRect]) -> NSRect {
        let b = bounds, gap = Self.barGap

        func attempt(_ extra: CGFloat) -> (spot: String, rect: NSRect) {
            if edge.barIsVertical {
                let y = sel.midY - size.height / 2
                let right = sel.maxX + gap + extra, left = sel.minX - gap - size.width - extra
                let fitsRight = right + size.width <= b.maxX, fitsLeft = left >= b.minX
                let wantRight = edge == .right
                let x: CGFloat, spot: String
                if wantRight ? fitsRight : fitsLeft {
                    x = wantRight ? right : left
                    spot = wantRight ? "right" : "left"
                } else if wantRight ? fitsLeft : fitsRight {
                    x = wantRight ? left : right
                    spot = wantRight ? "left" : "right"
                } else {
                    x = wantRight ? sel.maxX - gap - size.width - extra : sel.minX + gap + extra
                    spot = wantRight ? "right-in" : "left-in"
                }
                return (spot, NSRect(x: x, y: y, width: size.width, height: size.height))
            }
            let x = sel.midX - size.width / 2
            let above = sel.maxY + gap + extra, below = sel.minY - gap - size.height - extra
            let fitsAbove = above + size.height <= b.maxY, fitsBelow = below >= b.minY
            let wantTop = edge == .top
            let y: CGFloat, spot: String
            if wantTop ? fitsAbove : fitsBelow {
                y = wantTop ? above : below
                spot = wantTop ? "top" : "bottom"
            } else if wantTop ? fitsBelow : fitsAbove {
                y = wantTop ? below : above
                spot = wantTop ? "bottom" : "top"
            } else {
                y = wantTop ? sel.maxY - gap - size.height - extra : sel.minY + gap + extra
                spot = wantTop ? "top-in" : "bottom-in"
            }
            return (spot, NSRect(x: x, y: y, width: size.width, height: size.height))
        }

        // The room taken depends on the spot, and the spot on the room taken; settle in a few rounds.
        var found = attempt(0)
        for _ in 0..<3 {
            let next = attempt(used[found.spot] ?? 0)
            let settled = next.spot == found.spot
            found = next
            if settled { break }
        }
        used[found.spot] = (used[found.spot] ?? 0) + (edge.barIsVertical ? size.width : size.height) + gap

        var r = keptOnScreen(found.rect)
        // A bar on a neighbouring side can reach round the corner of a small frame. Move clear of it, the shortest way.
        for o in others where r.intersects(o.insetBy(dx: -gap / 2, dy: -gap / 2)) {
            let choices = [r.offsetBy(dx: 0, dy: o.maxY + gap - r.minY), r.offsetBy(dx: 0, dy: o.minY - gap - r.maxY),
                           r.offsetBy(dx: o.maxX + gap - r.minX, dy: 0), r.offsetBy(dx: o.minX - gap - r.maxX, dy: 0)]
            let fitting = choices.filter { b.insetBy(dx: 2, dy: 2).contains($0) }
            if let best = fitting.min(by: { hypot($0.minX - r.minX, $0.minY - r.minY) < hypot($1.minX - r.minX, $1.minY - r.minY) }) {
                r = best
            }
        }
        return r
    }

    /// Puts the size pill at the middle of the frame's top side. Returns false when it had to go inside the frame.
    @discardableResult
    private func layoutPill(_ sel: NSRect) -> Bool {
        let s = scale
        var text = "\(Int((sel.width * s).rounded())) × \(Int((sel.height * s).rounded()))"
        if let preset { text += "  ·  \(preset.shortTitle)" }
        sizePill.text = text + "  ▾"
        let size = sizePill.fittingPillSize
        var x = sel.midX - size.width / 2
        var y = sel.maxY + Self.pillGap
        let outside = y + size.height <= bounds.maxY
        if !outside { y = sel.maxY - size.height - Self.pillGap }
        x = min(max(x, bounds.minX + 2), bounds.maxX - size.width - 2)
        sizePill.frame = NSRect(origin: NSPoint(x: x.rounded(), y: y), size: size)
        return outside
    }

    // MARK: Moving and docking the toolbars

    private func wireGrips() {
        for (i, bar) in bars.enumerated() {
            bar.grip.onDragBegan = { [weak self] in self?.barDragBegan(i) }
            bar.grip.onDragMoved = { [weak self] event in
                guard let self else { return }
                self.barDragMoved(i, to: self.convert(event.locationInWindow, from: nil))
            }
            bar.grip.onDragEnded = { [weak self] in self?.barDragEnded(i) }
            bar.grip.onClick = { [weak self] in self?.showBarMenu(i) }
        }
    }

    private func barDragBegan(_ i: Int) {
        commitText()
        draggingBar = i
        NSCursor.closedHand.set()
    }

    /// While a bar is dragged by its grip: near a side of the frame it snaps to that side,
    /// anywhere else it floats with its grip under the pointer.
    private func barDragMoved(_ i: Int, to raw: NSPoint) {
        let p = clampPoint(raw)
        if let sel = selection, let edge = dockEdge(near: p, sel: sel) {
            placements[i] = .docked(edge)
        } else {
            let bar = bars[i], vertical = bar.isVertical, size = bar.fittingSize
            let g = ChromeBar.gripCentre
            let origin = vertical ? NSPoint(x: p.x - size.width / 2, y: p.y - size.height + g)
                                  : NSPoint(x: p.x - g, y: p.y - size.height / 2)
            let r = keptOnScreen(NSRect(origin: origin, size: size))
            placements[i] = .floating(x: (r.midX - bounds.minX) / max(1, bounds.width),
                                      y: (r.midY - bounds.minY) / max(1, bounds.height), vertical: vertical)
        }
        layoutChrome()
        needsDisplay = true
    }

    private func barDragEnded(_ i: Int) {
        draggingBar = nil
        savePlacements()
        layoutChrome()
        NSCursor.openHand.set()
        needsDisplay = true
    }

    /// The side of the frame the pointer is close enough to for a dragged bar to dock there.
    private func dockEdge(near p: NSPoint, sel: NSRect) -> DockEdge? {
        let reach: CGFloat = 30
        guard sel.insetBy(dx: -reach, dy: -reach).contains(p) else { return nil }
        let distances: [(DockEdge, CGFloat)] = [
            (.right, abs(p.x - sel.maxX)), (.left, abs(p.x - sel.minX)),
            (.top, abs(p.y - sel.maxY)), (.bottom, abs(p.y - sel.minY)),
        ]
        guard let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 <= reach else { return nil }
        return nearest.0
    }

    private func savePlacements() {
        Prefs.toolsBarPlacement = placements[0]
        Prefs.actionsBarPlacement = placements[1]
    }

    private func setPlacement(_ placement: BarPlacement, bar i: Int) {
        placements[i] = placement
        savePlacements()
        layoutChrome()
        needsDisplay = true
    }

    private func showBarMenu(_ i: Int) {
        let grip = bars[i].grip
        makeBarMenu(i).popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: grip)
    }

    private func makeBarMenu(_ i: Int) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, on: Bool = false, object: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = i
            item.representedObject = object
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        var floating = false
        if case .floating = placements[i] { floating = true }
        for edge in DockEdge.allCases {
            add(edge.menuTitle, #selector(pickDockEdge(_:)), on: placements[i] == .docked(edge), object: edge.rawValue)
        }
        add("Float (stays where you leave it)", #selector(pickFloat(_:)), on: floating)
        if floating {
            menu.addItem(.separator())
            add(bars[i].isVertical ? "Turn the bar sideways" : "Turn the bar upright", #selector(pickTurn(_:)))
        }
        menu.addItem(.separator())
        add("Put both bars back", #selector(pickResetBars(_:)))
        return menu
    }

    @objc private func pickDockEdge(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let edge = DockEdge(rawValue: raw) else { return }
        setPlacement(.docked(edge), bar: sender.tag)
    }

    /// Floats the bar where it is now.
    @objc private func pickFloat(_ sender: NSMenuItem) {
        let i = sender.tag
        if case .floating = placements[i] { return }
        let r = bars[i].frame
        setPlacement(.floating(x: (r.midX - bounds.minX) / max(1, bounds.width),
                               y: (r.midY - bounds.minY) / max(1, bounds.height), vertical: bars[i].isVertical), bar: i)
    }

    @objc private func pickTurn(_ sender: NSMenuItem) {
        guard case .floating(let x, let y, let vertical) = placements[sender.tag] else { return }
        setPlacement(.floating(x: x, y: y, vertical: !vertical), bar: sender.tag)
    }

    @objc private func pickResetBars(_ sender: NSMenuItem) {
        placements = [Prefs.defaultToolsBarPlacement, Prefs.defaultActionsBarPlacement]
        savePlacements()
        layoutChrome()
        needsDisplay = true
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if window?.isKeyWindow == false { window?.makeKey() }
        let p = convert(event.locationInWindow, from: nil)
        commitText()
        pendingSnapshot = nil

        if let i = selectedIndex, annotations.indices.contains(i),
           let (h, origin) = elementHandle(at: p, for: annotations[i]) {
            // Grab offset keeps the drawing from jumping when the handle isn't hit dead centre.
            let a = annotations[i]
            let trueOrigin: NSPoint
            switch h {
            case .endpoint(let k): trueOrigin = a.points[k]
            case .box(let bh): trueOrigin = point(for: bh, in: a.box)
            }
            _ = origin
            pendingSnapshot = annotations
            drag = .resizingElement(h, a, grab: NSPoint(x: p.x - trueOrigin.x, y: p.y - trueOrigin.y))
        } else if let sel = selection, let h = handle(at: p) {
            drag = .resizing(h, sel)
        } else if let sel = selection, sel.contains(p) {
            if let tool {
                selectedIndex = nil
                if tool == .text {
                    beginText(at: p)
                } else if tool == .step {
                    // Drops the next number where you click; keep the button down to slide it into place.
                    inProgress = Annotation(tool: .step, points: [p], color: color, width: strokeWidth,
                                            string: String(nextStepNumber), effect: effect)
                    drag = .drawing
                } else {
                    inProgress = Annotation(tool: tool, points: [p], color: color, width: strokeWidth,
                                            style: tool.takesLineStyle ? lineStyle : .solid,
                                            effect: tool.takesEffect ? effect : .none)
                    drag = .drawing
                }
            } else if let i = elementIndex(at: p) {
                selectedIndex = i
                if event.clickCount >= 2, annotations[i].tool == .text {
                    editText(at: i)
                } else {
                    pendingSnapshot = annotations
                    drag = .movingElement(last: p)
                }
            } else {
                selectedIndex = nil
                drag = .moving(offset: NSPoint(x: p.x - sel.minX, y: p.y - sel.minY))
                NSCursor.closedHand.set()
            }
        } else {
            selectedIndex = nil
            controller?.willStartSelection(in: self)
            previousSelection = selection
            drag = .creating(anchor: clampPoint(p))
            selection = nil
            layoutChrome()
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mousePoint = p
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            break
        case .creating(let anchor):
            let q = clampPoint(p)
            if let ratio = preset?.ratio {
                selection = rounded(constrained(anchor: anchor, to: q, ratio: ratio))
            } else {
                selection = rounded(Annotation.rect(anchor, q))
            }
            layoutChrome()
        case .moving(let offset):
            guard let sel = selection else { break }
            let x = min(max(p.x - offset.x, bounds.minX), bounds.maxX - sel.width)
            let y = min(max(p.y - offset.y, bounds.minY), bounds.maxY - sel.height)
            selection = rounded(NSRect(x: x, y: y, width: sel.width, height: sel.height))
            layoutChrome()
        case .resizing(let h, let start):
            selection = rounded(resized(start, handle: h, to: p))
            layoutChrome()
        case .drawing:
            guard var a = inProgress else { break }
            switch a.tool {
            case .pen, .marker:
                a.points.append(p)
            case .step:
                a.points = [p]
            default:
                a.points = [a.points[0], snapped(from: a.points[0], to: p, tool: a.tool, shift: shift)]
            }
            inProgress = a
        case .movingElement(let last):
            guard let i = selectedIndex, annotations.indices.contains(i) else { break }
            pushPendingSnapshot()
            annotations[i].translate(dx: p.x - last.x, dy: p.y - last.y)
            drag = .movingElement(last: p)
        case .resizingElement(let h, let original, let grab):
            guard let i = selectedIndex, annotations.indices.contains(i) else { break }
            pushPendingSnapshot()
            annotations[i] = resizedElement(original, handle: h, to: NSPoint(x: p.x - grab.x, y: p.y - grab.y), shift: shift)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mousePoint = p
        switch drag {
        case .creating:
            if let sel = selection, sel.width >= 4, sel.height >= 4 {
                resetDrawings()
            } else {
                // A stray click outside: keep what was there.
                selection = previousSelection
            }
        case .resizing(_, let start):
            if let sel = selection, sel.width < 4 || sel.height < 4 { selection = start }
        case .drawing:
            if let a = inProgress, !a.isEmpty {
                pushUndo()
                annotations.append(a)
            }
            inProgress = nil
        case .moving, .movingElement, .resizingElement, .none:
            break
        }
        drag = .none
        pendingSnapshot = nil
        previousSelection = nil
        layoutChrome()
        updateCursor(at: p)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mousePoint = p
        updateCursor(at: p)
        if tool != nil { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        mousePoint = nil
        if tool != nil { needsDisplay = true }
    }

    override func scrollWheel(with event: NSEvent) {
        var delta = event.scrollingDeltaY
        if event.hasPreciseScrollingDeltas {
            delta *= 0.08
        } else if delta != 0 {
            delta = delta > 0 ? min(3, max(1, delta.rounded())) : max(-3, min(-1, delta.rounded()))
        }
        guard delta != 0 else { return }

        if let f = textField {
            // Scrolling while typing resizes the text being typed.
            if reeditIndex == nil {
                changeStrokeWidth(by: delta)
                editingFontSize = Annotation.fontSize(strokeWidth)
            } else {
                editingFontSize = min(max(editingFontSize + delta * 2, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
            }
            f.font = Annotation.textFont(editingFontSize)
            resizeTextField()
        } else if tool != nil {
            changeStrokeWidth(by: delta)
        } else if let i = selectedIndex, annotations.indices.contains(i) {
            // Scrolling with a drawing selected changes that drawing's weight (or text size).
            pushUndoCoalesced("scroll")
            var a = annotations[i]
            if a.tool == .text {
                let old = a.fontSize
                a.fontSize = min(max(old + delta * 2, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
                let w = ceil(a.textRect.width * a.fontSize / old)
                let h = a.textHeight(forWidth: w)
                a.textRect = CGRect(x: a.textRect.minX, y: a.textRect.maxY - h, width: w, height: h)
            } else {
                a.width = min(max(a.width + delta, Annotation.widthRange.lowerBound), Annotation.widthRange.upperBound)
            }
            annotations[i] = a
        } else {
            return
        }
        needsDisplay = true
    }

    private func changeStrokeWidth(by delta: CGFloat) {
        strokeWidth = min(max(strokeWidth + delta, Annotation.widthRange.lowerBound), Annotation.widthRange.upperBound)
        Prefs.strokeWidth = strokeWidth
    }

    private func snapped(from a: NSPoint, to p: NSPoint, tool: Tool, shift: Bool) -> NSPoint {
        guard shift else { return p }
        let dx = p.x - a.x, dy = p.y - a.y
        switch tool {
        case .line, .arrow:
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let len = hypot(dx, dy)
            return NSPoint(x: a.x + cos(angle) * len, y: a.y + sin(angle) * len)
        case .rectangle, .ellipse, .blur, .spotlight:
            let side = max(abs(dx), abs(dy))
            return NSPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
        default:
            return p
        }
    }

    private func updateCursor(at p: NSPoint) {
        if isOverChrome(p) {
            let overGrip = bars.contains { !$0.isHidden && $0.convert($0.grip.frame, from: $0.stack).contains($0.convert(p, from: self)) }
            if overGrip { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        } else if let i = selectedIndex, annotations.indices.contains(i), elementHandle(at: p, for: annotations[i]) != nil {
            NSCursor.crosshair.set()
        } else if let h = handle(at: p) {
            let position: NSCursor.FrameResizePosition
            switch h {
            case .topLeft: position = .topLeft
            case .top: position = .top
            case .topRight: position = .topRight
            case .right: position = .right
            case .bottomRight: position = .bottomRight
            case .bottom: position = .bottom
            case .bottomLeft: position = .bottomLeft
            case .left: position = .left
            }
            NSCursor.frameResize(position: position, directions: .all).set()
        } else if let sel = selection, sel.contains(p) {
            if tool == nil {
                if elementIndex(at: p) != nil { NSCursor.arrow.set() } else { NSCursor.openHand.set() }
            } else if tool == .text {
                NSCursor.iBeam.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let step: CGFloat = flags.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_Escape:
            if selectedIndex != nil {
                selectedIndex = nil
                needsDisplay = true
            } else {
                controller?.cancel()
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // Return finishes: copies the picture and closes.
            if selection != nil { controller?.perform(.copy) }
        case kVK_Delete, kVK_ForwardDelete: deleteSelectedElement()
        case kVK_LeftArrow: nudge(dx: -step, dy: 0)
        case kVK_RightArrow: nudge(dx: step, dy: 0)
        case kVK_UpArrow: nudge(dx: 0, dy: step)
        case kVK_DownArrow: nudge(dx: 0, dy: -step)
        default:
            guard flags.contains(.command), let ch = event.charactersIgnoringModifiers?.lowercased() else { return }
            switch ch {
            case "c": controller?.perform(.copy)
            case "s": controller?.perform(.save)
            case "p": controller?.perform(.print)
            case "z": undoClicked()
            case "a": selectAll(nil)
            default: break
            }
        }
    }

    /// Arrow keys move the selected drawing, or the frame when nothing is selected.
    private func nudge(dx: CGFloat, dy: CGFloat) {
        if let i = selectedIndex, annotations.indices.contains(i) {
            pushUndoCoalesced("nudge")
            annotations[i].translate(dx: dx, dy: dy)
            needsDisplay = true
            return
        }
        guard let sel = selection else { return }
        let x = min(max(sel.minX + dx, bounds.minX), bounds.maxX - sel.width)
        let y = min(max(sel.minY + dy, bounds.minY), bounds.maxY - sel.height)
        selection = NSRect(x: x, y: y, width: sel.width, height: sel.height)
        layoutChrome()
        needsDisplay = true
    }

    private func deleteSelectedElement() {
        guard let i = selectedIndex, annotations.indices.contains(i) else { return }
        pushUndo()
        annotations.remove(at: i)
        renumberSteps()
        selectedIndex = nil
        needsDisplay = true
    }

    /// The number the next step marker gets.
    private var nextStepNumber: Int { annotations.filter { $0.tool == .step }.count + 1 }

    /// Keeps the step numbers running 1, 2, 3 with no gap after one is deleted.
    private func renumberSteps() {
        var n = 0
        for i in annotations.indices where annotations[i].tool == .step {
            n += 1
            annotations[i].string = String(n)
        }
    }

    // Routed here from the (hidden) Edit menu when no text is being edited.
    @objc func copy(_ sender: Any?) { controller?.perform(.copy) }

    override func selectAll(_ sender: Any?) {
        controller?.willStartSelection(in: self)
        preset = nil
        selection = bounds
        layoutChrome()
        needsDisplay = true
    }

    // MARK: Toolbar actions

    private func setTool(_ t: Tool?) {
        commitText()
        tool = t
        if t != nil { selectedIndex = nil }
        for (key, button) in toolButtons { button.isOn = key == tool }
        pointerButton.isOn = tool == nil
        needsDisplay = true
    }

    @objc private func toolClicked(_ sender: NSButton) {
        guard let t = Tool(rawValue: sender.tag) else { return }
        setTool(tool == t ? nil : t)
    }

    @objc private func pointerClicked() { setTool(nil) }

    @objc private func undoClicked() {
        if textField != nil {
            discardText()
        } else if let last = undoStack.popLast() {
            annotations = last
            selectedIndex = nil
            lastCoalescedEdit = nil
        }
        needsDisplay = true
    }

    @objc private func copyClicked() { controller?.perform(.copy) }
    @objc private func saveClicked() { controller?.perform(.save) }
    @objc private func printClicked() { controller?.perform(.print) }
    @objc private func closeClicked() { controller?.cancel() }

    @objc private func showColorMenu(_ sender: NSButton) {
        let menu = NSMenu()
        var current = color
        if textField == nil, let i = selectedIndex, annotations.indices.contains(i) { current = annotations[i].color }
        for (name, c) in Self.palette {
            let item = NSMenuItem(title: name, action: #selector(pickColor(_:)), keyEquivalent: "")
            item.target = self
            item.image = Swatch.image(color: c)
            item.representedObject = c
            item.state = c.hexString == current.hexString ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let more = NSMenuItem(title: "More Colours…", action: #selector(showColorPanel), keyEquivalent: "")
        more.target = self
        menu.addItem(more)
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.maxX + 6, y: 0), in: sender)
    }

    @objc private func pickColor(_ sender: NSMenuItem) {
        if let c = sender.representedObject as? NSColor { setColor(c) }
    }

    @objc private func showColorPanel() {
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.color = color
        panel.showsAlpha = false
        if let level = window?.level { panel.level = NSWindow.Level(rawValue: level.rawValue + 1) }
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) { setColor(sender.color) }

    /// Sets the drawing colour; also recolours the selected drawing, if there is one.
    private func setColor(_ c: NSColor) {
        color = c.usingColorSpace(.sRGB) ?? c
        Prefs.color = color
        colorButton.image = Swatch.image(color: color)
        textField?.textColor = color
        if textField == nil, let i = selectedIndex, annotations.indices.contains(i) {
            pushUndoCoalesced("colour")
            annotations[i].color = color
        }
        needsDisplay = true
    }

    /// The drawing the colour and line style menus act on, when one is selected.
    private var selectedAnnotation: Annotation? {
        guard textField == nil, let i = selectedIndex, annotations.indices.contains(i) else { return nil }
        return annotations[i]
    }

    @objc private func showStyleMenu(_ sender: NSButton) {
        makeStyleMenu().popUp(positioning: nil, at: NSPoint(x: sender.bounds.maxX + 6, y: 0), in: sender)
    }

    private func makeStyleMenu() -> NSMenu {
        let menu = NSMenu()
        var current = lineStyle
        if let a = selectedAnnotation, a.tool.takesLineStyle { current = a.style }
        for style in LineStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(pickStyle(_:)), keyEquivalent: "")
            item.target = self
            item.image = LineStyleImage.sample(style)
            item.representedObject = style.rawValue
            item.state = style == current ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func pickStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let style = LineStyle(rawValue: raw) { setLineStyle(style) }
    }

    /// Sets the line style for new drawings; also restyles the selected drawing, if it has an outline.
    private func setLineStyle(_ style: LineStyle) {
        lineStyle = style
        Prefs.lineStyle = style
        if let a = selectedAnnotation, a.tool.takesLineStyle, a.style != style, let i = selectedIndex {
            pushUndo()
            annotations[i].style = style
        }
        needsDisplay = true
    }

    @objc private func showEffectMenu(_ sender: NSButton) {
        makeEffectMenu().popUp(positioning: nil, at: NSPoint(x: sender.bounds.maxX + 6, y: 0), in: sender)
    }

    private func makeEffectMenu() -> NSMenu {
        let menu = NSMenu()
        var current = effect, sampleColor = color
        if let a = selectedAnnotation, a.tool.takesEffect {
            current = a.effect
            sampleColor = a.color
        }
        for e in Effect.allCases {
            let item = NSMenuItem(title: e.title, action: #selector(pickEffect(_:)), keyEquivalent: "")
            item.target = self
            item.image = EffectImage.sample(e, color: sampleColor)
            item.representedObject = e.rawValue
            item.state = e == current ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func pickEffect(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let e = Effect(rawValue: raw) { setEffect(e) }
    }

    /// Sets the shadow and outline for new drawings; also changes the selected drawing, if there is one.
    private func setEffect(_ e: Effect) {
        effect = e
        Prefs.effect = e
        if let a = selectedAnnotation, a.tool.takesEffect, a.effect != e, let i = selectedIndex {
            pushUndo()
            annotations[i].effect = e
        }
        needsDisplay = true
    }

    /// The text being typed, as the drawing it will become, so its effect shows while typing.
    private var typingPreview: Annotation? {
        guard let f = textField, effect != .none else { return nil }
        return Annotation(tool: .text, color: color, width: strokeWidth, string: f.stringValue,
                          fontSize: editingFontSize, textRect: f.frame.insetBy(dx: 2, dy: 0), effect: effect)
    }

    private func showPresetMenu() {
        let menu = NSMenu()
        let free = NSMenuItem(title: "Free (any shape)", action: #selector(pickPreset(_:)), keyEquivalent: "")
        free.target = self
        free.state = preset == nil ? .on : .off
        menu.addItem(free)
        menu.addItem(.separator())
        for p in SizePreset.all {
            let item = NSMenuItem(title: p.menuTitle, action: #selector(pickPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = p.id
            item.state = preset == p ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: sizePill)
    }

    @objc private func pickPreset(_ sender: NSMenuItem) {
        applyPreset(SizePreset.with(id: sender.representedObject as? String))
    }

    func applyPreset(_ p: SizePreset?) {
        preset = p
        if let p, let sel = selection { selection = rounded(reshaped(sel, ratio: p.ratio)) }
        layoutChrome()
        needsDisplay = true
    }

    // MARK: Text tool

    private func beginText(at p: NSPoint) {
        editingFontSize = Annotation.fontSize(strokeWidth)
        reeditIndex = nil
        let font = Annotation.textFont(editingFontSize)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        textTopLeft = NSPoint(x: p.x, y: p.y + lineHeight / 2)
        startTextField(string: "")
    }

    /// Double-click on a text drawing: put it back into an editable field.
    private func editText(at index: Int) {
        let a = annotations[index]
        pushUndo()
        annotations.remove(at: index)
        selectedIndex = nil
        reeditIndex = index
        editingFontSize = a.fontSize
        color = a.color
        effect = a.effect
        colorButton.image = Swatch.image(color: color)
        textTopLeft = NSPoint(x: a.textRect.minX - 2, y: a.textRect.maxY)
        startTextField(string: a.string)
    }

    private func startTextField(string: String) {
        let f = NSTextField(frame: .zero)
        f.isBordered = false
        f.isBezeled = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = Annotation.textFont(editingFontSize)
        f.textColor = color
        f.delegate = self
        f.usesSingleLineMode = false
        f.maximumNumberOfLines = 0
        f.cell?.wraps = true
        f.cell?.isScrollable = false
        f.stringValue = string
        addSubview(f)
        textField = f
        resizeTextField()
        window?.makeFirstResponder(f)
        if let editor = f.currentEditor() as? NSTextView {
            editor.insertionPointColor = color
            editor.setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }
        needsDisplay = true
    }

    private func resizeTextField() {
        guard let f = textField, let font = f.font else { return }
        let maxWidth = max(60, (selection?.maxX ?? bounds.maxX) - textTopLeft.x)
        var s = f.stringValue
        if s.isEmpty || s.hasSuffix("\n") { s += " " }
        let box = NSAttributedString(string: s, attributes: [.font: font])
            .boundingRect(with: NSSize(width: maxWidth - 16, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        let w = min(maxWidth, max(30, ceil(box.width) + 16))
        let h = ceil(box.height) + 2
        f.frame = NSRect(x: textTopLeft.x, y: textTopLeft.y - h, width: w, height: h)
    }

    private func commitText() {
        guard let f = textField else { return }
        textField = nil
        let string = f.stringValue
        let frame = f.frame
        let index = reeditIndex
        reeditIndex = nil
        f.delegate = nil
        window?.makeFirstResponder(self)
        f.removeFromSuperview()
        needsDisplay = true
        // Re-editing already saved an undo step; emptying the text just deletes the drawing.
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let a = Annotation(tool: .text, color: color, width: strokeWidth, string: string,
                           fontSize: editingFontSize, textRect: frame.insetBy(dx: 2, dy: 0), effect: effect)
        if let index {
            annotations.insert(a, at: min(index, annotations.count))
        } else {
            pushUndo()
            annotations.append(a)
        }
    }

    private func discardText() {
        guard let f = textField else { return }
        textField = nil
        f.delegate = nil
        window?.makeFirstResponder(self)
        f.removeFromSuperview()
        if reeditIndex != nil, let last = undoStack.popLast() {
            // Cancelled a re-edit: put the original text back.
            annotations = last
        }
        reeditIndex = nil
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        resizeTextField()
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if NSEvent.modifierFlags.contains(.shift) {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                commitText()
            }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            discardText()
            return true
        }
        return false
    }

    // MARK: Redact

    /// The whole screenshot blurred once, the first time a redact box needs it.
    private lazy var blurredShot: CGImage? = Self.blurred(shot, sigma: BlurGeometry.sigma * scale)

    static func blurred(_ image: CGImage, sigma: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        // Clamped so the edges of the screen don't fade into transparent.
        let out = ci.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: ci.extent)
        return CIContext(options: [.workingColorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!])
            .createCGImage(out, from: ci.extent, format: .RGBA8, colorSpace: image.colorSpace)
    }

    /// Redact boxes go under every other drawing, so an arrow pointing at a blurred
    /// spot stays sharp. They blur the screenshot itself, not the drawings.
    private func drawBlurs(_ list: [Annotation]) {
        let boxes = list.filter { $0.tool == .blur && !$0.isEmpty }
        guard !boxes.isEmpty, let blurredShot else { return }
        for a in boxes { a.drawBlur(blurredShot, screen: bounds) }
    }

    // MARK: Output

    /// The selected area at full pixel resolution with the drawings on top.
    func renderSelection() -> CGImage? {
        commitText()
        guard let sel = selection, sel.width >= 1, sel.height >= 1 else { return nil }
        let s = scale
        let pw = Int((sel.width * s).rounded()), ph = Int((sel.height * s).rounded())
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: shot.colorSpace ?? srgb, bitmapInfo: info)
                ?? CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                             space: srgb, bitmapInfo: info) else { return nil }
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -sel.minX, y: -sel.minY)
        ctx.interpolationQuality = .none
        ctx.draw(shot, in: bounds)
        ctx.interpolationQuality = .high

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        drawBlurs(annotations)
        Annotation.drawSpotlights(annotations, in: sel)
        for a in annotations { a.draw() }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Test hooks (used by --render-test)

    func testAdd(_ a: Annotation) { annotations.append(a) }
    var testAnnotations: [Annotation] { annotations }
    var testSelectedIndex: Int? { selectedIndex }
    func testSetColor(_ c: NSColor) { setColor(c) }
    func testSetLineStyle(_ s: LineStyle) { setLineStyle(s) }
    func testStyleMenu() -> NSMenu { makeStyleMenu() }
    func testSetEffect(_ e: Effect) { setEffect(e) }
    func testEffectMenu() -> NSMenu { makeEffectMenu() }
    var testIsTyping: Bool { textField != nil }
    /// Puts `string` into the text field that is open for typing, the way typing it would.
    func testType(_ string: String) {
        guard let f = textField else { return }
        f.stringValue = string
        // Leave the caret at the end, as after typing, instead of the whole text selected.
        (f.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: f))
    }
    func testCommitText() { commitText() }
    /// Runs a toolbar button through its real target and action, the way a click does.
    func testClickToolbar(tooltipPrefix: String) -> Bool {
        for bar in [toolsBar, actionsBar] {
            for case let b as ToolButton in bar.stack.arrangedSubviews where (b.toolTip ?? "").hasPrefix(tooltipPrefix) {
                b.performClick(nil)
                return true
            }
        }
        return false
    }
    var testToolbarTooltips: [String] {
        [toolsBar, actionsBar].flatMap { $0.stack.arrangedSubviews.compactMap { ($0 as? ToolButton)?.toolTip } }
    }

    var testToolbarButtonsMissingImage: [String] {
        [toolsBar, actionsBar].flatMap { $0.stack.arrangedSubviews.compactMap { ($0 as? ToolButton).flatMap { $0.image == nil ? $0.toolTip : nil } } }
    }

    /// Frames of the tools bar, the actions bar and the size pill.
    var testChromeFrames: (tools: NSRect, actions: NSRect, pill: NSRect) { (toolsBar.frame, actionsBar.frame, sizePill.frame) }
    var testBarsVertical: [Bool] { bars.map(\.isVertical) }
    var testPlacements: [BarPlacement] { placements }
    /// The middle of a bar's grip, in this view's coordinates.
    func testGripPoint(_ i: Int) -> NSPoint {
        let bar = bars[i]
        bar.layoutSubtreeIfNeeded()
        let r = convert(bar.grip.bounds, from: bar.grip)
        return NSPoint(x: r.midX, y: r.midY)
    }
    /// Drags a bar by its grip through the same steps as the mouse does.
    func testDragBar(_ i: Int, through points: [NSPoint], release: Bool = true) {
        barDragBegan(i)
        for p in points { barDragMoved(i, to: p) }
        if release { barDragEnded(i) }
    }
    func testEndBarDrag(_ i: Int) { barDragEnded(i) }
    func testBarMenu(_ i: Int) -> NSMenu { makeBarMenu(i) }
    func testResetBars() {
        placements = [Prefs.defaultToolsBarPlacement, Prefs.defaultActionsBarPlacement]
        savePlacements()
        layoutChrome()
    }
    func testHandle(at p: NSPoint) -> Handle? { handle(at: p) }

    func testSelect(tool t: Tool?, mouse: NSPoint, width: CGFloat) {
        setTool(t)
        strokeWidth = width
        mousePoint = mouse
        needsDisplay = true
    }
}
