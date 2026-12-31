import AppKit
import SwiftUI

@MainActor
final class HUDController {
    static let shared = HUDController()

    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    private init() {}

    func show(_ message: String, isError: Bool = false) {
        hideWorkItem?.cancel()

        let hudView = HStack(spacing: 8) {
            LucideIcon(name: isError ? .alertTriangle : .globe, size: 15, lineWidth: 2)
                .foregroundStyle(isError ? Color.red : Color.accentColor)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 4)
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 32)

        let hosting = NSHostingController(rootView: hudView)
        let fittingSize = hosting.view.fittingSize

        let hudPanel: NSPanel
        if let existing = panel {
            hudPanel = existing
            hudPanel.contentViewController = hosting
        } else {
            hudPanel = NSPanel(
                contentRect: NSRect(origin: .zero, size: fittingSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            hudPanel.isOpaque = false
            hudPanel.backgroundColor = .clear
            hudPanel.level = .statusBar
            hudPanel.hasShadow = false
            hudPanel.ignoresMouseEvents = true
            hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            hudPanel.contentViewController = hosting
            self.panel = hudPanel
        }

        hudPanel.setContentSize(fittingSize)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let x = visible.midX - fittingSize.width / 2
            let y = visible.minY + 72
            hudPanel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        hudPanel.alphaValue = 0
        hudPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            hudPanel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self] in
            guard let panel = self?.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isError ? 3.5 : 2.6), execute: work)
    }
}
