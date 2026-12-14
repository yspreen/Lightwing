import Carbon
import Foundation

final class HotKeys {
    private var bindings = [UInt32: Binding]()
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private let callback: (Binding) -> Void
    private let signature: OSType = 0x4c574e47 // LWNG

    init(_ callback: @escaping (Binding) -> Void) { self.callback = callback }

    func register(_ current: [Binding]) -> [String] {
        unregister()
        guard !current.isEmpty else { return [] }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            guard let ctx else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKeys>.fromOpaque(ctx).takeUnretainedValue()
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                                    nil, &id) == noErr, id.signature == owner.signature,
                  let key = owner.bindings[id.id] else {
                return OSStatus(eventNotHandledErr)
            }
            owner.callback(key)
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return ["Hotkey handler (\(status))"] }
        var failed: [String] = []
        for key in current {
            let id = EventHotKeyID(signature: signature, id: key.code)
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(key.code, UInt32(optionKey), id, GetApplicationEventTarget(), 0, &ref)
            if result == noErr, let ref {
                keys.append(ref)
                bindings[key.code] = key
            }
            else { failed.append("⌥\(key.letter)") }
        }
        return failed
    }

    func unregister() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        bindings.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    deinit { unregister() }
}
