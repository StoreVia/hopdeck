import AppKit
import ServiceManagement

/// Created when opened, freed when closed.
final class SettingsWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    var onClose: (() -> Void)?

    private let shortcut = NSButton()
    private let layout = NSSegmentedControl(labels: ["Single line", "Three lines"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let layoutHint = NSTextField(labelWithString: "")
    private let order = NSPopUpButton()
    private let folders = NSPopUpButton()
    private let sites = NSPopUpButton()
    private let actions: PinActions
    private let folderList = NSStackView()
    private let folderScroll = NSScrollView()
    private lazy var folderHeight = folderScroll.heightAnchor.constraint(equalToConstant: 0)
    private var rows: [(id: UUID, name: NSTextField, app: NSPopUpButton)] = []
    private let login = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let shortcutHint = NSTextField(labelWithString: "")
    private var folderRow: NSGridRow?
    private var recorder: Any?
    private var chord: Shortcut?
    private var heldModifiers: UInt32 = 0
    private var keyIsDown = false
    private static let recordingHint = "Hold 2 to 5 keys together, then let go of all of them."

    init(actions: PinActions) {
        self.actions = actions
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.title = "Hopdeck Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self

        shortcut.bezelStyle = .rounded
        shortcut.target = self
        shortcut.action = #selector(record)
        shortcut.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true
        let reset = NSButton(title: "Reset", target: self, action: #selector(resetShortcut))
        layout.target = self
        layout.action = #selector(layoutChanged)
        for hint in [shortcutHint, layoutHint] {
            hint.font = .systemFont(ofSize: 11)
            hint.textColor = .secondaryLabelColor
        }
        login.target = self
        login.action = #selector(loginChanged)

        folderList.orientation = .vertical
        folderList.alignment = .leading
        folderList.spacing = 6
        folderList.translatesAutoresizingMaskIntoConstraints = false
        folderScroll.contentView = TopClipView()
        folderScroll.documentView = folderList
        folderScroll.drawsBackground = false
        folderScroll.hasVerticalScroller = true
        folderScroll.autohidesScrollers = true
        folderHeight.isActive = true

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Shortcut:"), NSStackView(views: [shortcut, reset])],
            [NSGridCell.emptyContentView, shortcutHint],
            [NSTextField(labelWithString: "Switcher:"), layout],
            [NSGridCell.emptyContentView, layoutHint],
            [NSTextField(labelWithString: "Order:"), order],
            [NSTextField(labelWithString: "Folders open in:"), folders],
            [NSTextField(labelWithString: "Each folder:"), folderScroll],
            [NSTextField(labelWithString: "Websites open in:"), sites],
            [NSGridCell.emptyContentView, login],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 12
        grid.row(at: 1).topPadding = -6
        grid.row(at: 3).topPadding = -6
        grid.rowAlignment = .firstBaseline
        folderRow = grid.row(at: 6)
        folderRow?.rowAlignment = .none
        folderRow?.yPlacement = .top
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 32),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -32),
            layoutHint.widthAnchor.constraint(equalToConstant: 340),
            folderScroll.widthAnchor.constraint(equalToConstant: 340),
            folderList.topAnchor.constraint(equalTo: folderScroll.contentView.topAnchor),
            folderList.leadingAnchor.constraint(equalTo: folderScroll.contentView.leadingAnchor),
        ])
        window.contentView = content
        refresh()
        window.center()
    }

    func windowDidResignKey(_ notification: Notification) { stopRecording() }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        onClose?()
    }

    func refresh() {
        shortcut.title = recorder == nil ? Settings.shortcut.text : "Hold your keys…"
        if recorder == nil {
            let current = Settings.shortcut
            shortcutHint.stringValue = current.isModifiersOnly
                ? "Hold for a moment to open. Tap \(current.tapText) for the next pin." : "Click to change."
        }
        layout.selectedSegment = Settings.layout.rawValue
        layoutHint.stringValue = Settings.layout == .singleLine
            ? "Press 1–9 to open a pin."
            : "Press a line, then a pin: 3 then 1 opens line 3, pin 1."
        let menu = NSMenu()
        for first in Pin.Kind.allCases {
            let rest = Pin.Kind.allCases.filter { $0 != first }
            for kinds in [[first] + rest, [first] + rest.reversed()] {
                menu.addItem(ActionItem(kinds.map(\.title).joined(separator: ", "),
                                        checked: kinds == Settings.order) { Settings.order = kinds })
            }
        }
        order.menu = menu
        order.selectItem(at: menu.items.firstIndex { $0.state == .on } ?? 0)
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        fill(folders, Apps.forFolders, current: Settings.folderApp, standard: "Finder") { Settings.folderApp = $0 }
        fill(sites, Apps.browsers, current: Settings.siteApp, standard: "Default browser") { Settings.siteApp = $0 }
        refreshFolders()
    }

    /// One line per pinned folder, to give it an app of its own.
    private func refreshFolders() {
        let pins = actions.store.pins(of: .folder).filter(actions.isDirectory)
        if rows.map(\.id) != pins.map(\.id) || folderHeight.constant == 0 {
            rows.forEach { $0.name.superview?.removeFromSuperview() }
            rows = pins.map { pin in
                let name = NSTextField(labelWithString: ""), app = NSPopUpButton()
                name.lineBreakMode = .byTruncatingMiddle
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                name.widthAnchor.constraint(equalToConstant: 130).isActive = true
                app.widthAnchor.constraint(equalToConstant: 180).isActive = true
                folderList.addArrangedSubview(NSStackView(views: [name, app]))
                return (pin.id, name, app)
            }
            folderRow?.isHidden = rows.isEmpty
            folderList.layoutSubtreeIfNeeded()
            // Longer lists scroll; the half row left showing hints at that.
            let row = folderList.fittingSize.height / CGFloat(max(rows.count, 1))
            folderHeight.constant = min(folderList.fittingSize.height, (row * 6.5).rounded())
            if let content = window.contentView { window.setContentSize(content.fittingSize) }
        }
        let usual = "Default (\(Settings.folderApp.map { Apps.name(URL(fileURLWithPath: $0)) } ?? "Finder"))"
        for (row, pin) in zip(rows, pins) {
            row.name.stringValue = pin.name
            row.name.toolTip = pin.target
            row.app.setAccessibilityLabel("App for \(pin.name)")
            fill(row.app, [Apps.finder] + Apps.forFolders, current: pin.opener, standard: usual) { [actions] app in
                actions.store.update(pin.id) { $0.opener = app }
            }
        }
    }

    private func fill(_ popup: NSPopUpButton, _ apps: [URL], current: String?, standard: String,
                      _ save: @escaping (String?) -> Void) {
        let pick: (String?) -> Void = { [weak self] in
            save($0)
            self?.refresh()
        }
        let menu = NSMenu()
        menu.addItem(ActionItem(standard) { pick(nil) })
        menu.addItem(.separator())
        var all = apps
        if let current, !all.contains(where: { $0.path == current }) { all.append(URL(fileURLWithPath: current)) }
        for app in all {
            let item = ActionItem(Apps.name(app), icon: app) { pick(app.path) }
            item.representedObject = app.path
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Other…") { [weak self] in
            if let app = Apps.choose() { pick(app.path) } else { self?.refresh() }
        })
        popup.menu = menu
        popup.selectItem(at: current == nil ? 0 : menu.indexOfItem(withRepresentedObject: current))
    }

    @objc private func layoutChanged() {
        Settings.layout = Settings.Layout(rawValue: layout.selectedSegment) ?? .singleLine
        refresh()
    }

    @objc private func loginChanged() {
        Login.toggle()
        refresh()
    }

    // MARK: Shortcut

    @objc private func record() {
        guard recorder == nil else { return stopRecording() }
        HotKey.unregister() // so the current shortcut can be typed too
        chord = nil
        heldModifiers = 0
        keyIsDown = false
        recorder = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            self?.recorded(event)
            return nil
        }
        refresh()
        shortcutHint.stringValue = Self.recordingHint
    }

    /// Follows the keys as they go down, and decides only once all of them are up.
    private func recorded(_ event: NSEvent) {
        let held = Shortcut.carbon(event.modifierFlags)
        switch event.type {
        case .keyDown:
            if event.isARepeat { return }
            if event.keyCode == 53, held == 0 { return stopRecording() }
            keyIsDown = true
            chord = Shortcut(keyCode: UInt32(event.keyCode), modifiers: held, key: Shortcut.name(of: event))
        case .keyUp:
            if UInt32(event.keyCode) == chord?.keyCode { keyIsDown = false }
        default:
            // A modifier added while the key is still down joins in; one let go doesn't leave.
            if keyIsDown, let old = chord { chord?.modifiers = old.modifiers | held }
        }

        if let chord {
            shortcut.title = chord.text
            // macOS can withhold the key-up of a ⌘ combination, so ask the keyboard as well.
            let stillDown = keyIsDown
                && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(chord.keyCode))
            guard held == 0, !stillDown else { return }
            if chord.isUsable { return use(chord) }
            self.chord = nil
            heldModifiers = 0
            keyIsDown = false
            NSSound.beep()
            shortcutHint.stringValue = "Include ⌘, ⌥ or ⌃. Try again."
        } else if held != 0 {
            heldModifiers |= held
            shortcut.title = Shortcut(modifiersOnly: heldModifiers).text + " …"
            return
        } else {
            let alone = Shortcut(modifiersOnly: heldModifiers)
            if alone.isUsable { return use(alone) }
            heldModifiers = 0
            shortcutHint.stringValue = "Hold at least 2 keys."
        }
        shortcut.title = "Hold your keys…"
    }

    @objc private func resetShortcut() { use(.standard) }

    private func use(_ new: Shortcut) {
        let works = HotKey.register(new)
        if works { Settings.shortcut = new }
        stopRecording()
        guard !works else { return }
        let alert = NSAlert()
        alert.messageText = "\(new.text) can't be used"
        alert.informativeText = "macOS or another app has it. Try a different combination."
        alert.beginSheetModal(for: window)
    }

    private func stopRecording() {
        if let recorder {
            NSEvent.removeMonitor(recorder)
            self.recorder = nil
        }
        _ = HotKey.register(Settings.shortcut)
        refresh()
    }
}

/// Keeps a short list at the top.
private final class TopClipView: NSClipView {
    override var isFlipped: Bool { true }
}

enum Login {
    static func toggle() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled { try service.unregister() } else { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}
