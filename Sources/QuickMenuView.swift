import SwiftUI

struct QuickMenuView: View {
    static let width: CGFloat = 318

    @ObservedObject private var model: ZonePilotModel
    @ObservedObject private var updater: AppUpdater
    @State private var includedAppIDs: Set<AppRule.ID>
    private let refresh: () -> Void
    private let openDashboard: () -> Void
    private let quit: () -> Void
    private let closeMenu: () -> Void
    private let onHeightChange: (CGFloat) -> Void

    init(
        model: ZonePilotModel,
        updater: AppUpdater,
        refresh: @escaping () -> Void,
        openDashboard: @escaping () -> Void,
        quit: @escaping () -> Void,
        closeMenu: @escaping () -> Void,
        onHeightChange: @escaping (CGFloat) -> Void = { _ in }
    ) {
        self.model = model
        self.updater = updater
        self.refresh = refresh
        self.openDashboard = openDashboard
        self.quit = quit
        self.closeMenu = closeMenu
        self.onHeightChange = onHeightChange
        // The list stays stable until the next menu opening or manual refresh, even when a switch is turned off.
        _includedAppIDs = State(initialValue: Set(model.settings.apps.filter(\.usesConfiguredTimeZone).map(\.id)))
    }

    private var apps: [AppRule] {
        model.settings.apps.filter { includedAppIDs.contains($0.id) }
    }

    var height: CGFloat {
        Self.height(forAppCount: includedAppIDs.count)
    }

    private static func height(forAppCount count: Int) -> CGFloat {
        104 + CGFloat(min(max(count, 1), 5)) * 37
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 13)
                .frame(height: 40)

            Divider()

            clock
                .padding(.horizontal, 13)
                .padding(.vertical, 10)

            Divider()

            if apps.isEmpty && model.message == nil {
                Text("没有应用使用此时区")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let message = model.message {
                            Label(message, systemImage: "exclamationmark.circle")
                                .font(.caption)
                                .padding(.vertical, 4)
                        }
                        ForEach(apps) { rule in
                            appRow(rule)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                }
            }
        }
        .frame(width: Self.width, height: height)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "hourglass")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Text("ZonePilot")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)

            updateBadge

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                HeaderIconButton(systemName: "arrow.clockwise", helpText: "刷新") {
                    refresh()
                    let updatedIDs = Set(model.settings.apps.filter(\.usesConfiguredTimeZone).map(\.id))
                    includedAppIDs = updatedIDs
                    onHeightChange(Self.height(forAppCount: updatedIDs.count))
                }
                HeaderIconButton(systemName: "gearshape", helpText: "设置", action: openDashboard)
                HeaderIconButton(systemName: "power", helpText: "退出 ZonePilot", action: quit)
            }
        }
    }

    @ViewBuilder private var updateBadge: some View {
        switch updater.state {
        case .available(let version, _):
            UpdatePillButton(title: "更新 \(version)", isInstalling: false) {
                Task { await updater.installAvailableUpdate() }
            }
        case .installing:
            UpdatePillButton(title: "更新中…", isInstalling: true) {}
        default:
            EmptyView()
        }
    }

    private var clock: some View {
        TimeZoneReadout(zone: model.settings.timeZone, clockSize: 24)
    }

    private func appRow(_ rule: AppRule) -> some View {
        let isRestarting = model.restartingBundleIDs.contains(rule.bundleIdentifier)
        return HStack(spacing: 8) {
            AppBundleIcon(url: rule.resolvedURL())
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name).font(.callout).lineLimit(1).truncationMode(.middle)
                if !rule.usesConfiguredTimeZone {
                    Text("下次启动使用电脑时区")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if rule.usesConfiguredTimeZone {
                if isRestarting {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 22, height: 22)
                } else {
                    HeaderIconButton(
                        systemName: "arrow.triangle.2.circlepath",
                        helpText: "按设定时区重启「\(rule.name)」"
                    ) {
                        Task {
                            if await model.restartApp(rule) { closeMenu() }
                        }
                    }
                }
            }
            Toggle("「\(rule.name)」使用设定时区", isOn: Binding(
                get: { rule.usesConfiguredTimeZone },
                set: { model.setAppUseConfiguredTimeZone($0, for: rule.id) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!model.canEdit)
        }
        .frame(height: 37)
        .contentShape(Rectangle())
        .contextMenu {
            if rule.usesConfiguredTimeZone {
                Button("按设定时区重启 / 打开") {
                    Task {
                        if await model.restartApp(rule) { closeMenu() }
                    }
                }
            }
        }
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.08) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(NoFocusRing())
        .help(helpText)
        .accessibilityLabel(helpText)
        .onHover { isHovered = $0 }
    }
}

private struct UpdatePillButton: View {
    let title: String
    let isInstalling: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isInstalling {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.accentColor.opacity(isHovered ? 0.24 : 0.16))
            )
        }
        .buttonStyle(.plain)
        .modifier(NoFocusRing())
        .disabled(isInstalling)
        .help(isInstalling ? "正在下载并安装更新…" : "点击立即更新到最新版本")
        .onHover { isHovered = $0 }
    }
}

private struct NoFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}
