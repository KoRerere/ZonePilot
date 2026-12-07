import AppKit
import SwiftUI

struct DashboardView: View {
    static let width: CGFloat = 724
    static let height: CGFloat = 492
    static let minimumWidth: CGFloat = 640
    static let minimumHeight: CGFloat = 390

    @ObservedObject var model: ZonePilotModel
    @ObservedObject var updater: AppUpdater
    let quit: () -> Void

    @State private var section: DashboardSection? = .timeZone
    @State private var showsTimeZonePicker = false
    @State private var showsRestartConfirmation = false
    @State private var pendingRestartApps: [AppRule] = []
    @State private var pendingRestartHasRunningApps = true
    @State private var isRestartingApps = false

    private enum DashboardSection: CaseIterable, Hashable {
        case timeZone, apps, settings

        var title: String {
            switch self {
            case .timeZone: "设置时区"
            case .apps: "管理应用"
            case .settings: "ZonePilot 设置"
            }
        }

        var symbol: String {
            switch self {
            case .timeZone: "globe"
            case .apps: "square.grid.2x2.fill"
            case .settings: "gearshape.fill"
            }
        }

        var tint: Color {
            switch self {
            case .timeZone: .blue
            case .apps: .teal
            case .settings: .gray
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 192)
                .frame(maxHeight: .infinity)
                .background(VisualEffectBackground(material: .sidebar))
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1)
                }

