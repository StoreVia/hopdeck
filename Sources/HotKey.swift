import AppKit
import Carbon.HIToolbox

/// The global shortcut, and the same with ⇧ to go backwards. Carbon hot keys are
/// matched by the window server, so the app sleeps until one is pressed and
/// needs no Accessibility permission.
enum HotKey {
    /// (backwards, pressed)
    static var handler: ((Bool, Bool) -> Void)?
    private static var main: [EventHotKeyRef] = []
    private static var installed = false

    // Modifiers alone, which Carbon can't match.
    static var isOpen: () -> Bool = { false }
    private static var monitors: [Any] = []
    private static var lastHeld: UInt32 = 0
    private static var pending: Timer?

    static func register(_ shortcut: Shortcut) -> Bool {
        install()
        unregister()
        if shortcut.isModifiersOnly {
            watch(shortcut.modifiers)
            return true
        }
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
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        pending?.invalidate()
    }

    /// Modifier changes, unlike other keys, need no permission to observe.
    private static func watch(_ wanted: UInt32) {
        lastHeld = 0
        let changed: (NSEvent) -> Void = { event in
            let held = Shortcut.carbon(event.modifierFlags)
            let added = held & ~lastHeld != 0
            lastHeld = held
            pending?.invalidate()
            guard added, held == wanted else { return }
            if isOpen() { return tap() }
            // Wait a moment, so ⇧⌘T and the like still reach the app you're in.
            let before = inputs()
            pending = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { _ in
                if inputs() == before, Shortcut.carbon(NSEvent.modifierFlags) == wanted { tap() }
            }
        }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: changed),
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { changed($0); return $0 },
        ].compactMap { $0 }
    }

    private static func tap() {
        handler?(false, true)
        handler?(false, false)
    }

    /// How many keys and clicks there have been. Only the count is available, not which.
    private static func inputs() -> UInt32 {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].reduce(0) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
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
