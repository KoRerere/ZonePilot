import AppKit
import Foundation

enum RelaunchError: LocalizedError {
    case invalidTimeZone(String)
    case missingBundleInfo(String)
    case quitTimedOut(String)
    case quitCanceled(String)
    case didNotStart(String)
    case envNotFound(String, Int32, String)

    var errorDescription: String? {
        switch self {
        case .invalidTimeZone(let tz):
            return "未知时区：\(tz)"
        case .missingBundleInfo(let appName):
            return "\(appName) 缺少可执行文件或 Bundle ID"
        case .quitTimedOut(let appName):
            return "\(appName) 在 30 秒内未退出（可能存在未保存的确认弹窗）"
        case .quitCanceled(let appName):
            return "已取消退出 \(appName)"
        case .didNotStart(let appName):
            return "\(appName) 未能成功启动"
        case .envNotFound(let appName, let pid, let tz):
            return "\(appName) 已启动（PID \(pid)），但环境变量中未检测到 TZ=\(tz)"
        }
    }
}

struct RelaunchResult {
    let pid: Int32
    let verified: Bool
}

enum RelaunchService {
    private static let quitTimeout: TimeInterval = 30
    private static let canceledGrace: TimeInterval = 5
    private static let launchTimeout: TimeInterval = 10

    static func isValidTimeZone(_ tz: String) -> Bool {
        guard !tz.isEmpty, !tz.split(separator: "/").contains("..") else { return false }
        var isDir: ObjCBool = false
        let path = "/usr/share/zoneinfo/\(tz)"
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }

    private static func runProcess(_ launchPath: String, arguments: [String]) -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return (
            process.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private static func mainPid(forExecutable executable: String) -> Int32? {
        let res = runProcess("/bin/ps", arguments: ["-ww", "-Ao", "pid=,comm="])
        for line in res.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let spaceIdx = trimmed.firstIndex(of: " ") else { continue }
            let pidStr = String(trimmed[..<spaceIdx])
            let comm = String(trimmed[trimmed.index(after: spaceIdx)...])
            if comm == executable, let pid = Int32(pidStr) {
                return pid
            }
        }
        return nil
    }

    private static func waitUntil<T>(
        timeout: TimeInterval,
        probe: () -> T,
        done: (T) -> Bool
    ) async -> T {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let val = probe()
            if done(val) || Date() >= deadline {
                return val
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }

    static func relaunchWithTimeZone(
        appPath: String,
        tz: String,
        onProgress: @escaping @Sendable (String) -> Void,
        confirmQuit: @escaping @Sendable () async -> Bool
    ) async throws -> RelaunchResult? {
        let appName = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
        guard isValidTimeZone(tz) else {
            throw RelaunchError.invalidTimeZone(tz)
        }

        let resolvedPath = URL(fileURLWithPath: appPath).resolvingSymlinksInPath().path
        guard let bundle = Bundle(path: resolvedPath),
              let executable = bundle.executablePath,
              let bundleId = bundle.bundleIdentifier else {
            throw RelaunchError.missingBundleInfo(appName)
        }

        if let runningPid = mainPid(forExecutable: executable) {
            let confirmed = await confirmQuit()
            if !confirmed { return nil }

            onProgress("正在退出 \(appName)…")
            var quitDeadline = Date().addingTimeInterval(quitTimeout)
            var failureError: RelaunchError = .quitTimedOut(appName)

            let scriptRes = runProcess("/usr/bin/osascript", arguments: [
                "-e", "on run argv",
                "-e", "tell application id (item 1 of argv) to quit",
                "-e", "end run",
                bundleId
            ])

            if scriptRes.status != 0 {
                if scriptRes.stderr.contains("(-128)") {
                    quitDeadline = min(quitDeadline, Date().addingTimeInterval(canceledGrace))
                    failureError = .quitCanceled(appName)
                } else {
                    kill(runningPid, SIGTERM)
                }
            }

            let remainingTimeout = max(0.5, quitDeadline.timeIntervalSinceNow)
            let stillRunning = await waitUntil(
                timeout: remainingTimeout,
                probe: { mainPid(forExecutable: executable) },
                done: { $0 == nil }
            )
            if stillRunning != nil {
                throw failureError
            }
        }

        onProgress("正在以时区 \(tz) 启动 \(appName)…")
        _ = runProcess("/usr/bin/open", arguments: [
            "-n",
            "--env", "TZ=\(tz)",
            "--env", "__XPC_TZ=\(tz)",
            appPath
        ])

        guard let pid = await waitUntil(
            timeout: launchTimeout,
            probe: { mainPid(forExecutable: executable) },
            done: { $0 != nil }
        ) else {
            throw RelaunchError.didNotStart(appName)
        }

        let withEnv = runProcess("/bin/ps", arguments: ["-E", "-ww", "-o", "command=", "-p", "\(pid)"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutEnv = runProcess("/bin/ps", arguments: ["-ww", "-o", "command=", "-p", "\(pid)"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        if withEnv == withoutEnv {
            return RelaunchResult(pid: pid, verified: false)
        }
        let tokens = withEnv.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if !tokens.contains("TZ=\(tz)") {
            throw RelaunchError.envNotFound(appName, pid, tz)
        }
        return RelaunchResult(pid: pid, verified: true)
    }
}
