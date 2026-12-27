import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run as a pure menu bar + floating panel utility (no Dock icon clutter).
        NSApp.setActivationPolicy(.accessory)

        // Register global ⌥Space hotkey to summon/hide the floating panel anywhere.
        HotKeyManager.shared.registerOptionSpace {
            Task { @MainActor in
                PanelController.shared.toggle()
            }
        }

        // Show the floating panel on manual launch; stay silently in menu bar when launched at login.
        if !CommandLine.arguments.contains("--background") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                PanelController.shared.show()
            }
        }

        // Daily first-open update check (on launch and when Mac wakes on a new day).
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            Task { @MainActor in
                AppStore.shared.checkDailyUpdateIfNeeded()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                AppStore.shared.checkDailyUpdateIfNeeded()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyManager.shared.unregister()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }
}

@main
struct ZonePilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = AppStore.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            let displayTz = store.effectiveDefaultTimeZone()
            (
                Text(TimeZoneHelper.flag(for: displayTz))
                    .font(.system(size: 12.5))
                + Text(" \(TimeZoneHelper.localTime(displayTz, at: store.now))")
                    .font(.system(size: 13, weight: .medium))
            )
            .monospacedDigit()
            .accessibilityLabel("ZonePilot \(displayTz)")
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var store: AppStore
    @State private var hoveredId: String? = nil
    @Namespace private var hoverNamespace

    private func closeMenuBarWindow() {
        hoveredId = nil
        SubmenuPanelController.shared.hide()
        NSApp.keyWindow?.close()
    }

    var body: some View {
        let items = store.menuBarApps()
        let sysTz = TimeZoneHelper.systemTimeZone()
        let displayTz = store.effectiveDefaultTimeZone()

        VStack(alignment: .leading, spacing: 2) {
            // Header: current menu bar timezone + live clock
            HStack(spacing: 12) {
                Text(TimeZoneHelper.flag(for: displayTz))
                    .font(.system(size: 28))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(TimeZoneHelper.cityName(displayTz)) · \(TimeZoneHelper.utcOffset(displayTz))")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("系统时区：\(TimeZoneHelper.flag(for: sysTz)) \(TimeZoneHelper.cityName(sysTz)) · \(TimeZoneHelper.utcOffset(sysTz))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(TimeZoneHelper.localTime(displayTz, at: store.now))
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.bottom, 4)

            if !items.pinned.isEmpty {
                menuSectionTitle("已置顶")
                ForEach(items.pinned) { app in
                    appMenuRow(app)
                }
            }

            if !items.configured.isEmpty {
                menuSectionTitle("常用 / 已配置时区")
                ForEach(items.configured.prefix(6)) { app in
                    appMenuRow(app)
                }
            }

            if items.pinned.isEmpty && items.configured.isEmpty {
                HStack(spacing: 8) {
                    LucideIcon(name: .sparkles, size: 14)
                        .foregroundStyle(.secondary)
                    Text("暂无已配置应用，点下方打开面板选择")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }

            Divider().padding(.vertical, 2)

            // Primary actions with Lucide icons & sliding capsule hover
            MenuActionRow(
                id: "open-panel",
                hoveredId: $hoveredId,
                namespace: hoverNamespace,
                icon: .appWindow,
                iconColor: .primary,
                title: "打开 ZonePilot 面板…",
                trailingText: "⌥Space"
            ) {
                closeMenuBarWindow()
                PanelController.shared.show()
            }

            MenuActionRow(
                id: "default-tz",
                hoveredId: $hoveredId,
                namespace: hoverNamespace,
                icon: .globe,
                iconColor: .primary,
                title: "全局默认时区",
                trailingText: store.defaultTimeZone.map { "\(TimeZoneHelper.flag(for: $0)) \(TimeZoneHelper.cityName($0))" } ?? "跟随系统",
                chevronRotated: false
            ) {
                SubmenuPanelController.shared.toggle(anchorWindow: NSApp.keyWindow, store: store)
            }

            MenuActionRow(
                id: "refresh-apps",
                hoveredId: $hoveredId,
                namespace: hoverNamespace,
                icon: .refreshCw,
                iconColor: .primary,
                title: "刷新应用列表"
            ) {
                store.refreshApps()
                HUDController.shared.show("已刷新应用列表")
            }

            MenuActionRow(
                id: "launch-at-login",
                hoveredId: $hoveredId,
                namespace: hoverNamespace,
                icon: .zap,
                iconColor: .primary,
                title: "开机自启动",
                badgeText: store.launchAtLogin ? "已开启" : "已关闭",
                badgeColor: store.launchAtLogin ? .green : .secondary
            ) {
                store.toggleLaunchAtLogin()
            }

            if let update = store.availableUpdate {
                MenuActionRow(
                    id: "update-available",
                    hoveredId: $hoveredId,
                    namespace: hoverNamespace,
                    icon: .arrowDownCircle,
                    iconColor: .primary,
                    title: "发现新版本 v\(update.version)",
                    badgeText: "立即更新",
                    badgeColor: .blue
                ) {
                    closeMenuBarWindow()
                    store.presentUpdateAlert(current: UpdateService.currentVersion, release: update)
                }
            } else {
                MenuActionRow(
                    id: "check-update",
                    hoveredId: $hoveredId,
                    namespace: hoverNamespace,
                    icon: .arrowDownCircle,
                    iconColor: .primary,
                    title: store.isCheckingUpdate ? "正在检查更新…" : "检查更新…",
                    trailingText: "v\(UpdateService.currentVersion)"
                ) {
                    guard !store.isCheckingUpdate else { return }
                    closeMenuBarWindow()
                    store.checkForUpdates(manual: true)
                }
            }

            Divider().padding(.vertical, 2)

            MenuActionRow(
                id: "quit",
                hoveredId: $hoveredId,
                namespace: hoverNamespace,
                icon: .power,
                iconColor: .red.opacity(0.85),
                title: "退出 ZonePilot",
                isDestructive: true
            ) {
                NSApp.terminate(nil)
            }
        }
        .padding(6)
        .frame(width: 368)
        .onDisappear {
            hoveredId = nil
            SubmenuPanelController.shared.hide()
        }
    }

    private func menuSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 1)
    }

    private func appMenuRow(_ app: AppItem) -> some View {
        let tz = store.timeZoneOf(app)
        return HoverRowButton(
            id: "app:\(app.path)",
            hoveredId: $hoveredId,
            namespace: hoverNamespace
        ) {
            closeMenuBarWindow()
            store.openApp(app, timeZone: tz)
        } content: {
            HStack(spacing: 9) {
                Image(nsImage: store.icon(for: app.path))
                    .resizable()
                    .frame(width: 18, height: 18)
                Text(app.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("\(TimeZoneHelper.flag(for: tz)) \(TimeZoneHelper.cityName(tz)) · \(TimeZoneHelper.utcOffset(tz))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
    }
}

@MainActor
final class SubmenuPanelController: NSObject, NSWindowDelegate {
    static let shared = SubmenuPanelController()

    private var panel: FloatingLauncherPanel?

    private override init() {
        super.init()
    }

    func toggle(anchorWindow: NSWindow?, store: AppStore) {
        if let panel, panel.isVisible {
            hide()
            return
        }
        show(anchorWindow: anchorWindow, store: store)
    }

    func show(anchorWindow: NSWindow?, store: AppStore) {
        let sysTz = TimeZoneHelper.systemTimeZone()
        let contentView = ZStack {
            VisualEffectBackground(material: .popover, blendingMode: .behindWindow)
            DefaultTimeZoneSubmenuView(
                store: store,
                sysTz: sysTz,
                onSelect: { [weak self] tz in
                    store.setDefaultTimeZone(tz)
                    self?.hide()
                }
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )

        let hosting = NSHostingController(rootView: contentView)
        let fittingSize = hosting.view.fittingSize

        let targetPanel: FloatingLauncherPanel
        if let existing = panel {
            targetPanel = existing
            targetPanel.contentViewController = hosting
        } else {
            targetPanel = FloatingLauncherPanel(
                contentRect: NSRect(origin: .zero, size: fittingSize),
                styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            targetPanel.isOpaque = false
            targetPanel.backgroundColor = .clear
            targetPanel.hasShadow = true
            targetPanel.level = .popUpMenu
            targetPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            targetPanel.delegate = self
            targetPanel.contentViewController = hosting
            self.panel = targetPanel
        }

        targetPanel.setContentSize(fittingSize)

        if let anchor = anchorWindow {
            let anchorFrame = anchor.frame
            let x = anchorFrame.minX - fittingSize.width - 8
            let y = anchorFrame.midY - fittingSize.height / 2
            targetPanel.setFrameOrigin(NSPoint(x: max(12, x), y: max(20, y)))
        } else if let screen = NSScreen.main ?? NSScreen.screens.first {
            let f = screen.visibleFrame
            targetPanel.setFrameOrigin(NSPoint(x: f.maxX - fittingSize.width - 390, y: f.maxY - fittingSize.height - 80))
        }

        targetPanel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}

struct DefaultTimeZoneSubmenuView: View {
    @ObservedObject var store: AppStore
    let sysTz: String
    let onSelect: (String?) -> Void
    @State private var hoveredId: String? = nil
    @Namespace private var submenuNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            optionRow(
                id: "tz:system",
                label: "\(TimeZoneHelper.flag(for: sysTz)) 跟随系统（\(TimeZoneHelper.cityName(sysTz)) · \(TimeZoneHelper.utcOffset(sysTz))）",
                isSelected: store.defaultTimeZone == nil
            ) {
                onSelect(nil)
            }

            Divider().padding(.vertical, 2)

            ForEach(TimeZoneHelper.quickDefaultPresets, id: \.id) { preset in
                optionRow(
                    id: "tz:\(preset.id)",
                    label: "\(TimeZoneHelper.flag(for: preset.id)) \(preset.label)",
                    isSelected: store.defaultTimeZone == preset.id
                ) {
                    onSelect(preset.id)
                }
            }
        }
        .padding(6)
        .frame(width: 280)
        .onDisappear {
            hoveredId = nil
        }
    }

    private func optionRow(id: String, label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        HoverRowButton(
            id: id,
            hoveredId: $hoveredId,
            namespace: submenuNamespace,
            action: action
        ) {
            HStack(spacing: 8) {
                LucideIcon(name: isSelected ? .checkCircle : .circle, size: 13.5)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.45))
                Text(label)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
        }
    }
}

struct MenuActionRow: View {
    let id: String
    @Binding var hoveredId: String?
    let namespace: Namespace.ID
    let icon: LucideIconName
    var iconColor: Color = .secondary
    let title: String
    var trailingText: String? = nil
    var badgeText: String? = nil
    var badgeColor: Color = .secondary
    var chevronRotated: Bool? = nil
    var isDestructive: Bool = false
    let action: () -> Void

    var body: some View {
        HoverRowButton(
            id: id,
            hoveredId: $hoveredId,
            namespace: namespace,
            isDestructive: isDestructive,
            action: action
        ) {
            HStack(spacing: 9) {
                LucideIcon(name: icon, size: 15, lineWidth: 1.85)
                    .foregroundStyle(iconColor)
                    .frame(width: 18, alignment: .center)

                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isDestructive ? Color.red.opacity(0.9) : Color.primary)
                    .lineLimit(1)

                Spacer()

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.12), in: Capsule())
                }

                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                if let rotated = chevronRotated {
                    LucideIcon(name: .chevronRight, size: 12, lineWidth: 2)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(rotated ? 90 : 0))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }
}

struct HoverRowButton<Content: View>: View {
    let id: String
    @Binding var hoveredId: String?
    let namespace: Namespace.ID
    var isDestructive: Bool = false
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    private var isHovered: Bool { hoveredId == id }

    var body: some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isDestructive ? Color.red.opacity(0.14) : Color.primary.opacity(0.10))
                            .matchedGeometryEffect(id: "menuHoverCapsule", in: namespace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                if hovering {
                    hoveredId = id
                } else if hoveredId == id {
                    hoveredId = nil
                }
            }
        }
    }
}
