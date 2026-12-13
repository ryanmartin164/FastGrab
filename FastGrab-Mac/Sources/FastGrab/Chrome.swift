import AppKit

/// A square icon button used in the toolbars around the selection.
final class ToolButton: NSButton {
    var isOn = false { didSet { needsDisplay = true; updateTint() } }
    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    static let side: CGFloat = 28

    init(symbol: String, tooltip: String, target: AnyObject?, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isBordered = false
        imagePosition = .imageOnly
        title = ""
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        toolTip = tooltip
        self.target = target
        self.action = action
        refusesFirstResponder = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.side).isActive = true
        heightAnchor.constraint(equalToConstant: Self.side).isActive = true
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateTint() {
        contentTintColor = isOn ? .white : .labelColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
        if isOn {
            NSColor.controlAccentColor.setFill()
            bg.fill()
        } else if hovering {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            bg.fill()
        }
        super.draw(dirtyRect)
    }
}

/// The dotted strip at the start of a toolbar. Drag it to move the bar; click it for the docking choices.
final class BarGrip: NSView {
    static let thickness: CGFloat = 12
    var vertical = false { didSet { needsDisplay = true } }
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSEvent) -> Void)?
    var onDragEnded: (() -> Void)?
    var onClick: (() -> Void)?
    private var downPoint: NSPoint?
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let d = downPoint else { return }
        let p = event.locationInWindow
        if !dragging {
            // A few points of slack, so a click with a slightly unsteady hand still opens the menu.
            guard hypot(p.x - d.x, p.y - d.y) > 3 else { return }
            dragging = true
            onDragBegan?()
        }
        onDragMoved?(event)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging { onDragEnded?() } else if downPoint != nil { onClick?() }
        downPoint = nil
        dragging = false
    }

    override func draw(_ dirtyRect: NSRect) {
        // Two rows of three dots, lying along the strip.
        NSColor.labelColor.withAlphaComponent(0.45).setFill()
        let dot: CGFloat = 2.4, step: CGFloat = 4.5
        for long in -1...1 {
            for short in 0...1 {
                let a = CGFloat(long) * step, b = (CGFloat(short) - 0.5) * step
                let c = vertical ? NSPoint(x: bounds.midX + a, y: bounds.midY + b) : NSPoint(x: bounds.midX + b, y: bounds.midY + a)
                NSBezierPath(ovalIn: NSRect(x: c.x - dot / 2, y: c.y - dot / 2, width: dot, height: dot)).fill()
            }
        }
    }
}

/// Rounded container that holds a row or column of tool buttons, with a grip to move it by.
final class ChromeBar: NSView {
    let stack = NSStackView()
    let grip = BarGrip()
    private static let padding: CGFloat = 4
    /// From the bar's leading end to the middle of its grip.
    static let gripCentre = padding + BarGrip.thickness / 2
    private var gripWidth: NSLayoutConstraint!
    private var gripHeight: NSLayoutConstraint!
    private var separators: [(width: NSLayoutConstraint, height: NSLayoutConstraint)] = []

    /// True when the buttons run top to bottom.
    var isVertical: Bool {
        get { stack.orientation == .vertical }
        set {
            guard newValue != isVertical else { return }
            stack.orientation = newValue ? .vertical : .horizontal
            applyOrientation()
        }
    }

    init(vertical: Bool) {
        super.init(frame: .zero)
        stack.orientation = vertical ? .vertical : .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let p = Self.padding
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: p),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -p),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: p),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -p),
        ])
        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.toolTip = "Drag to move this bar. Drop it on a side of the frame to dock it there. Click for more."
        gripWidth = grip.widthAnchor.constraint(equalToConstant: 0)
        gripHeight = grip.heightAnchor.constraint(equalToConstant: 0)
        gripWidth.isActive = true
        gripHeight.isActive = true
        stack.addArrangedSubview(grip)
        applyOrientation()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyOrientation() {
        let vertical = isVertical
        grip.vertical = vertical
        gripWidth.constant = vertical ? ToolButton.side : BarGrip.thickness
        gripHeight.constant = vertical ? BarGrip.thickness : ToolButton.side
        for s in separators {
            s.width.constant = vertical ? 18 : 1
            s.height.constant = vertical ? 1 : 18
        }
        needsLayout = true
        needsDisplay = true
    }

    func add(_ view: NSView) { stack.addArrangedSubview(view) }

    func addSeparator() {
        let vertical = isVertical
        let sep = SeparatorView()
        sep.translatesAutoresizingMaskIntoConstraints = false
        let w = sep.widthAnchor.constraint(equalToConstant: vertical ? 18 : 1)
        let h = sep.heightAnchor.constraint(equalToConstant: vertical ? 1 : 18)
        w.isActive = true
        h.isActive = true
        separators.append((w, h))
        stack.addArrangedSubview(sep)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    // Swallow clicks so they don't start a new selection underneath the bar.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class SeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }
}

