import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Button that records a new global hotkey when clicked.
final class HotKeyRecorder: NSButton {
    /// Return false to reject the combination (it is then reverted).
    var onChange: ((UInt32, NSEvent.ModifierFlags) -> Bool)?
    var onRecordingChanged: ((Bool) -> Void)?
    /// Explains why a key press was not accepted; nil clears the message.
    var onMessage: ((String?) -> Void)?
    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(toggle)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        title = HotKeyCenter.displayString(keyCode: Prefs.hotKeyCode, modifiers: Prefs.hotKeyModifiers)
    }

    @objc private func toggle() {
        if monitor == nil { start() } else { stop() }
    }

    private func start() {
        title = "Press new shortcut…  (Esc to cancel)"
        onMessage?(nil)
        onRecordingChanged?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil
        }
    }

    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        onRecordingChanged?(false)
        refresh()
    }

    private func handle(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let code = UInt32(event.keyCode)
        if Int(code) == kVK_Escape, mods.isEmpty {
            stop()
            onMessage?(nil)
            return
        }
        // macOS rejects global hotkeys that only use Shift and/or Option, and a bare key would
        // fire while typing, so require ⌘ or ⌃ (or an F-key). Keep listening and say why.
        guard mods.contains(.command) || mods.contains(.control) || HotKeyCenter.isFunctionKey(code) else {
            let pressed = HotKeyCenter.displayString(keyCode: code, modifiers: mods)
            onMessage?("“\(pressed)” needs ⌘ or ⌃ with it — for example ⌃⇧S or ⌘⇧9.")
            return
        }
        let oldCode = Prefs.hotKeyCode, oldMods = Prefs.hotKeyModifiers
        Prefs.hotKeyCode = code
        Prefs.hotKeyModifiers = mods
        if onChange?(code, mods) == false {
            Prefs.hotKeyCode = oldCode
            Prefs.hotKeyModifiers = oldMods
            stop()
            let pressed = HotKeyCenter.displayString(keyCode: code, modifiers: mods)
            onMessage?("macOS or another app already uses \(pressed). Try a different combination.")
            return
        }
        stop()
        onMessage?(nil)
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private let recorder = HotKeyRecorder()
    var testRecorder: HotKeyRecorder? { recorder }
    private let formatPopup = NSPopUpButton()
    private let qualitySlider = NSSlider(value: 90, minValue: 1, maxValue: 100, target: nil, action: nil)
    private let qualityLabel = NSTextField(labelWithString: "90")
    private let qualityTitle = NSTextField(labelWithString: "Quality:")
    private let pngNote = NSTextField(labelWithString: "PNG is lossless — always full quality.")
    private let hotkeyHint = NSTextField(labelWithString: "")
    private static let defaultHotkeyHint = "Click it, then press keys that include ⌘ or ⌃."
    private let rememberSwitch = NSSwitch()
    private let loginCheckbox = NSButton(checkboxWithTitle: "Start FastGrab when I log in", target: nil, action: nil)

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 290),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "FastGrab Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .right
        return l
    }

    private func build() {
        guard let content = window?.contentView else { return }

        recorder.onRecordingChanged = { recording in
            // Don't fire the hotkey while the user is typing a new one.
            if recording { HotKeyCenter.shared.unregister() } else { AppDelegate.shared?.applyHotKey() }
        }
        recorder.onChange = { code, mods in
            HotKeyCenter.shared.register(keyCode: code, modifiers: mods)
        }
        hotkeyHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hotkeyHint.textColor = .secondaryLabelColor
        hotkeyHint.stringValue = Self.defaultHotkeyHint
        recorder.onMessage = { [weak self] message in
            guard let self else { return }
            self.hotkeyHint.stringValue = message ?? Self.defaultHotkeyHint
            self.hotkeyHint.textColor = message == nil ? .secondaryLabelColor : .systemOrange
        }
        let hotkeyColumn = NSStackView(views: [recorder, hotkeyHint])
        hotkeyColumn.orientation = .vertical
        hotkeyColumn.alignment = .leading
        hotkeyColumn.spacing = 5

        formatPopup.addItems(withTitles: ["PNG", "JPEG"])
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)

        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        qualityLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        qualityLabel.widthAnchor.constraint(equalToConstant: 30).isActive = true
        pngNote.textColor = .secondaryLabelColor
        let qualityRow = NSStackView(views: [qualitySlider, qualityLabel, pngNote])
        qualityRow.spacing = 8

        rememberSwitch.target = self
        rememberSwitch.action = #selector(rememberChanged)
        let rememberText = NSTextField(labelWithString: "Always open at the last used area")
        let rememberRow = NSStackView(views: [rememberSwitch, rememberText])
        rememberRow.spacing = 8

        loginCheckbox.target = self
        loginCheckbox.action = #selector(loginChanged)

        qualityTitle.alignment = .right

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let credit = NSTextField(labelWithString: "FastGrab \(version) — created by Ryan Martin. Free and open source (MIT License).")
        credit.textColor = .secondaryLabelColor
        credit.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let hotkeyTitle = label("Screenshot hotkey:")
        let grid = NSGridView(views: [
            [hotkeyTitle, hotkeyColumn],
            [label("Save format:"), formatPopup],
            [qualityTitle, qualityRow],
            [label("Selection area:"), rememberRow],
            [label("Startup:"), loginCheckbox],
            [label("About:"), credit],
        ])
        grid.rowSpacing = 14
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        grid.yPlacement = .center
        // The hotkey cell has a hint under the button; line its title up with the button.
        grid.row(at: 0).yPlacement = .top
        grid.cell(for: hotkeyTitle)?.customPlacementConstraints = []
        hotkeyTitle.setContentHuggingPriority(.required, for: .vertical)
        grid.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
        ])
        sync()
        // Size the window to its contents so the rows keep an even spacing.
        content.layoutSubtreeIfNeeded()
        let fit = grid.fittingSize
        window?.setContentSize(NSSize(width: max(480, fit.width + 48), height: fit.height + 44))
    }

    private func sync() {
        recorder.refresh()
        formatPopup.selectItem(at: Prefs.format == .png ? 0 : 1)
        qualitySlider.integerValue = Prefs.jpegQuality
        qualityLabel.stringValue = "\(Prefs.jpegQuality)"
        // Quality only means something for JPEG; PNG keeps every pixel exactly.
        let jpeg = Prefs.format == .jpeg
        qualitySlider.isHidden = !jpeg
        qualityLabel.isHidden = !jpeg
        pngNote.isHidden = jpeg
        rememberSwitch.state = Prefs.rememberArea ? .on : .off
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func show() {
        sync()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible == false { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) { recorder.stop() }
    func windowWillClose(_ notification: Notification) { recorder.stop() }

    @objc private func formatChanged() {
        Prefs.format = formatPopup.indexOfSelectedItem == 0 ? .png : .jpeg
        sync()
    }

    @objc private func qualityChanged() {
        Prefs.jpegQuality = qualitySlider.integerValue
        qualityLabel.stringValue = "\(Prefs.jpegQuality)"
    }

    @objc private func rememberChanged() {
        Prefs.rememberArea = rememberSwitch.state == .on
    }

    @objc private func loginChanged() {
        do {
            if loginCheckbox.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login setting"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        sync()
    }
}
