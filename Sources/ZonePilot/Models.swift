import AppKit
import Foundation

struct AppItem: Identifiable, Hashable {
    let path: String
    let name: String
    let bundleId: String?

    var id: String { path }
}

struct AppRecord: Codable, Equatable {
    var opens: Int
    var timeZone: String?
}

struct PersistedState: Codable {
    var records: [String: AppRecord] = [:]
    var pinnedPaths: [String] = []
    var defaultTimeZone: String? = nil // nil means follow system timezone
    var lastUpdateCheckDate: String? = nil // yyyy-MM-dd
    var customGitHubRepo: String? = nil // owner/repo override
}

struct TimeZoneInfo: Identifiable, Hashable {
    let id: String
    let city: String
    let offset: String
    let localTime: String
}

enum TimeZoneHelper {
    static func systemTimeZone() -> String {
        TimeZone.current.identifier
    }

    static let allIdentifiers: [String] = {
        var set = Set(TimeZone.knownTimeZoneIdentifiers)
        set.insert("UTC")
        set.insert(systemTimeZone())
        return set.sorted()
    }()

    static let validSet: Set<String> = Set(allIdentifiers)

    private static let tzToCountryCode: [String: String] = {
        var map: [String: String] = [:]
        if let content = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) {
            for line in content.split(separator: "\n") {
                if line.hasPrefix("#") || line.isEmpty { continue }
                let cols = line.split(separator: "\t")
                if cols.count >= 3 {
                    let code = String(cols[0])
                    let tz = String(cols[2])
                    map[tz] = code
                }
            }
        }
        return map
    }()

    static func flag(for tzId: String) -> String {
        guard let code = tzToCountryCode[tzId], code.count == 2 else {
            return "🌐"
        }
        let base: UInt32 = 127397 // 0x1F1E6 - 'A' (65)
        var scalars = String.UnicodeScalarView()
        for scalar in code.uppercased().unicodeScalars {
            guard scalar.value >= 65 && scalar.value <= 90,
                  let regional = UnicodeScalar(base + scalar.value) else {
                return "🌐"
            }
            scalars.append(regional)
        }
        return String(scalars)
    }

    static func cityName(_ tzId: String) -> String {
        let last = tzId.split(separator: "/").last.map(String.init) ?? tzId
        return last.replacingOccurrences(of: "_", with: " ")
    }

    static func utcOffset(_ tzId: String, at date: Date = Date()) -> String {
        guard let tz = TimeZone(identifier: tzId) else { return "" }
        let seconds = tz.secondsFromGMT(for: date)
        if seconds == 0 { return "GMT" }
        let sign = seconds >= 0 ? "+" : "-"
        let absSeconds = abs(seconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        if minutes == 0 {
            return "GMT\(sign)\(hours)"
        }
        return String(format: "GMT%@%d:%02d", sign, hours, minutes)
    }

    static func localTime(_ tzId: String, at date: Date = Date()) -> String {
        guard let tz = TimeZone(identifier: tzId) else { return "--:--" }
        let formatter = DateFormatter()
        formatter.timeZone = tz
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func buildTimeZoneList(at date: Date = Date()) -> [TimeZoneInfo] {
        allIdentifiers.map { id in
            TimeZoneInfo(
                id: id,
                city: cityName(id),
                offset: utcOffset(id, at: date),
                localTime: localTime(id, at: date)
            )
        }
    }

    static let quickDefaultPresets: [(label: String, id: String)] = [
        ("上海 / 北京 (Asia/Shanghai)", "Asia/Shanghai"),
        ("东京 (Asia/Tokyo)", "Asia/Tokyo"),
        ("新加坡 (Asia/Singapore)", "Asia/Singapore"),
        ("洛杉矶 (America/Los_Angeles)", "America/Los_Angeles"),
        ("纽约 (America/New_York)", "America/New_York"),
        ("伦敦 (Europe/London)", "Europe/London"),
        ("协调世界时 (UTC)", "UTC")
    ]
}
