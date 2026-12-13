import AppKit

/// Offscreen self-test: draws the overlay over a fake screenshot and writes PNGs so the
/// look and the exported image can be checked without Screen Recording permission.
@MainActor
enum RenderTest {
    static func run(outputDirectory: String) {
        let dir = URL(fileURLWithPath: outputDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let pointSize = NSSize(width: 1200, height: 750)
        let scale: CGFloat = 2
        let shot = fakeScreenshot(pointSize: pointSize, scale: scale)
        // Start from the plain settings, whatever an earlier run left behind.
        Prefs.lineStyle = .solid
        Prefs.effect = .none
        Prefs.toolsBarPlacement = Prefs.defaultToolsBarPlacement
        Prefs.actionsBarPlacement = Prefs.defaultActionsBarPlacement

        // 1. Free selection with every drawing tool.
        let view = makeView(shot: shot, pointSize: pointSize)
        view.setSelection(NSRect(x: 220, y: 170, width: 700, height: 440))
        let red = NSColor(hex: "FF2D21")!
        view.testAdd(Annotation(tool: .pen, points: stride(from: 0.0, to: 160.0, by: 8.0).map {
            CGPoint(x: 260 + $0, y: 560 + sin($0 / 18) * 18)
        }, color: red, width: 3))
        view.testAdd(Annotation(tool: .line, points: [CGPoint(x: 260, y: 500), CGPoint(x: 420, y: 470)], color: red, width: 3))
        view.testAdd(Annotation(tool: .arrow, points: [CGPoint(x: 470, y: 560), CGPoint(x: 640, y: 480)], color: red, width: 3))
        view.testAdd(Annotation(tool: .arrow, points: [CGPoint(x: 470, y: 440), CGPoint(x: 640, y: 400)], color: NSColor(hex: "0A7AFF")!, width: 9))
        view.testAdd(Annotation(tool: .ellipse, points: [CGPoint(x: 680, y: 480), CGPoint(x: 800, y: 570)], color: red, width: 3))
        view.testAdd(Annotation(tool: .rectangle, points: [CGPoint(x: 700, y: 330), CGPoint(x: 880, y: 430)], color: NSColor(hex: "30B94D")!, width: 5))
        view.testAdd(Annotation(tool: .marker, points: [CGPoint(x: 260, y: 372), CGPoint(x: 330, y: 374), CGPoint(x: 420, y: 370)], color: NSColor(hex: "FFD60A")!, width: 5))
        var sample = Annotation(tool: .text, color: red, width: 6, string: "Text tool sample", fontSize: Annotation.fontSize(6))
        sample.textRect = CGRect(x: 262, y: 250, width: 300, height: sample.textHeight(forWidth: 300))
        view.testAdd(sample)
        view.testSelect(tool: .arrow, mouse: NSPoint(x: 600, y: 300), width: 14)
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-free.png"))
        if let out = view.renderSelection() {
            write(out, to: dir.appendingPathComponent("export.png"))
            print("export pixels: \(out.width)x\(out.height)")
            for q in [100, 60] {
                let d = ImageOutput.data(out, pointSize: NSSize(width: 700, height: 440), format: .jpeg, quality: q)
                print("jpeg q\(q): \(d?.count ?? 0) bytes")
            }
            print("png: \(ImageOutput.data(out, pointSize: NSSize(width: 700, height: 440), format: .png, quality: 0)?.count ?? 0) bytes")
        }

        // 2. Print-size preset applied to an existing selection.
        let view2 = makeView(shot: shot, pointSize: pointSize)
        view2.setSelection(NSRect(x: 300, y: 200, width: 500, height: 420))
        for id in ["4x6L", "5x7P", "letterP", "tabloidL"] {
            view2.applyPreset(SizePreset.with(id: id))
            if let s = view2.selection {
                print("preset \(id): \(Int(s.width))x\(Int(s.height)) ratio \(String(format: "%.4f", s.width / s.height)) want \(String(format: "%.4f", SizePreset.with(id: id)!.ratio))")
            }
        }
        write(composite(view: view2, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-preset.png"))

        // 3. Selection hard against the bottom-right corner: toolbars must stay on screen.
        let view3 = makeView(shot: shot, pointSize: pointSize)
        view3.setSelection(NSRect(x: 700, y: 0, width: 500, height: 750))
        write(composite(view: view3, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-edge.png"))

        // 4. Selecting, moving, resizing, recolouring and deleting drawings with synthesized input.
        editingTest(shot: shot, pointSize: pointSize, dir: dir)

        // 5. Hotkey recorder driven through the real event path.
        hotkeyTest()

        // 6. Every line style, on every tool that takes one.
        lineStyleTest(shot: shot, pointSize: pointSize, dir: dir)

        // 7. Shadow and outline, on every tool that takes them.
        effectTest(pointSize: pointSize, scale: scale, dir: dir)

        // 7b. Redact: a box that blurs the screenshot under it.
        redactTest(shot: shot, pointSize: pointSize, dir: dir)

        // 7b2. Step numbers, spotlight and the look of the frame.
        markupTest(shot: shot, pointSize: pointSize, dir: dir)

        // 7c. Toolbars centred on the frame's sides, moved and docked by their grips; grabbing the frame by a side.
        chromeTest(shot: shot, pointSize: pointSize, dir: dir)

        // 8. Print: the job the Print button sends, written to a PDF instead of a printer.
        printTest(dir: dir)

        // 9. Settings window.
        let settings = SettingsWindowController.shared
        if let content = settings.window?.contentView {
            content.layoutSubtreeIfNeeded()
            if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                content.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    content.bounds.fill()
                }
                NSGraphicsContext.restoreGraphicsState()
                content.cacheDisplay(in: content.bounds, to: rep)
                if let cg = rep.cgImage { write(cg, to: dir.appendingPathComponent("settings.png")) }
            }
        }
        print("render test written to \(dir.path)")
    }

    private static func editingTest(shot: CGImage, pointSize: NSSize, dir: URL) {
        let view = makeView(shot: shot, pointSize: pointSize)
        guard let window = view.window else { return }
        view.setSelection(NSRect(x: 200, y: 150, width: 800, height: 500))
        let red = NSColor(hex: "FF2D21")!
        view.testAdd(Annotation(tool: .rectangle, points: [CGPoint(x: 300, y: 300), CGPoint(x: 500, y: 420)], color: red, width: 3))
        view.testAdd(Annotation(tool: .arrow, points: [CGPoint(x: 550, y: 300), CGPoint(x: 700, y: 400)], color: red, width: 3))
        var t = Annotation(tool: .text, color: red, width: 6, string: "Hello", fontSize: 22)
        t.textRect = CGRect(x: 320, y: 480, width: 120, height: 30)
        view.testAdd(t)
        view.testSelect(tool: nil, mouse: .zero, width: 3)

        func mouse(_ type: NSEvent.EventType, _ p: NSPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        func click(_ p: NSPoint) { view.mouseDown(with: mouse(.leftMouseDown, p)); view.mouseUp(with: mouse(.leftMouseUp, p)) }
        func dragMouse(_ a: NSPoint, _ b: NSPoint) {
            view.mouseDown(with: mouse(.leftMouseDown, a))
            let mid = NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            view.mouseDragged(with: mouse(.leftMouseDragged, mid))
            view.mouseDragged(with: mouse(.leftMouseDragged, b))
            view.mouseUp(with: mouse(.leftMouseUp, b))
        }
        func key(_ code: UInt16, _ chars: String = "", _ flags: NSEvent.ModifierFlags = []) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: chars,
                                                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
        }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }

        click(NSPoint(x: 300, y: 360))
        check("click rectangle outline selects it", view.testSelectedIndex == 0, "selected=\(String(describing: view.testSelectedIndex))")

        dragMouse(NSPoint(x: 300, y: 330), NSPoint(x: 340, y: 350))
        var box = view.testAnnotations[0].box
        check("drag moves the rectangle", near(box.minX, 340) && near(box.minY, 320) && near(box.width, 200) && near(box.height, 120), "\(box)")

        dragMouse(NSPoint(x: 544.5, y: 315.5), NSPoint(x: 604.5, y: 275.5))
        box = view.testAnnotations[0].box
        check("corner handle resizes the rectangle", near(box.minX, 340) && near(box.minY, 280) && near(box.maxX, 600) && near(box.maxY, 440), "\(box)")

        view.testSetColor(NSColor(hex: "0A7AFF")!)
        check("colour pick recolours the selected rectangle", view.testAnnotations[0].color.hexString == "0A7AFF" && view.testAnnotations[1].color.hexString == "FF2D21")

        view.testSetLineStyle(.dashed)
        check("line style pick restyles the selected rectangle", view.testAnnotations[0].style == .dashed && view.testAnnotations[1].style == .solid)
        let menu = view.testStyleMenu()
        check("line style menu lists every style with a sample",
              menu.items.map(\.title) == LineStyle.allCases.map(\.title) && menu.items.allSatisfy { $0.image != nil })
        check("line style menu ticks the selected drawing's style", menu.items.filter { $0.state == .on }.map(\.title) == ["Dashed"])
        if let item = menu.items.first(where: { $0.title == "Double" }), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
            check("choosing Double in the menu restyles the rectangle", view.testAnnotations[0].style == .double)
            let hit = view.testAnnotations[0].drawnWidth
            check("double line is wider than its weight for clicking and its outline", hit > view.testAnnotations[0].width, "\(hit)")
        }

        view.testSetEffect(.outline)
        check("effect pick changes the selected rectangle only",
              view.testAnnotations.map(\.effect) == [.outline, .none, .none], "\(view.testAnnotations.map(\.effect))")
        let effectMenu = view.testEffectMenu()
        check("effects menu lists every effect with a sample",
              effectMenu.items.map(\.title) == Effect.allCases.map(\.title) && effectMenu.items.allSatisfy { $0.image != nil })
        check("effects menu ticks the selected drawing's effect", effectMenu.items.filter { $0.state == .on }.map(\.title) == ["Outline"])
        if let item = effectMenu.items.first(where: { $0.title == "Shadow and outline" }), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
            check("choosing Shadow and outline in the menu changes the rectangle", view.testAnnotations[0].effect == .both)
        }
        check("the chosen effect is remembered for next time", Prefs.effect == .both, "\(Prefs.effect)")

        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0),
           let scroll = NSEvent(cgEvent: cg) {
            let before = view.testAnnotations[0].width
            view.scrollWheel(with: scroll)
            check("scroll changes the selected rectangle's weight", view.testAnnotations[0].width != before, "\(before) -> \(view.testAnnotations[0].width)")
        }
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-editing.png"))

