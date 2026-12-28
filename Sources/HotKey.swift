import Carbon.HIToolbox

/// The global shortcut, and the same with ⇧ to go backwards. Carbon hot keys are
/// matched by the window server, so the app sleeps until one is pressed and
/// needs no Accessibility permission.
enum HotKey {
    /// (backwards, pressed)
    static var handler: ((Bool, Bool) -> Void)?
    private static var main: [EventHotKeyRef] = []
    private static var installed = false

    static func register(_ shortcut: Shortcut) -> Bool {
        install()
        unregister()
        guard let forwards = add(shortcut.keyCode, shortcut.modifiers, id: 1) else { return false }
        main = [forwards]
        if shortcut.modifiers & UInt32(shiftKey) == 0,
           let backwards = add(shortcut.keyCode, shortcut.modifiers | UInt32(shiftKey), id: 2) {
            main.append(backwards)
        }
        return true
    }

    static func unregister() {
        main.forEach { UnregisterEventHotKey($0) }
        main = []
    }

    private static func add(_ key: UInt32, _ modifiers: UInt32, id: UInt32) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(key, modifiers, EventHotKeyID(signature: 0x484F_5044, id: id), // 'HOPD'
                                         GetEventDispatcherTarget(), 0, &ref)
        return status == noErr ? ref : nil
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKey.handler?(id.id == 2, GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, types.count, &types, nil, nil)
    }
}
