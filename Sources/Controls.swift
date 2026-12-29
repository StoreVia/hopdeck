import AppKit
import IOKit.hidsystem

/// The optional fourth section: external monitors to turn off and on, and a swap for the F1–F12
/// keys. Nothing here polls; macOS says when a screen or the keyboard setting changes.
enum Controls {
    static var onChange: () -> Void = {}
    private(set) static var pins: [Pin] = []
    /// One per control and state, so each look has its own cached icon.
    private static var ids: [String: UUID] = [:]
    /// Monitors Hopdeck turned off, to turn back on when it can no longer offer to.
    private static var turnedOff: Set<CGDirectDisplayID> = []

    private static let keysTarget = "keys"
    private static let keysChanged = Notification.Name("com.apple.keyboard.fnstatedidchange")

    static func start() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in refresh() }
        DistributedNotificationCenter.default().addObserver(forName: keysChanged, object: nil,
                                                            queue: .main) { _ in refresh() }
        Settings.onChange.append(refresh)
        refresh()
    }

    static func refresh() {
        if !Settings.monitors { restore() }
        var new: [Pin] = []
        if Settings.monitors {
            new += Monitor.all().map { pin("monitor \($0.id)", $0.isOn ? $0.name : "\($0.name) · Off", on: $0.isOn) }
        }
        if Settings.functionKeys, let standard = FunctionKeys.areStandard {
            new.append(pin(keysTarget, standard ? "F1–F12 Keys" : "Media Keys", on: standard))
        }
        guard new != pins else { return }
        pins = new
        onChange()
    }

    static func toggle(_ pin: Pin) {
        if pin.target == keysTarget {
            guard let standard = FunctionKeys.areStandard, FunctionKeys.set(standard: !standard) else {
                return NSSound.beep()
            }
            DistributedNotificationCenter.default().postNotificationName(
                keysChanged, object: nil, userInfo: ["state": !standard], deliverImmediately: true)
        } else if let id = monitor(pin) {
            let turnOn = CGDisplayIsActive(id) == 0
            if !turnOn, !Monitor.canTurnOff(id) {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "This is the only screen that's on"
                alert.informativeText = "Open your Mac's lid or connect another monitor first."
                alert.runModal()
                return
            }
            guard Monitor.set(id, on: turnOn) else {
                NSSound.beep()
                return refresh()
            }
            if turnOn { turnedOff.remove(id) } else { turnedOff.insert(id) }
        }
        refresh()
    }

    /// Without Hopdeck, only a restart or replugging would bring these back.
    static func restore() {
        turnedOff.filter { CGDisplayIsActive($0) == 0 }.forEach { _ = Monitor.set($0, on: true) }
        turnedOff = []
    }

    static func action(_ pin: Pin) -> String {
        if pin.target == keysTarget {
            return isOn(pin) ? "Use Brightness and Sound Keys" : "Use F1–F12 Keys"
        }
        return isOn(pin) ? "Turn Off" : "Turn On"
    }

    static func symbol(_ pin: Pin) -> String {
        pin.target == keysTarget ? (isOn(pin) ? "keyboard" : "sun.max") : "display"
    }

    /// Only a monitor that is off looks it: both kinds of function keys are in use.
    static func isLit(_ pin: Pin) -> Bool { isOn(pin) || pin.target == keysTarget }

    static func isOn(_ pin: Pin) -> Bool { ids["\(pin.target) on"] == pin.id }

    private static func monitor(_ pin: Pin) -> CGDirectDisplayID? {
        pin.target.split(separator: " ").last.flatMap { CGDirectDisplayID($0) }
    }

    private static func pin(_ target: String, _ name: String, on: Bool) -> Pin {
        let key = "\(target) \(on ? "on" : "off")"
        let id = ids[key] ?? UUID()
        ids[key] = id
        return Pin(control: target, name: name, id: id)
    }
}

// MARK: Monitors

/// Disconnects a monitor in software, as if its cable was pulled. macOS has no public call for
/// this, so the private one is looked up when needed; without it, no monitors are offered.
private struct Monitor {
    let id: CGDirectDisplayID
    let name: String
    let isOn: Bool

