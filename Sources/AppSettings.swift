import AppKit
import Foundation

struct AppRule: Codable, Identifiable {
    let id: UUID
    var name: String
    var path: String
    var bundleIdentifier: String
    var bookmark: Data?
    var opensAtLogin: Bool
    var usesConfiguredTimeZone = true

    var allowsAutomaticRelaunch: Bool {
        // Let WeCom finish its own startup without ZonePilot sending it a quit request.
        bundleIdentifier != "com.tencent.WeWorkMac"
    }

    init(application: InstalledApplication) {
        id = UUID()
        name = application.name
        path = application.url.path
        bundleIdentifier = application.id
        bookmark = try? application.url.bookmarkData(options: .minimalBookmark)
        opensAtLogin = false
    }

    func resolvedURL() -> URL? {
        if let bookmark {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), matchesBundle(at: url) {
                return url
            }
        }

        let originalURL = URL(fileURLWithPath: path, isDirectory: true)
        return matchesBundle(at: originalURL) ? originalURL : nil
    }

    private func matchesBundle(at url: URL) -> Bool {
        url.pathExtension.lowercased() == "app"
            && Bundle(url: url)?.bundleIdentifier == bundleIdentifier
            && FileManager.default.fileExists(atPath: url.path)
    }
}

extension AppRule {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        path = try values.decode(String.self, forKey: .path)
        bundleIdentifier = try values.decode(String.self, forKey: .bundleIdentifier)
        bookmark = try values.decodeIfPresent(Data.self, forKey: .bookmark)
        opensAtLogin = try values.decode(Bool.self, forKey: .opensAtLogin)
        usesConfiguredTimeZone = try values.decodeIfPresent(Bool.self, forKey: .usesConfiguredTimeZone) ?? true
    }
}

struct Settings: Codable {
    var apps: [AppRule] = []
    var showClockMasterAtLogin = false
    var autoRelaunchEnabled = true
    var autoCheckUpdates = true
    var skipLoginSession: String?
    var timeZoneID = TimeZone.current.identifier

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    var needsLoginService: Bool {
        showClockMasterAtLogin || apps.contains(where: \.opensAtLogin)
    }
}

extension Settings {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        apps = try values.decode([AppRule].self, forKey: .apps)
        showClockMasterAtLogin = try values.decode(Bool.self, forKey: .showClockMasterAtLogin)
        autoRelaunchEnabled = try values.decodeIfPresent(Bool.self, forKey: .autoRelaunchEnabled) ?? true
        autoCheckUpdates = try values.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        skipLoginSession = try values.decodeIfPresent(String.self, forKey: .skipLoginSession)

        if let savedZone = try values.decodeIfPresent(String.self, forKey: .timeZoneID) {
            timeZoneID = savedZone
        } else {
            let legacyAppZones = try values.decode([LegacyAppZone].self, forKey: .apps)
            timeZoneID = legacyAppZones.lazy
                .compactMap(\.timeZoneID)
                .first { TimeZone(identifier: $0) != nil } ?? TimeZone.current.identifier
        }
    }

    private struct LegacyAppZone: Decodable {
        let timeZoneID: String?
    }
}

struct LoginReport: Codable {
    let date: Date
    let messages: [String]
}

struct SettingsFiles {
    let directory: URL

    static var standard: SettingsFiles {
        let support = URL.applicationSupportDirectory
        return SettingsFiles(directory: support.appendingPathComponent("Clock Master", isDirectory: true))
    }

    private var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    private var reportURL: URL { directory.appendingPathComponent("login-report.json") }

