import AppKit
import Carbon.HIToolbox

/// Window actions. Raw values match Rectangle's so the snap-area config maps 1:1.
enum WindowAction: Int, CaseIterable {
    case leftHalf = 0, rightHalf = 1, maximize = 2, maximizeHeight = 3
    case previousDisplay = 4, nextDisplay = 5
    case larger = 8, smaller = 9
    case bottomHalf = 10, topHalf = 11, center = 12
    case bottomLeft = 13, bottomRight = 14, topLeft = 15, topRight = 16
    case restore = 19
    case firstThird = 20, firstTwoThirds = 21, centerThird = 22, lastTwoThirds = 23, lastThird = 24
    case topLeftEighth = 58, topCenterLeftEighth = 59, topCenterRightEighth = 60, topRightEighth = 61
    case bottomLeftEighth = 62, bottomCenterLeftEighth = 63, bottomCenterRightEighth = 64, bottomRightEighth = 65
    case centerTwoThirds = 84

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .firstThird: return "First Third"
        case .centerThird: return "Center Third"
        case .lastThird: return "Last Third"
        case .firstTwoThirds: return "First Two Thirds"
        case .centerTwoThirds: return "Center Two Thirds"
        case .lastTwoThirds: return "Last Two Thirds"
        case .maximize: return "Maximize"
        case .maximizeHeight: return "Maximize Height"
        case .larger: return "Make Larger"
        case .smaller: return "Make Smaller"
        case .center: return "Center"
        case .restore: return "Restore"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        case .topLeftEighth: return "Top Left Eighth"
        case .topCenterLeftEighth: return "Top Center Left Eighth"
        case .topCenterRightEighth: return "Top Center Right Eighth"
        case .topRightEighth: return "Top Right Eighth"
        case .bottomLeftEighth: return "Bottom Left Eighth"
        case .bottomCenterLeftEighth: return "Bottom Center Left Eighth"
        case .bottomCenterRightEighth: return "Bottom Center Right Eighth"
        case .bottomRightEighth: return "Bottom Right Eighth"
        }
    }

    /// Rectangle's "recommended" default shortcuts (the ones you were using).
    var defaultShortcut: Shortcut? {
        let ca = UInt32(controlKey | optionKey)
        let rightOpt = UInt32(optionKey)
        switch self {
        // Halves: RIGHT Option + arrow (left Option + arrow keeps moving by word in text).
        case .leftHalf: return Shortcut(kVK_LeftArrow, rightOpt, rightOptionOnly: true)
        case .rightHalf: return Shortcut(kVK_RightArrow, rightOpt, rightOptionOnly: true)
        case .bottomHalf: return Shortcut(kVK_DownArrow, rightOpt, rightOptionOnly: true)
        case .topHalf: return Shortcut(kVK_UpArrow, rightOpt, rightOptionOnly: true)
        case .bottomLeft: return Shortcut(kVK_ANSI_J, ca)
        case .bottomRight: return Shortcut(kVK_ANSI_K, ca)
        case .topLeft: return Shortcut(kVK_ANSI_U, ca)
        case .topRight: return Shortcut(kVK_ANSI_I, ca)
        case .maximize: return Shortcut(kVK_Return, ca)
        case .maximizeHeight: return Shortcut(kVK_UpArrow, ca | UInt32(shiftKey))
        case .previousDisplay: return Shortcut(kVK_LeftArrow, ca | UInt32(cmdKey))
        case .nextDisplay: return Shortcut(kVK_RightArrow, ca | UInt32(cmdKey))
        case .larger: return Shortcut(kVK_ANSI_Equal, ca)
        case .smaller: return Shortcut(kVK_ANSI_Minus, ca)
        case .center: return Shortcut(kVK_ANSI_C, ca)
        case .restore: return Shortcut(kVK_Delete, ca)
        case .firstThird: return Shortcut(kVK_ANSI_D, ca)
        case .firstTwoThirds: return Shortcut(kVK_ANSI_E, ca)
        case .centerThird: return Shortcut(kVK_ANSI_F, ca)
        case .lastTwoThirds: return Shortcut(kVK_ANSI_T, ca)
        case .lastThird: return Shortcut(kVK_ANSI_G, ca)
        case .centerTwoThirds: return Shortcut(kVK_ANSI_R, ca)
        default: return nil
        }
    }

    /// Actions that place a window in a fixed region — these can learn a custom size.
    var isPositional: Bool {
        switch self {
        case .maximizeHeight, .previousDisplay, .nextDisplay, .larger, .smaller, .center, .restore:
            return false
        default:
            return true
        }
    }

    /// Menu grouping.
    static let menuGroups: [[WindowAction]] = [
        [.leftHalf, .rightHalf, .topHalf, .bottomHalf],
        [.topLeft, .topRight, .bottomLeft, .bottomRight],
        [.firstThird, .centerThird, .lastThird, .firstTwoThirds, .centerTwoThirds, .lastTwoThirds],
        [.maximize, .maximizeHeight, .larger, .smaller, .center, .restore],
        [.nextDisplay, .previousDisplay],
    ]

    /// Default fractional rect (x, y, w, h) within the usable screen area, y measured from the top.
    var defaultFraction: CGRect? {
        let t: CGFloat = 1.0 / 3.0
        switch self {
        case .leftHalf: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .firstThird: return CGRect(x: 0, y: 0, width: t, height: 1)
        case .centerThird: return CGRect(x: t, y: 0, width: t, height: 1)
        case .lastThird: return CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .firstTwoThirds: return CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .centerTwoThirds: return CGRect(x: t / 2, y: 0, width: 2 * t, height: 1)
        case .lastTwoThirds: return CGRect(x: t, y: 0, width: 2 * t, height: 1)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .topLeftEighth: return CGRect(x: 0, y: 0, width: 0.25, height: 0.5)
        case .topCenterLeftEighth: return CGRect(x: 0.25, y: 0, width: 0.25, height: 0.5)
        case .topCenterRightEighth: return CGRect(x: 0.5, y: 0, width: 0.25, height: 0.5)
        case .topRightEighth: return CGRect(x: 0.75, y: 0, width: 0.25, height: 0.5)
        case .bottomLeftEighth: return CGRect(x: 0, y: 0.5, width: 0.25, height: 0.5)
        case .bottomCenterLeftEighth: return CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.5)
        case .bottomCenterRightEighth: return CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.5)
        case .bottomRightEighth: return CGRect(x: 0.75, y: 0.5, width: 0.25, height: 0.5)
        default: return nil
        }
    }
}

struct Shortcut {
    let keyCode: UInt32
    let modifiers: UInt32  // Carbon modifier mask
    /// Handled by RightOptionKeys (Carbon hotkeys can't tell left and right Option apart).
    let rightOptionOnly: Bool

    init(_ keyCode: Int, _ modifiers: UInt32, rightOptionOnly: Bool = false) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = modifiers
        self.rightOptionOnly = rightOptionOnly
    }

    /// For displaying in the menu.
    var keyEquivalent: String {
        switch Int(keyCode) {
        case kVK_LeftArrow: return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case kVK_RightArrow: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case kVK_UpArrow: return String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case kVK_DownArrow: return String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case kVK_Return: return "\r"
        case kVK_Delete: return "\u{8}"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_D: return "d"
        case kVK_ANSI_E: return "e"
        case kVK_ANSI_F: return "f"
        case kVK_ANSI_G: return "g"
        case kVK_ANSI_I: return "i"
        case kVK_ANSI_J: return "j"
        case kVK_ANSI_K: return "k"
        case kVK_ANSI_R: return "r"
        case kVK_ANSI_T: return "t"
        case kVK_ANSI_U: return "u"
        default: return ""
        }
    }

    var modifierMask: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { m.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { m.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }
}