    private typealias Enable = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
    private typealias List = @convention(c) (UInt32, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>) -> CGError
    private static let enable: Enable? = symbol("CGSConfigureDisplayEnabled")
    /// Unlike the public list, this one still has the monitors that were turned off.
    private static let list: List? = symbol("CGSGetDisplayList")

    private static func symbol<T>(_ name: String) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) } // RTLD_DEFAULT
    }

    /// External monitors. The built-in screen is left out, so there is always one to come back to.
    static func all() -> [Monitor] {
        guard enable != nil else { return [] }
        // A monitor that is off has no name to ask for, so remember it.
        var names = UserDefaults.standard.dictionary(forKey: "monitorNames") as? [String: String] ?? [:]
        let known = names
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                names[key(id)] = screen.localizedName.replacingOccurrences(of: " (HiDPI)", with: "")
            }
        }
        if names != known { UserDefaults.standard.set(names, forKey: "monitorNames") }

        let plugged = pluggedIn()
        return ids().filter { id in
            CGDisplayIsBuiltin(id) == 0 && CGDisplayVendorNumber(id) != 0
                && (CGDisplayIsActive(id) != 0 || plugged?.contains(key(id)) != false)
        }.sorted().map { Monitor(id: $0, name: names[key($0)] ?? "Monitor", isOn: CGDisplayIsActive($0) != 0) }
    }

    static func canTurnOff(_ id: CGDirectDisplayID) -> Bool {
        ids().contains { $0 != id && CGDisplayIsActive($0) != 0 && CGDisplayVendorNumber($0) != 0 }
    }

    static func set(_ id: CGDirectDisplayID, on: Bool) -> Bool {
        var configuration: CGDisplayConfigRef?
        guard let enable, CGBeginDisplayConfiguration(&configuration) == .success, let configuration
        else { return false }
        guard enable(configuration, id, on) == .success else {
            CGCancelDisplayConfiguration(configuration)
            return false
        }
        // For this login only: a restart always brings every monitor back.
        return CGCompleteDisplayConfiguration(configuration, .forSession) == .success
    }

    private static func ids() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        guard let list, list(32, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func key(_ id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))"
    }

    /// The models with a cable in, so an unplugged monitor isn't offered. nil on Intel Macs,
    /// which don't report it this way.
    private static func pluggedIn() -> Set<String>? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebuffer"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var found: Set<String> = [], any = false
        while case let port = IOIteratorNext(iterator), port != 0 {
            defer { IOObjectRelease(port) }
            any = true
            let attributes = IORegistryEntryCreateCFProperty(port, "DisplayAttributes" as CFString, nil, 0)?
                .takeRetainedValue() as? [String: Any]
            if let product = attributes?["ProductAttributes"] as? [String: Any],
               let vendor = product["LegacyManufacturerID"] as? Int, let model = product["ProductID"] as? Int {
                found.insert("\(vendor)-\(model)")
            }
        }
        return any ? found : nil
    }
}

// MARK: Function keys

/// "Use F1, F2, etc. keys as standard function keys" from System Settings, applied at once.
private enum FunctionKeys {
    private static let mode = "HIDFKeyMode" as CFString

    /// nil when macOS doesn't say.
    static var areStandard: Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        defer { IOObjectRelease(service) }
        let parameters = IORegistryEntryCreateCFProperty(service, "HIDParameters" as CFString, nil, 0)?
            .takeRetainedValue() as? [String: Any]
        return (parameters?[mode as String] as? Int).map { $0 != 0 }
    }

    static func set(standard: Bool) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS
        else { return false }
        defer { IOServiceClose(connection) }
        guard IOHIDSetCFTypeParameter(connection, mode, (standard ? 1 : 0) as CFNumber) == KERN_SUCCESS
        else { return false }
        // Saved where System Settings keeps it, so it lasts after a restart.
        CFPreferencesSetValue("com.apple.keyboard.fnState" as CFString, standard as CFBoolean,
                              kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return true
    }
}
