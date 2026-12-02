import AppKit

/// Move or resize any window from anywhere inside it:
///   ⌃⌘ + drag      → move
///   ⌃⌥⌘ + drag     → resize from the nearest corner
final class ModifierDrag {
    static let shared = ModifierDrag()

    private var tap: CFMachPort?
    private var window: AXUIElement?
    private var startCursor = CGPoint.zero
    private var startFrame = CGRect.zero
    private var resizing = false
    private var anchorLeft = false   // resizing from the left edge
    private var anchorTop = false    // resizing from the top edge
    private var lastApply = Date.distantPast
    private var flagsMonitors: [Any] = []

    func start() {
        guard tap == nil else { return }
        let mask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            ModifierDrag.shared.handle(type: type, event: event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                        callback: callback, userInfo: nil) else {
            NSLog("MovableWindows: could not create event tap (Accessibility not granted?)")
            return
        }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        // The tap stays off (zero cost per click) and is switched on only while ⌃⌘ is held.
        CGEvent.tapEnable(tap: t, enable: false)
        let onFlags: (NSEvent) -> Void = { [weak self] e in self?.flagsChanged(e.modifierFlags) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: onFlags) { flagsMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { onFlags($0); return $0 }) { flagsMonitors.append(m) }
    }

    private func flagsChanged(_ f: NSEvent.ModifierFlags) {
        guard let t = tap else { return }
        let want = Settings.shared.modifierDrag && f.contains(.control) && f.contains(.command)
        // Keep it on until an in-progress drag finishes.
        if want || window != nil {
            if !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
        } else if CGEvent.tapIsEnabled(tap: t) {
            CGEvent.tapEnable(tap: t, enable: false)
        }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap, window != nil || NSEvent.modifierFlags.isSuperset(of: [.control, .command]) {
                CGEvent.tapEnable(tap: t, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        let pass = Unmanaged.passUnretained(event)

        switch type {
        case .leftMouseDown:
            guard Settings.shared.modifierDrag else { return pass }
            let f = event.flags
            let hasCtrlCmd = f.contains(.maskControl) && f.contains(.maskCommand) && !f.contains(.maskShift)
            guard hasCtrlCmd, let w = AX.window(at: event.location), let frame = AX.frame(w) else { return pass }
            window = w
            startCursor = event.location
            startFrame = frame
            resizing = f.contains(.maskAlternate)
            anchorLeft = event.location.x < frame.midX
            anchorTop = event.location.y < frame.midY
            AX.raise(w)
            if let p = AX.pid(w) { NSRunningApplication(processIdentifier: p)?.activate() }
            return nil

        case .leftMouseDragged:
            guard let w = window else { return pass }
            // Throttle to ~120 Hz so slow apps keep up.
            let now = Date()
            if now.timeIntervalSince(lastApply) < 0.008 { return nil }
            lastApply = now
            let dx = event.location.x - startCursor.x
            let dy = event.location.y - startCursor.y
            if resizing {
                var r = startFrame
                if anchorLeft { r.origin.x += dx; r.size.width -= dx } else { r.size.width += dx }
                if anchorTop { r.origin.y += dy; r.size.height -= dy } else { r.size.height += dy }
                if r.width < 150 || r.height < 100 { return nil }
                AX.setPosition(w, r.origin)
                AX.setSize(w, r.size)
            } else {
                AX.setPosition(w, CGPoint(x: startFrame.minX + dx, y: startFrame.minY + dy))
            }
            return nil

        case .leftMouseUp:
            guard let w = window else { return pass }
            window = nil
            flagsChanged(NSEvent.modifierFlags)
            let cursor = event.location, wasResizing = resizing
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                let wm = WindowManager.shared
                if wasResizing {
                    wm.userFinishedResizing(w)
                } else if let rec = wm.snapRecord(for: w), let f = AX.frame(w),
                          Settings.shared.learnSizes, wm.stillInSnapSpot(rec, frame: f, cursor: cursor) {
                    wm.userFinishedMoving(w)
                } else if let f = AX.frame(w) {
                    _ = wm.windowStartedMoving(w, currentFrame: f)   // moved out of its spot
                }
            }
            return nil

        default:
            return pass
        }
    }
}
