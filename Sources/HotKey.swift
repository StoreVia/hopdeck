import Carbon.HIToolbox

/// ⌃⌘⇥ and ⇧⌃⌘⇥. Carbon hot keys are matched by the window server, so the app
/// sleeps until one is pressed and needs no Accessibility permission.
enum HotKey {
    /// (backwards, pressed)
    static var handler: ((Bool, Bool) -> Void)?
    private static var refs: [EventHotKeyRef?] = []

    static func register() -> Bool {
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

        return [cmdKey | controlKey, cmdKey | controlKey | shiftKey].enumerated().allSatisfy { index, modifiers in
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x484F_5044, id: UInt32(index + 1)) // 'HOPD'
            let status = RegisterEventHotKey(UInt32(kVK_Tab), UInt32(modifiers), id,
                                             GetEventDispatcherTarget(), 0, &ref)
            refs.append(ref)
            return status == noErr
        }
    }
}
