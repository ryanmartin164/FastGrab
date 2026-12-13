import AppKit

enum Tool: Int, CaseIterable {
    case pen, line, arrow, ellipse, rectangle, marker, text, step, spotlight, blur

    var symbol: String {
        switch self {
        case .pen: return "pencil"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .ellipse: return "circle"
        case .rectangle: return "rectangle"
        case .marker: return "highlighter"
        case .text: return "textformat"
        case .step: return "1.circle"
        case .spotlight: return "rectangle.center.inset.filled"
        case .blur: return "eye.slash"
        }
    }

    var tooltip: String {
        switch self {
        case .pen: return "Pen"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .ellipse: return "Ellipse"
        case .rectangle: return "Rectangle"
        case .marker: return "Marker"
        case .text: return "Text"
        case .step: return "Step number — click to drop 1, 2, 3 in order"
        case .spotlight: return "Spotlight — drag a box to dim everything outside it"
        case .blur: return "Redact — drag a box to blur what is under it"
        }
    }

    /// The marker, text, step number, spotlight and blur have no outline to restyle.
    var takesLineStyle: Bool { self != .marker && self != .text && self != .blur && self != .step && self != .spotlight }

    /// The marker is see-through on purpose, so it gets no shadow or outline; nor does a blur or a spotlight.
    var takesEffect: Bool { self != .marker && self != .blur && self != .spotlight }

    /// Drawn as a box between two corners, like the rectangle.
    var isBox: Bool { self == .rectangle || self == .ellipse || self == .blur || self == .spotlight }

    /// Changes the screenshot under it instead of drawing on top, so it has no colour of its own.
    var isScreenEffect: Bool { self == .blur || self == .spotlight }
}

/// How the redact tool blurs. The Windows version uses the same numbers.
enum BlurGeometry {
    /// Gaussian blur radius (sigma) in points. Strong enough that text of any normal size
    /// cannot be read back, however short it is.
    static let sigma: CGFloat = 10
    /// A box smaller than this on either side is a stray click, not a redaction.
    static let minimumSide: CGFloat = 4
}

/// The spotlight tool. The Windows version uses the same numbers.
enum SpotlightGeometry {
    /// How dark everything outside the spotlight boxes gets.
    static let darkness: CGFloat = 0.55
    static let minimumSide: CGFloat = 4
}

/// The numbered step marker. The Windows version uses the same numbers.
enum StepGeometry {
    /// Diameter of the disc for a given line weight.
    static func diameter(_ w: CGFloat) -> CGFloat { 18 + w * 2 }
    /// Size of the number, as a share of the disc; two digits get a little less.
    static func fontSize(diameter: CGFloat, digits: Int) -> CGFloat { diameter * (digits > 1 ? 0.5 : 0.6) }
}

/// A finish that lifts a drawing off a busy screenshot.
enum Effect: String, CaseIterable {
    case none, shadow, outline, both

    var title: String {
        switch self {
        case .none: return "No effect"
        case .shadow: return "Shadow"
        case .outline: return "Outline"
        case .both: return "Shadow and outline"
        }
    }

    var hasShadow: Bool { self == .shadow || self == .both }
    var hasOutline: Bool { self == .outline || self == .both }
}

/// Where the copies of a drawing go that make up its shadow and outline. The Windows version
/// uses the same numbers, so both look alike.
enum EffectGeometry {
    /// 1 for ordinary lines and text, growing to 3 for the heaviest, so the effect keeps pace.
    static func size(weight: CGFloat) -> CGFloat { min(3, max(1, 0.75 + weight / 12)) }

    /// How far the outline stands out from the drawing.
    static func outlineRadius(size: CGFloat) -> CGFloat { 1.5 * size }

    /// A ring of copies around the drawing; filled in, they read as one even outline.
    static func outlineOffsets(radius: CGFloat) -> [CGPoint] {
        let count = radius <= 2 ? 8 : 12
        return (0..<count).map {
            let angle = 2 * CGFloat.pi * CGFloat($0) / CGFloat(count)
            return CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }
    }

