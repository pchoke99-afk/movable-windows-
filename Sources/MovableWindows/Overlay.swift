import AppKit

/// The translucent snap preview and the small "saved" toast.
final class Overlay {
    static let shared = Overlay()

    private lazy var preview: NSWindow = makeWindow(cornerRadius: 12, alpha: 1)
    private lazy var toastWindow: NSWindow = makeWindow(cornerRadius: 10, alpha: 1)
    private var toastLabel: NSTextField?
    private var toastWork: DispatchWorkItem?

    private func makeWindow(cornerRadius: CGFloat, alpha: CGFloat) -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        w.contentView = v
        w.alphaValue = alpha
        return w
    }

    /// Shows the preview for a target rect in AX space, or hides it when nil.
    func showPreview(_ axRect: CGRect?) {
        guard let r = axRect else {
            preview.orderOut(nil)
            return
        }
        preview.setFrame(Screens.flip(r).insetBy(dx: 4, dy: 4), display: true, animate: preview.isVisible)
        preview.orderFrontRegardless()
    }

    func toast(_ text: String, over axRect: CGRect) {
        if toastLabel == nil {
            let l = NSTextField(labelWithString: "")
            l.font = .systemFont(ofSize: 14, weight: .semibold)
            l.textColor = .labelColor
            l.alignment = .center
            toastWindow.contentView?.addSubview(l)
            toastLabel = l
        }
        guard let l = toastLabel else { return }
        l.stringValue = text
        l.sizeToFit()
        let size = CGSize(width: l.frame.width + 32, height: l.frame.height + 20)
        let center = Screens.flip(axRect)
        let frame = CGRect(x: center.midX - size.width / 2, y: center.midY - size.height / 2,
                           width: size.width, height: size.height)
        toastWindow.setFrame(frame, display: true)
        l.frame = CGRect(x: 16, y: 10, width: l.frame.width, height: l.frame.height)
        toastWindow.alphaValue = 1
        toastWindow.orderFrontRegardless()

        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                self?.toastWindow.animator().alphaValue = 0
            }, completionHandler: { self?.toastWindow.orderOut(nil) })
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}
