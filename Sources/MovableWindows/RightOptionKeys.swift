import AppKit

/// Shortcuts that fire only with the RIGHT Option key (e.g. right ⌥ + arrows).
/// A keyboard event tap is created but kept switched off; it turns on only while
/// right Option is held, so normal typing never passes through it.
final class RightOptionKeys {
    static let shared = RightOptionKeys()

    private let rightOptionBit: UInt64 = 0x40   // NX_DEVICERALTKEYMASK
    private var tap: CFMachPort?
    private var monitors: [Any] = []
    private var actions: [Int64: WindowAction] = [:]

    func start() {
        guard tap == nil else { return }
        for a in WindowAction.allCases {
            if let s = a.defaultShortcut, s.rightOptionOnly { actions[Int64(s.keyCode)] = a }
        }
        guard !actions.isEmpty else { return }

        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            RightOptionKeys.shared.handle(type: type, event: event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                        callback: callback, userInfo: nil) else {
            NSLog("MovableWindows: could not create keyboard tap")
            return
        }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: false)

        let onFlags: (NSEvent) -> Void = { [weak self] e in self?.update(UInt64(e.modifierFlags.rawValue)) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: onFlags) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { onFlags($0); return $0 }) { monitors.append(m) }
    }

    private func update(_ flags: UInt64) {
        guard let t = tap else { return }
        let want = flags & rightOptionBit != 0
        if want != CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: want) }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            update(UInt64(CGEventSource.flagsState(.combinedSessionState).rawValue))
            return pass
        }
        let f = event.flags
        guard f.rawValue & rightOptionBit != 0,
              !f.contains(.maskControl), !f.contains(.maskCommand), !f.contains(.maskShift),
              let action = actions[event.getIntegerValueField(.keyboardEventKeycode)] else { return pass }
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            DispatchQueue.main.async { WindowManager.shared.execute(action) }
        }
        return nil   // swallow so the app underneath doesn't also see ⌥+arrow
    }
}
