import AppKit

final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, checked: Bool = false, icon: URL? = nil, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        if let icon {
            let image = NSWorkspace.shared.icon(forFile: icon.path)
            image.size = NSSize(width: 16, height: 16)
            self.image = image
        }
    }

    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// Opening pins, and the right-click menu shared by the window and the switcher.
struct PinActions {
    let store: PinStore

    /// Offered at the top of a folder's menu when installed.
    private static let folderApps = [
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "dev.zed.Zed", "com.sublimetext.4", "com.apple.dt.Xcode",
        "com.jetbrains.intellij", "com.jetbrains.WebStorm", "com.jetbrains.pycharm",
        "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.apple.Terminal",
    ]

    func open(_ pin: Pin, with app: URL? = nil) {
        guard let url = pin.url else { return NSSound.beep() }
        if pin.kind != .site, !FileManager.default.fileExists(atPath: pin.target) { return missing(pin) }

        let configuration = NSWorkspace.OpenConfiguration()
        let report: (NSRunningApplication?, Error?) -> Void = { _, error in
            guard let error else { return }
            // Not the main queue: an alert opened there would block it until dismissed.
            RunLoop.main.perform {
                NSApp.activate(ignoringOtherApps: true)
                NSAlert(error: error).runModal()
            }
        }
        let opener = app ?? pin.opener.map { URL(fileURLWithPath: $0) }
        if pin.kind == .app {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: report)
        } else if let opener, FileManager.default.fileExists(atPath: opener.path) {
            NSWorkspace.shared.open([url], withApplicationAt: opener, configuration: configuration,
                                    completionHandler: report)
        } else {
            NSWorkspace.shared.open(url, configuration: configuration, completionHandler: report)
        }
    }

    func menu(for pin: Pin) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionItem("Open") { open(pin) })

        if pin.kind != .app, let url = pin.url {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
            if pin.kind == .folder {
                let quick = Self.folderApps.compactMap {
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
                }
                for app in quick {
                    menu.addItem(ActionItem("Open with \(name(app))", icon: app) { open(pin, with: app) })
                }
            }
            menu.addItem(submenu("Open With", appItems(apps, checked: nil) { open(pin, with: $0) }))
            let standard = ActionItem("System Default", checked: pin.opener == nil) {
                store.update(pin.id) { $0.opener = nil }
            }
            menu.addItem(submenu("Always Open With", [standard, .separator()]
                + appItems(apps, checked: pin.opener) { app in store.update(pin.id) { $0.opener = app.path } }))
        }

        menu.addItem(.separator())
        if pin.kind != .site, let url = pin.url {
            menu.addItem(ActionItem("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) })
        }
        menu.addItem(ActionItem(pin.kind == .site ? "Copy Address" : "Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pin.target, forType: .string)
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Rename…") { rename(pin) })
        menu.addItem(ActionItem("Unpin") { store.remove(pin.id) })
        return menu
    }

    // MARK: Adding

    func addFiles(_ kind: Pin.Kind) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Pin"
        if kind == .app {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        } else {
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
        }
        guard panel.runModal() == .OK else { return }
        store.add(panel.urls.map(Pin.init(fileURL:)))
    }

    func addSite() {
        let address = field("github.com"), title = field("Name (optional)")
        guard ask("Pin a website", button: "Pin", fields: [address, title]) else { return }
        guard let pin = Pin(address: address.stringValue, name: title.stringValue) else {
            let alert = NSAlert()
            alert.messageText = "That doesn't look like a web address"
            alert.informativeText = "Try something like github.com or https://example.com/page."
            alert.runModal()
            return
        }
        addSites([pin])
    }

    func addSites(_ pins: [Pin]) {
        for pin in store.add(pins) { Icons.fetch(for: pin) { store.notify() } }
    }

    // MARK: Helpers

    private func rename(_ pin: Pin) {
        let name = field("Name")
        name.stringValue = pin.name
        guard ask("Rename “\(pin.name)”", button: "Rename", fields: [name]) else { return }
        let text = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { store.update(pin.id) { $0.name = text } }
    }

    private func missing(_ pin: Pin) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "“\(pin.name)” can't be found"
        alert.informativeText = "It may have been moved or deleted:\n\(pin.target)"
        alert.addButton(withTitle: "Keep Pin")
        alert.addButton(withTitle: "Unpin")
        if alert.runModal() == .alertSecondButtonReturn { store.remove(pin.id) }
    }

    private func field(_ placeholder: String) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = placeholder
        return field
    }

    private func ask(_ message: String, button: String, fields: [NSTextField]) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: CGFloat(fields.count) * 32 - 8))
        for (index, field) in fields.enumerated() {
            field.setFrameOrigin(NSPoint(x: 0, y: box.frame.height - 24 - CGFloat(index) * 32))
            field.nextKeyView = fields[(index + 1) % fields.count]
            box.addSubview(field)
        }
        alert.accessoryView = box
        alert.window.initialFirstResponder = fields.first
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = NSMenu()
        items.forEach { item.submenu?.addItem($0) }
        return item
    }

    private func appItems(_ apps: [URL], checked: String?, _ pick: @escaping (URL) -> Void) -> [NSMenuItem] {
        var paths = Set(apps.map(\.path))
        if let checked { paths.insert(checked) }
        let items: [NSMenuItem] = paths.map { URL(fileURLWithPath: $0) }
            .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
            .map { app in ActionItem(name(app), checked: app.path == checked, icon: app) { pick(app) } }
        return items + [.separator(), ActionItem("Other…") {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            if panel.runModal() == .OK, let app = panel.url { pick(app) }
        }]
    }

    private func name(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent }
}
