import AppKit
import SwiftUI

final class FloatingLauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let shared = PanelController()

    private var panel: FloatingLauncherPanel?
    let launcherState = LauncherViewModel()

    private override init() {
        super.init()
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        launcherState.resetOnShow()
        AppStore.shared.refreshApps()

        let panel = ensurePanel()
        positionOnActiveScreen(panel)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        launcherState.focusSearchField()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> FloatingLauncherPanel {
        if let panel { return panel }

        let size = NSSize(width: 760, height: 470)
        let newPanel = FloatingLauncherPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.level = .floating
        newPanel.isMovableByWindowBackground = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.delegate = self

        let rootView = LauncherRootView(viewModel: launcherState, store: AppStore.shared)
        let hosting = NSHostingController(rootView: rootView)
        hosting.view.wantsLayer = true
        hosting.view.layer?.cornerRadius = 16
        hosting.view.layer?.masksToBounds = true
        newPanel.contentViewController = hosting

        self.panel = newPanel
        return newPanel
    }

    private func positionOnActiveScreen(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let frame = screen.visibleFrame
        let x = frame.midX - panel.frame.width / 2
        let y = frame.midY - panel.frame.height / 2 + 60
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func windowDidResignKey(_ notification: Notification) {
        // Keep open if an alert sheet/modal is active; otherwise auto-hide like Raycast/Spotlight.
        if NSApp.modalWindow == nil {
            hide()
        }
    }
}
