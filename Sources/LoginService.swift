import AppKit
import Darwin
import Foundation
import OSLog
import Security
import ServiceManagement

@MainActor
enum LoginService {
    static let agentPlistName = "com.clockmaster.mac.login.plist"
    static let launchArgument = "--clock-master-login"
    static let menuBarOnlyArgument = "--clock-master-menu-bar-only"
    static var service: SMAppService { .agent(plistName: agentPlistName) }

    // The system can run the agent as soon as it is registered. Skip that login session.
    static var currentSession: String? {
        var session = SecuritySessionId()
        guard SessionGetInfo(callerSecuritySession, &session, nil) == errSecSuccess else { return nil }

        var bootTime = timeval()
        var size = MemoryLayout.size(ofValue: bootTime)
        guard sysctlbyname("kern.boottime", &bootTime, &size, nil, 0) == 0 else { return nil }
        return "\(bootTime.tv_sec).\(bootTime.tv_usec):\(session)"
    }

    static func run(files: SettingsFiles = .standard) async {
        let logger = Logger(subsystem: "com.clockmaster.mac", category: "login")
        let settings: Settings
        do {
            settings = try files.readSettings()
        } catch {
            logger.error("Could not read ZonePilot settings: \(error.localizedDescription, privacy: .public)")
            return
        }

        guard settings.needsLoginService else { return }
        if let currentSession, settings.skipLoginSession == currentSession { return }

        var errors: [String] = []
        for rule in settings.apps where rule.opensAtLogin {
            do {
                if try await AppLauncher.launch(rule, configuredTimeZone: settings.timeZone, activate: false) == .alreadyRunning {
                    errors.append("「\(rule.name)」在 ZonePilot 启动它之前已打开。")
                }
            } catch {
                errors.append("「\(rule.name)」启动失败。\(error.localizedDescription)")
            }
        }

        do {
            try files.writeReport(LoginReport(date: .now, messages: errors))
        } catch {
            logger.error("Could not write the login report: \(error.localizedDescription, privacy: .public)")
        }

        if settings.showClockMasterAtLogin {
            let config = NSWorkspace.OpenConfiguration()
            config.promptsUserIfNeeded = false
            config.activates = false
            config.arguments = [menuBarOnlyArgument]
            do {
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
            } catch {
                logger.error("Could not open ZonePilot: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
