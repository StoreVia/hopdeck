import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = PinStore()
    private lazy var actions = PinActions(store: store)
    private lazy var switcher = Switcher(store: store, actions: actions) { [unowned self] in showWindow() }
    private var main: MainWindow?
    private var settings: SettingsWindow?
    private var statusItem: NSStatusItem?
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                == OSType(keyAELaunchedAsLogInItem)

        // Opts out of App Nap so the shortcut is never throttled. This does no
        // work by itself and still lets the Mac sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Respond instantly to the shortcut")

        NSApp.mainMenu = mainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: "Hopdeck")
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item

        Controls.onChange = { [store] in store.notify() }
        Controls.start()
        store.onChange.append { [unowned self] in main?.reload() }
        Settings.onChange.append { [unowned self] in
            main?.refreshShortcut()
            main?.reload()
        }
        HotKey.isOpen = { [switcher] in switcher.isOpen }
        HotKey.handler = { [switcher] backwards, pressed in
            pressed ? switcher.press(backwards: backwards) : switcher.tabReleased()
        }
        if !HotKey.register(Settings.shortcut) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "\(Settings.shortcut.text) is already taken"
            alert.informativeText = "Another app is using this shortcut. Choose a different one in Hopdeck's Settings."
            alert.runModal()
        }
        if !atLogin { showWindow() }
    }

    func applicationWillTerminate(_ notification: Notification) { Controls.restore() }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    /// The Dock icon is there only while the window is.
    private func showWindow() {
        if main == nil {
            main = MainWindow(store: store, actions: actions) { [unowned self] in showSettings() }
            main?.onClose = { [unowned self] in
                DispatchQueue.main.async {
                    self.main = nil
                    self.hideDockIconIfDone()
                }
            }
        }
        Controls.refresh() // an unplugged monitor that was off goes unannounced
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        main?.window.makeKeyAndOrderFront(nil)
    }

    @objc private func showSettings() {
        if settings == nil {
            settings = SettingsWindow()
            settings?.onClose = { [unowned self] in
                DispatchQueue.main.async {
                    self.settings = nil
                    self.hideDockIconIfDone()
                }
            }
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settings?.window.makeKeyAndOrderFront(nil)
    }

    private func hideDockIconIfDone() {
        if main == nil, settings == nil { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(ActionItem("Open Hopdeck") { [unowned self] in showWindow() })
        menu.addItem(ActionItem("Settings…") { [unowned self] in showSettings() })
        menu.addItem(ActionItem("Launch at Login", checked: SMAppService.mainApp.status == .enabled) { Login.toggle() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Hopdeck") { NSApp.terminate(nil) })
    }

    private func mainMenu() -> NSMenu {
        func menu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let root = NSMenuItem()
            root.submenu = NSMenu(title: title)
            items.forEach { root.submenu?.addItem(withTitle: $0.0, action: $0.1, keyEquivalent: $0.2) }
            return root
        }
        let bar = NSMenu()
        bar.addItem(menu("Hopdeck", [
            ("About Hopdeck", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            ("Settings…", #selector(showSettings), ","),
            ("Hide Hopdeck", #selector(NSApplication.hide(_:)), "h"),
            ("Quit Hopdeck", #selector(NSApplication.terminate(_:)), "q")]))
        bar.addItem(menu("Edit", [
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")]))
        bar.addItem(menu("Window", [
            ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            ("Close", #selector(NSWindow.performClose(_:)), "w")]))
        return bar
    }
}