        click(NSPoint(x: 625, y: 350))
        check("click arrow selects it", view.testSelectedIndex == 1)
        dragMouse(NSPoint(x: 700, y: 400), NSPoint(x: 750, y: 450))
        let tip = view.testAnnotations[1].points[1]
        check("endpoint handle moves the arrow tip", near(tip.x, 750) && near(tip.y, 450) && near(view.testAnnotations[1].points[0].x, 550), "\(tip)")

        click(NSPoint(x: 350, y: 495))
        check("click text selects it", view.testSelectedIndex == 2)
        dragMouse(NSPoint(x: 443, y: 513), NSPoint(x: 563, y: 543))
        let text = view.testAnnotations[2]
        check("corner handle scales the text", near(text.fontSize, 44) && near(text.textRect.minX, 320) && near(text.textRect.minY, 480), "font=\(text.fontSize) rect=\(text.textRect)")
        dragMouse(NSPoint(x: 400, y: 500), NSPoint(x: 420, y: 520))
        check("drag moves the text", near(view.testAnnotations[2].textRect.minX, 340) && near(view.testAnnotations[2].textRect.minY, 500), "\(view.testAnnotations[2].textRect)")
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-editing-text.png"))

        click(NSPoint(x: 880, y: 200))
        check("click on empty area deselects", view.testSelectedIndex == nil)
        check("frame did not move on a plain click", view.selection == NSRect(x: 200, y: 150, width: 800, height: 500))

        click(NSPoint(x: 625, y: 350))
        key(51)
        check("Delete removes the selected arrow", view.testAnnotations.count == 2 && view.testAnnotations.allSatisfy { $0.tool != .arrow })
        key(6, "z", .command)
        check("undo restores the arrow", view.testAnnotations.count == 3 && view.testAnnotations[1].tool == .arrow && near(view.testAnnotations[1].points[1].x, 750))
        for _ in 0..<20 { key(6, "z", .command) }
        let a0 = view.testAnnotations
        check("undo all the way restores the originals", a0.count == 3 && near(a0[0].box.minX, 300) && near(a0[0].width, 3) && a0[0].color.hexString == "FF2D21"
              && a0[0].style == .solid && a0.allSatisfy { $0.effect == .none }
              && near(a0[1].points[1].x, 700) && near(a0[2].fontSize, 22), "rect=\(a0[0].box) w=\(a0[0].width) tip=\(a0[1].points[1]) font=\(a0[2].fontSize)")

        // With a drawing tool active, clicking an existing drawing draws instead of selecting.
        view.testSelect(tool: .line, mouse: .zero, width: 3)
        dragMouse(NSPoint(x: 300, y: 360), NSPoint(x: 360, y: 400))
        check("drawing tool draws over existing drawings", view.testAnnotations.count == 4 && view.testSelectedIndex == nil)

        // The chosen line style applies to new drawings, except the marker and text.
        view.testSetLineStyle(.dashDot)
        check("picking a style with a tool active changes no existing drawing", view.testAnnotations.allSatisfy { $0.style != .dashDot })
        // So does the chosen effect, except on the marker.
        view.testSetEffect(.shadow)
        check("picking an effect with a tool active changes no existing drawing", view.testAnnotations.allSatisfy { $0.effect != .shadow })
        for (tool, from) in [(Tool.line, 420.0), (.arrow, 450.0), (.rectangle, 480.0), (.ellipse, 510.0), (.pen, 540.0), (.marker, 570.0)] {
            view.testSelect(tool: tool, mouse: .zero, width: 3)
            dragMouse(NSPoint(x: 620, y: from), NSPoint(x: 760, y: from + 24))
            let made = view.testAnnotations.last
            let want: LineStyle = tool == .marker ? .solid : .dashDot
            check("\(tool.tooltip) drawn with Dash dot chosen is \(want.title)", made?.tool == tool && made?.style == want)
            let wantEffect: Effect = tool == .marker ? .none : .shadow
            check("\(tool.tooltip) drawn with Shadow chosen has \(wantEffect.title)", made?.effect == wantEffect, "\(String(describing: made?.effect))")
        }
        key(6, "z", .command)
        check("undo removes the last styled drawing", view.testAnnotations.last?.tool == .pen)
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-editing-styles.png"))
        view.testSetLineStyle(.solid)

        // Text typed with an effect chosen: the effect shows while typing and stays when it is finished.
        view.testSetEffect(.outline)
        view.testSelect(tool: .text, mouse: .zero, width: 6)
        click(NSPoint(x: 260, y: 250))
        check("clicking with the Text tool opens a field to type in", view.testIsTyping)
        view.testType("Typed with an outline")
        let typing = composite(view: view, shot: shot, pointSize: pointSize)
        write(typing, to: dir.appendingPathComponent("overlay-typing-effect.png"))
        let before = view.testAnnotations.count
        view.testSelect(tool: nil, mouse: .zero, width: 3)
        let typed = view.testAnnotations.last
        check("typed text keeps the chosen effect", view.testAnnotations.count == before + 1 && typed?.tool == .text
              && typed?.string == "Typed with an outline" && typed?.effect == .outline, "\(String(describing: typed?.effect))")
        let finished = composite(view: view, shot: shot, pointSize: pointSize)
        write(finished, to: dir.appendingPathComponent("overlay-typed-effect.png"))
        if let r = typed?.textRect {
            // The preview under the text field and the finished drawing should be the same picture.
            let n = differing(typing, finished, in: r.insetBy(dx: -6, dy: -6), pointHeight: pointSize.height, scale: 2)
            check("the effect shown while typing matches the finished text", n.differing * 50 < n.total, "\(n.differing) of \(n.total) pixels differ")
        }
        key(6, "z", .command)
        view.testSetEffect(.none)

