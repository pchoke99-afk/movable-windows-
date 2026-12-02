import Carbon
import AppKit

/// Global keyboard shortcuts via Carbon's RegisterEventHotKey.
final class HotKeys {
    static let shared = HotKeys()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1
    private var installed = false
    private(set) var failed: [String] = []

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            HotKeys.shared.handlers[hk.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }

    func registerDefaults() {
        installHandler()
        for action in WindowAction.allCases {
            guard let s = action.defaultShortcut, !s.rightOptionOnly else { continue }
            let id = EventHotKeyID(signature: OSType(0x4D57_494E), id: nextID)  // 'MWIN'
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                handlers[nextID] = { WindowManager.shared.execute(action) }
            } else {
                failed.append(action.title)
            }
            nextID += 1
        }
    }
}
