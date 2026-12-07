import AppKit
import Combine
import SwiftUI

@main
struct ZonePilotEntry {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.contains(LoginService.launchArgument) {
            Task {
                await LoginService.run()
                exit(EXIT_SUCCESS)
            }
            dispatchMain()
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = MenuBarController(showOnLaunch: !arguments.contains(LoginService.menuBarOnlyArgument))
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = ZonePilotModel()
    private let updater = AppUpdater()
    private let quickPopover = NSPopover()
    private let showOnLaunch: Bool
    private var item: NSStatusItem?
    private var dashboardWindow: NSWindow?
    private var statusTimeZone = TimeZone.current
    private var settingsObservation: AnyCancellable?
    private var minuteTimer: Timer?

    init(showOnLaunch: Bool) {
        self.showOnLaunch = showOnLaunch
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ClockMaster"
        if let button = item.button {
            button.image = menuBarHourglass()
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
        }
        self.item = item
        observeStatusClock()
        model.startMonitoringLaunches()
        updater.setAutoCheckEnabled(model.settings.autoCheckUpdates)

        quickPopover.behavior = .transient

        if showOnLaunch {
            DispatchQueue.main.async { [weak self] in self?.showDashboard() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showDashboard()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if dashboardWindow?.isVisible == true { model.refreshLoginStatus() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        minuteTimer?.invalidate()
        model.stopMonitoringLaunches()
        updater.stopAutomaticChecks()
    }

    private func menuBarHourglass() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return nil
        }

        let size = NSSize(width: symbol.size.width, height: symbol.size.height + 2)
        let image = NSImage(size: size, flipped: false) { bounds in
            // Leave a little extra space below the hourglass to align it with the digits.
            let symbolBounds = NSRect(x: bounds.minX, y: bounds.minY + 2,
                                      width: symbol.size.width, height: symbol.size.height)
            symbol.draw(in: symbolBounds)
            return true
        }
        image.isTemplate = true
        return image
    }

    private func observeStatusClock() {
        settingsObservation = model.$settings.sink { [weak self] settings in
            self?.statusTimeZone = settings.timeZone
            self?.updateStatusClock()
            self?.updater.setAutoCheckEnabled(settings.autoCheckUpdates)
        }

        let minute = floor(Date().timeIntervalSince1970 / 60)
        let nextMinute = Date(timeIntervalSince1970: (minute + 1) * 60)
        let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateStatusClock() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func updateStatusClock() {
        guard let button = item?.button else { return }
        let time = TimeZoneClock.timeString(.now, in: statusTimeZone)
        let description = "ZonePilot · \(ZoneChoice(statusTimeZone).title)"
        button.title = time
        button.toolTip = description
        button.setAccessibilityLabel(description)
        button.setAccessibilityValue(time)
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp || (event?.modifierFlags.contains(.control) == true)
        if isRightClick {
            showStatusContextMenu()
        } else {
            toggleQuickMenu()
        }
    }

    private func showStatusContextMenu() {
        guard let item, let button = item.button else { return }
        if quickPopover.isShown { quickPopover.close() }

        let menu = NSMenu()
        menu.delegate = self

        let dashboardItem = NSMenuItem(title: "打开管理面板…", action: #selector(openDashboardFromMenu), keyEquivalent: ",")
        dashboardItem.target = self
        menu.addItem(dashboardItem)

        let refreshItem = NSMenuItem(title: "刷新", action: #selector(refreshFromMenu), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ZonePilot", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    func menuDidClose(_ menu: NSMenu) {
        item?.menu = nil
    }

    @objc private func openDashboardFromMenu() {
        showDashboard()
    }

    @objc private func refreshFromMenu() {
        model.reload()
        updateStatusClock()
    }

    @objc private func checkForUpdatesFromMenu() {
        Task { @MainActor [weak self] in
            await self?.updater.checkForUpdates(userInitiated: true)
        }
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    private func toggleQuickMenu() {
        if quickPopover.isShown {
            quickPopover.close()
        } else {
            showQuickMenu()
        }
    }

    private func showQuickMenu() {
        guard let button = item?.button else { return }
        let view = QuickMenuView(
            model: model,
            updater: updater,
            refresh: { [weak self] in
                self?.model.reload()
                self?.updateStatusClock()
                Task { @MainActor [weak self] in
                    await self?.updater.checkForUpdates(userInitiated: false)
                }
            },
            openDashboard: { [weak self] in self?.showDashboard() },
            quit: { NSApp.terminate(nil) },
            closeMenu: { [weak self] in self?.quickPopover.close() },
            onHeightChange: { [weak self] newHeight in
                self?.quickPopover.contentSize = NSSize(width: QuickMenuView.width, height: newHeight)
            }
        )
        quickPopover.contentViewController = NSHostingController(rootView: view)
        quickPopover.contentSize = NSSize(width: QuickMenuView.width, height: view.height)
        activate()
        quickPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        quickPopover.contentViewController?.view.window?.makeKey()
    }

    private func showDashboard() {
        if quickPopover.isShown { quickPopover.close() }
        activate()
        model.refreshLoginStatus()
        if let dashboardWindow {
            dashboardWindow.makeKeyAndOrderFront(nil)
            return
        }

        let size = NSSize(width: DashboardView.width, height: DashboardView.height)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "ZonePilot"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentMinSize = NSSize(width: DashboardView.minimumWidth, height: DashboardView.minimumHeight)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: DashboardView(
            model: model,
            updater: updater,
            quit: { NSApp.terminate(nil) }
        ))
        window.setContentSize(size)
        window.center()
        dashboardWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    private func activate() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
