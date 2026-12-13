import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

extension NSScreen {
    var displayID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

@MainActor
final class CaptureController {
    enum Action { case copy, save, print }

    static let shared = CaptureController()
    static let overlayLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)

    private var windows: [OverlayWindow] = []
    private var views: [OverlayView] = []
    private var busy = false
    private var previousApp: NSRunningApplication?

    var isActive: Bool { !windows.isEmpty }

    // MARK: Start

    func begin() {
        guard !isActive, !busy else { return }
        guard CGPreflightScreenCaptureAccess() else {
            ScreenAccess.prompt()
            return
        }
        busy = true
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let shots = try await Self.captureAllScreens()
                self.present(shots)
            } catch {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "FastGrab couldn't capture the screen"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private static func captureAllScreens() async throws -> [(NSScreen, CGImage)] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var result: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = Int((screen.frame.width * screen.backingScaleFactor).rounded())
            config.height = Int((screen.frame.height * screen.backingScaleFactor).rounded())
            config.showsCursor = false
            config.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            result.append((screen, image))
        }
        if result.isEmpty {
            throw NSError(domain: "FastGrab", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No displays were available to capture."])
        }
        return result
    }

    private func present(_ shots: [(NSScreen, CGImage)]) {
        let mouse = NSEvent.mouseLocation
        var keyWindow: OverlayWindow?

        for (screen, image) in shots {
            let window = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.level = Self.overlayLevel
            window.isOpaque = true
            window.hasShadow = false
            window.backgroundColor = .black
            window.animationBehavior = .none
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let size = NSRect(origin: .zero, size: screen.frame.size)
            let container = NSView(frame: size)
            container.wantsLayer = true
            let background = NSView(frame: size)
            background.wantsLayer = true
            background.layer?.contents = image
            background.layer?.contentsGravity = .resize
            background.autoresizingMask = [.width, .height]
            container.addSubview(background)

            let view = OverlayView(frame: size, shot: image, displayID: screen.displayID ?? 0)
            view.controller = self
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)

            window.contentView = container
            window.disableCursorRects()
            window.acceptsMouseMovedEvents = true
            window.initialFirstResponder = view

            windows.append(window)
            views.append(view)
            if screen.frame.contains(mouse) { keyWindow = window }
        }

