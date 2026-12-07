import AppKit
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class ZonePilotModel: ObservableObject {
    @Published private(set) var settings = Settings()
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    @Published private(set) var loginReport: LoginReport?
    @Published var message: String?
    @Published private(set) var canEdit = true
    @Published private(set) var restartingBundleIDs: Set<String> = []

    private let files: SettingsFiles
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var recentAutoRelaunches: [String: Date] = [:]
    private var activeAutoRelaunches: Set<String> = []

    init(files: SettingsFiles = .standard) {
        self.files = files
        do {
            settings = try files.readSettings(migrateLegacy: true)
        } catch {
            canEdit = false
            message = "无法读取 ZonePilot 的设置。\(error.localizedDescription)"
        }
        refreshLoginStatus()
    }

    func setTimeZone(_ identifier: String) -> Bool {
        guard TimeZone(identifier: identifier) != nil else { return false }
        guard settings.timeZoneID != identifier else { return true }
        var updated = settings
        updated.timeZoneID = identifier
        return save(updated)
    }

    func setAppUseConfiguredTimeZone(_ enabled: Bool, for id: AppRule.ID) {
        update(id) { $0.usesConfiguredTimeZone = enabled }
    }

    func setAppUseConfiguredTimeZone(_ enabled: Bool, for application: InstalledApplication) {
        var updated = settings
        if let index = updated.apps.firstIndex(where: { $0.bundleIdentifier == application.id }) {
            if updated.apps[index].path != application.url.path {
                updated.apps[index].path = application.url.path
                updated.apps[index].name = application.name
                updated.apps[index].bookmark = try? application.url.bookmarkData(options: .minimalBookmark)
            }
            updated.apps[index].usesConfiguredTimeZone = enabled
        } else {
            guard enabled else { return }
            updated.apps.append(AppRule(application: application))
        }
        _ = save(updated)
    }

    func openWithConfiguredTimeZone(_ rule: AppRule) async -> Bool {
        let timeZone = settings.timeZone
        do {
            switch try await AppLauncher.launch(rule, configuredTimeZone: timeZone, activate: true) {
            case .opened:
                return true
            case .alreadyRunning:
                message = "「\(rule.name)」正在运行。请先按 ⌘Q 退出，再从 ZonePilot 打开。"
            }
        } catch {
            message = "无法打开「\(rule.name)」。\(error.localizedDescription)"
        }
        return false
    }

    func setShowAtLogin(_ enabled: Bool) {
        var updated = settings
        updated.showClockMasterAtLogin = enabled
        _ = save(updated)
    }

    func setAutoRelaunchEnabled(_ enabled: Bool) {
        var updated = settings
        updated.autoRelaunchEnabled = enabled
        _ = save(updated)
    }

    func setAutoCheckUpdates(_ enabled: Bool) {
        var updated = settings
        updated.autoCheckUpdates = enabled
        _ = save(updated)
    }

    func refreshLoginStatus() {
        loginStatus = LoginService.service.status
        loginReport = files.readReport()
    }

    func reload() {
        do {
            settings = try files.readSettings(migrateLegacy: false)
            canEdit = true
            message = nil
        } catch {
            canEdit = false
            message = "无法读取 ZonePilot 的设置。\(error.localizedDescription)"
        }
        refreshLoginStatus()
    }

    func retryLoginService() {
        if settings.needsLoginService {
            var updated = settings
            updated.skipLoginSession = LoginService.currentSession
            guard save(updated) else { return }
        }
        reconcileLoginService()
    }

    func openLoginSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    var enabledApps: [AppRule] {
        settings.apps.filter(\.usesConfiguredTimeZone)
    }

    func runningEnabledApps() -> [AppRule] {
        enabledApps.filter { rule in
            NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleIdentifier)
                .contains { !$0.isTerminated }
        }
    }

    func startMonitoringLaunches() {
        guard launchObserver == nil else { return }
        let center = NSWorkspace.shared.notificationCenter

        launchObserver = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            Task { @MainActor [weak self] in
                self?.handleAppLaunched(app)
            }
        }

        terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            Task { @MainActor in
                AppLauncher.noteTerminated(app)
            }
        }
    }

    func stopMonitoringLaunches() {
        let center = NSWorkspace.shared.notificationCenter
        if let launchObserver {
            center.removeObserver(launchObserver)
            self.launchObserver = nil
        }
        if let terminateObserver {
            center.removeObserver(terminateObserver)
            self.terminateObserver = nil
        }
    }

    @discardableResult
    func restartApp(_ rule: AppRule) async -> Bool {
        message = nil
        let bundleID = rule.bundleIdentifier
        restartingBundleIDs.insert(bundleID)
        activeAutoRelaunches.insert(bundleID)
        recentAutoRelaunches[bundleID] = Date()
        defer {
            restartingBundleIDs.remove(bundleID)
            activeAutoRelaunches.remove(bundleID)
        }

        do {
            let relaunched = try await AppLauncher.terminateAndLaunch(
                rule,
                configuredTimeZone: settings.timeZone,
                activate: true
            )
            if !relaunched {
                message = "「\(rule.name)」未能自动退出，请先保存并手动退出后重试。"
            }
            return relaunched
        } catch {
            message = "无法重启「\(rule.name)」。\(error.localizedDescription)"
            return false
        }
    }

    func restartApps(_ rules: [AppRule]) async {
        message = nil
        let timeZone = settings.timeZone
        var failedNames: [String] = []
        let shouldActivate = rules.count == 1

        for rule in rules {
            restartingBundleIDs.insert(rule.bundleIdentifier)
            activeAutoRelaunches.insert(rule.bundleIdentifier)
            recentAutoRelaunches[rule.bundleIdentifier] = Date()
            defer {
                restartingBundleIDs.remove(rule.bundleIdentifier)
                activeAutoRelaunches.remove(rule.bundleIdentifier)
            }

            do {
                let relaunched = try await AppLauncher.terminateAndLaunch(
                    rule,
                    configuredTimeZone: timeZone,
                    activate: shouldActivate
                )
                if !relaunched {
                    failedNames.append(rule.name)
                }
            } catch {
                failedNames.append(rule.name)
            }
        }

        if !failedNames.isEmpty {
            message = "以下应用未能自动重启，请先保存并退出后重试：\(failedNames.joined(separator: "、"))"
        }
    }

    private func handleAppLaunched(_ app: NSRunningApplication) {
        guard app.activationPolicy != .prohibited,
              let bundleID = app.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier,
              automaticRelaunchRule(for: bundleID) != nil,
              !activeAutoRelaunches.contains(bundleID),
              !AppLauncher.isManagedLaunch(app)
        else {
            return
        }

        // Never kill an app that already has another running instance (e.g. helper / sub-process / multi-process startup).
        let runningInstances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated }
        if runningInstances.contains(where: { AppLauncher.isManagedLaunch($0) || $0.processIdentifier != app.processIdentifier }) {
            return
        }

        if let lastAttempt = recentAutoRelaunches[bundleID], Date().timeIntervalSince(lastAttempt) < 30 {
            return
        }

        activeAutoRelaunches.insert(bundleID)
        recentAutoRelaunches[bundleID] = Date()

        Task { @MainActor [weak self] in
            defer { self?.activeAutoRelaunches.remove(bundleID) }
            // Give the freshly launched process a brief moment so termination succeeds cleanly.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self,
                  !app.isTerminated,
                  !AppLauncher.isManagedLaunch(app),
                  let rule = self.automaticRelaunchRule(for: bundleID) else { return }
            do {
                _ = try await AppLauncher.terminateAndLaunch(
                    rule,
                    configuredTimeZone: self.settings.timeZone,
                    activate: true,
                    automaticallyReplacing: app
                )
            } catch {
                self.message = "自动按设定时区重拉「\(rule.name)」失败。\(error.localizedDescription)"
            }
        }
    }

    private func automaticRelaunchRule(for bundleID: String) -> AppRule? {
        guard canEdit, settings.autoRelaunchEnabled else { return nil }
        return enabledApps.first { $0.bundleIdentifier == bundleID && $0.allowsAutomaticRelaunch }
    }

    private func update(_ id: AppRule.ID, change: (inout AppRule) -> Void) {
        var updated = settings
        guard let index = updated.apps.firstIndex(where: { $0.id == id }) else { return }
        change(&updated.apps[index])
        _ = save(updated)
    }

    @discardableResult
    private func save(_ newSettings: Settings) -> Bool {
        guard canEdit else { return false }
        var updated = newSettings
        let loginServiceChanged = settings.needsLoginService != updated.needsLoginService
        if loginServiceChanged {
            updated.skipLoginSession = updated.needsLoginService ? LoginService.currentSession : nil
        }
        do {
            try files.writeSettings(updated)
            settings = updated
        } catch {
            message = "无法保存设置。\(error.localizedDescription)"
            return false
        }
        if loginServiceChanged { reconcileLoginService() }
        return true
    }

    private func reconcileLoginService() {
        let service = LoginService.service
        defer { refreshLoginStatus() }
        do {
            if settings.needsLoginService {
                if service.status == .notRegistered || service.status == .notFound {
                    try service.register()
                }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            if service.status == .requiresApproval && settings.needsLoginService { return }
            message = "无法更新登录自启。\(error.localizedDescription)"
        }
    }
}