        // Every toolbar button and shortcut asks the controller for the right thing.
        let controller = CaptureController.shared
        var asked: [CaptureController.Action] = []
        controller.debugActionProbe = { asked.append($0) }
        view.controller = controller
        view.testSelect(tool: nil, mouse: .zero, width: 3)
        let tips = view.testToolbarTooltips
        check("side toolbar has the Line style button after Colour",
              tips.firstIndex(of: "Line style") == tips.firstIndex(of: "Colour").map { $0 + 1 }, "\(tips)")
        check("side toolbar has the Effects button after Line style",
              tips.firstIndex { $0.hasPrefix("Effects") } == tips.firstIndex(of: "Line style").map { $0 + 1 }, "\(tips)")
        check("bottom toolbar reads Print, Copy, Save, Close and has no Search",
              Array(tips.suffix(4)).map { String($0.prefix(5)) } == ["Print", "Copy ", "Save ", "Close"]
              && !tips.contains { $0.lowercased().contains("search") || $0.lowercased().contains("google") }, "\(tips.suffix(5))")
        for (prefix, want) in [("Print", CaptureController.Action.print), ("Copy", .copy), ("Save", .save)] {
            asked.removeAll()
            let found = view.testClickToolbar(tooltipPrefix: prefix)
            check("\(prefix) button asks for \(want)", found && asked == [want], "\(asked)")
        }
        for (code, ch, want) in [(UInt16(35), "p", CaptureController.Action.print), (8, "c", .copy), (1, "s", .save)] {
            asked.removeAll()
            key(code, ch, .command)
            check("⌘\(ch.uppercased()) asks for \(want)", asked == [want], "\(asked)")
        }
        for (code, name) in [(UInt16(36), "Return"), (76, "Enter on the number pad")] {
            asked.removeAll()
            key(code, "\r")
            check("\(name) asks for copy", asked == [.copy], "\(asked)")
        }
        controller.debugActionProbe = nil
        view.controller = nil
        print(failures == 0 ? "EDITING TESTS: ALL PASSED" : "EDITING TESTS: \(failures) FAILED")
    }

    private static func lineStyleTest(shot: CGImage, pointSize: NSSize, dir: URL) {
        let view = makeView(shot: shot, pointSize: pointSize)
        let sel = NSRect(x: 140, y: 110, width: 920, height: 540)
        view.setSelection(sel)
        let red = NSColor(hex: "FF2D21")!, blue = NSColor(hex: "0A7AFF")!, green = NSColor(hex: "30B94D")!
        let purple = NSColor(hex: "AF52DE")!, black = NSColor(hex: "000000")!
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        var rows: [(LineStyle, CGFloat)] = []
        for (row, style) in LineStyle.allCases.enumerated() {
            let y = 610 - CGFloat(row) * 72
            rows.append((style, y))
            view.testAdd(Annotation(tool: .line, points: [p(170, y), p(330, y)], color: red, width: 3, style: style))
            view.testAdd(Annotation(tool: .arrow, points: [p(360, y - 18), p(490, y + 12)], color: blue, width: 4, style: style))
            view.testAdd(Annotation(tool: .rectangle, points: [p(520, y - 22), p(640, y + 18)], color: green, width: 3, style: style))
            view.testAdd(Annotation(tool: .ellipse, points: [p(670, y - 22), p(780, y + 18)], color: purple, width: 5, style: style))
            view.testAdd(Annotation(tool: .pen, points: stride(from: 0.0, through: 110.0, by: 5.0).map {
                p(810 + $0, y + sin($0 / 11) * 14)
            }, color: black, width: 2, style: style))
            view.testAdd(Annotation(tool: .line, points: [p(945, y - 16), p(1035, y + 14)], color: red, width: 9, style: style))
        }
        view.testSelect(tool: nil, mouse: .zero, width: 3)
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-styles.png"))
        guard let out = view.renderSelection() else {
            print("FAIL  line styles export")
            return
        }
        write(out, to: dir.appendingPathComponent("export-styles.png"))

        // The pictures shown in the Line style menu, at four times their size.
        let samples = LineStyle.allCases.map { LineStyleImage.sample($0) }
        let sheet = NSImage(size: NSSize(width: 200, height: CGFloat(samples.count) * 22 + 8), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (i, image) in samples.reversed().enumerated() {
                image.draw(in: NSRect(x: 10, y: 8 + CGFloat(i) * 22, width: image.size.width, height: image.size.height))
            }
            LineStyleImage.toolbarIcon.draw(in: NSRect(x: 130, y: 60, width: 18, height: 18))
            return true
        }
        if let cg = sheet.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 4)]) {
            write(cg, to: dir.appendingPathComponent("style-menu-samples.png"))
        }

        // Count the separate red pieces along each sample line in the exported image.
        let scale = CGFloat(out.width) / sel.width
        let rep = NSBitmapImageRep(cgImage: out)
        func isRed(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let px = Int(((x - sel.minX) * scale).rounded()), py = Int(((sel.maxY - y) * scale).rounded())
            guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return false }
            return c.redComponent > 0.8 && c.greenComponent < 0.45 && c.blueComponent < 0.45
        }
        func pieces(y: CGFloat) -> Int {
            var count = 0, inside = false
            for x in stride(from: CGFloat(165), through: 335, by: 0.5) {
                let red = isRed(x, y)
                if red && !inside { count += 1 }
                inside = red
            }
            return count
        }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        for (style, y) in rows {
            let n = pieces(y: y)
            switch style {
            case .solid: check("solid line is one unbroken piece", n == 1, "pieces=\(n)")
            case .dotted: check("dotted line is a row of dots", n >= 20, "pieces=\(n)")
            case .dashed: check("dashed line is a row of dashes", (8...14).contains(n), "pieces=\(n)")
            case .longDash: check("long dash has fewer, longer dashes", (4...7).contains(n), "pieces=\(n)")
            case .dashDot: check("dash dot alternates a dash and a dot", (8...12).contains(n), "pieces=\(n)")
            case .dashDotDot: check("dash dot dot has two dots per dash", (10...16).contains(n), "pieces=\(n)")
            case .double:
                let line = Annotation.doubleLineWidth(3)
                check("double line is two lines with a clear gap", n == 0 && pieces(y: y + line) == 1 && pieces(y: y - line) == 1,
                      "centre=\(n) above=\(pieces(y: y + line)) below=\(pieces(y: y - line))")
            }
        }
        print(failures == 0 ? "LINE STYLE TESTS: ALL PASSED" : "LINE STYLE TESTS: \(failures) FAILED")
    }

    private static func redactTest(shot: CGImage, pointSize: NSSize, dir: URL) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        let view = makeView(shot: shot, pointSize: pointSize)
        guard let window = view.window else { return }
        let sel = NSRect(x: 120, y: 120, width: 900, height: 560)
        view.setSelection(sel)
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func dragMouse(_ a: NSPoint, _ b: NSPoint, finish: Bool = true) {
            view.mouseDown(with: mouse(.leftMouseDown, a))
            view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)))
            view.mouseDragged(with: mouse(.leftMouseDragged, b))
            if finish { view.mouseUp(with: mouse(.leftMouseUp, b)) }
        }
        check("side toolbar has a Redact button", view.testToolbarTooltips.contains { $0.hasPrefix("Redact") }, "\(view.testToolbarTooltips)")
        check("Redact button picks the redact tool", view.testClickToolbar(tooltipPrefix: "Redact"))

        // A style and an effect chosen earlier must not leak onto the blur.
        view.testSetLineStyle(.dashed)
        view.testSetEffect(.both)
        view.testSelect(tool: .blur, mouse: .zero, width: 3)
        dragMouse(NSPoint(x: 140, y: 600), NSPoint(x: 142, y: 640))
        check("a sliver of a drag makes no redact box", view.testAnnotations.isEmpty, "\(view.testAnnotations.count)")

        // Rows 2 to 5 of the sample text, from x 140 to 700.
        let box = CGRect(x: 140, y: 470, width: 560, height: 120)
        dragMouse(NSPoint(x: box.maxX, y: box.minY), NSPoint(x: box.minX, y: box.maxY), finish: false)
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-redact-dragging.png"))
        view.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: box.minX, y: box.maxY)))
        let made = view.testAnnotations.last
        check("dragging with Redact makes a redact box", view.testAnnotations.count == 1 && made?.tool == .blur && made?.box == box,
              "\(String(describing: made?.box))")
        check("the redact box takes no line style or effect", made?.style == .solid && made?.effect == Effect.none)
        view.testSetLineStyle(.solid)
        view.testSetEffect(.none)

        // An arrow drawn after the blur, pointing into it, must stay sharp on top.
        let blue = NSColor(hex: "0A7AFF")!
        view.testAdd(Annotation(tool: .arrow, points: [CGPoint(x: 800, y: 420), CGPoint(x: 420, y: 530)], color: blue, width: 6))
        view.testSelect(tool: nil, mouse: .zero, width: 3)
        guard let out = view.renderSelection() else { check("export renders", false); return }
        write(out, to: dir.appendingPathComponent("export-redact.png"))
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-redact.png"))

        // Compare the export with the plain screenshot, pixel by pixel, in export pixel space.
        let s: CGFloat = CGFloat(out.width) / sel.width
        let plain = NSBitmapImageRep(cgImage: shot.cropping(to: CGRect(x: sel.minX * s, y: (pointSize.height - sel.maxY) * s,
                                                                      width: sel.width * s, height: sel.height * s))!)
        let done = NSBitmapImageRep(cgImage: out)
        func lumaSpread(_ rep: NSBitmapImageRep, _ r: CGRect) -> (spread: CGFloat, changed: Int, total: Int) {
            var lo: CGFloat = 1, hi: CGFloat = 0, changed = 0, total = 0
            let x0 = Int((r.minX - sel.minX) * s), x1 = Int((r.maxX - sel.minX) * s)
            let y0 = Int((sel.maxY - r.maxY) * s), y1 = Int((sel.maxY - r.minY) * s)
            for y in stride(from: y0, to: y1, by: 2) {
                for x in stride(from: x0, to: x1, by: 2) {
                    let c = raw(rep, x, y)
                    let l = 0.299 * c.0 + 0.587 * c.1 + 0.114 * c.2
                    lo = min(lo, l); hi = max(hi, l)
                    let p = raw(plain, x, y)
                    total += 1
                    if abs(c.0 - p.0) + abs(c.1 - p.1) + abs(c.2 - p.2) > 0.03 { changed += 1 }
                }
            }
            return (hi - lo, changed, total)
        }
        // The left part of the box, clear of the arrow.
        let patch = CGRect(x: box.minX + 12, y: box.minY + 12, width: 240, height: box.height - 24)
        let inside = lumaSpread(done, patch)
        let before = lumaSpread(plain, patch)
        check("text under the redact box is blurred flat (light-to-dark spread drops by over 3x)",
              inside.spread * 3 < before.spread, String(format: "before %.2f after %.2f", before.spread, inside.spread))
        let outside = lumaSpread(done, CGRect(x: 140, y: 200, width: 560, height: 120))
        check("the screenshot outside the box is untouched", outside.changed == 0, "\(outside.changed) of \(outside.total) changed")
        let tip = raw(done, Int((430 - sel.minX) * s), Int((sel.maxY - 527) * s))
        check("an arrow drawn over the blur stays sharp on top", tip.2 > 0.9 && tip.0 < 0.2, "\(tip)")

        // It can be picked up, moved, resized and undone like any other drawing.
        view.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: 200, y: 560)))
        view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 230, y: 540)))
        view.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 230, y: 540)))
        check("clicking inside the redact box selects and drags it", view.testSelectedIndex == 0
              && view.testAnnotations[0].box == box.offsetBy(dx: 30, dy: -20), "\(view.testAnnotations[0].box)")
        let moved = view.testAnnotations[0].box
        // Bottom-right handle sits 3 points outside the box.
        dragMouse(NSPoint(x: moved.maxX + 3, y: moved.minY - 3), NSPoint(x: moved.maxX + 103, y: moved.minY - 3))
        check("its corner handle resizes it", abs(view.testAnnotations[0].box.width - (box.width + 100)) < 0.01, "\(view.testAnnotations[0].box)")
        _ = view.testClickToolbar(tooltipPrefix: "Undo")
        _ = view.testClickToolbar(tooltipPrefix: "Undo")
        check("undo puts it back", view.testAnnotations[0].box == box, "\(view.testAnnotations[0].box)")

        print(failures == 0 ? "REDACT TESTS: ALL PASSED" : "REDACT TESTS: \(failures) FAILED")
    }

    private static func markupTest(shot: CGImage, pointSize: NSSize, dir: URL) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        let view = makeView(shot: shot, pointSize: pointSize)
        guard let window = view.window else { return }
        let sel = NSRect(x: 120, y: 120, width: 900, height: 560)
        view.setSelection(sel)
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func click(_ p: NSPoint) { view.mouseDown(with: mouse(.leftMouseDown, p)); view.mouseUp(with: mouse(.leftMouseUp, p)) }
        func dragMouse(_ a: NSPoint, _ b: NSPoint) {
            view.mouseDown(with: mouse(.leftMouseDown, a))
            view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)))
            view.mouseDragged(with: mouse(.leftMouseDragged, b))
            view.mouseUp(with: mouse(.leftMouseUp, b))
        }
        func key(_ code: UInt16) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
        }
        let tips = view.testToolbarTooltips
        check("side toolbar has Step number and Spotlight buttons, in that order, before Redact",
              tips.firstIndex { $0.hasPrefix("Step") }.map { $0 + 1 } == tips.firstIndex { $0.hasPrefix("Spotlight") }
              && tips.firstIndex { $0.hasPrefix("Spotlight") }.map { $0 + 1 } == tips.firstIndex { $0.hasPrefix("Redact") }, "\(tips)")
        check("every toolbar button has a picture", view.testToolbarButtonsMissingImage.isEmpty, "\(view.testToolbarButtonsMissingImage)")

        // --- Step numbers ---
        check("Step button picks the step tool", view.testClickToolbar(tooltipPrefix: "Step"))
        view.testSetColor(NSColor(hex: "FF2D21")!)
        view.testSelect(tool: .step, mouse: .zero, width: 3)
        let spots = [NSPoint(x: 200, y: 600), NSPoint(x: 400, y: 600), NSPoint(x: 600, y: 600)]
        for p in spots { click(p) }
        var steps = view.testAnnotations
        check("three clicks drop steps 1, 2, 3 where clicked",
              steps.count == 3 && steps.map(\.string) == ["1", "2", "3"] && steps.map { $0.points.first ?? .zero } == spots,
              "\(steps.map(\.string)) \(steps.map(\.points))")
        check("a step is a disc 24 points across at weight 3", steps.first?.box == CGRect(x: 188, y: 588, width: 24, height: 24), "\(String(describing: steps.first?.box))")
        view.testSelect(tool: .step, mouse: .zero, width: 10)
        dragMouse(NSPoint(x: 780, y: 600), NSPoint(x: 800, y: 600))
        steps = view.testAnnotations
        check("a heavier weight makes a bigger step; holding the button slides it before it lands",
              steps.count == 4 && steps[3].string == "4" && steps[3].box == CGRect(x: 781, y: 581, width: 38, height: 38), "\(steps.last?.box ?? .zero)")

        view.testSelect(tool: nil, mouse: .zero, width: 3)
        click(spots[1])
        check("clicking a step with Select picks it", view.testSelectedIndex == 1, "\(String(describing: view.testSelectedIndex))")
        dragMouse(spots[1], NSPoint(x: 420, y: 570))
        check("dragging moves the step", view.testAnnotations[1].points == [CGPoint(x: 420, y: 570)], "\(view.testAnnotations[1].points)")
        key(51)
        steps = view.testAnnotations
        check("deleting step 2 renumbers the rest 1, 2, 3", steps.map(\.string) == ["1", "2", "3"] && steps.count == 3, "\(steps.map(\.string))")
        _ = view.testClickToolbar(tooltipPrefix: "Undo")
        steps = view.testAnnotations
        check("undo brings it back as 1, 2, 3, 4", steps.map(\.string) == ["1", "2", "3", "4"], "\(steps.map(\.string))")
        view.testSelect(tool: .step, mouse: .zero, width: 3)
        view.testSetColor(NSColor(hex: "FFD60A")!)
        view.testSetEffect(.outline)
        click(NSPoint(x: 950, y: 600))
        check("the next step after undo is 5, in the chosen colour and effect",
              view.testAnnotations.last?.string == "5" && view.testAnnotations.last?.color.hexString == "FFD60A" && view.testAnnotations.last?.effect == .outline)
        view.testSetEffect(.none)
        view.testSetColor(NSColor(hex: "FF2D21")!)

        // --- Spotlight ---
        check("Spotlight button picks the spotlight tool", view.testClickToolbar(tooltipPrefix: "Spotlight"))
        view.testSetLineStyle(.dashed)
        view.testSetEffect(.both)
        view.testSelect(tool: .spotlight, mouse: .zero, width: 3)
        dragMouse(NSPoint(x: 140, y: 300), NSPoint(x: 142, y: 340))
        check("a sliver of a drag makes no spotlight", view.testAnnotations.count == 5, "\(view.testAnnotations.count)")
        let lightA = CGRect(x: 140, y: 400, width: 300, height: 120), lightB = CGRect(x: 380, y: 340, width: 260, height: 120)
        view.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: lightA.minX, y: lightA.maxY)))
        view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: lightA.maxX, y: lightA.minY)))
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-spotlight-dragging.png"))
        view.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: lightA.maxX, y: lightA.minY)))
        dragMouse(NSPoint(x: lightB.minX, y: lightB.minY), NSPoint(x: lightB.maxX, y: lightB.maxY))
        let lights = view.testAnnotations.filter { $0.tool == .spotlight }
        check("dragging with Spotlight makes spotlight boxes", lights.map(\.box) == [lightA, lightB], "\(lights.map(\.box))")
        check("a spotlight takes no line style or effect", lights.allSatisfy { $0.style == .solid && $0.effect == Effect.none })
        view.testSetLineStyle(.solid)
        view.testSetEffect(.none)
        // An arrow from the dark part into the light.
        let blue = NSColor(hex: "0A7AFF")!
        view.testAdd(Annotation(tool: .arrow, points: [CGPoint(x: 800, y: 300), CGPoint(x: 620, y: 380)], color: blue, width: 6))
        view.testSelect(tool: nil, mouse: .zero, width: 3)

        guard let out = view.renderSelection() else { check("export renders", false); return }
        write(out, to: dir.appendingPathComponent("export-markup.png"))
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-markup.png"))
        let s: CGFloat = CGFloat(out.width) / sel.width
        let plain = NSBitmapImageRep(cgImage: shot.cropping(to: CGRect(x: sel.minX * s, y: (pointSize.height - sel.maxY) * s,
                                                                      width: sel.width * s, height: sel.height * s))!)
        let done = NSBitmapImageRep(cgImage: out)
        func px(_ rep: NSBitmapImageRep, _ p: CGPoint) -> (CGFloat, CGFloat, CGFloat) { raw(rep, Int((p.x - sel.minX) * s), Int((sel.maxY - p.y) * s)) }
        func ratio(_ p: CGPoint) -> CGFloat {
            let a = px(done, p), b = px(plain, p)
            return (a.0 + a.1 + a.2) / max(0.001, b.0 + b.1 + b.2)
        }
        let dark = ratio(CGPoint(x: 880, y: 200)), inA = ratio(CGPoint(x: 160, y: 420)), inB = ratio(CGPoint(x: 620, y: 350)), both = ratio(CGPoint(x: 410, y: 430))
        check("outside the spotlights the picture is dimmed to 45%", abs(dark - (1 - SpotlightGeometry.darkness)) < 0.02, String(format: "%.3f", dark))
        check("inside each spotlight, and where two overlap, it is untouched",
              abs(inA - 1) < 0.005 && abs(inB - 1) < 0.005 && abs(both - 1) < 0.005, String(format: "%.3f %.3f %.3f", inA, inB, both))
        let shaft = px(done, CGPoint(x: 760, y: 318))
        check("a drawing over the dimmed part keeps its full colour", shaft.2 > 0.9 && shaft.0 < 0.2, "\(shaft)")
        // Step 1 sits in the dimmed part: its disc is still full red, with a white digit inside.
        let rim = px(done, CGPoint(x: 191, y: 600))
        var whites = 0
        for dx in stride(from: -6.0, through: 6.0, by: 0.5) { for dy in stride(from: -7.0, through: 7.0, by: 0.5) {
            let c = px(done, CGPoint(x: 200 + dx, y: 600 + dy))
            if c.0 > 0.95 && c.1 > 0.95 && c.2 > 0.95 { whites += 1 }
        } }
        check("a step is a solid disc in its colour with a white number", rim.0 > 0.9 && rim.1 < 0.3 && rim.2 < 0.3 && whites > 20, "rim \(rim) white \(whites)")
        let ring = px(done, CGPoint(x: 950 - 12.9, y: 600))
        check("a yellow step with the outline effect gets a dark outline", ring.0 < 0.3 && ring.1 < 0.3 && ring.2 < 0.3, "\(ring)")

        click(NSPoint(x: 160, y: 420))
        check("clicking inside a spotlight picks it up", view.testSelectedIndex.map { view.testAnnotations[$0].tool } == .spotlight)
        click(NSPoint(x: 710, y: 340))
        check("a drawing inside or beside a spotlight is picked before the spotlight", view.testSelectedIndex.map { view.testAnnotations[$0].tool } == .arrow,
              "\(String(describing: view.testSelectedIndex))")
        click(NSPoint(x: 160, y: 420))
        dragMouse(NSPoint(x: 160, y: 420), NSPoint(x: 180, y: 410))
        let movedLight = view.testAnnotations.first { $0.tool == .spotlight }?.box
        check("a spotlight can be dragged", movedLight == lightA.offsetBy(dx: 20, dy: -10), "\(String(describing: movedLight))")
        _ = view.testClickToolbar(tooltipPrefix: "Undo")
        key(53)

        // --- The frame's own look ---
        let plainView = makeView(shot: shot, pointSize: pointSize)
        let box = NSRect(x: 300, y: 200, width: 500, height: 300)
        plainView.setSelection(box)
        let picture = composite(view: plainView, shot: shot, pointSize: pointSize)
        write(picture, to: dir.appendingPathComponent("overlay-frame-look.png"))
        let rep = NSBitmapImageRep(cgImage: picture)
        func at(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat, CGFloat) { raw(rep, Int(x * 2), Int((pointSize.height - y) * 2)) }
        func close(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> Bool {
            abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2) < 0.06
        }
        let first = at(320, box.maxY + 1)
        var solid = true
        for x in stride(from: box.minX + 20, to: box.maxX - 20, by: 1.5) where abs(x - box.midX) > 60 {
            if !close(at(x, box.maxY + 1), first) || !close(at(x, box.minY - 1), first) { solid = false }
        }
        for y in stride(from: box.minY + 20, to: box.maxY - 20, by: 1.5) where abs(y - box.midY) > 20 {
            if !close(at(box.minX - 1, y), first) || !close(at(box.maxX + 1, y), first) { solid = false }
        }
        let isGrey = abs(first.0 - first.1) < 0.08 && abs(first.1 - first.2) < 0.08
        check("the frame is one solid coloured line, with no dashes, on all four sides", solid && !isGrey, "\(first)")
        check("the frame line sits outside the captured area", close(at(box.minX + 0.75, box.midY + 60), raw(NSBitmapImageRep(cgImage: shot), Int((box.minX + 0.75) * 2), Int((pointSize.height - box.midY - 60) * 2))))
        // A round handle: coloured in the middle, and its square's far corner is not part of it.
        let corner = at(box.maxX, box.maxY), far = at(box.maxX + 4.2, box.maxY + 4.2)
        check("handles are round dots in the frame's colour", close(corner, first) && !close(far, first) && !(far.0 > 0.95 && far.1 > 0.95 && far.2 > 0.95), "\(corner) \(far)")

        print(failures == 0 ? "MARKUP TESTS: ALL PASSED" : "MARKUP TESTS: \(failures) FAILED")
    }

    private static func chromeTest(shot: CGImage, pointSize: NSSize, dir: URL) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        func near(_ a: CGFloat, _ b: CGFloat, _ slack: CGFloat = 1) -> Bool { abs(a - b) <= slack }
        let screen = NSRect(origin: .zero, size: pointSize)
        let view = makeView(shot: shot, pointSize: pointSize)
        guard let window = view.window else { return }
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func dragMouse(_ a: NSPoint, _ b: NSPoint) {
            view.mouseDown(with: mouse(.leftMouseDown, a))
            view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)))
            view.mouseDragged(with: mouse(.leftMouseDragged, b))
            view.mouseUp(with: mouse(.leftMouseUp, b))
        }
        func clearOfChrome(_ p: NSPoint) -> Bool {
            let f = view.testChromeFrames
            return !f.tools.contains(p) && !f.actions.contains(p) && !f.pill.contains(p)
        }
        func snap(_ name: String) { write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent(name)) }

        // A. Where the bars sit by default.
        let sel = NSRect(x: 300, y: 220, width: 500, height: 300)
        view.setSelection(sel)
        var f = view.testChromeFrames
        check("tools bar is upright, just right of the frame, centred on that side",
              view.testBarsVertical[0] && near(f.tools.minX, sel.maxX + 6) && near(f.tools.midY, sel.midY), "\(f.tools)")
        check("actions bar lies flat, just below the frame, centred on that side",
              !view.testBarsVertical[1] && near(f.actions.maxY, sel.minY - 6) && near(f.actions.midX, sel.midX), "\(f.actions)")
        check("size pill is centred above the frame", near(f.pill.midX, sel.midX) && near(f.pill.minY, sel.maxY + 5), "\(f.pill)")
        snap("overlay-bars-default.png")

        // B. Grabbing the frame anywhere along a side.
        check("a point on the top side, away from the handles, grabs the top", view.testHandle(at: NSPoint(x: 420, y: 520)) == .top)
        check("a point on the right side grabs the right", view.testHandle(at: NSPoint(x: 801, y: 300)) == .right)
        check("a point on the left side grabs the left", view.testHandle(at: NSPoint(x: 299, y: 450)) == .left)
        check("a point on the bottom side grabs the bottom", view.testHandle(at: NSPoint(x: 700, y: 221)) == .bottom)
        check("a point well inside the frame grabs nothing", view.testHandle(at: NSPoint(x: 420, y: 500)) == nil)
        dragMouse(NSPoint(x: 420, y: 520), NSPoint(x: 420, y: 460))
        check("dragging the top side down shrinks the frame from the top", view.selection == NSRect(x: 300, y: 220, width: 500, height: 240), "\(String(describing: view.selection))")
        f = view.testChromeFrames
        check("the bars follow the frame and stay centred", near(f.tools.midY, 340) && near(f.actions.midX, 550) && near(f.pill.minY, 465), "\(f)")

        // C. A frame that fills the screen can still be pulled in from every side.
        view.selectAll(nil)
        check("select all fills the screen", view.selection == screen)
        f = view.testChromeFrames
        check("with no room outside, the bars sit inside the frame, on screen",
              screen.contains(f.tools) && screen.contains(f.actions) && screen.contains(f.pill) && !f.tools.intersects(f.actions), "\(f)")
        check("they are still centred on their sides", near(f.tools.midY, screen.midY) && near(f.actions.midX, screen.midX) && near(f.pill.midX, screen.midX))
        snap("overlay-fullscreen.png")
        let grabs: [(String, NSPoint, NSPoint, NSRect)] = [
            ("top", NSPoint(x: 200, y: 745), NSPoint(x: 200, y: 650), NSRect(x: 0, y: 0, width: 1200, height: 650)),
            ("right", NSPoint(x: 1196, y: 60), NSPoint(x: 1000, y: 60), NSRect(x: 0, y: 0, width: 1000, height: 650)),
            ("bottom", NSPoint(x: 200, y: 4), NSPoint(x: 200, y: 100), NSRect(x: 0, y: 100, width: 1000, height: 550)),
            ("left", NSPoint(x: 3, y: 300), NSPoint(x: 150, y: 300), NSRect(x: 150, y: 100, width: 850, height: 550)),
        ]
        for (name, from, to, want) in grabs {
            let clear = clearOfChrome(from)
            dragMouse(from, to)
            check("full screen: the \(name) side can be grabbed and pulled in", clear && view.selection == want,
                  "clear of bars=\(clear) \(String(describing: view.selection))")
        }
        view.selectAll(nil)
        dragMouse(NSPoint(x: 2, y: 748), NSPoint(x: 300, y: 500))
        check("full screen: a corner can be grabbed and pulled in", view.selection == NSRect(x: 300, y: 0, width: 900, height: 500), "\(String(describing: view.selection))")
        snap("overlay-fullscreen-pulled-in.png")

        // D. Moving a bar by its grip.
        view.setSelection(sel)
        let grip = view.testGripPoint(0)
        f = view.testChromeFrames
        check("the tools bar's grip is at its top", f.tools.contains(grip) && grip.y > f.tools.maxY - 20, "\(grip) in \(f.tools)")
        view.testDragBar(0, through: [NSPoint(x: 950, y: 600), NSPoint(x: 1050, y: 640)])
        var floating = false
        if case .floating = view.testPlacements[0] { floating = true }
        let g = view.testGripPoint(0)
        check("dragged away from the frame, the tools bar floats with its grip under the pointer",
              floating && near(g.x, 1050, 2) && near(g.y, 640, 2), "\(view.testPlacements[0]) grip=\(g)")
        let before = view.testChromeFrames.tools
        view.setSelection(NSRect(x: 100, y: 300, width: 400, height: 250))
        check("a floating bar stays put when the frame moves", view.testChromeFrames.tools == before, "\(view.testChromeFrames.tools)")
        check("the docked bar still follows the frame", near(view.testChromeFrames.actions.midX, 300) && near(view.testChromeFrames.actions.maxY, 294))
        check("where the bar floats is remembered", Prefs.toolsBarPlacement.stored == view.testPlacements[0].stored, Prefs.toolsBarPlacement.stored)
        snap("overlay-bar-floating.png")
        let fresh = makeView(shot: shot, pointSize: pointSize)
        fresh.setSelection(sel)
        check("the next capture opens with the bar in the same place", fresh.testChromeFrames.tools == before, "\(fresh.testChromeFrames.tools)")

        // Dropping it on each side of the frame docks it there.
        view.setSelection(sel)
        view.testDragBar(0, through: [NSPoint(x: 600, y: 600), NSPoint(x: 310, y: 400)], release: false)
        check("dragged onto the left side, the bar snaps there before it is let go", view.testPlacements[0] == .docked(.left))
        snap("overlay-bar-docking.png")
        view.testEndBarDrag(0)
        f = view.testChromeFrames
        check("docked left: upright, just left of the frame, centred", view.testBarsVertical[0] && near(f.tools.maxX, sel.minX - 6) && near(f.tools.midY, sel.midY), "\(f.tools)")
        view.testDragBar(0, through: [NSPoint(x: 500, y: 525)])
        f = view.testChromeFrames
        check("docked on top: lies flat, centred, clear of the size pill",
              view.testPlacements[0] == .docked(.top) && !view.testBarsVertical[0] && near(f.tools.midX, sel.midX)
              && f.tools.minY >= f.pill.maxY && !f.tools.intersects(f.pill), "\(f.tools) pill=\(f.pill)")
        snap("overlay-bar-top.png")
        view.testDragBar(0, through: [NSPoint(x: 500, y: 215)])
        f = view.testChromeFrames
        check("both bars docked below the frame sit one under the other",
              view.testPlacements[0] == .docked(.bottom) && !f.tools.intersects(f.actions) && near(f.tools.midX, sel.midX) && near(f.actions.midX, sel.midX)
              && f.tools.maxY <= sel.minY && f.actions.maxY <= sel.minY, "\(f.tools) \(f.actions)")
        snap("overlay-bars-both-below.png")

        // The same through the grip itself: the window finds the grip under the pointer, and the grip gets the mouse events.
        _ = view.testBarMenu(0).items.first { $0.title == DockEdge.left.menuTitle }.map { NSApp.sendAction($0.action!, to: $0.target, from: $0) }
        view.setSelection(sel)
        let start = view.testGripPoint(1)
        let hit = window.contentView?.hitTest(start)
        check("the pointer over the actions bar's grip lands on the grip", hit is BarGrip, "\(String(describing: hit))")
        let gripView = hit as? BarGrip
        gripView?.mouseDown(with: mouse(.leftMouseDown, start))
        gripView?.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: start.x + 2, y: start.y)))
        check("a twitch of the pointer does not move the bar", view.testPlacements[1] == .docked(.bottom))
        gripView?.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 150, y: 120)))
        gripView?.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 120, y: 100)))
        gripView?.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 120, y: 100)))
        let landed = view.testGripPoint(1)
        var realFloat = false
        if case .floating = view.testPlacements[1] { realFloat = true }
        check("dragging the real grip with the mouse floats the bar under the pointer", realFloat && near(landed.x, 120, 2) && near(landed.y, 100, 2),
              "\(view.testPlacements[1]) grip=\(landed)")
        let back = view.testGripPoint(1)
        gripView?.mouseDown(with: mouse(.leftMouseDown, back))
        gripView?.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 500, y: 300)))
        gripView?.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 795, y: 400)))
        gripView?.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 795, y: 400)))

        f = view.testChromeFrames
        check("the actions bar docks on the right and turns upright",
              view.testPlacements[1] == .docked(.right) && view.testBarsVertical[1] && near(f.actions.minX, sel.maxX + 6) && near(f.actions.midY, sel.midY), "\(f.actions)")
        check("every button still answers after the bars are moved", view.testClickToolbar(tooltipPrefix: "Redact") && view.testClickToolbar(tooltipPrefix: "Select"))

        // E. The menu on the grip.
        var menu = view.testBarMenu(1)
        check("grip menu offers the four sides, Float and Put both bars back",
              menu.items.filter { !$0.isSeparatorItem }.map(\.title) == DockEdge.allCases.map(\.menuTitle) + ["Float (stays where you leave it)", "Put both bars back"],
              "\(menu.items.map(\.title))")
        check("grip menu ticks where the bar is now", menu.items.filter { $0.state == .on }.map(\.title) == [DockEdge.right.menuTitle])
        func pick(_ menu: NSMenu, _ title: String) -> Bool {
            guard let item = menu.items.first(where: { $0.title == title }), let action = item.action else { return false }
            return NSApp.sendAction(action, to: item.target, from: item)
        }
        _ = pick(menu, DockEdge.top.menuTitle)
        check("choosing Dock above in the menu docks the bar above", view.testPlacements[1] == .docked(.top) && !view.testBarsVertical[1])
        let docked = view.testChromeFrames.actions
        _ = pick(view.testBarMenu(1), "Float (stays where you leave it)")
        var isFloating = false
        if case .floating = view.testPlacements[1] { isFloating = true }
        check("choosing Float leaves the bar where it is, floating", isFloating && view.testChromeFrames.actions == docked, "\(view.testChromeFrames.actions) was \(docked)")
        menu = view.testBarMenu(1)
        check("a floating bar's menu can turn it", menu.items.contains { $0.title == "Turn the bar upright" }, "\(menu.items.map(\.title))")
        _ = pick(menu, "Turn the bar upright")
        f = view.testChromeFrames
        check("turning a floating bar stands it up around the same middle", view.testBarsVertical[1] && near(f.actions.midX, docked.midX, 2) && f.actions.height > f.actions.width, "\(f.actions)")
        _ = pick(view.testBarMenu(1), "Put both bars back")
        f = view.testChromeFrames
        check("Put both bars back restores the defaults",
              view.testPlacements == [Prefs.defaultToolsBarPlacement, Prefs.defaultActionsBarPlacement] && Prefs.toolsBarPlacement == Prefs.defaultToolsBarPlacement
              && near(f.tools.minX, sel.maxX + 6) && near(f.actions.maxY, sel.minY - 6), "\(view.testPlacements)")

        // F. Awkward frames: tiny, and hard against each corner. Nothing overlaps or leaves the screen.
        let awkward: [(String, NSRect)] = [
            ("tiny", NSRect(x: 570, y: 350, width: 60, height: 50)),
            ("bottom-right corner", NSRect(x: 700, y: 0, width: 500, height: 400)),
            ("top-left corner", NSRect(x: 0, y: 450, width: 400, height: 300)),
            ("full width strip", NSRect(x: 0, y: 300, width: 1200, height: 100)),
            ("full height strip", NSRect(x: 500, y: 0, width: 120, height: 750)),
        ]
        for edges in [[DockEdge.right, .bottom], [.top, .top], [.left, .left], [.left, .top]] {
            for (name, r) in awkward {
                for (i, edge) in edges.enumerated() { _ = pick(view.testBarMenu(i), edge.menuTitle) }
                view.setSelection(r)
                f = view.testChromeFrames
                let ok = screen.contains(f.tools) && screen.contains(f.actions) && screen.contains(f.pill)
                    && !f.tools.intersects(f.actions) && !f.tools.intersects(f.pill) && !f.actions.intersects(f.pill)
                check("\(name) frame, bars docked \(edges.map(\.rawValue)): all on screen, none overlapping", ok, "\(f)")
                // The same numbers with y counted from the top, so the Windows layout code can be checked against them.
                func down(_ r: NSRect) -> String { "\(Int(r.minX)),\(Int(pointSize.height - r.maxY)),\(Int(r.width)),\(Int(r.height))" }
                print("LAYOUT \(down(r)) \(edges.map(\.rawValue).joined(separator: ",")) \(down(f.tools)) \(down(f.actions)) \(down(f.pill))")
                if name == "tiny" && edges == [.right, .bottom] { snap("overlay-bars-tiny.png") }
            }
        }
        view.testResetBars()
        print(failures == 0 ? "TOOLBAR TESTS: ALL PASSED" : "TOOLBAR TESTS: \(failures) FAILED")
    }

    /// The stored red, green and blue of one pixel, 0 to 1, with no colour matching in between.
    private static func raw(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat) {
        guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh else { return (-1, -1, -1) }
        var v = [Int](repeating: 0, count: 5)
        rep.getPixel(&v, atX: x, y: y)
        return (CGFloat(v[0]) / 255, CGFloat(v[1]) / 255, CGFloat(v[2]) / 255)
    }

    /// Counts the pixels in `rect` (view points) that clearly differ between two overlay pictures.
    private static func differing(_ a: CGImage, _ b: CGImage, in rect: CGRect, pointHeight: CGFloat, scale: CGFloat) -> (differing: Int, total: Int) {
        let ra = NSBitmapImageRep(cgImage: a), rb = NSBitmapImageRep(cgImage: b)
        var count = 0, total = 0
        for py in Int((pointHeight - rect.maxY) * scale)..<Int((pointHeight - rect.minY) * scale) {
            for px in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                let ca = raw(ra, px, py), cb = raw(rb, px, py)
                total += 1
                if abs(ca.0 - cb.0) + abs(ca.1 - cb.1) + abs(ca.2 - cb.2) > 0.45 { count += 1 }
            }
        }
        return (count, total)
    }

    /// Four bands (dark, mid grey, light and red) to show drawings that blend in and ones that do not.
    private static let bandColors = ["26323F", "6E7B8B", "F4F4F1", "D63A2A"]

    private static func bandedScreenshot(pointSize: NSSize, scale: CGFloat) -> CGImage {
        let w = Int(pointSize.width * scale), h = Int(pointSize.height * scale)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        let band = pointSize.height / CGFloat(bandColors.count)
        for (i, hex) in bandColors.enumerated() {
            ctx.setFillColor(NSColor(hex: hex)!.cgColor)
            ctx.fill(CGRect(x: 0, y: pointSize.height - CGFloat(i + 1) * band, width: pointSize.width, height: band))
        }
        return ctx.makeImage()!
    }

    private static func effectTest(pointSize: NSSize, scale: CGFloat, dir: URL) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let shot = bandedScreenshot(pointSize: pointSize, scale: scale)
        let band = pointSize.height / CGFloat(bandColors.count)
        let red = NSColor(hex: "FF2D21")!
        let columnWidth: CGFloat = 280, left: CGFloat = 40

        // A. Red drawings of every kind on each band, one column per effect.
        let view = makeView(shot: shot, pointSize: pointSize)
        let sel = NSRect(x: 20, y: 10, width: 1160, height: 730)
        view.setSelection(sel)
        var probes: [(band: Int, effect: Effect, x: CGFloat, y: CGFloat)] = []
        var words: [(band: Int, effect: Effect, rect: CGRect)] = []
        for bandIndex in 0..<bandColors.count {
            let top = pointSize.height - CGFloat(bandIndex) * band
            for (column, effect) in Effect.allCases.enumerated() {
                let x = left + CGFloat(column) * columnWidth
                var word = Annotation(tool: .text, color: red, width: 6, string: effect.title, fontSize: 22, effect: effect)
                word.textRect = CGRect(x: x, y: top - 44, width: 250, height: word.textHeight(forWidth: 250))
                view.testAdd(word)
                words.append((bandIndex, effect, word.textRect))
                let y = top - 72
                view.testAdd(Annotation(tool: .line, points: [p(x, y), p(x + 80, y)], color: red, width: 4, effect: effect))
                probes.append((bandIndex, effect, x + 40, y))
                view.testAdd(Annotation(tool: .arrow, points: [p(x + 100, y - 14), p(x + 180, y + 10)], color: red, width: 4, effect: effect))
                view.testAdd(Annotation(tool: .pen, points: stride(from: 0.0, through: 60.0, by: 4.0).map {
                    p(x + 195 + $0, y + sin($0 / 7) * 10)
                }, color: red, width: 3, effect: effect))
                view.testAdd(Annotation(tool: .rectangle, points: [p(x, top - 150), p(x + 70, top - 100)], color: red, width: 3, effect: effect))
                view.testAdd(Annotation(tool: .ellipse, points: [p(x + 90, top - 150), p(x + 160, top - 100)], color: red, width: 3, style: .dashed, effect: effect))
                view.testAdd(Annotation(tool: .line, points: [p(x + 180, top - 110), p(x + 255, top - 110)], color: red, width: 3, style: .dotted, effect: effect))
                view.testAdd(Annotation(tool: .line, points: [p(x + 180, top - 140), p(x + 255, top - 140)], color: red, width: 4, style: .double, effect: effect))
                view.testAdd(Annotation(tool: .marker, points: [p(x, top - 172), p(x + 255, top - 172)], color: NSColor(hex: "FFD60A")!, width: 3, effect: effect))
            }
        }
        view.testSelect(tool: nil, mouse: .zero, width: 3)
        write(composite(view: view, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-effects.png"))
        guard let out = view.renderSelection() else {
            print("FAIL  effects export")
            return
        }
        write(out, to: dir.appendingPathComponent("export-effects.png"))

        let rep = NSBitmapImageRep(cgImage: out)
        let k = CGFloat(out.width) / sel.width
        func rgb(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            raw(rep, Int(((x - sel.minX) * k).rounded()), Int(((sel.maxY - y) * k).rounded()))
        }
        func isWhite(_ c: (CGFloat, CGFloat, CGFloat)) -> Bool { c.0 > 0.95 && c.1 > 0.95 && c.2 > 0.95 }
        func same(_ c: (CGFloat, CGFloat, CGFloat), _ hex: String) -> Bool {
            let w = NSColor(hex: hex)!
            return abs(c.0 - w.redComponent) + abs(c.1 - w.greenComponent) + abs(c.2 - w.blueComponent) < 0.04
        }
        func darker(_ c: (CGFloat, CGFloat, CGFloat), than hex: String) -> Bool {
            let w = NSColor(hex: hex)!
            return c.0 + c.1 + c.2 < (w.redComponent + w.greenComponent + w.blueComponent) * 0.9 - 0.01
        }
        // The straight line is 4 points thick. Look just outside its edge, then further out.
        let half: CGFloat = 2, ring = EffectGeometry.outlineRadius(size: EffectGeometry.size(weight: 4))
        for probe in probes where probe.band != 2 {
            let hex = bandColors[probe.band], name = "\(probe.effect.title) on band \(probe.band + 1)"
            let above = rgb(probe.x, probe.y + half + 0.8), below = rgb(probe.x, probe.y - half - 0.8)
            let farAbove = rgb(probe.x, probe.y + half + ring + 1.5), farBelow = rgb(probe.x, probe.y - half - ring - 1.5)
            let centre = rgb(probe.x, probe.y)
            check("\(name): the line itself is still red", centre.0 > 0.9 && centre.1 < 0.3 && centre.2 < 0.25, "\(centre)")
            switch probe.effect {
            case .none:
                check("\(name): nothing is added round the line", same(above, hex) && same(below, hex) && same(farBelow, hex))
            case .outline:
                check("\(name): white on both sides of the line", isWhite(above) && isWhite(below), "\(above) \(below)")
                check("\(name): the outline stops where it should", same(farAbove, hex) && same(farBelow, hex), "\(farAbove) \(farBelow)")
            case .shadow:
                let under = rgb(probe.x, probe.y - half - 1.5), over = rgb(probe.x, probe.y + half + 1.5)
                check("\(name): darker under the line, untouched over it", darker(under, than: hex) && same(over, hex), "\(under) \(over)")
            case .both:
                check("\(name): white on both sides of the line", isWhite(above) && isWhite(below), "\(above) \(below)")
                check("\(name): shadow under the outline, nothing over it", darker(farBelow, than: hex) && same(farAbove, hex), "\(farBelow) \(farAbove)")
            }
        }
        // Red words on the red band: lost without an effect, picked out in white with an outline.
        func whitePixels(in r: CGRect) -> Int {
            var n = 0
            for py in Int((sel.maxY - r.maxY) * k)..<Int((sel.maxY - r.minY) * k) {
                for px in Int((r.minX - sel.minX) * k)..<Int((r.maxX - sel.minX) * k) where isWhite(raw(rep, px, py)) { n += 1 }
            }
            return n
        }
        for word in words where word.band == 3 {
            let n = whitePixels(in: word.rect.insetBy(dx: -4, dy: -4))
            if word.effect.hasOutline {
                check("red text on red, \(word.effect.title): outlined in white", n > 400, "white pixels=\(n)")
            } else {
                check("red text on red, \(word.effect.title): no white added", n == 0, "white pixels=\(n)")
            }
        }

        // B. Every palette colour with every effect: light colours get a dark outline.
        let view2 = makeView(shot: shot, pointSize: pointSize)
        view2.setSelection(sel)
        let palette = ["FF2D21", "FF9500", "FFD60A", "30B94D", "0A7AFF", "AF52DE", "000000", "FFFFFF"]
        var colourProbes: [(hex: String, band: Int, x: CGFloat, y: CGFloat)] = []
        for bandIndex in 0..<bandColors.count {
            let top = pointSize.height - CGFloat(bandIndex) * band
            for (i, hex) in palette.enumerated() {
                let x = left + CGFloat(i) * 142, color = NSColor(hex: hex)!
                for (row, effect) in Effect.allCases.enumerated() {
                    let y = top - 30 - CGFloat(row) * 40
                    var word = Annotation(tool: .text, color: color, width: 5, string: "Abc 123", fontSize: 18, effect: effect)
                    word.textRect = CGRect(x: x, y: y - 12, width: 80, height: word.textHeight(forWidth: 80))
                    view2.testAdd(word)
                    view2.testAdd(Annotation(tool: .line, points: [p(x + 84, y), p(x + 128, y)], color: color, width: 4, effect: effect))
                    if effect == .outline { colourProbes.append((hex, bandIndex, x + 106, y)) }
                }
            }
        }
        view2.testSelect(tool: nil, mouse: .zero, width: 3)
        write(composite(view: view2, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-effects-colours.png"))
        if let out2 = view2.renderSelection() {
            write(out2, to: dir.appendingPathComponent("export-effects-colours.png"))
            let rep2 = NSBitmapImageRep(cgImage: out2)
            for probe in colourProbes where probe.band == 1 {
                let c = raw(rep2, Int(((probe.x - sel.minX) * k).rounded()), Int(((sel.maxY - (probe.y + half + 0.8)) * k).rounded()))
                let sum = c.0 + c.1 + c.2
                let light = probe.hex == "FFD60A" || probe.hex == "FFFFFF"
                check("outline round \(probe.hex) is \(light ? "dark" : "white")", light ? sum < 0.5 : sum > 2.85, "sum=\(String(format: "%.2f", sum))")
            }
        }

        // C. Heavy lines and big text get a proportionally bigger effect.
        let view3 = makeView(shot: shot, pointSize: pointSize)
        view3.setSelection(sel)
        for (column, effect) in Effect.allCases.enumerated() {
            let x = left + CGFloat(column) * columnWidth
            for bandIndex in 0..<bandColors.count {
                let top = pointSize.height - CGFloat(bandIndex) * band
                var big = Annotation(tool: .text, color: red, width: 20, string: "Big", fontSize: 72, effect: effect)
                big.textRect = CGRect(x: x, y: top - 100, width: 200, height: big.textHeight(forWidth: 200))
                view3.testAdd(big)
                view3.testAdd(Annotation(tool: .arrow, points: [p(x + 20, top - 160), p(x + 230, top - 120)], color: red, width: 18, effect: effect))
            }
        }
        view3.testSelect(tool: nil, mouse: .zero, width: 3)
        write(composite(view: view3, shot: shot, pointSize: pointSize), to: dir.appendingPathComponent("overlay-effects-big.png"))

        // The pictures shown in the Effects menu and the toolbar icon, at four times their size.
        let samples = Effect.allCases.map { EffectImage.sample($0, color: red) } + Effect.allCases.map { EffectImage.sample($0, color: NSColor(hex: "FFD60A")!) }
        let sheet = NSImage(size: NSSize(width: 200, height: CGFloat(samples.count) * 26 + 8), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            NSColor(hex: "2A2A2E")!.setFill()
            NSRect(x: 100, y: 0, width: 100, height: rect.height).fill()
            for (i, image) in samples.reversed().enumerated() {
                image.draw(in: NSRect(x: 10, y: 8 + CGFloat(i) * 26, width: image.size.width, height: image.size.height))
            }
            EffectImage.toolbarIcon.draw(in: NSRect(x: 110, y: 100, width: 18, height: 18))
            if let tinted = EffectImage.toolbarIcon.copy() as? NSImage {
                tinted.isTemplate = false
                tinted.draw(in: NSRect(x: 150, y: 100, width: 18, height: 18))
            }
            LineStyleImage.toolbarIcon.draw(in: NSRect(x: 110, y: 60, width: 18, height: 18))
            return true
        }
        if let cg = sheet.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 4)]) {
            write(cg, to: dir.appendingPathComponent("effect-menu-samples.png"))
        }
        // The numbers behind the effects, printed so the Windows version's can be compared line by line.
        func f(_ v: CGFloat) -> String { String(format: "%.3f", (v * 1000).rounded() / 1000 + 0) }
        func list(_ pts: [CGPoint]) -> String { pts.map { "(\(f($0.x)),\(f($0.y)))" }.joined(separator: " ") }
        for weight in [1, 3, 4, 4.4, 9, 14.4, 18, 30, 90] as [CGFloat] {
            let size = EffectGeometry.size(weight: weight), radius = EffectGeometry.outlineRadius(size: size)
            print("GEOM weight=\(f(weight)) size=\(f(size)) radius=\(f(radius))")
            print("GEOM   outline \(list(EffectGeometry.outlineOffsets(radius: radius)))")
            print("GEOM   shadow \(list(EffectGeometry.shadowOffsets(size: size, extra: 0, down: 1)))")
            print("GEOM   shadow+outline \(list(EffectGeometry.shadowOffsets(size: size, extra: radius, down: 1)))")
        }
        print("GEOM alpha=\(Int((EffectGeometry.shadowCopyAlpha * 255).rounded()))")
        for hex in palette {
            let c = NSColor(hex: hex)!
            print("GEOM dark outline for \(hex): \(EffectGeometry.outlineIsDark(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent))")
        }
        print(failures == 0 ? "EFFECT TESTS: ALL PASSED" : "EFFECT TESTS: \(failures) FAILED")
    }

    /// A picture that is easy to find on a printed page: a grey field with a red top-left corner.
    private static func printSample(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.35, green: 0.45, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height - height / 4, width: width / 4, height: height / 4))
        return ctx.makeImage()!
    }

    private static func printTest(dir: URL) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
        }
        for (name, w, h) in [("landscape", 1400, 880), ("portrait", 600, 1000), ("small", 120, 90)] {
            let image = printSample(width: w, height: h)
            let url = dir.appendingPathComponent("print-\(name).pdf")
            try? FileManager.default.removeItem(at: url)
            let ok = Printing.writePDF(image, to: url)
            guard ok, let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else {
                check("print \(name) writes a page", false, "run=\(ok)")
                continue
            }
            let box = page.getBoxRect(.mediaBox)
            check("print \(name) is one page, turned to suit the picture",
                  doc.numberOfPages == 1 && page.rotationAngle == 0 && (box.width > box.height) == (w > h),
                  "pages=\(doc.numberOfPages) sheet=\(Int(box.width))x\(Int(box.height)) rotate=\(page.rotationAngle)")

            // Draw the page and find where the picture landed.
            let s: CGFloat = 2
            let pw = Int(box.width * s), ph = Int(box.height * s)
            let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(page)
            guard let data = ctx.data else { continue }
            let bytes = data.bindMemory(to: UInt8.self, capacity: pw * ph * 4)
            func pixel(_ x: Int, _ row: Int) -> (Int, Int, Int) {
                let i = (row * pw + x) * 4
                return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
            }
            var minX = pw, maxX = -1, minRow = ph, maxRow = -1
            for row in 0..<ph {
                for x in 0..<pw {
                    let (r, g, b) = pixel(x, row)
                    if r < 235 || g < 235 || b < 235 {
                        minX = min(minX, x); maxX = max(maxX, x)
                        minRow = min(minRow, row); maxRow = max(maxRow, row)
                    }
                }
            }
            // Bitmap rows count down from the top of the sheet; turn them back into points from the bottom.
            let found = CGRect(x: CGFloat(minX) / s, y: box.height - CGFloat(maxRow + 1) / s,
                               width: CGFloat(maxX - minX + 1) / s, height: CGFloat(maxRow - minRow + 1) / s)
            // Half-inch margins, pulled in further wherever the printer cannot reach.
            let reach = Printing.printInfo(for: image).imageablePageBounds
            let area = CGRect(x: 36, y: 36, width: box.width - 72, height: box.height - 72).intersection(reach)
            let k = min(area.width / CGFloat(w), area.height / CGFloat(h))
            let want = CGRect(x: area.midX - CGFloat(w) * k / 2, y: area.midY - CGFloat(h) * k / 2, width: CGFloat(w) * k, height: CGFloat(h) * k)
            let close = abs(found.minX - want.minX) < 1.5 && abs(found.minY - want.minY) < 1.5
                && abs(found.maxX - want.maxX) < 1.5 && abs(found.maxY - want.maxY) < 1.5
            check("print \(name) fills the sheet inside half-inch margins, centred", close,
                  "found=\(found.integral) want=\(want.integral) printer reach=\(reach)")
            let (r, g, b) = pixel(minX + (maxX - minX) / 8, minRow + (maxRow - minRow) / 8)
            let (r2, _, b2) = pixel(maxX - (maxX - minX) / 8, maxRow - (maxRow - minRow) / 8)
            check("print \(name) is the right way up", r > 200 && g < 80 && b < 80 && r2 < 150 && b2 > 100, "top-left=\((r, g, b))")
        }
        print(failures == 0 ? "PRINT TESTS: ALL PASSED" : "PRINT TESTS: \(failures) FAILED")
    }

    private static func hotkeyTest() {
        let settings = SettingsWindowController.shared
        guard let window = settings.window, let recorder = settings.testRecorder else { return }
        func press(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: chars,
                                     charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
            NSApp.sendEvent(e)
        }
        func current() -> String { HotKeyCenter.displayString(keyCode: Prefs.hotKeyCode, modifiers: Prefs.hotKeyModifiers) }
        print("hotkey before: \(current())  title=\(recorder.title)")
        recorder.performClick(nil)
        print("after click: title=\(recorder.title)")
        press(28, "8", [.command, .shift])
        print("after cmd-shift-8: \(current())  title=\(recorder.title)")
        recorder.performClick(nil)
        press(1, "s", [.control, .option])
        print("after ctrl-opt-S: \(current())  title=\(recorder.title)")
        recorder.performClick(nil)
        press(1, "s", [])
        print("after bare S: \(current())  title=\(recorder.title)")
        press(53, "\u{1b}", [])
        print("after esc: \(current())  title=\(recorder.title)")
    }

    private static var keepAlive: [NSWindow] = []

    private static func makeView(shot: CGImage, pointSize: NSSize) -> OverlayView {
        let frame = NSRect(origin: .zero, size: pointSize)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = OverlayView(frame: frame, shot: shot, displayID: 0)
        window.contentView = view
        keepAlive.append(window)
        return view
    }

    private static func composite(view: OverlayView, shot: CGImage, pointSize: NSSize) -> CGImage {
        view.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: shot.width, pixelsHigh: shot.height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = pointSize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.cgContext.draw(shot, in: CGRect(origin: .zero, size: pointSize))
        NSGraphicsContext.restoreGraphicsState()
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage!
    }

    static func fakeScreenshot(pointSize: NSSize, scale: CGFloat) -> CGImage {
        let w = Int(pointSize.width * scale), h = Int(pointSize.height * scale)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGradient(starting: NSColor(hex: "DDE6F2")!, ending: NSColor(hex: "F7F3EA")!)?
            .draw(in: NSRect(origin: .zero, size: pointSize), angle: 60)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 120, y: 90, width: 960, height: 580), xRadius: 12, yRadius: 12).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.darkGray]
        for row in 0..<16 {
            ("Row \(row + 1) — sample window content used for the FastGrab render test" as NSString)
                .draw(at: NSPoint(x: 150, y: 620 - CGFloat(row) * 32), withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    private static func write(_ image: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
