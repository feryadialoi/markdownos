import AppKit

MainActor.assumeIsolated {
    if let code = CLI.handle(CommandLine.arguments) {
        exit(code)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
