import AppKit
import SwiftUI

struct InstalledAppsView: View {
    @ObservedObject var model: ZonePilotModel
    @State private var applications: [InstalledApplication]?
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InstalledAppsSearchField(query: $query)
                .frame(height: 30)
                .padding(.bottom, 12)
            catalog
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let runningURLs = NSWorkspace.shared.runningApplications.compactMap(\.bundleURL)
            let savedURLs = model.settings.apps.compactMap { $0.resolvedURL() }
            let result = await Task.detached(priority: .userInitiated) {
                InstalledApplication.scan(extraURLs: savedURLs + runningURLs)
            }.value
            if !Task.isCancelled { applications = result }
        }
    }

    @ViewBuilder private var catalog: some View {
        if let applications {
            let matches = applications.filter { $0.matches(query) }
            if matches.isEmpty {
                Label(query.isEmpty ? "没有发现已安装的应用" : "没有找到匹配的应用",
                      systemImage: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                let enabledIDs = Set(model.settings.apps.lazy.filter(\.usesConfiguredTimeZone).map(\.bundleIdentifier))
                let orderedMatches = matches.filter { enabledIDs.contains($0.id) }
                    + matches.filter { !enabledIDs.contains($0.id) }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(orderedMatches) { application in
                            if application.id != orderedMatches.first?.id {
                                Divider().padding(.leading, 38)
                            }
                            appRow(application, enabled: enabledIDs.contains(application.id))
                        }
                    }
                    .padding(.horizontal, 16)
                    .modifier(DashboardGroup())
                }
                .clipShape(DashboardGroup.shape)
            }
        } else {
            ProgressView().controlSize(.small)
                .accessibilityLabel("正在查找已安装的应用")
        }
    }

    private func appRow(_ application: InstalledApplication, enabled: Bool) -> some View {
        let isRestarting = model.restartingBundleIDs.contains(application.id)
        let enabledRule = enabled ? model.settings.apps.first { $0.bundleIdentifier == application.id } : nil
        return HStack(spacing: 10) {
            AppBundleIcon(url: application.url, size: 28)
            Text(application.name)
                .font(.body)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 12)
            if let rule = enabledRule {
                if isRestarting {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 24, height: 24)
                } else {
                    Button {
                        Task { _ = await model.restartApp(rule) }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("按设定时区重启「\(application.name)」")
                    .accessibilityLabel("按设定时区重启「\(application.name)」")
                    .disabled(!model.canEdit)
                }
            }
            Toggle("「\(application.name)」使用设定时区", isOn: Binding(
                get: { enabled },
                set: { model.setAppUseConfiguredTimeZone($0, for: application) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .help("开启后加入设定时区")
            .disabled(!model.canEdit)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
}

private struct InstalledAppsSearchField: NSViewRepresentable {
    @Binding var query: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "搜索已安装的应用"
        field.setAccessibilityLabel("搜索已安装的应用")
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.query = $query
        if field.stringValue != query { field.stringValue = query }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(query: $query)
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var query: Binding<String>

        init(query: Binding<String>) {
            self.query = query
        }

        @objc func searchChanged(_ field: NSSearchField) {
            if query.wrappedValue != field.stringValue { query.wrappedValue = field.stringValue }
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { searchChanged(field) }
        }
    }
}