    /// Nine faint copies, down and to the right: one in the middle and a ring round it, which
    /// gives the shadow its soft edge. `extra` pushes it clear of an outline. `down` is +1 where
    /// y grows downwards (Windows) and -1 where it grows upwards (the Mac).
    static func shadowOffsets(size: CGFloat, extra: CGFloat, down: CGFloat) -> [CGPoint] {
        let dx = 1.25 * size + extra * 0.5, dy = (2 * size + extra * 0.5) * down
        let blur = 1.5 * size
        var offsets = [CGPoint(x: dx, y: dy)]
        for i in 0..<8 {
            let angle = CGFloat.pi / 4 * CGFloat(i)
            offsets.append(CGPoint(x: dx + cos(angle) * blur, y: dy + sin(angle) * blur))
        }
        return offsets
    }

    /// How dark the shadow is where all nine copies overlap.
    static let shadowDarkness: CGFloat = 0.55
    /// Opacity of each copy, so that nine of them add up to `shadowDarkness`.
    static let shadowCopyAlpha: CGFloat = 1 - pow(1 - shadowDarkness, 1.0 / 9.0)

    /// White round most colours, near-black round the light ones, where white would not show.
    static func outlineIsDark(red: CGFloat, green: CGFloat, blue: CGFloat) -> Bool {
        0.299 * red + 0.587 * green + 0.114 * blue > 0.7
    }
}

/// How a drawing's outline is stroked. Weight is separate: it follows the scroll wheel.
enum LineStyle: String, CaseIterable {
    case solid, dotted, dashed, longDash, dashDot, dashDotDot, double

    var title: String {
        switch self {
        case .solid: return "Solid"
        case .dotted: return "Dotted"
        case .dashed: return "Dashed"
        case .longDash: return "Long dash"
        case .dashDot: return "Dash dot"
        case .dashDotDot: return "Dash dot dot"
        case .double: return "Double"
        }
    }

    /// Dash and gap lengths in multiples of the line width. Empty for the styles that aren't plain dashes.
    var dashes: [CGFloat] {
        switch self {
        case .solid, .dotted, .double: return []
        case .dashed: return [3, 2]
        case .longDash: return [6, 3]
        case .dashDot: return [4, 2, 1, 2]
        case .dashDotDot: return [4, 2, 1, 2, 1, 2]
        }
    }
}

struct Annotation {
    var tool: Tool
    var points: [CGPoint] = []
    var color: NSColor
    var width: CGFloat
    var string: String = ""
    var fontSize: CGFloat = 16
    var textRect: CGRect = .zero
    var style: LineStyle = .solid
    var effect: Effect = .none

    static let widthRange: ClosedRange<CGFloat> = 1...30

    static func markerWidth(_ w: CGFloat) -> CGFloat { max(10, w * 4) }
    static func fontSize(_ w: CGFloat) -> CGFloat { 10 + w * 2 }
    /// Thickness of each of the two lines in the double style; the gap between them is the same.
    static func doubleLineWidth(_ w: CGFloat) -> CGFloat { max(1, w / 2) }

    /// Diameter of the size-indicator circle that follows the cursor.
    static func cursorDiameter(tool: Tool, width: CGFloat) -> CGFloat {
        switch tool {
        case .marker: return markerWidth(width)
        case .text: return fontSize(width)
        case .step: return StepGeometry.diameter(width)
        case .blur, .spotlight: return 0
        default: return width
        }
    }

    var isEmpty: Bool {
        switch tool {
        case .text: return string.isEmpty
        case .pen, .marker, .step: return points.isEmpty
        case .blur, .spotlight:
            guard points.count == 2 else { return true }
            return abs(points[1].x - points[0].x) < BlurGeometry.minimumSide || abs(points[1].y - points[0].y) < BlurGeometry.minimumSide
        default:
            guard points.count == 2 else { return true }
            return hypot(points[1].x - points[0].x, points[1].y - points[0].y) < 1
        }
    }