/// The small pill above the selection that shows its pixel size; click it for print-size presets.
final class SizePill: NSView {
    var text = "" { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    private var attributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
    }

    var fittingPillSize: NSSize {
        let s = (text as NSString).size(withAttributes: attributes)
        return NSSize(width: ceil(s.width) + 16, height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        NSColor.black.withAlphaComponent(0.75).setFill()
        path.fill()
        let s = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: 8, y: (bounds.height - s.height) / 2), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

enum Swatch {
    static func image(color: NSColor, side: CGFloat = 16) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            color.setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(0.35).setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
    }
}

/// Pictures of the line styles, drawn with the same code as the drawings themselves.
enum LineStyleImage {
    /// A short sample of `style` for the menu.
    static func sample(_ style: LineStyle) -> NSImage {
        let image = NSImage(size: NSSize(width: 76, height: 14), flipped: false) { rect in
            Annotation(tool: .line, points: [CGPoint(x: 3, y: rect.midY), CGPoint(x: rect.maxX - 3, y: rect.midY)],
                       color: .black, width: 2, style: style).draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Toolbar icon: a solid, a dashed and a dotted line.
    static let toolbarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let weight: CGFloat = 1.6
            let solid = NSBezierPath()
            solid.lineWidth = weight
            solid.lineCapStyle = .round
            solid.move(to: NSPoint(x: 2.5, y: 14))
            solid.line(to: NSPoint(x: 15.5, y: 14))
            solid.stroke()
            let dashes = NSBezierPath()
            dashes.lineWidth = weight
            for x in [1.7, 7.1, 12.5] as [CGFloat] {
                dashes.move(to: NSPoint(x: x, y: 9))
                dashes.line(to: NSPoint(x: x + 3.8, y: 9))
            }
            dashes.stroke()
            for i in 0..<5 {
                let x = 2.5 + CGFloat(i) * 3.25
                NSBezierPath(ovalIn: NSRect(x: x - weight / 2, y: 4 - weight / 2, width: weight, height: weight)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// Pictures of the shadow and outline effects, drawn with the same code as the drawings themselves.
enum EffectImage {
    static let sampleSize = NSSize(width: 76, height: 20)

    /// A word and a short line in `color` with `effect`, on a grey chip so that both a white
    /// outline and a dark shadow show up whatever the menu's own colour is.
    static func sample(_ effect: Effect, color: NSColor) -> NSImage {
        NSImage(size: sampleSize, flipped: false) { rect in
            NSColor(srgbRed: 0.56, green: 0.57, blue: 0.6, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).fill()
            var word = Annotation(tool: .text, color: color, width: 2, string: "Abc", fontSize: 13)
            word.textRect = CGRect(x: 7, y: 1.5, width: 36, height: 17)
            word.effect = effect
            word.draw()
            Annotation(tool: .line, points: [CGPoint(x: 42, y: rect.midY), CGPoint(x: rect.maxX - 8, y: rect.midY)],
                       color: color, width: 2.5, effect: effect).draw()
            return true
        }
    }

    /// Toolbar icon: a square with its shadow showing behind it.
    static let toolbarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let front = NSRect(x: 2, y: 6, width: 10, height: 10), back = front.offsetBy(dx: 4, dy: -4)
            // Cut the front square (and a hair's gap round it) out of the shadow, then draw both.
            let shadow = NSBezierPath(roundedRect: back, xRadius: 2.2, yRadius: 2.2)
            shadow.append(NSBezierPath(roundedRect: front.insetBy(dx: -1.2, dy: -1.2), xRadius: 3, yRadius: 3).reversed)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: back).addClip()
            NSColor.black.withAlphaComponent(0.45).setFill()
            shadow.windingRule = .nonZero
            shadow.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: front, xRadius: 2.2, yRadius: 2.2).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