    func readSettings(migrateLegacy: Bool = false) throws -> Settings {
        let data: Data
        do {
            data = try Data(contentsOf: settingsURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Settings()
        }

        let decoder = JSONDecoder()
        let settings = try decoder.decode(Settings.self, from: data)
        if migrateLegacy, try decoder.decode(StoredTimeZone.self, from: data).timeZoneID == nil {
            try writeSettings(settings)
        }
        return settings
    }

    private struct StoredTimeZone: Decodable {
        let timeZoneID: String?
    }

    func writeSettings(_ settings: Settings) throws {
        try write(settings, to: settingsURL)
    }

    func readReport() -> LoginReport? {
        guard let data = try? Data(contentsOf: reportURL) else { return nil }
        return try? JSONDecoder().decode(LoginReport.self, from: data)
    }

    func writeReport(_ report: LoginReport) throws {
        try write(report, to: reportURL)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

enum AppLaunchError: LocalizedError {
    case missingApp(String)

    var errorDescription: String? {
        switch self {
        case .missingApp(let name):
            "找不到「\(name)」。请移除这条配置，再添加应用当前位置的副本。"
        }
    }
}

enum AppLaunchResult {
    case opened
    case alreadyRunning
}

@MainActor
enum AppLauncher {
    private static var inFlightBundleIDs: Set<String> = []
    private static var managedPIDs: Set<pid_t> = []
    private static var recentManagedLaunches: [String: Date] = [:]

    static func isManagedLaunch(_ app: NSRunningApplication) -> Bool {
        if managedPIDs.contains(app.processIdentifier) {
            return true
        }
        if let bundleID = app.bundleIdentifier {
            if inFlightBundleIDs.contains(bundleID) {
                managedPIDs.insert(app.processIdentifier)
                return true
            }
            if let date = recentManagedLaunches[bundleID], Date().timeIntervalSince(date) < 15 {
                managedPIDs.insert(app.processIdentifier)
                return true
            }
        }
        return false
    }

    static func noteTerminated(_ app: NSRunningApplication) {
        managedPIDs.remove(app.processIdentifier)
    }

    static func launch(_ rule: AppRule, configuredTimeZone: TimeZone, activate: Bool) async throws -> AppLaunchResult {
        guard let url = rule.resolvedURL() else { throw AppLaunchError.missingApp(rule.name) }

        let workspace = NSWorkspace.shared
        let existing = NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleIdentifier)
            .filter { !$0.isTerminated }
        guard existing.isEmpty else { return .alreadyRunning }

        let configuration = NSWorkspace.OpenConfiguration()
        if rule.usesConfiguredTimeZone {
            configuration.environment = ["TZ": configuredTimeZone.identifier]
            inFlightBundleIDs.insert(rule.bundleIdentifier)
            recentManagedLaunches[rule.bundleIdentifier] = Date()
        }
        defer {
            inFlightBundleIDs.remove(rule.bundleIdentifier)
        }

        configuration.activates = activate
        configuration.allowsRunningApplicationSubstitution = false
        configuration.promptsUserIfNeeded = activate

        let start = Date()
        let app = try await workspace.openApplication(at: url, configuration: configuration)
        if rule.usesConfiguredTimeZone {
            managedPIDs.insert(app.processIdentifier)
            recentManagedLaunches[rule.bundleIdentifier] = Date()
        }
        if let launchDate = app.launchDate, launchDate < start {
            return .alreadyRunning
        }
        return .opened
    }

    static func terminateAndLaunch(
        _ rule: AppRule,
        configuredTimeZone: TimeZone,
        activate: Bool,
        automaticallyReplacing expectedProcess: NSRunningApplication? = nil
    ) async throws -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleIdentifier)
            .filter { !$0.isTerminated }

        if let expectedProcess {
            guard rule.allowsAutomaticRelaunch,
                  !expectedProcess.isTerminated,
                  running.count == 1,
                  running.first?.processIdentifier == expectedProcess.processIdentifier else { return false }
        }

        for app in running {
            app.terminate()
        }

        if !running.isEmpty {
            let deadline = Date().addingTimeInterval(3.5)
            while Date() < deadline {
                let stillRunning = NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleIdentifier)
                    .contains { !$0.isTerminated }
                if !stillRunning { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }

            let stillRunning = NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleIdentifier)
                .contains { !$0.isTerminated }
            if stillRunning {
                return false
            }

            // Wait briefly for LaunchServices, single-instance locks, and helper processes to finish cleaning up.
            try? await Task.sleep(nanoseconds: 600_000_000)
        }

        _ = try await launch(rule, configuredTimeZone: configuredTimeZone, activate: activate)
        return true
    }
}
