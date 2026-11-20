import Carbon.HIToolbox

/// System-wide shortcuts through Carbon's RegisterEventHotKey. Unlike a global event monitor,
/// this needs no Accessibility permission and costs nothing until a key is pressed.
final class HotKeys {
    static let shared = HotKeys()

    struct Binding {
        let id: UInt32
        let keyCode: Int
        let title: String
        let action: () -> Void
    }

    /// ⌃⌥⌘ — unlikely to collide with other apps.
    static let modifiers = UInt32(cmdKey | optionKey | controlKey)
    static let modifierSymbols = "⌃⌥⌘"

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    func register(_ bindings: [Binding]) {
        unregisterAll()
        installHandlerIfNeeded()
        for binding in bindings {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4C45_4E53) /* 'LENS' */, id: binding.id)
            if RegisterEventHotKey(UInt32(binding.keyCode), Self.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                refs.append(ref)
                actions[binding.id] = binding.action
            }
        }
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, &handler)
    }
}

private nonisolated func hotKeyHandler(_ call: EventHandlerCallRef?, _ event: EventRef?, _ data: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr else { return status }
    let hotKey = id.id
    DispatchQueue.main.async { MainActor.assumeIsolated { HotKeys.shared.fire(hotKey) } }
    return noErr
}