            content
                .padding(.top, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    ZStack {
                        VisualEffectBackground(material: .popover)
                        Color(nsColor: .controlBackgroundColor).opacity(0.28)
                    }
                }
        }
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: section) { _ in
            showsTimeZonePicker = false
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                Text("ZonePilot")
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            // Keep the sidebar brand below the native window controls.
            .padding(.top, 46)
            .accessibilityAddTraits(.isHeader)

            List(selection: $section) {
                ForEach(DashboardSection.allCases, id: \.self) { item in
                    Label {
                        Text(item.title)
                    } icon: {
                        sectionIcon(item, size: 22)
                    }
                    .padding(.vertical, 2)
                    .tag(item)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
    }

    private func sectionIcon(_ section: DashboardSection, size: CGFloat) -> some View {
        Image(systemName: section.symbol)
            .font(.system(size: size * 0.53, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: size * 0.25)
                    .fill(section.tint.gradient)
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.25)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                    }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch section ?? .timeZone {
        case .timeZone:
            if showsTimeZonePicker {
                ZonePicker(currentTimeZoneID: model.settings.timeZone.identifier, onCancel: closeTimeZonePicker) { identifier in
                    _ = model.setTimeZone(identifier)
                    closeTimeZonePicker()
                }
            } else {
                timeZonePage
            }
        case .apps:
            appsPage
        case .settings:
            settingsView
        }
    }

    private var timeZonePage: some View {
        ScrollView {
            VStack(spacing: 0) {
                pageHeader(.timeZone)

                VStack(spacing: 12) {
                    if let message = model.message {
                        messageView(message)
                            .padding(14)
                            .modifier(DashboardGroup())
                    }

                    VStack(spacing: 0) {
                        clockSetting("设定时区", zone: model.settings.timeZone, clockSize: 34)
                            .padding(.vertical, 6)
                        Divider()
                        HStack {
                            Label("应用启动时区", systemImage: "clock.arrow.circlepath")
                                .font(.callout)
                            Spacer()
                            Button("更改时区…") { showsTimeZonePicker = true }
                                .disabled(!model.canEdit)
                        }
                        .frame(minHeight: 46)
                    }
                    .padding(.horizontal, 16)
                    .modifier(DashboardGroup(tint: .blue))

                    clockSetting("电脑默认时区", zone: .autoupdatingCurrent, clockSize: 22)
                        .padding(.horizontal, 16)
                        .modifier(DashboardGroup())
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    private func clockSetting(_ title: String, zone: TimeZone, clockSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TimeZoneReadout(zone: zone, clockSize: clockSize, clockDesign: .default)
        }
        .padding(.vertical, 12)
    }

    private var appsPage: some View {
        let enabledApps = model.enabledApps
        return VStack(spacing: 0) {
            appsPageHeader(hasEnabledApps: !enabledApps.isEmpty)

            if let message = model.message {
                messageView(message)
                    .padding(12)
                    .modifier(DashboardGroup())
                    .frame(maxWidth: 640)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }

            InstalledAppsView(model: model)

            Text(model.settings.autoRelaunchEnabled
                 ? "支持自动接管的应用会按设定时区重启。企业微信可在菜单栏列表中右键手动打开。"
                 : "可在菜单栏列表中右键按设定时区打开应用，或选择「一键重启」。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .alert(
            pendingRestartHasRunningApps ? "重启当前已选应用？" : "按设定时区打开已选应用？",
            isPresented: $showsRestartConfirmation
        ) {
            Button("取消", role: .cancel) {}
            Button(pendingRestartHasRunningApps ? "立即重启" : "全部打开") {
                let targets = pendingRestartApps
                isRestartingApps = true
                Task {
                    await model.restartApps(targets)
                    isRestartingApps = false
                }
            }
        } message: {
            let names = pendingRestartApps.map(\.name).joined(separator: "、")
            let zoneTitle = ZoneChoice(model.settings.timeZone).title
            if pendingRestartHasRunningApps {
                Text("将退出并按「\(zoneTitle)」重新启动以下 \(pendingRestartApps.count) 个正在运行的已选应用：\n\(names)\n\n请先确保相关应用中的内容已保存。")
            } else {
                Text("当前已选的 \(pendingRestartApps.count) 个应用均未运行，是否按「\(zoneTitle)」全部打开？\n\(names)")
            }
        }
    }

    private func appsPageHeader(hasEnabledApps: Bool) -> some View {
        HStack(spacing: 11) {
            sectionIcon(.apps, size: 36)
            Text(DashboardSection.apps.title)
                .font(.system(size: 23, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 12)

            Button {
                let running = model.runningEnabledApps()
                if !running.isEmpty {
                    pendingRestartApps = running
                    pendingRestartHasRunningApps = true
                } else {
                    pendingRestartApps = model.enabledApps
                    pendingRestartHasRunningApps = false
                }
                showsRestartConfirmation = true
            } label: {
                if isRestartingApps {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在重启…")
                    }
                } else {
                    Label("一键重启", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(!model.canEdit || !hasEnabledApps || isRestartingApps)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private func pageHeader(_ section: DashboardSection) -> some View {
        HStack(spacing: 11) {
            sectionIcon(section, size: 36)
            Text(section.title)
                .font(.system(size: 23, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var settingsView: some View {
        ScrollView {
            VStack(spacing: 0) {
                pageHeader(.settings)

                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        settingsSectionTitle("登录")
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 12) {
                                Label("登录时在菜单栏运行 ZonePilot", systemImage: "switch.2")
                                    .accessibilityHidden(true)
                                Spacer(minLength: 0)
                                Toggle("登录时在菜单栏运行 ZonePilot", isOn: Binding(
                                    get: { model.settings.showClockMasterAtLogin },
                                    set: { model.setShowAtLogin($0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(!model.canEdit)
                            }
                            .frame(minHeight: 46)
                            loginNotice
                        }
                        .padding(.horizontal, 16)
                        .modifier(DashboardGroup())
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        settingsSectionTitle("应用启动")
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 12) {
                                Label("自动接管已启用应用的启动", systemImage: "arrow.triangle.2.circlepath")
                                    .accessibilityHidden(true)
                                Spacer(minLength: 0)
                                Toggle("自动接管已启用应用的启动", isOn: Binding(
                                    get: { model.settings.autoRelaunchEnabled },
                                    set: { model.setAutoRelaunchEnabled($0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(!model.canEdit)
                            }
                            .frame(minHeight: 46)
                        }
                        .padding(.horizontal, 16)
                        .modifier(DashboardGroup())
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        settingsSectionTitle("更新")
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 12) {
                                Text("版本")
                                    .font(.body)
                                Spacer(minLength: 12)
                                Text(updater.currentShortVersion)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                updateActionButton
                            }
                            .frame(minHeight: 46)

                            Divider()

                            HStack(spacing: 12) {
                                Text("自动检查更新")
                                    .font(.body)
                                Spacer(minLength: 0)
                                Toggle("自动检查更新", isOn: Binding(
                                    get: { model.settings.autoCheckUpdates },
                                    set: { model.setAutoCheckUpdates($0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(!model.canEdit)
                            }
                            .frame(minHeight: 46)
                        }
                        .padding(.horizontal, 16)
                        .modifier(DashboardGroup())
                    }

                    if let report = model.loginReport, !report.messages.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            settingsSectionTitle("上次自启结果")
                            VStack(alignment: .leading, spacing: 8) {
                                Text(report.date, format: .dateTime.month().day().hour().minute())
                                    .foregroundStyle(.secondary)
                                ForEach(Array(report.messages.enumerated()), id: \.offset) { pair in
                                    Label(pair.element, systemImage: "exclamationmark.circle")
                                }
                            }
                            .font(.callout)
                            .padding(16)
                            .modifier(DashboardGroup())
                        }
                    }

                    Button(role: .destructive, action: quit) {
                        Label("退出 ZonePilot", systemImage: "rectangle.portrait.and.arrow.right")
                            .foregroundStyle(Color(nsColor: .systemRed))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    private func settingsSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .padding(.leading, 2)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var updateActionButton: some View {
        switch updater.state {
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("检查中…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("更新中…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .available(let version, _):
            Button("更新到 \(version)") {
                Task { await updater.installAvailableUpdate() }
            }
        default:
            Button("检查更新") {
                Task { await updater.checkForUpdates(userInitiated: true) }
            }
        }
    }

    @ViewBuilder private var loginNotice: some View {
        if model.settings.needsLoginService && model.loginStatus == .requiresApproval {
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Label("在系统设置中允许 ZonePilot 在后台运行。", systemImage: "exclamationmark.circle")
                Button("打开登录项设置") { model.openLoginSettings() }.buttonStyle(.link)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 10)
        } else if (model.settings.needsLoginService && model.loginStatus != .enabled)
                    || (!model.settings.needsLoginService && (model.loginStatus == .enabled || model.loginStatus == .requiresApproval)) {
            Divider()
            HStack {
                Label("自启设置尚未同步到 macOS。", systemImage: "exclamationmark.circle")
                Spacer(minLength: 8)
                Button("重试") { model.retryLoginService() }.buttonStyle(.link)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 10)
        }
    }

    private func messageView(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Label(message, systemImage: "info.circle")
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if model.canEdit {
                Button {
                    model.message = nil
                } label: {
                    Label("关闭提示", systemImage: "xmark").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
            }
        }
        .font(.callout)
    }

    private func closeTimeZonePicker() {
        showsTimeZonePicker = false
    }
}

struct DashboardGroup: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var tint: Color? = nil
    static let shape = RoundedRectangle(cornerRadius: 12)

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let fill = tint?.opacity(dark ? 0.15 : 0.06) ?? Color.primary.opacity(dark ? 0.065 : 0.035)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: Self.shape)
            .overlay {
                Self.shape.strokeBorder(Color.primary.opacity(dark ? 0.09 : 0.055), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
    }
}

struct AppBundleIcon: View {
    let url: URL?
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "app.dashed").resizable()
                    .foregroundStyle(.secondary)
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
