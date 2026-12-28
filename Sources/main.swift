import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--bench") {
    Bench.run()
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
