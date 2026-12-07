import AppKit
import Foundation

@MainActor
final class AppUpdater: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, build: String)
        case installing
        case failed(String)
    }

    static let repoOwner = "KoRerere"
    static let repoName = "ZonePilot"
    static let branch = "main"

    @Published private(set) var state: State = .idle

    private var periodicTimer: Timer?
    private var initialCheckTask: Task<Void, Never>?
    private var autoCheckEnabled = true

    var currentShortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var currentBuildVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    var versionDisplay: String {
        "v\(currentShortVersion) (\(currentBuildVersion))"
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        autoCheckEnabled = enabled
        if enabled {
            startAutomaticChecks()
        } else {
            stopAutomaticChecks()
        }
    }

    func startAutomaticChecks() {
        guard autoCheckEnabled, periodicTimer == nil else { return }

        initialCheckTask?.cancel()
        initialCheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled, self.autoCheckEnabled else { return }
            await self.checkForUpdates(userInitiated: false)
        }

        // Re-check every 12 hours while running.
        let timer = Timer(timeInterval: 12 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoCheckEnabled else { return }
                await self.checkForUpdates(userInitiated: false)
            }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        periodicTimer = timer
    }

    func stopAutomaticChecks() {
        initialCheckTask?.cancel()
        initialCheckTask = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard state != .checking && state != .installing else { return }
        state = .checking

        do {
            let remote = try await fetchRemoteVersion()
            if isNewer(remoteShort: remote.shortVersion, remoteBuild: remote.buildVersion) {
                state = .available(version: remote.shortVersion, build: remote.buildVersion)
                if userInitiated {
                    promptForUpdate(version: remote.shortVersion, build: remote.buildVersion)
                }
            } else {
                state = .upToDate
                if userInitiated {
                    showInfoAlert(
                        title: "已是最新版本",
                        message: "当前安装的 ZonePilot \(versionDisplay) 已经是最新版本。"
                    )
                }
            }
        } catch {
            let reason = error.localizedDescription
            state = .failed(reason)
            if userInitiated {
                showInfoAlert(
                    title: "检查更新失败",
                    message: "无法连接到 GitHub 获取版本信息：\(reason)"
                )
            }
        }
    }

    func installAvailableUpdate() async {
        guard state != .installing else { return }
        state = .installing

        do {
            let stagedAppURL = try await downloadAndExtractLatestApp()
            try scheduleReplaceAndRelaunch(stagedAppURL: stagedAppURL)
            NSApp.terminate(nil)
        } catch {
            let reason = error.localizedDescription
            state = .failed(reason)
            showInfoAlert(
                title: "更新失败",
                message: "无法完成自动更新：\(reason)"
            )
        }
    }

    private func fetchRemoteVersion() async throws -> (shortVersion: String, buildVersion: String) {
        let urlString = "https://raw.githubusercontent.com/\(Self.repoOwner)/\(Self.repoName)/\(Self.branch)/Resources/Info.plist"
        guard let url = URL(string: urlString) else {
            throw UpdaterError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("ZonePilot/\(currentShortVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw UpdaterError.networkError("HTTP 状态异常")
        }

        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let shortVersion = plist["CFBundleShortVersionString"] as? String,
              let buildVersion = plist["CFBundleVersion"] as? String else {
            throw UpdaterError.invalidMetadata
        }
        return (shortVersion, buildVersion)
    }

    private func isNewer(remoteShort: String, remoteBuild: String) -> Bool {
        switch remoteShort.compare(currentShortVersion, options: .numeric) {
        case .orderedDescending:
            return true
        case .orderedAscending:
            return false
        case .orderedSame:
            return (Int(remoteBuild) ?? 0) > (Int(currentBuildVersion) ?? 0)
        }
    }

    private func downloadAndExtractLatestApp() async throws -> URL {
        let archiveURLString = "https://github.com/\(Self.repoOwner)/\(Self.repoName)/archive/refs/heads/\(Self.branch).zip"
        guard let archiveURL = URL(string: archiveURLString) else {
            throw UpdaterError.invalidURL
        }

        var request = URLRequest(url: archiveURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("ZonePilot/\(currentShortVersion)", forHTTPHeaderField: "User-Agent")

        let (tempZipURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw UpdaterError.networkError("下载更新包失败")
        }

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZonePilotUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        let zipDestination = stagingRoot.appendingPathComponent("release.zip")
        try FileManager.default.moveItem(at: tempZipURL, to: zipDestination)

        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        try await runProcess("/usr/bin/ditto", arguments: ["-xk", zipDestination.path, extractDir.path])

        let appURL = extractDir
            .appendingPathComponent("\(Self.repoName)-\(Self.branch)", isDirectory: true)
            .appendingPathComponent("ZonePilot.app", isDirectory: true)
        let executableURL = appURL.appendingPathComponent("Contents/MacOS/ZonePilot")
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw UpdaterError.missingAppBundle
        }

        _ = try? await runProcess("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", appURL.path])
        return appURL
    }

    private func scheduleReplaceAndRelaunch(stagedAppURL: URL) throws {
        let targetAppURL = Bundle.main.bundleURL
        let parentDir = targetAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw UpdaterError.unwritableDestination(parentDir.path)
        }

        let stagingRoot = stagedAppURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pid = ProcessInfo.processInfo.processIdentifier

        let script = """
        pid="$1"
        staged="$2"
        target="$3"
        staging_root="$4"
        backup="${target}.update-backup"

        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 100 ]; do
            sleep 0.1
            i=$((i + 1))
        done

        rm -rf "$backup"
        if [ -e "$target" ]; then
            mv "$target" "$backup" || exit 1
        fi

        if mv "$staged" "$target"; then
            rm -rf "$backup"
            /usr/bin/xattr -dr com.apple.quarantine "$target" 2>/dev/null || true
            /usr/bin/open "$target"
        else
            if [ -e "$backup" ]; then
                mv "$backup" "$target"
            fi
        fi
        rm -rf "$staging_root"
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "zonepilot-updater", "\(pid)", stagedAppURL.path, targetAppURL.path, stagingRoot.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private func runProcess(_ launchPath: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: launchPath)
            process.arguments = arguments
            process.terminationHandler = { proc in
                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdaterError.processFailed(launchPath, proc.terminationStatus))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func promptForUpdate(version: String, build: String) {
        activateApp()
        let alert = NSAlert()
        alert.messageText = "发现 ZonePilot 新版本"
        alert.informativeText = "最新版本：v\(version) (\(build))\n当前版本：\(versionDisplay)\n\n点击「立即更新」将自动下载最新版本并重启 ZonePilot。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "立即更新")
        alert.addButton(withTitle: "稍后")

        if alert.runModal() == .alertFirstButtonReturn {
            Task { @MainActor [weak self] in
                await self?.installAvailableUpdate()
            }
        }
    }

    private func showInfoAlert(title: String, message: String) {
        activateApp()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private func activateApp() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

private enum UpdaterError: LocalizedError {
    case invalidURL
    case networkError(String)
    case invalidMetadata
    case missingAppBundle
    case unwritableDestination(String)
    case processFailed(String, Int32)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "更新地址无效"
        case .networkError(let detail):
            return detail
        case .invalidMetadata:
            return "无法解析远程版本信息"
        case .missingAppBundle:
            return "下载的更新包中缺少 ZonePilot.app"
        case .unwritableDestination(let path):
            return "没有写入目录 \(path) 的权限"
        case .processFailed(let tool, let code):
            return "\(tool) 执行失败（退出码 \(code)）"
        }
    }
}
