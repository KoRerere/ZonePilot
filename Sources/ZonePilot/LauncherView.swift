import AppKit
import SwiftUI

enum LauncherMode: Equatable {
    case appList
    case timeZonePicker(AppItem)
}

@MainActor
final class LauncherViewModel: ObservableObject {
    @Published var mode: LauncherMode = .appList
    @Published var appQuery: String = ""
    @Published var tzQuery: String = ""
    @Published var selectedAppId: String? = nil
    @Published var selectedTzId: String? = nil
    @Published var timeZones: [TimeZoneInfo] = []
    @Published var searchFocusTrigger: Int = 0
    @Published var showActionsPopover: Bool = false

    func resetOnShow() {
        mode = .appList
        appQuery = ""
        tzQuery = ""
        showActionsPopover = false
        timeZones = TimeZoneHelper.buildTimeZoneList()
        ensureValidAppSelection()
    }

    func focusSearchField() {
        searchFocusTrigger += 1
    }

    func enterTimeZonePicker(for app: AppItem) {
        timeZones = TimeZoneHelper.buildTimeZoneList()
        tzQuery = ""
        showActionsPopover = false
        selectedTzId = AppStore.shared.timeZoneOf(app)
        mode = .timeZonePicker(app)
        focusSearchField()
    }

    func exitTimeZonePicker() {
        showActionsPopover = false
        mode = .appList
        focusSearchField()
    }

    func flatVisibleApps() -> [AppItem] {
        let ranked = AppStore.shared.rankedApps(filteredBy: appQuery)
        return ranked.pinned + ranked.frequent + ranked.rest
    }

    func filteredTimeZones() -> [TimeZoneInfo] {
        let q = tzQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return timeZones }
        return timeZones
            .compactMap { tz -> (TimeZoneInfo, Int)? in
                let candidates = [
                    SearchMatcher.compact(tz.id),
                    SearchMatcher.compact(tz.city),
                    SearchMatcher.compact(tz.offset)
                ]
                guard let score = SearchMatcher.matchScore(query: q, candidates: candidates) else { return nil }
                return (tz, score)
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
            .map { $0.0 }
    }

    func ensureValidAppSelection() {
        let visible = flatVisibleApps()
        if let sel = selectedAppId, visible.contains(where: { $0.id == sel }) {
            return
        }
        selectedAppId = visible.first?.id
    }

    func ensureValidTzSelection() {
        let visible = filteredTimeZones()
        if let sel = selectedTzId, visible.contains(where: { $0.id == sel }) {
            return
        }
        selectedTzId = visible.first?.id
    }

    func selectedApp() -> AppItem? {
        let visible = flatVisibleApps()
        if let sel = selectedAppId, let found = visible.first(where: { $0.id == sel }) {
            return found
        }
        return visible.first
    }

    func selectedTz() -> TimeZoneInfo? {
        let visible = filteredTimeZones()
        if let sel = selectedTzId, let found = visible.first(where: { $0.id == sel }) {
            return found
        }
        return visible.first
    }

    func moveSelection(delta: Int) {
        switch mode {
        case .appList:
            let items = flatVisibleApps()
            guard !items.isEmpty else { return }
            let idx = items.firstIndex(where: { $0.id == selectedAppId }) ?? 0
            let next = max(0, min(items.count - 1, idx + delta))
            selectedAppId = items[next].id
        case .timeZonePicker:
            let items = filteredTimeZones()
            guard !items.isEmpty else { return }
            let idx = items.firstIndex(where: { $0.id == selectedTzId }) ?? 0
            let next = max(0, min(items.count - 1, idx + delta))
            selectedTzId = items[next].id
        }
    }

