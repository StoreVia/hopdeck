import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon flags
    var key: String

    static let standard = Shortcut(keyCode: UInt32(kVK_Tab), modifiers: UInt32(cmdKey | controlKey), key: "⇥")

    /// Stands in for the key when the shortcut is modifiers alone, like ⇧⌘.
    private static let noKey: UInt32 = 0xFFFF

    init(modifiersOnly modifiers: UInt32) { self.init(keyCode: Self.noKey, modifiers: modifiers, key: "") }

    var isModifiersOnly: Bool { keyCode == Self.noKey }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    static func carbon(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        let map: [(NSEvent.ModifierFlags, Int)] = [
            (.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)]
        return UInt32(map.filter { flags.contains($0.0) }.reduce(0) { $0 | $1.1 })
    }

    static func name(of event: NSEvent) -> String {
        let names = [kVK_Tab: "⇥", kVK_Space: "Space", kVK_Return: "↩", kVK_Delete: "⌫", kVK_Escape: "⎋",
                     kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                     kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
                     kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        let typed = event.charactersIgnoringModifiers?.uppercased() ?? ""
        return names[Int(event.keyCode)] ?? (typed.isEmpty ? "Key \(event.keyCode)" : typed)
    }

    /// ⌘, ⌥ or ⌃ must be part of it: there has to be a key to hold and let go of.
    var isUsable: Bool {
        Int(modifiers) & (cmdKey | optionKey | controlKey) != 0
            && (!isModifiersOnly || modifiers.nonzeroBitCount > 1)
    }

    /// With modifiers alone, the ones to tap for the next pin.
    var tapText: String { Shortcut(modifiersOnly: modifiers & ~hold.carbon).text }

    var modifierText: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { Int(modifiers) & $0.0 != 0 }.map(\.1).joined()
    }

    var text: String { modifierText + key }

    /// The one modifier that keeps the switcher open. The others can be let go.
    var hold: (flag: NSEvent.ModifierFlags, carbon: UInt32) {
        let held = Int(modifiers)
        if held & cmdKey != 0 { return (.command, UInt32(cmdKey)) }
        if held & optionKey != 0 { return (.option, UInt32(optionKey)) }
        return (.control, UInt32(controlKey))
    }
}

enum Settings {
    enum Layout: Int { case singleLine, threeLines }

    static var onChange: [() -> Void] = []
    private static let defaults = UserDefaults.standard

    static var shortcut: Shortcut {
        get {
            defaults.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
                ?? .standard
        }
        set { set(try? JSONEncoder().encode(newValue), "shortcut") }
    }

    static var layout: Layout {
        get { Layout(rawValue: defaults.integer(forKey: "layout")) ?? .singleLine }
        set { set(newValue.rawValue, "layout") }
    }

    /// Which section comes first, in the window and the switcher.
    static var order: [Pin.Kind] {
        get {
            let saved = (defaults.string(forKey: "order") ?? "").split(separator: ",")
                .compactMap { Pin.Kind(rawValue: String($0)) }
            return Set(saved).count == Pin.Kind.allCases.count && saved.count == Pin.Kind.allCases.count
                ? saved : Pin.Kind.allCases
        }
        set { set(newValue.map(\.rawValue).joined(separator: ","), "order") }
    }

    /// The order, then the controls if any are turned on.
    static var sections: [Pin.Kind] { order + (Controls.pins.isEmpty ? [] : [.control]) }

    /// Buttons that turn external monitors off and on.
    static var monitors: Bool {
        get { defaults.bool(forKey: "monitors") }
        set { set(newValue, "monitors") }
    }

    /// A button that swaps F1–F12 with the brightness and sound keys.
    static var functionKeys: Bool {
        get { defaults.bool(forKey: "functionKeys") }
        set { set(newValue, "functionKeys") }
    }

    /// Paths of the apps folders and websites open in. nil means the system default.
    static var folderApp: String? {
        get { defaults.string(forKey: "folderApp") }
        set { set(newValue, "folderApp") }
    }

    static var siteApp: String? {
        get { defaults.string(forKey: "siteApp") }
        set { set(newValue, "siteApp") }
    }

    private static func set(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: key)
        onChange.forEach { $0() }
    }
}
