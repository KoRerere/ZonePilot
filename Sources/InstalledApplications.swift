import Foundation

struct InstalledApplication: Identifiable, Sendable {
    let url: URL
    let name: String
    let id: String

    init?(at url: URL) {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url),
              let identifier = bundle.bundleIdentifier,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }

        self.url = url
        id = identifier
        name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
    }

    static func scan(extraURLs: [URL]) -> [Self] {
        let manager = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true)
        ]
        var seen: Set<String> = []
        var results: [Self] = []
        for root in roots {
            guard let contents = manager.enumerator(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in contents where url.pathExtension.lowercased() == "app" {
                contents.skipDescendants()
                guard let application = Self(at: url),
                      application.id != Bundle.main.bundleIdentifier,
                      seen.insert(application.id).inserted else { continue }
                results.append(application)
            }
        }
        for url in extraURLs {
            guard let application = Self(at: url),
                  application.id != Bundle.main.bundleIdentifier,
                  seen.insert(application.id).inserted else { continue }
            results.append(application)
        }
        return results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            name.localizedStandardContains(term)
                || url.deletingPathExtension().lastPathComponent.localizedStandardContains(term)
                || id.localizedStandardContains(term)
        }
    }
}
