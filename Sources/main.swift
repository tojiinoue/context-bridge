import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = BridgeApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
