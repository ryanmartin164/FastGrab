import AppKit

/// One sheet of paper with the screenshot on it, as large as fits inside half-inch margins.
final class PrintPageView: NSView {
    /// 0.5 inch: the same margins the Letter and Tabloid selection shapes assume.
    static let margin: CGFloat = 36

    private let image: CGImage

    init(image: CGImage) {
        self.image = image
        super.init(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Where the image goes on a sheet: inside the margins and the printer's printable area,
    /// centred, as large as fits without stretching.
    static func imageRect(imageSize: NSSize, paper: NSSize, printable: NSRect) -> NSRect {
        var area = NSRect(origin: .zero, size: paper).insetBy(dx: margin, dy: margin)
        let reachable = area.intersection(printable)
        if reachable.width > 1, reachable.height > 1 { area = reachable }
        guard imageSize.width > 0, imageSize.height > 0, area.width > 0, area.height > 0 else { return .zero }
        let k = min(area.width / imageSize.width, area.height / imageSize.height)
        let w = imageSize.width * k, h = imageSize.height * k
        return NSRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    // The paper size and orientation can change in the print panel, so the sheet is sized here.
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        if let info = NSPrintOperation.current?.printInfo { setFrameSize(info.paperSize) }
        range.pointee = NSRange(location: 1, length: 1)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect { bounds }

    // The sheet is the whole page, so it sits at the page corner. (Left alone, AppKit shifts it to
    // the corner of the printable area, which would push the picture off centre.)
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint { .zero }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let printable = NSPrintOperation.current?.printInfo.imageablePageBounds ?? bounds
        ctx.interpolationQuality = .high
        ctx.draw(image, in: Self.imageRect(imageSize: NSSize(width: image.width, height: image.height),
                                           paper: bounds.size, printable: printable))
    }
}

@MainActor
enum Printing {
    /// Print settings for one screenshot: turned to suit its shape. The page view covers the
    /// whole sheet and applies the margins itself, so the settings carry none.
    static func printInfo(for image: CGImage) -> NSPrintInfo {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = image.width > image.height ? .landscape : .portrait
        info.leftMargin = 0
        info.rightMargin = 0
        info.topMargin = 0
        info.bottomMargin = 0
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.scalingFactor = 1
        return info
    }

    static func operation(for image: CGImage, info: NSPrintInfo? = nil) -> NSPrintOperation {
        let op = NSPrintOperation(view: PrintPageView(image: image), printInfo: info ?? printInfo(for: image))
        op.jobTitle = "FastGrab screenshot"
        op.printPanel.options.insert([.showsPaperSize, .showsOrientation, .showsPreview])
        return op
    }

    /// Runs the same print job into a PDF file instead of a printer, with no panel (used by --render-test).
    static func writePDF(_ image: CGImage, to url: URL, landscape: Bool? = nil) -> Bool {
        let info = printInfo(for: image)
        if let landscape { info.orientation = landscape ? .landscape : .portrait }
        info.jobDisposition = .save
        info.dictionary().setObject(url, forKey: NSPrintInfo.AttributeKey.jobSavingURL.rawValue as NSString)
        let op = operation(for: image, info: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        return op.run()
    }
}