        // Reopen at the last used area if the setting is on.
        if Prefs.rememberArea, let saved = Prefs.lastArea {
            let target = views.first { $0.displayID == saved.displayID } ?? views.first
            if let target {
                let rect = saved.rect.intersection(target.bounds)
                if rect.width >= 8, rect.height >= 8 {
                    target.setSelection(rect, preset: SizePreset.with(id: saved.presetID))
                    if let i = views.firstIndex(where: { $0 === target }) { keyWindow = windows[i] }
                }
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        for w in windows where w !== keyWindow { w.orderFrontRegardless() }
        let key = keyWindow ?? windows.first
        key?.makeKeyAndOrderFront(nil)
        if let key, let i = windows.firstIndex(where: { $0 === key }) { key.makeFirstResponder(views[i]) }
        NSCursor.crosshair.set()
    }

    // MARK: Debug (only reachable when launched with --debug)

    var debugAutoCancelPanels = false

    func debugPresentFake() {
        guard !isActive else { return }
        present(NSScreen.screens.map { ($0, RenderTest.fakeScreenshot(pointSize: $0.frame.size, scale: $0.backingScaleFactor)) })
        if activeView == nil, let v = views.first {
            v.setSelection(NSRect(x: v.bounds.midX - 250, y: v.bounds.midY - 150, width: 500, height: 300))
        }
    }

    // MARK: During

    /// Only one screen has a selection at a time.
    func willStartSelection(in view: OverlayView) {
        for v in views where v !== view && v.hasSelection { v.clearSelection() }
    }

    private var activeView: OverlayView? { views.first { $0.hasSelection } }

    // MARK: Finish

    func cancel() {
        closeOverlays()
        restoreFocus()
    }

    func perform(_ action: Action) {
        if let probe = debugActionProbe {
            probe(action)
            return
        }
        guard let view = activeView, let sel = view.selection, let image = view.renderSelection() else {
            NSSound.beep()
            return
        }
        let saved = SavedArea(displayID: view.displayID, rect: sel, presetID: view.preset?.id)

        switch action {
        case .copy:
            ImageOutput.copyToClipboard(image, pointSize: sel.size)
            Prefs.lastArea = saved
            closeOverlays()
            restoreFocus()
            HUD.show("Copied to clipboard")
        case .save:
            // The overlay stays up while the panel is open, so Cancel returns to the selection.
            guard let url = runSavePanel() else { return }
            do {
                try ImageOutput.write(image, pointSize: sel.size, to: url, format: Prefs.format, quality: Prefs.jpegQuality)
                if !debugAutoCancelPanels {
                    Prefs.lastSaveDirectory = url.deletingLastPathComponent()
                    Prefs.lastArea = saved
                }
                closeOverlays()
                restoreFocus()
                HUD.show("Saved \(url.lastPathComponent)")
            } catch {
                let alert = NSAlert(error: error)
                _ = withOverlaysLowered { alert.runModal() }
            }
        case .print:
            // Like Save, the overlay stays up while the print panel is open, so Cancel returns to the selection.
            guard runPrintPanel(image) else { return }
            Prefs.lastArea = saved
            closeOverlays()
            restoreFocus()
            HUD.show("Sent to printer")
        }
    }

    /// Set by --render-test to see what a toolbar button or shortcut asked for, without doing it.
    var debugActionProbe: ((Action) -> Void)?

    private func runPrintPanel(_ image: CGImage) -> Bool {
        let operation = Printing.operation(for: image)
        NSCursor.arrow.set()
        if debugAutoCancelPanels {
            let timer = Timer(timeInterval: 5, repeats: false) { _ in
                MainActor.assumeIsolated {
                    NSLog("FastGrab debug: cancelling print panel, modal window = %@", NSApp.modalWindow?.title ?? "none")
                    NSApp.abortModal()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        let sent = withOverlaysLowered { operation.run() }
        if debugAutoCancelPanels { NSLog("FastGrab debug: print panel returned %@", sent ? "sent" : "cancelled") }
        return sent
    }

    private func runSavePanel() -> URL? {
        let format = Prefs.format
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .png ? .png : .jpeg]
        panel.canCreateDirectories = true
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        panel.nameFieldStringValue = "Screenshot \(stamp.string(from: Date())).\(format.fileExtension)"
        panel.directoryURL = Prefs.lastSaveDirectory
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        NSCursor.arrow.set()
        if debugAutoCancelPanels {
            let timer = Timer(timeInterval: 5, repeats: false) { _ in MainActor.assumeIsolated { panel.cancel(nil) } }
            RunLoop.main.add(timer, forMode: .common)
        }
        let response = withOverlaysLowered { panel.runModal() }
        if debugAutoCancelPanels { NSLog("FastGrab debug: save panel returned %ld", response.rawValue) }
        return response == .OK ? panel.url : nil
    }

    /// System dialogs open at the normal window layer, which is underneath the overlay. Drop the
    /// overlay to that layer while one is showing so the dialog is on top, then raise it again.
    private func withOverlaysLowered<T>(_ body: () -> T) -> T {
        for w in windows { w.level = .normal }
        defer {
            for w in windows { w.level = Self.overlayLevel }
            if let i = views.firstIndex(where: { $0.hasSelection }) ?? views.indices.first {
                windows[i].makeKeyAndOrderFront(nil)
                windows[i].makeFirstResponder(views[i])
            }
        }
        return body()
    }

    private func closeOverlays() {
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible { NSColorPanel.shared.orderOut(nil) }
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
        NSCursor.arrow.set()
    }

    private func restoreFocus() {
        previousApp?.activate()
        previousApp = nil
    }
}

enum ScreenAccess {
    @MainActor static func prompt() {
        if !Prefs.askedForScreenAccess {
            // First time: macOS shows its own prompt and adds FastGrab to the list.
            Prefs.askedForScreenAccess = true
            CGRequestScreenCaptureAccess()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "FastGrab needs Screen Recording permission"
        alert.informativeText = "Turn on FastGrab under System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen FastGrab."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum ImageOutput {
    static func bitmap(_ image: CGImage, pointSize: NSSize) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = pointSize // tags Retina captures as 144 dpi, like macOS screenshots
        return rep
    }

    static func data(_ image: CGImage, pointSize: NSSize, format: SaveFormat, quality: Int) -> Data? {
        let rep = bitmap(image, pointSize: pointSize)
        switch format {
        case .png:
            return rep.representation(using: .png, properties: [:])
        case .jpeg:
            return rep.representation(using: .jpeg, properties: [.compressionFactor: Double(quality) / 100.0])
        }
    }

    static func write(_ image: CGImage, pointSize: NSSize, to url: URL, format: SaveFormat, quality: Int) throws {
        guard let data = data(image, pointSize: pointSize, format: format, quality: quality) else {
            throw NSError(domain: "FastGrab", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "The image could not be encoded."])
        }
        try data.write(to: url, options: .atomic)
    }

    static func copyToClipboard(_ image: CGImage, pointSize: NSSize) {
        let rep = bitmap(image, pointSize: pointSize)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = rep.representation(using: .png, properties: [:]) { pb.setData(png, forType: .png) }
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }
}

/// A short on-screen confirmation ("Copied to clipboard").
@MainActor
enum HUD {
    private static var panel: NSPanel?
    private static var token = 0

    static func show(_ text: String, seconds: Double = 1.4) {
        panel?.orderOut(nil)

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 36, height: label.frame.height + 22)

        let box = NSView(frame: NSRect(origin: .zero, size: size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        box.layer?.cornerRadius = 10
        label.frame.origin = NSPoint(x: 18, y: 11)
        box.addSubview(label)

        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let origin = NSPoint(x: area.midX - size.width / 2, y: area.minY + area.height * 0.18)

        let p = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = box
        p.orderFrontRegardless()
        panel = p

        token += 1
        let mine = token
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard mine == token else { return }
            panel?.orderOut(nil)
            panel = nil
        }
    }
}
