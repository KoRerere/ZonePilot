import AppKit
import Foundation

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var apps: [AppItem] = []
    @Published var records: [String: AppRecord] = [:]
    @Published var pinnedPaths: [String] = []
    @Published var defaultTimeZone: String? = nil
    @Published var isLoading: Bool = false
    @Published var progressMessage: String? = nil
    @Published var now: Date = Date()
    @Published var launchAtLogin: Bool = false
    @Published var isCheckingUpdate: Bool = false
    @Published var availableUpdate: ReleaseInfo? = nil
    @Published var lastUpdateCheckDate: String? = nil
    @Published var customGitHubRepo: String? = nil

    private var openingPaths: Set<String> = []
    private let stateURL: URL
    private let launchAgentURL: URL
    private var iconCache: [String: NSImage] = [:]
    private var clockTimer: Timer?

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("ZonePilot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.stateURL = dir.appendingPathComponent("state.json")

        let launchAgentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        self.launchAgentURL = launchAgentsDir.appendingPathComponent("com.zonepilot.app.plist")
        self.launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)

        loadState()
        refreshApps()
        startClockTimer()
    }

    func toggleLaunchAtLogin() {
        setLaunchAtLogin(!launchAtLogin)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let fm = FileManager.default
        if enabled {
            let dir = launchAgentURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let appPath = Bundle.main.bundlePath
            let plist: [String: Any] = [
                "Label": "com.zonepilot.app",
                "ProgramArguments": ["/usr/bin/open", "-a", appPath, "--args", "--background"],
                "RunAtLoad": true
            ]
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: launchAgentURL, options: .atomic)
                launchAtLogin = true
                HUDController.shared.show("已开启开机自启动")
            } catch {
                HUDController.shared.show("设置开机自启动失败：\(error.localizedDescription)", isError: true)
            }
        } else {
            do {
                if fm.fileExists(atPath: launchAgentURL.path) {
                    try fm.removeItem(at: launchAgentURL)
                }
                launchAtLogin = false
                HUDController.shared.show("已关闭开机自启动")
            } catch {
                HUDController.shared.show("关闭开机自启动失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func startClockTimer() {
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.now = Date()
            }
        }
    }

    func icon(for path: String) -> NSImage {
        if let cached = iconCache[path] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 24, height: 24)
        iconCache[path] = img
        return img
    }

    func effectiveDefaultTimeZone() -> String {
        if let tz = defaultTimeZone, TimeZoneHelper.validSet.contains(tz) {
            return tz
        }
        return TimeZoneHelper.systemTimeZone()
    }

    func timeZoneOf(_ app: AppItem) -> String {
        if let tz = records[app.path]?.timeZone, TimeZoneHelper.validSet.contains(tz) {
            return tz
        }
        return effectiveDefaultTimeZone()
    }

    func isPinned(_ app: AppItem) -> Bool {
        pinnedPaths.contains(app.path)
    }

    func rankedApps(filteredBy query: String = "") -> (pinned: [AppItem], frequent: [AppItem], rest: [AppItem]) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [AppItem]
        var scoresByPath: [String: Int] = [:]

        if trimmed.isEmpty {
            filtered = apps
        } else {
            filtered = apps.filter { app in
                let tz = timeZoneOf(app)
                let tzCompact = SearchMatcher.compact(tz)
                let cityCompact = SearchMatcher.compact(TimeZoneHelper.cityName(tz))
                let candidates = [
                    app.searchCompactName,
                    app.searchPinyin,
                    app.searchPinyinInitials,
                    tzCompact,
                    cityCompact
                ]
                if let score = SearchMatcher.matchScore(query: trimmed, candidates: candidates) {
                    scoresByPath[app.path] = score
                    return true
                }
                return false
            }
        }

        let byPath = Dictionary(uniqueKeysWithValues: filtered.map { ($0.path, $0) })
        let pinned = pinnedPaths.compactMap { byPath[$0] }
        let pinnedSet = Set(pinnedPaths)
        let unpinned = filtered.filter { !pinnedSet.contains($0.path) }

        let opensOf: (AppItem) -> Int = { self.records[$0.path]?.opens ?? 0 }
        let scoreOf: (AppItem) -> Int = { scoresByPath[$0.path] ?? 0 }

        let frequent = unpinned
            .filter { opensOf($0) > 0 }
            .sorted {
                if !trimmed.isEmpty && scoreOf($0) != scoreOf($1) {
                    return scoreOf($0) > scoreOf($1)
                }
                let a = opensOf($0)
                let b = opensOf($1)
                if a != b { return a > b }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        let rest = unpinned
            .filter { opensOf($0) == 0 }
            .sorted {
                if !trimmed.isEmpty && scoreOf($0) != scoreOf($1) {
                    return scoreOf($0) > scoreOf($1)
                }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }

        return (pinned, frequent, rest)
    }

    func menuBarApps() -> (pinned: [AppItem], configured: [AppItem]) {
        let ranked = rankedApps()
        let savedButUnopened = ranked.rest.filter { records[$0.path]?.timeZone != nil }
        return (ranked.pinned, Array((ranked.frequent + savedButUnopened).prefix(10)))
    }

    func refreshApps() {
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let scanned = Self.scanInstalledApps()
            await MainActor.run {
                self.apps = scanned
                self.isLoading = false
            }
        }
    }

    private nonisolated static func scanInstalledApps() -> [AppItem] {
        let fm = FileManager.default
        let searchDirs = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        ]

        var seenPaths = Set<String>()
        var results: [AppItem] = []
        let selfBundleId = Bundle.main.bundleIdentifier ?? "com.zonepilot.app"

        for dir in searchDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items {
                let fullPath = (dir as NSString).appendingPathComponent(item)
                if item.hasSuffix(".app") {
                    appendApp(at: fullPath, selfBundleId: selfBundleId, seen: &seenPaths, into: &results)
                } else {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue,
                       let subItems = try? fm.contentsOfDirectory(atPath: fullPath) {
                        for sub in subItems where sub.hasSuffix(".app") {
                            let subPath = (fullPath as NSString).appendingPathComponent(sub)
                            appendApp(at: subPath, selfBundleId: selfBundleId, seen: &seenPaths, into: &results)
                        }
                    }
                }
            }
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func appendApp(
        at path: String,
        selfBundleId: String,
        seen: inout Set<String>,
        into results: inout [AppItem]
    ) {
        guard !seen.contains(path) else { return }
        let bundle = Bundle(path: path)
        let bundleId = bundle?.bundleIdentifier
        if bundleId == selfBundleId { return }
        let displayName = FileManager.default.displayName(atPath: path)
        let cleanName = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
        let fileBaseName = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let combinedForPinyin = cleanName == fileBaseName ? cleanName : "\(cleanName) \(fileBaseName)"
        let pinyin = SearchMatcher.pinyinInfo(combinedForPinyin)
        let compactName = SearchMatcher.compact(combinedForPinyin)
        seen.insert(path)
        results.append(
            AppItem(
                path: path,
                name: cleanName,
                bundleId: bundleId,
                searchCompactName: compactName,
                searchPinyin: pinyin.full,
                searchPinyinInitials: pinyin.initials
            )
        )
    }

    func togglePin(_ app: AppItem) {
        if let idx = pinnedPaths.firstIndex(of: app.path) {
            pinnedPaths.remove(at: idx)
        } else {
            pinnedPaths.append(app.path)
        }
        saveState()
    }

    func rememberTimeZone(_ app: AppItem, timeZone: String) {
        let existing = records[app.path]
        records[app.path] = AppRecord(opens: existing?.opens ?? 0, timeZone: timeZone)
        saveState()
        HUDController.shared.show("已为 \(app.name) 记住时区：\(timeZone)")
    }

    func setDefaultTimeZone(_ tz: String?) {
        defaultTimeZone = tz
        saveState()
        let label = tz ?? "跟随系统（\(TimeZoneHelper.systemTimeZone())）"
        HUDController.shared.show("全局默认时区已设为：\(label)")
    }

    func openInFinder(_ app: AppItem) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
    }

    func openApp(_ app: AppItem, timeZone: String) {
        guard !openingPaths.contains(app.path) else {
            HUDController.shared.show("\(app.name) 正在打开中，请稍候", isError: true)
            return
        }
        openingPaths.insert(app.path)
        progressMessage = "正在准备启动 \(app.name)…"

        Task {
            defer {
                self.openingPaths.remove(app.path)
                self.progressMessage = nil
            }
            do {
                let result = try await RelaunchService.relaunchWithTimeZone(
                    appPath: app.path,
                    tz: timeZone,
                    onProgress: { msg in
                        Task { @MainActor in
                            self.progressMessage = msg
                        }
                    },
                    confirmQuit: {
                        await MainActor.run {
                            let alert = NSAlert()
                            alert.messageText = "确认重启 \(app.name)？"
                            alert.informativeText = "\(app.name) 当前正在运行。将先退出该应用并以时区 \(timeZone) 重新启动，未保存的内容可能会丢失。"
                            alert.icon = self.icon(for: app.path)
                            alert.alertStyle = .warning
                            alert.addButton(withTitle: "重新启动")
                            alert.addButton(withTitle: "取消")
                            NSApp.activate(ignoringOtherApps: true)
                            return alert.runModal() == .alertFirstButtonReturn
                        }
                    }
                )
                guard let result else { return }
                let existing = self.records[app.path]
                self.records[app.path] = AppRecord(opens: (existing?.opens ?? 0) + 1, timeZone: timeZone)
                self.saveState()

                PanelController.shared.hide()
                let hudMsg = result.verified
                    ? "\(app.name)（PID \(result.pid)）已按时区 \(timeZone) 运行"
                    : "\(app.name)（PID \(result.pid)）已按时区 \(timeZone) 启动（系统隐藏环境变量）"
                HUDController.shared.show(hudMsg)
            } catch {
                HUDController.shared.show("打开 \(app.name) 失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func checkDailyUpdateIfNeeded() {
        let today = UpdateService.todayDateString()
        guard lastUpdateCheckDate != today else { return }
        let repo = UpdateService.configuredRepo(override: customGitHubRepo)
        guard !repo.isEmpty else { return }
        checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool) {
        guard !isCheckingUpdate else {
            if manual {
                HUDController.shared.show("正在检查更新，请稍候…")
            }
            return
        }

        let repo = UpdateService.configuredRepo(override: customGitHubRepo)
        if repo.isEmpty {
            if manual {
                promptConfigureGitHubRepo()
            }
            return
        }

        isCheckingUpdate = true
        if manual {
            HUDController.shared.show("正在检查更新…")
        }

        Task {
            defer { self.isCheckingUpdate = false }
            do {
                let outcome = try await UpdateService.checkLatestRelease(repo: repo)
                self.lastUpdateCheckDate = UpdateService.todayDateString()
                self.saveState()

                switch outcome {
                case .repoNotConfigured:
                    if manual { self.promptConfigureGitHubRepo() }
                case .upToDate(let current):
                    self.availableUpdate = nil
                    if manual {
                        HUDController.shared.show("当前已是最新版本（v\(current)）")
                    }
                case .updateAvailable(let current, let release):
                    self.availableUpdate = release
                    self.presentUpdateAlert(current: current, release: release)
                }
            } catch {
                if manual {
                    HUDController.shared.show("检查更新失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    func presentUpdateAlert(current: String, release: ReleaseInfo) {
        let canSelfUpdate = release.downloadURL?.pathExtension.lowercased() == "zip"
        let alert = NSAlert()
        alert.messageText = "发现新版本 v\(release.version)"
        var message = "当前版本：v\(current)\n最新版本：v\(release.version)\n\n"
        message += canSelfUpdate
            ? "点击下方按钮将直接在应用内下载更新包、自动替换并重启到 v\(release.version)。"
            : "是否前往 GitHub 下载更新到 v\(release.version) 版本？"
        if !release.notes.isEmpty {
            let preview = release.notes.count > 260
                ? String(release.notes.prefix(260)) + "…"
                : release.notes
            message += "\n\n更新内容：\n\(preview)"
        }
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: canSelfUpdate ? "立即更新并重启" : "前往下载 v\(release.version)")
        alert.addButton(withTitle: "稍后再说")
        if canSelfUpdate {
            alert.addButton(withTitle: "在浏览器中查看")
        }
        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            if canSelfUpdate {
                performInAppUpdate(release: release)
            } else {
                NSWorkspace.shared.open(release.downloadURL ?? release.htmlURL)
            }
        } else if response == .alertThirdButtonReturn {
            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    private func performInAppUpdate(release: ReleaseInfo) {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        HUDController.shared.show("正在下载 v\(release.version) 更新包…")

        Task {
            do {
                try await UpdateService.downloadAndInstall(release: release) { msg in
                    Task { @MainActor in
                        HUDController.shared.show(msg)
                    }
                }
                // Give HUD a brief moment, then terminate so the detached updater swaps & relaunches.
                try? await Task.sleep(nanoseconds: 450_000_000)
                NSApp.terminate(nil)
            } catch {
                self.isCheckingUpdate = false
                HUDController.shared.show("自动更新失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func promptConfigureGitHubRepo() {
        let alert = NSAlert()
        alert.messageText = "配置 GitHub 更新仓库"
        alert.informativeText = "尚未配置 GitHub 仓库地址。请输入你的仓库（格式：用户名/仓库名，例如 alice/ZonePilot），之后将自动从该仓库的 Releases 检查更新。"
        alert.alertStyle = .informational

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = "例如：yourname/ZonePilot"
        input.stringValue = customGitHubRepo ?? ""
        alert.accessoryView = input

        alert.addButton(withTitle: "保存并检查更新")
        alert.addButton(withTitle: "取消")

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let value = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                customGitHubRepo = value
                saveState()
                checkForUpdates(manual: true)
            }
        }
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return
        }
        records = state.records
        pinnedPaths = state.pinnedPaths
        defaultTimeZone = state.defaultTimeZone
        lastUpdateCheckDate = state.lastUpdateCheckDate
        customGitHubRepo = state.customGitHubRepo
    }

    private func saveState() {
        let state = PersistedState(
            records: records,
            pinnedPaths: pinnedPaths,
            defaultTimeZone: defaultTimeZone,
            lastUpdateCheckDate: lastUpdateCheckDate,
            customGitHubRepo: customGitHubRepo
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}
