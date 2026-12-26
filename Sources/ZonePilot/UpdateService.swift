import Foundation

struct ReleaseInfo: Equatable {
    let version: String
    let tagName: String
    let htmlURL: URL
    let downloadURL: URL?
    let notes: String
}

enum UpdateCheckOutcome {
    case upToDate(current: String)
    case updateAvailable(current: String, release: ReleaseInfo)
    case repoNotConfigured
}

enum UpdateError: LocalizedError {
    case invalidRepo(String)
    case networkFailed(String)
    case invalidResponse
    case downloadFailed(String)
    case extractFailed(String)
    case appBundleNotFound

    var errorDescription: String? {
        switch self {
        case .invalidRepo(let repo):
            return "GitHub 仓库格式不正确（应为 用户名/仓库名）：\(repo)"
        case .networkFailed(let detail):
            return "网络请求失败：\(detail)"
        case .invalidResponse:
            return "无法解析 GitHub Release 数据（请确认仓库已发布至少一个 Release）"
        case .downloadFailed(let detail):
            return "下载更新包失败：\(detail)"
        case .extractFailed(let detail):
            return "解压更新包失败：\(detail)"
        case .appBundleNotFound:
            return "更新包中未找到有效的 ZonePilot.app"
        }
    }
}

enum UpdateService {
    /// 默认 GitHub 仓库（格式：owner/repo）。也可以在 Info.plist 的 ZonePilotGitHubRepo 中配置。
    static let defaultGitHubRepo: String = "KoRerere/ZonePilot"

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    static func configuredRepo(override: String? = nil) -> String {
        if let override = override?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return override
        }
        if let plistRepo = (Bundle.main.infoDictionary?["ZonePilotGitHubRepo"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !plistRepo.isEmpty {
            return plistRepo
        }
        return defaultGitHubRepo.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func todayDateString(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    /// Returns true if `latest` is strictly newer than `current` (e.g. 1.2.0 > 1.1.9).
    static func isNewerVersion(_ latest: String, than current: String) -> Bool {
        let lParts = normalizeVersion(latest).split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let cParts = normalizeVersion(current).split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let count = max(lParts.count, cParts.count)
        for i in 0..<count {
            let l = i < lParts.count ? lParts[i] : 0
            let c = i < cParts.count ? cParts[i] : 0
            if l != c { return l > c }
        }
        return false
    }

    private struct GitHubReleaseResponse: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let html_url: String
        let body: String?
        let assets: [Asset]?
    }

    static func checkLatestRelease(repo: String) async throws -> UpdateCheckOutcome {
        let trimmed = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .repoNotConfigured
        }
        let parts = trimmed.split(separator: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw UpdateError.invalidRepo(trimmed)
        }

        guard let url = URL(string: "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases/latest") else {
            throw UpdateError.invalidRepo(trimmed)
        }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ZonePilot/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw UpdateError.networkFailed(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        if http.statusCode == 404 {
            throw UpdateError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw UpdateError.networkFailed("HTTP \(http.statusCode)")
        }

        guard let decoded = try? JSONDecoder().decode(GitHubReleaseResponse.self, from: data),
              let htmlURL = URL(string: decoded.html_url) else {
            throw UpdateError.invalidResponse
        }

        let latestVersion = normalizeVersion(decoded.tag_name)
        let current = currentVersion

        if isNewerVersion(latestVersion, than: current) {
            let preferredAsset = decoded.assets?.first(where: {
                $0.name.lowercased().hasSuffix(".zip")
            }) ?? decoded.assets?.first(where: {
                $0.name.lowercased().hasSuffix(".dmg")
            })
            let downloadURL = preferredAsset.flatMap { URL(string: $0.browser_download_url) }
            let release = ReleaseInfo(
                version: latestVersion,
                tagName: decoded.tag_name,
                htmlURL: htmlURL,
                downloadURL: downloadURL,
                notes: (decoded.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            )
            return .updateAvailable(current: current, release: release)
        }

        return .upToDate(current: current)
    }

    /// Downloads the release .zip in-app, extracts the new .app, and launches a detached helper
    /// that waits for this process to exit, swaps the app bundle in place, and relaunches it.
    static func downloadAndInstall(
        release: ReleaseInfo,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws {
        guard let downloadURL = release.downloadURL,
              downloadURL.pathExtension.lowercased() == "zip" else {
            throw UpdateError.downloadFailed("当前 Release 未附带 .zip 自动更新包")
        }

        onProgress("正在下载 v\(release.version) 更新包…")

        var request = URLRequest(url: downloadURL, timeoutInterval: 60)
        request.setValue("ZonePilot/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let tempFileURL: URL
        let response: URLResponse
        do {
            (tempFileURL, response) = try await URLSession.shared.download(for: request)
        } catch {
            throw UpdateError.downloadFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw UpdateError.downloadFailed("HTTP \(http.statusCode)")
        }

        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("ZonePilotUpdate-\(UUID().uuidString)", isDirectory: true)
        let zipPath = workDir.appendingPathComponent("update.zip")
        let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)

        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try fm.moveItem(at: tempFileURL, to: zipPath)

        onProgress("正在解压并准备安装 v\(release.version)…")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipPath.path, extractDir.path]
        let errPipe = Pipe()
        ditto.standardError = errPipe
        try ditto.run()
        ditto.waitUntilExit()

        guard ditto.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw UpdateError.extractFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Locate extracted ZonePilot.app
        let extractedItems = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)) ?? []
        guard let newAppURL = extractedItems.first(where: { $0.pathExtension.lowercased() == "app" }),
              fm.fileExists(atPath: newAppURL.appendingPathComponent("Contents/MacOS/ZonePilot").path) else {
            throw UpdateError.appBundleNotFound
        }

        let targetAppPath = Bundle.main.bundlePath
        let currentPID = ProcessInfo.processInfo.processIdentifier

        // Detached shell script: wait for current PID -> replace bundle -> clear quarantine -> relaunch -> cleanup
        let script = """
        OLD_PID="$1"
        NEW_APP="$2"
        TARGET_APP="$3"
        WORK_DIR="$4"

        for _ in $(seq 1 50); do
          kill -0 "$OLD_PID" 2>/dev/null || break
          sleep 0.2
        done

        BACKUP_APP="${TARGET_APP}.old.$$"
        if mv "$TARGET_APP" "$BACKUP_APP" 2>/dev/null; then
          if mv "$NEW_APP" "$TARGET_APP" 2>/dev/null; then
            rm -rf "$BACKUP_APP"
          else
            mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
          fi
        else
          rm -rf "$TARGET_APP" && mv "$NEW_APP" "$TARGET_APP"
        fi

        xattr -cr "$TARGET_APP" 2>/dev/null || true
        /usr/bin/open -n "$TARGET_APP"
        rm -rf "$WORK_DIR"
        """

        onProgress("正在安装 v\(release.version) 并自动重启…")

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "zonepilot-updater", "\(currentPID)", newAppURL.path, targetAppPath, workDir.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }
}
