import AppKit

/// Screen geometry, converted to AX space (top-left origin, y down).
enum Screens {
    static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// Converts between NSScreen (bottom-left origin) and AX (top-left origin). The transform is its own inverse.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func frame(_ s: NSScreen) -> CGRect { flip(s.frame) }

    /// The area windows should be placed in: visible frame (minus menu bar & Dock),
    /// minus the Stage Manager strip when Stage Manager is on.
    static func usable(_ s: NSScreen) -> CGRect {
        var r = flip(s.visibleFrame)
        let reserve = StageManager.reservedWidth
        if reserve > 0 {
            if StageManager.stripOnRight {
                r.size.width -= reserve
            } else {
                r.origin.x += reserve
                r.size.width -= reserve
            }
        }
        return r.integral
    }

    static func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { frame($0).contains(point) }
            ?? NSScreen.screens.min { distance(point, frame($0)) < distance(point, frame($1)) }
    }

    static func screen(for rect: CGRect) -> NSScreen? {
        var best: NSScreen?
        var bestArea: CGFloat = -1
        for s in NSScreen.screens {
            let i = frame(s).intersection(rect)
            let area = i.isNull ? 0 : i.width * i.height
            if area > bestArea { bestArea = area; best = s }
        }
        return best ?? NSScreen.main
    }

    /// Screens sorted left → right.
    static var ordered: [NSScreen] {
        NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func neighbor(of s: NSScreen, offset: Int) -> NSScreen? {
        let list = ordered
        guard list.count > 1, let i = list.firstIndex(of: s) else { return nil }
        return list[(i + offset + list.count) % list.count]
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return dx * dx + dy * dy
    }
}

/// Reads Stage Manager state from the WindowManager preferences.
enum StageManager {
    static var isEnabled: Bool {
        CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
        return (CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString) as? Bool) ?? false
    }

    /// When "Recent apps" is hidden, the strip is not shown.
    static var stripHidden: Bool {
        (CFPreferencesCopyAppValue("AutoHide" as CFString, "com.apple.WindowManager" as CFString) as? Bool) ?? false
    }

    /// The strip moves to the right when the Dock is on the left.
    static var stripOnRight: Bool {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String) == "left"
    }

    static var reservedWidth: CGFloat {
        guard Settings.shared.stageManagerReserve, isEnabled, !stripHidden else { return 0 }
        return CGFloat(Settings.shared.stageSize)
    }
}
