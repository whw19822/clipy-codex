import AppKit

MainActor.assumeIsolated {
    UserDefaults.standard.register(defaults: ["days": 90, "count": 20000, "mb": 512, "interval": 350])
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