    func triggerPrimaryAction() {
        switch mode {
        case .appList:
            guard let app = selectedApp() else { return }
            let tz = AppStore.shared.timeZoneOf(app)
            AppStore.shared.openApp(app, timeZone: tz)
        case .timeZonePicker(let app):
            guard let tz = selectedTz() else { return }
            AppStore.shared.openApp(app, timeZone: tz.id)
        }
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct KeyEventInterceptor: NSViewRepresentable {
    let onKeyDown: (NSEvent) -> Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(onKeyDown: onKeyDown)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onKeyDown = onKeyDown
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var monitor: Any?
        var onKeyDown: ((NSEvent) -> Bool)?

        func install(onKeyDown: @escaping (NSEvent) -> Bool) {
            self.onKeyDown = onKeyDown
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let handler = self.onKeyDown else { return event }
                return handler(event) ? nil : event
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

struct LauncherRootView: View {
    @ObservedObject var viewModel: LauncherViewModel
    @ObservedObject var store: AppStore
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)

            VStack(spacing: 0) {
                headerSearchBar
                Divider().opacity(0.35)
                contentBody
                Divider().opacity(0.35)
                footerBar
            }
        }
        .frame(width: 760, height: 470)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .background(KeyEventInterceptor(onKeyDown: handleKeyEvent))
        .onChange(of: viewModel.searchFocusTrigger) { _, _ in
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: viewModel.appQuery) { _, _ in
            viewModel.ensureValidAppSelection()
        }
        .onChange(of: viewModel.tzQuery) { _, _ in
            viewModel.ensureValidTzSelection()
        }
        .onAppear {
            isSearchFocused = true
            viewModel.ensureValidAppSelection()
        }
    }

    private var headerSearchBar: some View {
        HStack(spacing: 10) {
            switch viewModel.mode {
            case .appList:
                LucideIcon(name: .search, size: 17, lineWidth: 1.9)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                TextField("搜索应用…", text: $viewModel.appQuery)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 18, weight: .regular))
                    .focused($isSearchFocused)
                if !viewModel.appQuery.isEmpty {
                    Button {
                        viewModel.appQuery = ""
                    } label: {
                        LucideIcon(name: .xCircle, size: 15)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            case .timeZonePicker(let app):
                Button {
                    viewModel.exitTimeZonePicker()
                } label: {
                    LucideIcon(name: .chevronLeft, size: 15, lineWidth: 2)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("返回应用列表 (Esc)")

                TextField("为 \(app.name) 搜索时区（如 Shanghai / Tokyo / GMT+8）…", text: $viewModel.tzQuery)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 17, weight: .regular))
                    .focused($isSearchFocused)

                if !viewModel.tzQuery.isEmpty {
                    Button {
                        viewModel.tzQuery = ""
                    } label: {
                        LucideIcon(name: .xCircle, size: 15)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let progress = store.progressMessage {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(progress)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var contentBody: some View {
        switch viewModel.mode {
        case .appList:
            appListView
        case .timeZonePicker(let app):
            timeZoneListView(for: app)
        }
    }

    private var appListView: some View {
        let ranked = store.rankedApps(filteredBy: viewModel.appQuery)
        let isEmpty = ranked.pinned.isEmpty && ranked.frequent.isEmpty && ranked.rest.isEmpty

        return Group {
            if isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "app.dashed")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text(store.isLoading ? "正在扫描已安装应用…" : "未找到匹配的应用")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if !ranked.pinned.isEmpty {
                                sectionHeader("已置顶")
                                ForEach(ranked.pinned) { app in
                                    appRow(app)
                                }
                            }
                            if !ranked.frequent.isEmpty {
                                sectionHeader("常用应用")
                                ForEach(ranked.frequent) { app in
                                    appRow(app)
                                }
                            }
                            if !ranked.rest.isEmpty {
                                sectionHeader("所有应用")
                                ForEach(ranked.rest) { app in
                                    appRow(app)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .onChange(of: viewModel.selectedAppId) { _, newId in
                        if let newId {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(newId, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    private func appRow(_ app: AppItem) -> some View {
        let isSelected = viewModel.selectedAppId == app.id
        let record = store.records[app.path]
        let tz = store.timeZoneOf(app)
        let pinned = store.isPinned(app)

        return HStack(spacing: 10) {
            Image(nsImage: store.icon(for: app.path))
                .resizable()
                .frame(width: 22, height: 22)

            Text(app.name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()

            if let rememberedTz = record?.timeZone {
                HStack(spacing: 5) {
                    LucideIcon(name: .globe, size: 12.5)
                        .foregroundStyle(.secondary)
                    Text("\(TimeZoneHelper.cityName(rememberedTz)) · \(TimeZoneHelper.utcOffset(rememberedTz))")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .help("\(rememberedTz) · 已打开 \(record?.opens ?? 0) 次")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
        )
        .contentShape(Rectangle())
        .id(app.id)
        .onTapGesture(count: 2) {
            viewModel.selectedAppId = app.id
            store.openApp(app, timeZone: tz)
        }
        .onTapGesture(count: 1) {
            viewModel.selectedAppId = app.id
        }
        .contextMenu {
            Button("使用 \(tz) 打开") {
                store.openApp(app, timeZone: tz)
            }
            Button("选择其他时区打开…") {
                viewModel.selectedAppId = app.id
                viewModel.enterTimeZonePicker(for: app)
            }
            Divider()
            Button(pinned ? "取消置顶" : "置顶应用") {
                store.togglePin(app)
            }
            Button("在访达中显示") {
                store.openInFinder(app)
            }
        }
    }

    private func timeZoneListView(for app: AppItem) -> some View {
        let items = viewModel.filteredTimeZones()
        let currentTz = store.timeZoneOf(app)

        return Group {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "globe")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("未找到匹配的时区")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(items) { tz in
                                let isSelected = viewModel.selectedTzId == tz.id
                                let isCurrent = tz.id == currentTz

                                HStack(spacing: 10) {
                                    Text(tz.id)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer()

                                    if isCurrent {
                                        LucideIcon(name: .checkCircle, size: 13)
                                            .foregroundStyle(.green)
                                            .help("当前时区")
                                    }

                                    Text(tz.offset)
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 54, alignment: .trailing)

                                    HStack(spacing: 4) {
                                        LucideIcon(name: .clock, size: 12)
                                            .foregroundStyle(.secondary)
                                        Text(tz.localTime)
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .foregroundStyle(.primary.opacity(0.85))
                                    }
                                    .frame(minWidth: 58, alignment: .trailing)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
                                )
                                .contentShape(Rectangle())
                                .id(tz.id)
                                .onTapGesture(count: 2) {
                                    viewModel.selectedTzId = tz.id
                                    store.openApp(app, timeZone: tz.id)
                                }
                                .onTapGesture(count: 1) {
                                    viewModel.selectedTzId = tz.id
                                }
                                .contextMenu {
                                    Button("使用 \(tz.id) 打开") {
                                        store.openApp(app, timeZone: tz.id)
                                    }
                                    Button("仅为 \(app.name) 记住此时区（不打开）") {
                                        store.rememberTimeZone(app, timeZone: tz.id)
                                        viewModel.exitTimeZonePicker()
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .onAppear {
                        if let sel = viewModel.selectedTzId {
                            DispatchQueue.main.async {
                                proxy.scrollTo(sel, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: viewModel.selectedTzId) { _, newId in
                        if let newId {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(newId, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 3)
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                LucideIcon(name: .globe, size: 13.5)
                    .foregroundStyle(Color.accentColor)
                Text("ZonePilot")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())

            Spacer()

            switch viewModel.mode {
            case .appList:
                if let app = viewModel.selectedApp() {
                    let tz = store.timeZoneOf(app)
                    Button {
                        store.openApp(app, timeZone: tz)
                    } label: {
                        HStack(spacing: 6) {
                            Text("使用 \(tz) 打开")
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            keyCap("↵")
                        }
                    }
                    .buttonStyle(.plain)

                    Divider().frame(height: 14).opacity(0.35)

                    Button {
                        viewModel.enterTimeZonePicker(for: app)
                    } label: {
                        HStack(spacing: 5) {
                            Text("选时区")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            keyCap("⌘")
                            keyCap("↵")
                        }
                    }
                    .buttonStyle(.plain)

                    Divider().frame(height: 14).opacity(0.35)

                    Button {
                        viewModel.showActionsPopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text("操作")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            keyCap("⌘")
                            keyCap("K")
                        }
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $viewModel.showActionsPopover, arrowEdge: .top) {
                        actionsPopoverContent(for: app)
                    }
                }
            case .timeZonePicker(let app):
                if let tz = viewModel.selectedTz() {
                    Button {
                        store.openApp(app, timeZone: tz.id)
                    } label: {
                        HStack(spacing: 6) {
                            Text("使用 \(tz.id) 打开")
                                .font(.system(size: 12.5, weight: .medium))
                            keyCap("↵")
                        }
                    }
                    .buttonStyle(.plain)

                    Divider().frame(height: 14).opacity(0.35)

                    Button {
                        store.rememberTimeZone(app, timeZone: tz.id)
                        viewModel.exitTimeZonePicker()
                    } label: {
                        HStack(spacing: 5) {
                            Text("仅记住不打开")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                            keyCap("⌘")
                            keyCap("S")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func actionsPopoverContent(for app: AppItem) -> some View {
        let tz = store.timeZoneOf(app)
        let pinned = store.isPinned(app)

        return VStack(alignment: .leading, spacing: 4) {
            popoverActionRow(title: "使用 \(tz) 打开", icon: .globe, shortcut: "↵") {
                viewModel.showActionsPopover = false
                store.openApp(app, timeZone: tz)
            }
            popoverActionRow(title: "选择其他时区打开…", icon: .clock, shortcut: "⌘↵") {
                viewModel.showActionsPopover = false
                viewModel.enterTimeZonePicker(for: app)
            }
            Divider().padding(.vertical, 2)
            popoverActionRow(title: pinned ? "取消置顶" : "置顶应用", icon: pinned ? .pinOff : .pin, shortcut: "⌘⇧P") {
                viewModel.showActionsPopover = false
                store.togglePin(app)
            }
            popoverActionRow(title: "在访达中显示", icon: .folderOpen, shortcut: "⌘⇧F") {
                viewModel.showActionsPopover = false
                store.openInFinder(app)
            }
        }
        .padding(5)
        .frame(width: 232)
    }

    private func popoverActionRow(title: String, icon: LucideIconName, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                LucideIcon(name: icon, size: 13.5)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text(shortcut)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func keyCap(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode

        // Esc (53)
        if keyCode == 53 {
            if viewModel.showActionsPopover {
                viewModel.showActionsPopover = false
                return true
            }
            if case .timeZonePicker = viewModel.mode {
                viewModel.exitTimeZonePicker()
                return true
            }
            PanelController.shared.hide()
            return true
        }

        // Up arrow (126) / Down arrow (125)
        if keyCode == 126 {
            viewModel.moveSelection(delta: -1)
            return true
        }
        if keyCode == 125 {
            viewModel.moveSelection(delta: 1)
            return true
        }

        // Return (36) or Numpad Enter (76)
        if keyCode == 36 || keyCode == 76 {
            if flags.contains(.command) {
                if case .appList = viewModel.mode, let app = viewModel.selectedApp() {
                    viewModel.enterTimeZonePicker(for: app)
                    return true
                }
            } else if flags.isEmpty {
                viewModel.triggerPrimaryAction()
                return true
            }
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }

        // Cmd + K -> toggle actions menu
        if flags == .command && chars == "k" {
            if case .appList = viewModel.mode {
                viewModel.showActionsPopover.toggle()
                return true
            }
        }

        // Cmd + S -> remember timezone without opening
        if flags == .command && chars == "s" {
            if case .timeZonePicker(let app) = viewModel.mode, let tz = viewModel.selectedTz() {
                store.rememberTimeZone(app, timeZone: tz.id)
                viewModel.exitTimeZonePicker()
                return true
            }
        }

        // Cmd + Shift + P -> pin/unpin app
        if flags == [.command, .shift] && chars == "p" {
            if case .appList = viewModel.mode, let app = viewModel.selectedApp() {
                store.togglePin(app)
                return true
            }
        }

        // Cmd + Shift + F -> reveal in Finder
        if flags == [.command, .shift] && chars == "f" {
            if case .appList = viewModel.mode, let app = viewModel.selectedApp() {
                store.openInFinder(app)
                return true
            }
        }

        return false
    }
}
