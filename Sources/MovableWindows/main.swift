import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var trustTimer: Timer?
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Movable Windows")
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.isVisible = !Settings.shared.hideIcon

        // Turn on launch at login the first time the app runs (can be switched off in the menu).
        if !UserDefaults.standard.bool(forKey: "didSetUpLoginItem") {
            UserDefaults.standard.set(true, forKey: "didSetUpLoginItem")
            try? SMAppService.mainApp.register()
        }

        // Shortcuts work without Accessibility, but moving windows doesn't — ask for it.
        HotKeys.shared.registerDefaults()
        if AX.isTrusted {
            startWindowFeatures()
        } else {
            AX.promptForTrust()
            trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
                if AX.isTrusted {
                    t.invalidate()
                    self?.startWindowFeatures()
                }
            }
        }
    }

    /// Opening the app again (Spotlight, Finder, Launchpad) brings a hidden icon back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Settings.shared.hideIcon = false
        statusItem.isVisible = true
        return false
    }

    private func startWindowFeatures() {
        guard !started else { return }
        started = true
        DragSnapper.shared.start()
        ModifierDrag.shared.start()
        RightOptionKeys.shared.start()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !AX.isTrusted {
            let warn = NSMenuItem(title: "⚠️ Grant Accessibility Access…", action: #selector(openAccessibility), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        let learned = Settings.shared.learnedActions
        let forget = NSMenuItem(title: "Forget Remembered Sizes", action: nil, keyEquivalent: "")
        if learned.isEmpty {
            forget.isEnabled = false
        } else {
            let sub = NSMenu()
            for a in learned {
                let i = NSMenuItem(title: a.title, action: #selector(forgetOne(_:)), keyEquivalent: "")
                i.target = self
                i.tag = a.rawValue
                sub.addItem(i)
            }
            sub.addItem(.separator())
            let all = NSMenuItem(title: "Forget All", action: #selector(forgetAll), keyEquivalent: "")
            all.target = self
            sub.addItem(all)
            forget.submenu = sub
        }
        menu.addItem(forget)
        menu.addItem(.separator())

        for group in WindowAction.menuGroups {
            for action in group {
                let item = NSMenuItem(title: action.title, action: #selector(runAction(_:)), keyEquivalent: "")
                item.target = self
                item.tag = action.rawValue
                if let s = action.defaultShortcut {
                    item.keyEquivalent = s.keyEquivalent
                    item.keyEquivalentModifierMask = s.modifierMask
                    if s.rightHand { item.toolTip = "Use RIGHT Command + RIGHT Option" }
                }
                if Settings.shared.learned(action) != nil {
                    item.title += "  (custom size)"
                }
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let s = Settings.shared
        menu.addItem(toggle("Snap When Dragging to Screen Edges", s.snapOnDrag, #selector(toggleSnap)))
        menu.addItem(toggle("Remember Sizes I Resize With the Mouse", s.learnSizes, #selector(toggleLearn)))
        menu.addItem(toggle("Restore Size When Dragging Out of a Snap", s.unsnapRestore, #selector(toggleUnsnap)))
        menu.addItem(toggle("⌃⌘-Drag to Move, ⌃⌥⌘-Drag to Resize", s.modifierDrag, #selector(toggleModifier)))
        let smTitle = "Leave Room for Stage Manager" + (StageManager.isEnabled ? "" : " (Stage Manager is off)")
        menu.addItem(toggle(smTitle, s.stageManagerReserve, #selector(toggleStage)))
        menu.addItem(toggle("Repeat Left/Right Half Moves to Next Display", s.moveAcrossDisplays, #selector(toggleAcross)))
        menu.addItem(toggle("Haptic Feedback", s.haptics, #selector(toggleHaptics)))
        menu.addItem(toggle("Launch at Login", SMAppService.mainApp.status == .enabled, #selector(toggleLogin)))


        if !HotKeys.shared.failed.isEmpty {
            let i = NSMenuItem(title: "Some shortcuts are taken by another app", action: nil, keyEquivalent: "")
            i.toolTip = HotKeys.shared.failed.joined(separator: ", ")
            i.isEnabled = false
            menu.addItem(i)
        }

        menu.addItem(.separator())
        let hide = NSMenuItem(title: "Hide Menu Bar Icon", action: #selector(hideIcon), keyEquivalent: "")
        hide.target = self
        hide.toolTip = "Open Movable Windows again from Spotlight or Applications to bring the icon back."
        menu.addItem(hide)
        menu.addItem(NSMenuItem(title: "Quit Movable Windows", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func toggle(_ title: String, _ on: Bool, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let a = WindowAction(rawValue: sender.tag) else { return }
        WindowManager.shared.execute(a)
    }

    @objc private func toggleSnap() { Settings.shared.snapOnDrag.toggle() }
    @objc private func toggleLearn() { Settings.shared.learnSizes.toggle() }
    @objc private func toggleUnsnap() { Settings.shared.unsnapRestore.toggle() }
    @objc private func toggleModifier() { Settings.shared.modifierDrag.toggle() }
    @objc private func toggleStage() { Settings.shared.stageManagerReserve.toggle() }
    @objc private func toggleAcross() { Settings.shared.moveAcrossDisplays.toggle() }
    @objc private func toggleHaptics() { Settings.shared.haptics.toggle() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("MovableWindows: launch at login failed: \(error)")
        }
    }

    @objc private func forgetOne(_ sender: NSMenuItem) {
        if let a = WindowAction(rawValue: sender.tag) { Settings.shared.setLearned(a, nil) }
    }

    @objc private func hideIcon() {
        let alert = NSAlert()
        alert.messageText = "Hide the menu bar icon?"
        alert.informativeText = "Movable Windows keeps running. To bring the icon back, open Movable Windows again from Spotlight or the Applications folder."
        alert.addButton(withTitle: "Hide Icon")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Settings.shared.hideIcon = true
        statusItem.isVisible = false
    }

    @objc private func forgetAll() { WindowManager.shared.forgetAllLearned() }

    @objc private func openAccessibility() {
        AX.promptForTrust()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
