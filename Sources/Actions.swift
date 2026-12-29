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

/// Finding installed apps that can open pins.
enum Apps {
    private static let folderApps = [
        "com.rokartur.rscode", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.zed.Zed", "com.sublimetext.4",
        "com.apple.dt.Xcode", "com.jetbrains.intellij", "com.jetbrains.WebStorm", "com.jetbrains.pycharm",
        "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.apple.Terminal",
    ]

    static let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

    /// Editors and terminals offered first for folders, when installed.
    static var forFolders: [URL] {
        folderApps.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    static var browsers: [URL] { sorted(able(toOpen: URL(string: "https://example.com")!)) }

    /// Leaves out helper apps that virtual machines and similar tools register elsewhere.
    static func able(toOpen url: URL) -> [URL] {
        let places = ["/Applications/", "/System/", NSHomeDirectory() + "/Applications/"]
        return NSWorkspace.shared.urlsForApplications(toOpen: url).filter { app in
            places.contains { app.path.hasPrefix($0) }
        }
    }

    static func sorted(_ apps: [URL]) -> [URL] {
        Set(apps.map(\.path)).map { URL(fileURLWithPath: $0) }
            .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    }

    static func name(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent }

    static func choose() -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Opening pins, and the right-click menu shared by the window and the switcher.
struct PinActions {
    let store: PinStore

    func open(_ pin: Pin, with app: URL? = nil) {
        if pin.kind == .control { return Controls.toggle(pin) }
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
        let opener = app ?? opener(of: pin)
        if pin.kind == .app {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: report)
        } else if let opener {
            NSWorkspace.shared.open([url], withApplicationAt: opener, configuration: configuration,
                                    completionHandler: report)
        } else {
            NSWorkspace.shared.open(url, configuration: configuration, completionHandler: report)
        }
    }

    /// The pin's own app, or the usual one if it has none or that app is gone.
    private func opener(of pin: Pin) -> URL? { installed(pin.opener) ?? preferred(pin) }

    private func installed(_ path: String?) -> URL? {
        path.flatMap { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0) : nil }
    }

    /// The app set for this kind of pin in Settings. Pinned files keep their own default app.
    private func preferred(_ pin: Pin) -> URL? {
        installed(pin.kind == .site ? Settings.siteApp : isDirectory(pin) ? Settings.folderApp : nil)
    }

    private func isDirectory(_ pin: Pin) -> Bool {
        var directory: ObjCBool = false
        return pin.kind == .folder && FileManager.default.fileExists(atPath: pin.target, isDirectory: &directory)
            && directory.boolValue
    }

    func copy(_ pin: Pin) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pin.target, forType: .string)
    }

    func menu(for pin: Pin) -> NSMenu {
        let menu = NSMenu()
        if pin.kind == .control {
            menu.addItem(ActionItem(Controls.action(pin)) { open(pin) })
            return menu
        }
        let current = opener(of: pin)
        menu.addItem(ActionItem(current.map { "Open in \(Apps.name($0))" } ?? "Open", icon: current) { open(pin) })

        if pin.kind != .app, let url = pin.url {
            let folder = isDirectory(pin)
            let quick = folder ? [Apps.finder] + Apps.forFolders : pin.kind == .site ? Apps.browsers : []
            for app in quick where app.path != current?.path {
                menu.addItem(ActionItem("Open in \(Apps.name(app))", icon: app) { open(pin, with: app) })
            }
            menu.addItem(.separator())
            let apps = quick + Apps.able(toOpen: url)
            menu.addItem(submenu("Open With", appItems(apps, checked: nil) { open(pin, with: $0) }))
            let usual = (preferred(pin) ?? (folder ? Apps.finder : nil)).map { "Default (\(Apps.name($0)))" } ?? "Default"
            let title = folder ? "Default App for This Folder"
                : pin.kind == .site ? "Default Browser for This Website" : "Always Open With"
            let standard = ActionItem(usual, checked: pin.opener == nil) { store.update(pin.id) { $0.opener = nil } }
            menu.addItem(submenu(title, [standard, .separator()]
                + appItems(apps, checked: pin.opener) { app in store.update(pin.id) { $0.opener = app.path } }))
        }

        menu.addItem(.separator())
        menu.addItem(ActionItem(pin.kind == .site ? "Copy URL" : "Copy Path") { copy(pin) })
        if pin.kind != .site, let url = pin.url {
            menu.addItem(ActionItem("Show in Enclosing Folder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            })
        }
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
        let all = Apps.sorted(apps + (checked.map { [URL(fileURLWithPath: $0)] } ?? []))
        let items: [NSMenuItem] = all.map { app in
            ActionItem(Apps.name(app), checked: app.path == checked, icon: app) { pick(app) }
        }
        return items + [.separator(), ActionItem("Other…") { if let app = Apps.choose() { pick(app) } }]
    }
}
