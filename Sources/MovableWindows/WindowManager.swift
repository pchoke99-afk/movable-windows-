import AppKit

/// Executes actions, remembers pre-snap frames (for Restore / unsnap), and learns custom sizes.
final class WindowManager {
    static let shared = WindowManager()

    struct SnapRecord {
        let action: WindowAction
        var frame: CGRect
    }

    /// Frame before the first action was applied — used by Restore and by drag-to-unsnap.
    private(set) var preSnapFrames: [AXUIElement: CGRect] = [:]
    /// The last positional action applied to each window and the frame it ended up with.
    private(set) var snapRecords: [AXUIElement: SnapRecord] = [:]

    // MARK: Executing

    func execute(_ action: WindowAction) {
        guard let w = AX.focusedWindow() else { NSSound.beep(); return }
        apply(action, to: w)
    }

    func apply(_ action: WindowAction, to w: AXUIElement, screen forcedScreen: NSScreen? = nil) {
        guard let current = AX.frame(w) else { return }
        guard let screen = forcedScreen ?? Screens.screen(for: current) else { return }

        if action == .restore {
            if let original = preSnapFrames[w] {
                AX.setFrame(w, original)
                preSnapFrames[w] = nil
                snapRecords[w] = nil
            }
            return
        }

        var targetScreen = screen
        var targetAction = action

        // Pressing Left/Right Half again when already there moves to the neighboring display.
        if forcedScreen == nil, Settings.shared.moveAcrossDisplays,
           action == .leftHalf || action == .rightHalf,
           let here = rect(for: action, window: current, screen: screen), approxEqual(here, current),
           let next = neighborScreen(of: screen, toLeft: action == .leftHalf) {
            targetScreen = next
            targetAction = action == .leftHalf ? .rightHalf : .leftHalf
        }

        guard let target = rect(for: targetAction, window: current, screen: targetScreen) else { return }

        if preSnapFrames[w] == nil { preSnapFrames[w] = current }
        AX.setFrame(w, target)
        keepInside(w, Screens.usable(targetScreen))

        // Read back what the app actually accepted (apps can enforce minimum sizes).
        let positional = targetAction.isPositional
        snapRecords[w] = positional ? SnapRecord(action: targetAction, frame: AX.frame(w) ?? target) : nil
        if positional {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, var rec = self.snapRecords[w], rec.action == targetAction else { return }
                self.keepInside(w, Screens.usable(targetScreen))
                guard let f = AX.frame(w) else { return }
                rec.frame = f
                self.snapRecords[w] = rec
            }
        }
    }

    /// Apps with a minimum size can end up larger than the snap spot and spill off screen.
    /// Slide them back so they stay fully visible (anchored to whichever edge they overflow).
    func keepInside(_ w: AXUIElement, _ u: CGRect) {
        guard let f = AX.frame(w) else { return }
        var o = f.origin
        if f.maxX > u.maxX + 1 { o.x = max(u.minX, u.maxX - f.width) }
        if f.minX < u.minX - 1 { o.x = u.minX }
        if f.maxY > u.maxY + 1 { o.y = max(u.minY, u.maxY - f.height) }
        if f.minY < u.minY - 1 { o.y = u.minY }
        if o != f.origin { AX.setPosition(w, o) }
    }

    /// Computes the target rect for an action.
    func rect(for action: WindowAction, window current: CGRect, screen: NSScreen) -> CGRect? {
        let u = Screens.usable(screen)
        switch action {
        case .maximizeHeight:
            return CGRect(x: current.minX, y: u.minY, width: current.width, height: u.height)
        case .center:
            return CGRect(x: u.midX - current.width / 2, y: u.midY - current.height / 2,
                          width: current.width, height: current.height).integral
        case .larger, .smaller:
            let step: CGFloat = action == .larger ? 30 : -30
            var r = current.insetBy(dx: -step, dy: -step)
            if r.width < 200 || r.height < 120 { return current }
            r = r.intersection(u)
            return r.isNull ? current : r
        case .nextDisplay, .previousDisplay:
            guard let dest = Screens.neighbor(of: screen, offset: action == .nextDisplay ? 1 : -1) else { return nil }
            let du = Screens.usable(dest)
            let fx = (current.minX - u.minX) / u.width, fy = (current.minY - u.minY) / u.height
            let w = min(current.width, du.width), h = min(current.height, du.height)
            var r = CGRect(x: du.minX + fx * du.width, y: du.minY + fy * du.height, width: w, height: h)
            r.origin.x = min(max(r.minX, du.minX), du.maxX - w)
            r.origin.y = min(max(r.minY, du.minY), du.maxY - h)
            return r.integral
        case .restore:
            return nil
        default:
            guard let f = fraction(for: action) else { return nil }
            return CGRect(x: u.minX + f.minX * u.width,
                          y: u.minY + f.minY * u.height,
                          width: f.width * u.width,
                          height: f.height * u.height).integral
        }
    }

    /// Learned size if there is one, otherwise the default.
    func fraction(for action: WindowAction) -> CGRect? {
        if Settings.shared.learnSizes, let l = Settings.shared.learned(action) { return l }
        return action.defaultFraction
    }

    private func neighborScreen(of s: NSScreen, toLeft: Bool) -> NSScreen? {
        let list = Screens.ordered
        guard let i = list.firstIndex(of: s) else { return nil }
        let j = toLeft ? i - 1 : i + 1
        return list.indices.contains(j) ? list[j] : nil
    }

    // MARK: Learning

    func snapRecord(for w: AXUIElement) -> SnapRecord? { snapRecords[w] }

    /// Call after the user finishes a mouse resize. If the window was placed by a snap action,
    /// its new frame becomes the remembered size for that action.
    func userFinishedResizing(_ w: AXUIElement) { learn(w, verb: "size") }

    /// Call after the user nudges a snapped window to a new spot (keeping its size).
    func userFinishedMoving(_ w: AXUIElement) { learn(w, verb: "position") }

    private func learn(_ w: AXUIElement, verb: String) {
        guard Settings.shared.learnSizes, let rec = snapRecords[w], let f = AX.frame(w) else { return }
        let changed = abs(f.width - rec.frame.width) > 2 || abs(f.height - rec.frame.height) > 2
            || abs(f.minX - rec.frame.minX) > 2 || abs(f.minY - rec.frame.minY) > 2
        guard changed, let screen = Screens.screen(for: f) else { return }
        let u = Screens.usable(screen)
        let clipped = f.intersection(u)
        guard !clipped.isNull, clipped.width > 50, clipped.height > 50 else { return }
        let frac = CGRect(x: (clipped.minX - u.minX) / u.width,
                          y: (clipped.minY - u.minY) / u.height,
                          width: clipped.width / u.width,
                          height: clipped.height / u.height)
        Settings.shared.setLearned(rec.action, frac)
        snapRecords[w] = SnapRecord(action: rec.action, frame: f)
        Overlay.shared.toast("Saved \(verb) for \(rec.action.title)", over: f)
        Feedback.tap()
    }

    /// True while a snapped window being dragged is still "in" its spot: the pointer is inside the
    /// snapped area and the window hasn't been pushed off the usable screen.
    func stillInSnapSpot(_ rec: SnapRecord, frame f: CGRect, cursor p: CGPoint) -> Bool {
        guard rec.frame.insetBy(dx: -8, dy: -8).contains(p), let s = Screens.screen(for: f) else { return false }
        let u = Screens.usable(s).insetBy(dx: -20, dy: -20)
        return u.contains(f)
    }

    /// After any mouse release: a snapped window near the press point whose size changed was
    /// resized by the user (catches edge resizes even if the drag tracker lost the window).
    func checkForResize(near p: CGPoint) {
        guard Settings.shared.learnSizes else { return }
        for (w, rec) in snapRecords where rec.frame.insetBy(dx: -12, dy: -12).contains(p) {
            guard let f = AX.frame(w),
                  abs(f.width - rec.frame.width) > 2 || abs(f.height - rec.frame.height) > 2 else { continue }
            userFinishedResizing(w)
        }
    }

    /// The window is being dragged somewhere else — it is no longer "in" its snap spot.
    /// Returns the pre-snap size if the window should shrink back to it.
    func windowStartedMoving(_ w: AXUIElement, currentFrame: CGRect) -> CGSize? {
        defer {
            snapRecords[w] = nil
            preSnapFrames[w] = nil
        }
        guard Settings.shared.unsnapRestore, let rec = snapRecords[w],
              abs(rec.frame.width - currentFrame.width) < 3, abs(rec.frame.height - currentFrame.height) < 3,
              let original = preSnapFrames[w] else { return nil }
        return original.size
    }

    func forgetAllLearned() {
        WindowAction.allCases.forEach { Settings.shared.setLearned($0, nil) }
    }

    private func approxEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 && abs(a.height - b.height) < 3
    }
}

enum Feedback {
    static func tap() {
        guard Settings.shared.haptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
