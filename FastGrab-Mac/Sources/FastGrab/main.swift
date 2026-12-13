import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared

    if let i = CommandLine.arguments.firstIndex(of: "--render-test"), i + 1 < CommandLine.arguments.count {
        Prefs.registerDefaults()
        RenderTest.run(outputDirectory: CommandLine.arguments[i + 1])
        exit(0)
    }

    if CommandLine.arguments.contains("--check-access") {
        print("screen-access=\(CGPreflightScreenCaptureAccess())")
        exit(0)
    }

    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
