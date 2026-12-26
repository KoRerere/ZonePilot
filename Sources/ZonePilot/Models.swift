import AppKit
import Foundation

struct AppItem: Identifiable, Hashable {
    let path: String
    let name: String
    let bundleId: String?
    let searchCompactName: String
    let searchPinyin: String
    let searchPinyinInitials: String

    var id: String { path }
}

enum SearchMatcher {
    static func compact(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func pinyinInfo(_ text: String) -> (full: String, initials: String) {
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let words = latin.split { !$0.isLetter && !$0.isNumber }
        let full = words.joined()
        let initials = String(words.compactMap { $0.first })
        return (full, initials)
    }

    /// Returns a match score (higher is better), or nil if not matched.
    static func matchScore(query: String, candidates: [String]) -> Int? {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let compactQ = compact(raw)
        guard !compactQ.isEmpty else { return 0 }

        var bestScore: Int? = nil
        for candidate in candidates where !candidate.isEmpty {
            if candidate == compactQ {
                bestScore = max(bestScore ?? 0, 100)
            } else if candidate.hasPrefix(compactQ) {
                bestScore = max(bestScore ?? 0, 80)
            } else if candidate.contains(compactQ) {
                bestScore = max(bestScore ?? 0, 60)
            } else if isSubsequence(compactQ, in: candidate) {
                bestScore = max(bestScore ?? 0, 35)
            } else if compactQ.count >= 4, hasFuzzyTypoMatch(compactQ, in: candidate) {
                bestScore = max(bestScore ?? 0, 20)
            }
        }
        return bestScore
    }

    static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        var nIdx = needle.startIndex
        var hIdx = haystack.startIndex
        while nIdx < needle.endIndex && hIdx < haystack.endIndex {
            if needle[nIdx] == haystack[hIdx] {
                nIdx = needle.index(after: nIdx)
            }
            hIdx = haystack.index(after: hIdx)
        }
        return nIdx == needle.endIndex
    }

    /// Checks whether `needle` matches a prefix/window of `haystack` within edit distance 1 (handles single typos).
    private static func hasFuzzyTypoMatch(_ needle: String, in haystack: String) -> Bool {
        let nChars = Array(needle)
        let hChars = Array(haystack)
        guard hChars.count >= nChars.count - 1 else { return false }
        let prefixLen = min(hChars.count, nChars.count)
        if editDistanceAtMostOne(nChars, Array(hChars[0..<prefixLen])) {
            return true
        }
        if hChars.count > nChars.count {
            let maxStart = min(hChars.count - nChars.count, 16)
            for start in 1...maxStart {
                if editDistanceAtMostOne(nChars, Array(hChars[start..<(start + nChars.count)])) {
                    return true
                }
            }
        }
        return false
    }

    private static func editDistanceAtMostOne(_ a: [Character], _ b: [Character]) -> Bool {
        let lenDiff = abs(a.count - b.count)
        if lenDiff > 1 { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] {
                i += 1
                j += 1
            } else {
                edits += 1
                if edits > 1 { return false }
                if a.count > b.count {
                    i += 1
                } else if b.count > a.count {
                    j += 1
                } else {
                    i += 1
                    j += 1
                }
            }
        }
        return edits + (a.count - i) + (b.count - j) <= 1
    }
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
