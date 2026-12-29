import SwiftUI
import AppKit

final class DesktopPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = Mixer()
    private var panel: DesktopPanel?
    private var item: NSStatusItem!
    private weak var watchedWindow: NSWindow?
    private var outsideClick: Any?
    private var detached = false
    private var pendingHide: DispatchWorkItem?
    private var hiding: Bool { pendingHide != nil }
    private static var strongDelegate: Application?

    static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        strongDelegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where:{$0.processIdentifier != getpid()}) {
            other.activate(options:[])
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName:"slider.horizontal.3",accessibilityDescription:"Sekme sesleri")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Uygulama ve sekme seslerini göster veya gizle"
            button.sendAction(on: .leftMouseDown)
            button.action = #selector(toggle)
            button.target = self
        }
        state.onHide = { [weak self] in self?.hide() }
        state.onShow = { [weak self] in self?.show() }
        state.onAttach = { [weak self] in
            self?.detached = false
            self?.place()
        }
        state.onPin = { [weak self] enabled in self?.panel?.level = enabled ? .floating : .normal }
        state.setup()
    }

    // Login creates only the status item. The panel and its SwiftUI hierarchy
    // are created on demand by the menu button or an explicit Chrome request.
    private func ensurePanel() -> DesktopPanel {
        if let panel { return panel }
        let panel = DesktopPanel(contentRect:NSRect(x:0,y:0,width:PanelGeometry.width,height:state.height),
            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.animationBehavior = .none
        panel.title = "Sekme sesleri"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.level = state.pinned ? .floating : .normal
        panel.delegate = self

        let view = NSHostingView(rootView:Widget(state:state, dragging:{ [weak self] in
            self?.detached = true
            self?.state.aligned = false
        },
        resized:{ [weak self] in
            DispatchQueue.main.async { self?.place(animated: true) }
        }))
        view.sizingOptions = []
        view.autoresizingMask = [.width,.height]
        view.frame = panel.contentView!.bounds
        panel.contentView = view
        self.panel = panel
        return panel
    }

    private var statusButtonFrame: NSRect? {
        guard let button = item?.button, let window = button.window else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to:nil))
        return rect.isEmpty ? nil : rect
    }

    private func follow(_ window: NSWindow) {
        guard watchedWindow !== window else { return }
        let center = NotificationCenter.default
        if let old = watchedWindow { center.removeObserver(self, name:NSWindow.didMoveNotification, object:old) }
        watchedWindow = window
        center.addObserver(self,selector:#selector(iconMoved),name:NSWindow.didMoveNotification,object:window)
    }

    @objc private func iconMoved(_ note: Notification) {
        guard panel?.isVisible == true, !detached else { return }
        place()
    }

    // The button is in a private menu bar window, not in the panel's coordinate space.
    private func place(animated: Bool = false) {
        guard let panel, let main = NSScreen.main ?? NSScreen.screens.first else { return }
        var display = main
        var anchor: NSRect?
        if detached {
            display = panel.screen ?? main
        } else if let window = item.button?.window, let rect = statusButtonFrame {
            follow(window)
            if let screen = NSScreen.screens.first(where: {
                $0.frame.contains(NSPoint(x:rect.midX,y:rect.midY)) && rect.minY > $0.frame.midY
            }) {
                display = screen
                anchor = rect
            }
        }
        let target = PanelGeometry.frame(in:display.visibleFrame,button:anchor,
                                         detached:detached ? panel.frame : nil,height:state.height)
        if panel.frame != target {
            let changesHeight = abs(target.height-panel.frame.height) > 1
            let motion = animated && panel.isVisible && changesHeight &&
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if motion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = target.height > panel.frame.height ? 0.30 : 0.20
                    context.timingFunction = CAMediaTimingFunction(controlPoints:0.22,0.78,0.25,1.0)
                    panel.animator().setFrame(target,display:true)
                }
            } else {
                panel.setFrame(target,display:true)
            }
            panel.invalidateShadow()
        }
        let aligned = anchor.map { icon in
            let actual = panel.frame
            return abs(icon.midX - actual.midX) <= 1 &&
                abs(actual.maxY - (min(icon.minY,display.visibleFrame.maxY) - 5)) <= 1
        } ?? false
        if state.aligned != aligned { state.aligned = aligned }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard panel?.isVisible == true else { return }
        place()
    }

    private func show() {
        detached = false
        state.reopen()
        let panel = ensurePanel()
        place()
        let entering = !panel.isVisible || hiding
        pendingHide?.cancel()
        pendingHide = nil
        let animate = entering && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {panel.alphaValue = 0}
        panel.orderFrontRegardless()
        if outsideClick == nil {
            // The system can report a status-item press as a global click too.
            // Let the button own that press, even when the panel was dragged.
            outsideClick = NSEvent.addGlobalMonitorForEvents(
                matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]
            ) { [weak self] event in
                guard let self else { return }
                self.handleOutsidePress(at:NSEvent.mouseLocation, primary:event.type == .leftMouseDown)
            }
        }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                panel.animator().alphaValue = 1
            }
        } else { panel.alphaValue = 1 }
        // AppKit may finish laying out the status item after the first app frame.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible, !self.hiding else { return }
            if panel.alphaValue < 1 { panel.alphaValue = 1 }
            if !self.detached { self.place() }
        }
        state.setPanelVisible(true)
        state.send("list")
    }

    private func handleOutsidePress(at point:NSPoint, primary:Bool) {
        guard PanelGeometry.shouldDismiss(at:point, primary:primary, button:statusButtonFrame) else { return }
        dismissImmediately()
    }

    private func stopWatchingClicks() {
        if let monitor = outsideClick { NSEvent.removeMonitor(monitor) }
        outsideClick = nil
    }

    private func dismissImmediately() {
        stopWatchingClicks()
        state.setPanelVisible(false)
        pendingHide?.cancel()
        pendingHide = nil
        panel?.orderOut(nil)
    }

    private func hide() {
        guard let panel, panel.isVisible, !hiding else {return}
        state.setPanelVisible(false)
        stopWatchingClicks()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            return
        }
        // A transparent offscreen panel can stop receiving animation callbacks.
        // Order it out on a deadline and cancel that action if reopened mid-fade.
        let duration = 0.10
        let close = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
            self?.pendingHide = nil
        }
        pendingHide = close
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = 0
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+duration,execute:close)
    }

    @objc func toggle() {
        if !hiding && panel?.isVisible == true { hide() }
        else { show() }
    }
    func applicationShouldOpenUntitledFile(_ sender:NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool { false }
    func applicationWillTerminate(_ notification:Notification){ stopWatchingClicks(); state.shutdown() }
}
