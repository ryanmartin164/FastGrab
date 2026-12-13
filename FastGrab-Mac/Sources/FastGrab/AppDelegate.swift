import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static private(set) weak var shared: AppDelegate?

    private var statusItem: NSStatusItem!
    private var captureItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        Prefs.registerDefaults()
        buildMainMenu()
        buildStatusItem()

        if CommandLine.arguments.contains("--debug") {
            installDebugHooks()
            return
        }

        HotKeyCenter.shared.handler = { CaptureController.shared.begin() }
        if !applyHotKey() {
            NSLog("FastGrab: could not register the hotkey")
        }

        // Lets scripts start a capture by posting this distributed notification.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(takeScreenshot), name: Notification.Name("local.frameit.capture"), object: nil)
    }

    /// Development only: drive the overlay over a fake screenshot, without the hotkey or screen permission.
    private func installDebugHooks() {
        let center = DistributedNotificationCenter.default()
        let controller = CaptureController.shared
        controller.debugAutoCancelPanels = true
        for (name, action) in [("present", { controller.debugPresentFake() }),
                               ("save", { controller.perform(.save) }),
                               ("print", { controller.perform(.print) }),
                               ("cancel", { controller.cancel() })] as [(String, () -> Void)] {
            center.addObserver(forName: Notification.Name("local.frameit.debug.\(name)"), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { action() }
            }
        }
    }

    @discardableResult
    func applyHotKey() -> Bool {
        let ok = HotKeyCenter.shared.register(keyCode: Prefs.hotKeyCode, modifiers: Prefs.hotKeyModifiers)
        updateCaptureItemTitle()
        return ok
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    // MARK: Menus

    /// Not visible (the app has no Dock icon), but it makes ⌘C/⌘V/⌘X/⌘A work in text fields.
    private func buildMainMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "FastGrab")
        statusItem.button?.toolTip = "FastGrab"

        let menu = NSMenu()
        captureItem = NSMenuItem(title: "Take Screenshot", action: #selector(takeScreenshot), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit FastGrab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        updateCaptureItemTitle()
    }

    private func updateCaptureItemTitle() {
        guard captureItem != nil else { return }
        let keys = HotKeyCenter.displayString(keyCode: Prefs.hotKeyCode, modifiers: Prefs.hotKeyModifiers)
        captureItem.title = "Take Screenshot    \(keys)"
    }

    @objc private func takeScreenshot() {
        // Let the status menu close before the screen is frozen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureController.shared.begin() }
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }
}
