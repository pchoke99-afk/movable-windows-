import AppKit

/// Watches normal title-bar drags and edge resizes:
/// - Drop a window at a screen edge/corner → it snaps (with a preview while dragging).
/// - Drop it anywhere else → it stays exactly where you put it.
/// - Drag a snapped window away → it goes back to its pre-snap size.
/// - Resize a snapped window with the mouse → that size is remembered for that snap spot.
final class DragSnapper {
    static let shared = DragSnapper()

    /// Your Rectangle snap-area config, mirrored (edge/corner → action).
    enum Area { case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight }

    private let edgeMargin: CGFloat = 5
    private let cornerSize: CGFloat = 20
    private let shortEdgeSize: CGFloat = 145

    private var monitors: [Any] = []
    private var dragMonitor: Any?
    private var downPoint: CGPoint?
    private var window: AXUIElement?
    private var startFrame: CGRect?
    private var mode: Mode = .idle
    private var currentAction: WindowAction?
    private var currentScreen: NSScreen?
    /// Dragging a snapped window inside its own spot: keep its size, save the new position on drop.
    private var adjusting: WindowManager.SnapRecord?

    private enum Mode { case idle, moving, resizing, ignored }

    /// Only mouse-down/up are watched all the time. The (very chatty) drag stream is
    /// subscribed to only between a press and its release, and the Accessibility
    /// hit-test happens only once the pointer actually starts dragging — plain clicks cost nothing.
    func start() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in self?.mouseDown() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in self?.mouseUp() }) {
            monitors.append(m)
        }
    }

    private func mouseDown() {
        reset()
        guard Settings.shared.snapOnDrag || Settings.shared.learnSizes || Settings.shared.unsnapRestore else { return }
        downPoint = AX.cursor
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in self?.mouseDragged() }
    }

    private func mouseDragged() {
        guard mode != .ignored, let down = downPoint else { return }
        let p = AX.cursor

        // First real movement: find the window that was pressed.
        if window == nil {
            guard hypot(p.x - down.x, p.y - down.y) >= 3 else { return }
            guard let w = AX.window(at: down), AX.isStandardWindow(w), let f = AX.frame(w) else { return stopWatching() }
            window = w
            startFrame = f
            return
        }
        guard let w = window, let start = startFrame else { return }

        if mode == .idle {
            guard let f = AX.frame(w) else { return stopWatching() }
            let sameSize = abs(f.width - start.width) < 1 && abs(f.height - start.height) < 1
            if sameSize && (abs(f.minX - start.minX) >= 1 || abs(f.minY - start.minY) >= 1) {
                mode = .moving
                if Settings.shared.learnSizes, let rec = WindowManager.shared.snapRecord(for: w),
                   abs(rec.frame.width - f.width) < 3, abs(rec.frame.height - f.height) < 3 {
                    adjusting = rec
                } else {
                    unsnapIfNeeded(w, frame: f)
                }
            } else if !sameSize {
                mode = .resizing
                stopDragStream()   // nothing to do until mouse-up
                return
            } else {
                // Window hasn't budged after a decent drag: text selection, scrollbar, etc.
                if hypot(p.x - down.x, p.y - down.y) > 40 { stopWatching() }
                return
            }
        }
        guard mode == .moving else { return }

        // Left the snapped spot → unsnap now (back to the pre-snap size, under the pointer).
        if let rec = adjusting, let f = AX.frame(w), !WindowManager.shared.stillInSnapSpot(rec, frame: f, cursor: p) {
            adjusting = nil
            unsnapIfNeeded(w, frame: f)
        }
        guard Settings.shared.snapOnDrag else { return }

        let (action, screen) = snapTarget(at: p)
        if action != currentAction || screen != currentScreen {
            currentAction = action
            currentScreen = screen
            if let action, let screen, let f = AX.frame(w),
               let target = WindowManager.shared.rect(for: action, window: f, screen: screen) {
                Overlay.shared.showPreview(target)
                Feedback.tap()
            } else {
                Overlay.shared.showPreview(nil)
            }
        }
    }

    private func stopDragStream() {
        if let m = dragMonitor { NSEvent.removeMonitor(m); dragMonitor = nil }
    }

    private func stopWatching() {
        mode = .ignored
        stopDragStream()
    }

    private func mouseUp() {
        stopDragStream()
        if currentAction != nil { Overlay.shared.showPreview(nil) }
        let w = window, m = mode, action = currentAction, screen = currentScreen, down = downPoint
        let wasAdjusting = adjusting != nil
        reset()

        if m == .moving {
            if let w, let action, let screen, Settings.shared.snapOnDrag {
                // Let the OS finish its drag before we place the window.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    WindowManager.shared.apply(action, to: w, screen: screen)
                }
            } else if let w, wasAdjusting {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    WindowManager.shared.userFinishedMoving(w)
                }
            }
            return
        }
        // Any other press: see whether a snapped window got resized (edge drags).
        guard let down else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let w, m == .resizing { WindowManager.shared.userFinishedResizing(w) }
            WindowManager.shared.checkForResize(near: down)
        }
    }

    private func reset() {
        stopDragStream()
        downPoint = nil
        window = nil
        startFrame = nil
        mode = .idle
        currentAction = nil
        currentScreen = nil
        adjusting = nil
    }

    private func unsnapIfNeeded(_ w: AXUIElement, frame f: CGRect) {
        guard let size = WindowManager.shared.windowStartedMoving(w, currentFrame: f) else { return }
        // Shrink around the cursor so the title bar stays under the pointer.
        let p = AX.cursor
        let ratio = f.width > 0 ? (p.x - f.minX) / f.width : 0.5
        let x = p.x - ratio * size.width
        AX.setFrame(w, CGRect(x: x, y: f.minY, width: size.width, height: size.height))
        if let nf = AX.frame(w) { startFrame = nf }
    }

    // MARK: Snap areas

    static func action(for area: Area, cursor p: CGPoint, frame: CGRect, shortEdge: CGFloat, prior: WindowAction?) -> WindowAction {
        switch area {
        case .top: return .maximize
        case .topLeft: return .topCenterLeftEighth
        case .topRight: return .topRightEighth
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        case .right: return .lastTwoThirds
        case .left:
            // "Left half, with top/bottom half near the corners"
            if p.y <= frame.minY + shortEdge { return .topHalf }
            if p.y >= frame.maxY - shortEdge { return .bottomHalf }
            return .leftHalf
        case .bottom:
            // Thirds; sliding from a side third into the middle gives two-thirds.
            let third = floor(frame.width / 3)
            if p.x <= frame.minX + third { return .firstThird }
            if p.x >= frame.maxX - third { return .lastThird }
            switch prior {
            case .firstThird, .firstTwoThirds: return .firstTwoThirds
            case .lastThird, .lastTwoThirds: return .lastTwoThirds
            default: return .centerThird
            }
        }
    }

    private func snapTarget(at p: CGPoint) -> (WindowAction?, NSScreen?) {
        guard let screen = Screens.screen(containing: p) else { return (nil, nil) }
        let f = Screens.frame(screen)
        let nearLeft = p.x <= f.minX + edgeMargin
        let nearRight = p.x >= f.maxX - edgeMargin - 1
        let nearTop = p.y <= f.minY + edgeMargin
        let nearBottom = p.y >= f.maxY - edgeMargin - 1
        let inLeftCorner = p.x <= f.minX + cornerSize
        let inRightCorner = p.x >= f.maxX - cornerSize
        let inTopCorner = p.y <= f.minY + cornerSize
        let inBottomCorner = p.y >= f.maxY - cornerSize

        let area: Area?
        if (nearLeft && inTopCorner) || (nearTop && inLeftCorner) { area = .topLeft }
        else if (nearRight && inTopCorner) || (nearTop && inRightCorner) { area = .topRight }
        else if (nearLeft && inBottomCorner) || (nearBottom && inLeftCorner) { area = .bottomLeft }
        else if (nearRight && inBottomCorner) || (nearBottom && inRightCorner) { area = .bottomRight }
        else if nearTop { area = .top }
        else if nearBottom { area = .bottom }
        else if nearLeft { area = .left }
        else if nearRight { area = .right }
        else { area = nil }

        guard let area else { return (nil, nil) }
        return (Self.action(for: area, cursor: p, frame: f, shortEdge: shortEdgeSize, prior: currentAction), screen)
    }
}