    func draw() {
        drawEffects()
        drawPlain()
    }

    /// Colour of the outline effect: whichever of white and near-black stands out from the drawing.
    var outlineColor: NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        return EffectGeometry.outlineIsDark(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
            ? NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1) : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }

    /// 1 for ordinary drawings, up to 3 for the heaviest lines and biggest text.
    var effectSize: CGFloat {
        EffectGeometry.size(weight: tool == .text ? fontSize / 5 : tool == .step ? width : drawnWidth)
    }

    /// How far the shadow and outline can reach beyond the drawing itself.
    var effectReach: CGFloat {
        guard tool.takesEffect, effect != .none else { return 0 }
        let size = effectSize
        let outline = effect.hasOutline ? EffectGeometry.outlineRadius(size: size) : 0
        return effect.hasShadow ? 2 * size + outline * 0.5 + 1.5 * size + 1 : outline + 1
    }

    /// The shadow and outline that sit behind the drawing: copies of it in another colour,
    /// each nudged a little, so they follow any shape, line style or text exactly.
    func drawEffects() {
        guard tool.takesEffect, effect != .none, !isEmpty,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = effectSize
        let radius = effect.hasOutline ? EffectGeometry.outlineRadius(size: size) : 0
        var copy = self
        copy.effect = .none
        // A step number's shadow and outline follow the disc only, not the digit inside it.
        if tool == .step { copy.string = "" }
        func stamp(_ offsets: [CGPoint]) {
            for o in offsets {
                ctx.saveGState()
                ctx.translateBy(x: o.x, y: o.y)
                copy.drawPlain()
                ctx.restoreGState()
            }
        }
        if effect.hasShadow {
            copy.color = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: EffectGeometry.shadowCopyAlpha)
            stamp(EffectGeometry.shadowOffsets(size: size, extra: radius, down: -1))
        }
        if effect.hasOutline {
            copy.color = outlineColor
            stamp(EffectGeometry.outlineOffsets(radius: radius))
        }
    }

    /// The drawing itself, with no shadow or outline.
    func drawPlain() {
        switch tool {
        case .pen:
            stroke(Self.smoothPath(points), length: Self.length(points))
        case .marker:
            let path = Self.smoothPath(points)
            path.lineWidth = Self.markerWidth(width)
            color.withAlphaComponent(0.4).setStroke()
            path.stroke()
        case .line:
            guard points.count == 2 else { return }
            let path = NSBezierPath()
            path.move(to: points[0])
            path.line(to: points[1])
            path.lineCapStyle = .round
            stroke(path, length: Self.length(points))
        case .arrow:
            drawArrow()
        case .rectangle:
            guard points.count == 2 else { return }
            let r = Self.rect(points[0], points[1])
            let path = NSBezierPath(rect: r)
            path.lineJoinStyle = .miter
            stroke(path, length: 2 * (r.width + r.height))
        case .ellipse:
            guard points.count == 2 else { return }
            let r = Self.rect(points[0], points[1])
            // Ramanujan's approximation of the circumference, to space dots evenly.
            let a = r.width / 2, b = r.height / 2
            stroke(NSBezierPath(ovalIn: r), length: .pi * (3 * (a + b) - sqrt((3 * a + b) * (a + 3 * b))))
        case .text:
            attributedText.draw(in: textRect)
        case .step:
            drawStep()
        case .blur, .spotlight:
            // These change the screenshot under them, so the overlay draws them (see drawBlur, drawSpotlights).
            break
        }
    }

    /// The colour of a step number's digit: white on most colours, near-black on the light ones.
    var stepDigitColor: NSColor { outlineColor }

    private func drawStep() {
        guard let c = points.first else { return }
        let d = StepGeometry.diameter(width)
        let disc = NSRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
        color.setFill()
        NSBezierPath(ovalIn: disc).fill()
        guard !string.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: StepGeometry.fontSize(diameter: d, digits: string.count), weight: .bold)
        let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: stepDigitColor])
        let size = text.size()
        // Centred on the digits' cap height, which looks centred; the line box sits a little low.
        let y = c.y - font.capHeight / 2 + font.descender
        text.draw(at: NSPoint(x: c.x - size.width / 2, y: y))
    }

    /// Darkens `area` except inside the spotlight boxes in `list`. Boxes may overlap.
    static func drawSpotlights(_ list: [Annotation], in area: CGRect) {
        let boxes = list.filter { $0.tool == .spotlight && !$0.isEmpty }
        guard !boxes.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: area)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: SpotlightGeometry.darkness))
        ctx.fill(area)
        ctx.setBlendMode(.clear)
        for a in boxes { ctx.fill(rect(a.points[0], a.points[1])) }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// Paints the part of `blurred` (a blurred copy of the whole screenshot, laid out over
    /// `screen`) that falls inside this redact box.
    func drawBlur(_ blurred: CGImage, screen: CGRect) {
        guard tool == .blur, points.count == 2, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: Self.rect(points[0], points[1]))
        ctx.interpolationQuality = .high
        ctx.draw(blurred, in: screen)
        ctx.restoreGState()
    }

    /// Strokes `path` in this drawing's colour, weight and line style. `length` is roughly how
    /// long the path is, used to space dots evenly so one lands on each end.
    private func stroke(_ path: NSBezierPath, length: CGFloat) {
        color.setStroke()
        path.lineWidth = width
        // Too short to show a pattern (a single click with the pen): draw it plain.
        guard style != .solid, length >= 1 else {
            path.stroke()
            return
        }
        switch style {
        case .solid:
            path.stroke()
        case .dotted:
            // A zero-length dash with round ends is a round dot.
            var gap = max(width * 2, 3)
            // A hair short of an even split, so the last dot is not lost to rounding at the very end.
            if length > gap { gap = length / (length / gap).rounded() * 0.9999 }
            path.lineCapStyle = .round
            path.setLineDash([0, gap], count: 2, phase: 0)
            path.stroke()
        case .double:
            guard let ctx = NSGraphicsContext.current?.cgContext else {
                path.stroke()
                return
            }
            // One wide stroke with its middle third cut back out, so the screenshot shows between the lines.
            let line = Self.doubleLineWidth(width)
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineCap(.butt)
            ctx.setLineJoin(path.lineJoinStyle == .miter ? .miter : .round)
            ctx.addPath(path.cgPath)
            ctx.setLineWidth(line * 3)
            ctx.strokePath()
            ctx.setBlendMode(.clear)
            ctx.addPath(path.cgPath)
            ctx.setLineWidth(line)
            ctx.strokePath()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        case .dashed, .longDash, .dashDot, .dashDotDot:
            let unit = max(width, 2)
            let pattern = style.dashes.map { $0 * unit }
            path.lineCapStyle = .butt
            path.setLineDash(pattern, count: pattern.count, phase: 0)
            path.stroke()
        }
    }

    /// Length of the straight segments joining `pts`.
    static func length(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        return (1..<pts.count).reduce(0) { $0 + hypot(pts[$1].x - pts[$1 - 1].x, pts[$1].y - pts[$1 - 1].y) }
    }

    static func textFont(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }

    var attributedText: NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: Self.textFont(fontSize), .foregroundColor: color])
    }

    /// Height the text needs when wrapped to `width`.
    func textHeight(forWidth width: CGFloat) -> CGFloat {
        let box = attributedText.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                              options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(box.height) + 2
    }

    // MARK: Editing an existing element

    /// Stroke width as drawn (the marker and the double line are wider than their nominal width).
    var drawnWidth: CGFloat {
        if tool == .marker { return Self.markerWidth(width) }
        if tool.isScreenEffect || tool == .step { return 0 }
        if style == .double, tool.takesLineStyle { return Self.doubleLineWidth(width) * 3 }
        return width
    }

    /// Geometric bounding box, ignoring stroke width.
    var box: CGRect {
        if tool == .text { return textRect }
        guard let first = points.first else { return .zero }
        if tool == .step {
            let d = StepGeometry.diameter(width)
            return CGRect(x: first.x - d / 2, y: first.y - d / 2, width: d, height: d)
        }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func hitTest(_ p: CGPoint) -> Bool {
        let tol = max(6, drawnWidth / 2 + 3)
        switch tool {
        case .text:
            return textRect.insetBy(dx: -3, dy: -3).contains(p)
        case .pen, .marker, .line, .arrow:
            guard let first = points.first else { return false }
            if points.count == 1 { return hypot(p.x - first.x, p.y - first.y) <= tol }
            for i in 1..<points.count where Self.distance(p, toSegment: points[i - 1], points[i]) <= tol { return true }
            return false
        case .step:
            guard let c = points.first else { return false }
            return hypot(p.x - c.x, p.y - c.y) <= StepGeometry.diameter(width) / 2 + 3
        case .blur, .spotlight:
            // The whole box is solid, so a click anywhere in it picks it up.
            return box.insetBy(dx: -4, dy: -4).contains(p)
        case .rectangle:
            // Only the outline is clickable, so a big box doesn't block what's inside it.
            let r = box
            guard r.insetBy(dx: -tol, dy: -tol).contains(p) else { return false }
            let inner = r.insetBy(dx: tol, dy: tol)
            return inner.isNull || inner.width <= 0 || inner.height <= 0 || !inner.contains(p)
        case .ellipse:
            let r = box
            let rx = r.width / 2, ry = r.height / 2
            guard rx > 0.5, ry > 0.5 else { return r.insetBy(dx: -tol, dy: -tol).contains(p) }
            let d = hypot((p.x - r.midX) / rx, (p.y - r.midY) / ry)
            return abs(d - 1) * min(rx, ry) <= tol
        }
    }

    mutating func translate(dx: CGFloat, dy: CGFloat) {
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        textRect.origin.x += dx
        textRect.origin.y += dy
    }

    /// Stretch the points so that `old` maps onto `new`.
    mutating func remap(from old: CGRect, to new: CGRect) {
        let sx = old.width > 0.5 ? new.width / old.width : 1
        let sy = old.height > 0.5 ? new.height / old.height : 1
        points = points.map {
            CGPoint(x: old.width > 0.5 ? new.minX + ($0.x - old.minX) * sx : $0.x + (new.midX - old.midX),
                    y: old.height > 0.5 ? new.minY + ($0.y - old.minY) * sy : $0.y + (new.midY - old.midY))
        }
    }

    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func drawArrow() {
        guard points.count == 2 else { return }
        let a = points[0], b = points[1]
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0.5 else { return }
        let dir = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let normal = CGPoint(x: -dir.y, y: dir.x)
        let head = min(max(12, width * 4.5), length)
        let halfBase = head * 0.42
        let base = CGPoint(x: b.x - dir.x * head, y: b.y - dir.y * head)

        if length > head {
            let shaft = NSBezierPath()
            shaft.move(to: a)
            // Overlap slightly into the head so there is no seam.
            shaft.line(to: CGPoint(x: base.x + dir.x, y: base.y + dir.y))
            shaft.lineCapStyle = .round
            stroke(shaft, length: length - head + 1)
        }

        let tri = NSBezierPath()
        tri.move(to: b)
        tri.line(to: CGPoint(x: base.x + normal.x * halfBase, y: base.y + normal.y * halfBase))
        tri.line(to: CGPoint(x: base.x - normal.x * halfBase, y: base.y - normal.y * halfBase))
        tri.close()
        color.setFill()
        tri.fill()
    }

    static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    static func smoothPath(_ pts: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 1 {
            path.line(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }
        if pts.count == 2 {
            path.line(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.curve(to: mid, controlPoint: pts[i])
        }
        path.line(to: pts[pts.count - 1])
        return path
    }
}
