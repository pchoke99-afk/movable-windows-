import AppKit
import ApplicationServices

/// Thin helpers around the Accessibility API. All rects are in "AX space":
/// global coordinates with the origin at the top-left of the primary display, y pointing down.
enum AX {
    static let systemWide = AXUIElementCreateSystemWide()

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func promptForTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func role(_ el: AXUIElement) -> String? {
        attribute(el, kAXRoleAttribute) as? String
    }

    static func pid(_ el: AXUIElement) -> pid_t? {
        var p: pid_t = 0
        return AXUIElementGetPid(el, &p) == .success ? p : nil
    }

    /// The focused window of the frontmost app.
    static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        if let w = attribute(appEl, kAXFocusedWindowAttribute) {
            return (w as! AXUIElement)
        }
        if let w = attribute(appEl, kAXMainWindowAttribute) {
            return (w as! AXUIElement)
        }
        return nil
    }

    /// The window under a point (AX space).
    static func window(at point: CGPoint) -> AXUIElement? {
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &el) == .success,
              var current = el else { return nil }
        if let p = pid(current), p == getpid() { return nil }
        for _ in 0..<20 {
            if role(current) == (kAXWindowRole as String) { return current }
            if let w = attribute(current, kAXWindowAttribute) {
                return (w as! AXUIElement)
            }
            guard let parent = attribute(current, kAXParentAttribute) else { return nil }
            current = parent as! AXUIElement
        }
        return nil
    }

    static func isStandardWindow(_ el: AXUIElement) -> Bool {
        guard role(el) == (kAXWindowRole as String) else { return false }
        let sub = attribute(el, kAXSubroleAttribute) as? String
        return sub == nil || sub == (kAXStandardWindowSubrole as String) || sub == (kAXDialogSubrole as String)
    }

    static func frame(_ el: AXUIElement) -> CGRect? {
        guard let posRef = attribute(el, kAXPositionAttribute),
              let sizeRef = attribute(el, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &p)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    static func setPosition(_ el: AXUIElement, _ point: CGPoint) {
        var p = point
        if let v = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, v)
        }
    }

    static func setSize(_ el: AXUIElement, _ size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, v)
        }
    }

    /// Sets a window frame the robust way (size → position → size), with
    /// AXEnhancedUserInterface temporarily disabled (it breaks/animates resizes in some apps).
    static func setFrame(_ el: AXUIElement, _ rect: CGRect) {
        var appEl: AXUIElement?
        var hadEnhanced = false
        if let p = pid(el) {
            let a = AXUIElementCreateApplication(p)
            appEl = a
            if let v = attribute(a, "AXEnhancedUserInterface") as? Bool, v {
                hadEnhanced = true
                AXUIElementSetAttributeValue(a, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
            }
        }
        setSize(el, rect.size)
        setPosition(el, rect.origin)
        setSize(el, rect.size)
        if hadEnhanced, let a = appEl {
            AXUIElementSetAttributeValue(a, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    static func raise(_ el: AXUIElement) {
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    /// Current cursor location in AX space.
    static var cursor: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }
}
