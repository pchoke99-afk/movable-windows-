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
    private var window: AXUIElement?
    private var startFrame: CGRect?
    private var mode: Mode = .idle
    private var currentAction: WindowAction?
    private var currentScreen: NSScreen?

    private enum Mode { case idle, moving, resizing }

    func start() {
        guard monitors.isEmpty else { return }
        let masks: [(NSEvent.EventTypeMask, (NSEvent) -> Void)] = [
            (.leftMouseDown, { [weak self] _ in self?.mouseDown() }),
            (.leftMouseDragged, { [weak self] _ in self?.mouseDragged() }),
            (.leftMouseUp, { [weak self] _ in self?.mouseUp() }),
        ]
        for (mask, handler) in masks {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) {
                monitors.append(m)
            }
        }
    }

    private func mouseDown() {
        reset()
        let p = AX.cursor
        guard let w = AX.window(at: p), AX.isStandardWindow(w), let f = AX.frame(w) else { return }
        window = w
        startFrame = f
    }

    private func mouseDragged() {
        guard let w = window, let start = startFrame else { return }
        if mode == .idle {
            guard let f = AX.frame(w) else { return }
            let sameSize = abs(f.width - start.width) < 1 && abs(f.height - start.height) < 1
            if sameSize && (abs(f.minX - start.minX) >= 1 || abs(f.minY - start.minY) >= 1) {
                mode = .moving
                unsnapIfNeeded(w, frame: f)
            } else if !sameSize {
                mode = .resizing
            } else {
                return
            }
        }
        guard mode == .moving, Settings.shared.snapOnDrag else { return }

        let p = AX.cursor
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

    private func mouseUp() {
        Overlay.shared.showPreview(nil)
        defer { reset() }
        guard let w = window else { return }
        switch mode {
        case .moving:
            if let action = currentAction, let screen = currentScreen, Settings.shared.snapOnDrag {
                // Let the OS finish its drag before we place the window.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    WindowManager.shared.apply(action, to: w, screen: screen)
                }
            }
        case .resizing:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                WindowManager.shared.userFinishedResizing(w)
            }
        case .idle:
            break
        }
    }

    private func reset() {
        window = nil
        startFrame = nil
        mode = .idle
        currentAction = nil
        currentScreen = nil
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
