import Foundation
import SwiftUI

enum TimeZoneClock {
    static func timeString(_ date: Date, in zone: TimeZone, showSeconds: Bool = false) -> String {
        let format: Date.FormatString = showSeconds
            ? "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)"
            : "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)"
        return date.formatted(.verbatim(format, locale: Locale(identifier: "zh-Hans"),
                                        timeZone: zone, calendar: Calendar(identifier: .gregorian)))
    }
}

struct ZoneChoice: Identifiable {
    let zone: TimeZone
    let title: String
    let searchText: String

    var id: String { zone.identifier }

    init(_ zone: TimeZone) {
        self.zone = zone
        let city = Self.cities[zone.identifier]
        let place = zone.identifier.split(separator: "/").last.map(String.init) ?? zone.identifier
        title = city ?? place.replacingOccurrences(of: "_", with: " ")
        let localized = zone.localizedName(for: .generic, locale: Locale(identifier: "zh-Hans")) ?? ""
        let aliases = Self.aliases[zone.identifier] ?? ""
        searchText = "\(title) \(zone.identifier.replacingOccurrences(of: "_", with: " ")) \(localized) \(aliases)"
    }

    static let popularIDs = [
        "Asia/Shanghai", "Asia/Hong_Kong", "Asia/Taipei", "Asia/Tokyo", "Asia/Seoul",
        "Asia/Singapore", "America/Los_Angeles", "America/New_York", "Europe/London",
        "Europe/Paris", "Australia/Sydney", "GMT"
    ]

    static let all: [Self] = (Set(TimeZone.knownTimeZoneIdentifiers).union(popularIDs))
        .sorted()
        .compactMap { TimeZone(identifier: $0).map(Self.init) }

    static func forQuery(_ query: String) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return all.filter { choice in
            terms.allSatisfy { term in
                choice.searchText.localizedStandardContains(term)
                    || choice.id.localizedStandardContains(term)
            }
        }
    }

    func offset(at date: Date) -> String {
        Self.offset(for: zone, at: date)
    }

    static func offset(for zone: TimeZone, at date: Date) -> String {
        let minutes = zone.secondsFromGMT(for: date) / 60
        let sign = minutes < 0 ? "−" : "+"
        let magnitude = abs(minutes)
        return "UTC\(sign)\(String(format: "%02d:%02d", magnitude / 60, magnitude % 60))"
    }

    private static let aliases: [String: String] = [
        "Asia/Shanghai": "北京时间 中国 Beijing China",
        "America/Los_Angeles": "美国西部 太平洋时间 US Pacific PST PDT",
        "America/New_York": "美国东部 美东时间 US Eastern EST EDT",
        "GMT": "UTC 世界标准时间 伦敦 格林威治"
    ]

    private static let cities: [String: String] = [
        "GMT": "协调世界时",
        "Asia/Shanghai": "北京 / 上海", "Asia/Urumqi": "乌鲁木齐",
        "Asia/Hong_Kong": "香港", "Asia/Macau": "澳门", "Asia/Taipei": "台北",
        "Asia/Tokyo": "东京", "Asia/Seoul": "首尔", "Asia/Singapore": "新加坡",
        "Asia/Bangkok": "曼谷", "Asia/Ho_Chi_Minh": "胡志明市", "Asia/Saigon": "胡志明市",
        "Asia/Kuala_Lumpur": "吉隆坡", "Asia/Jakarta": "雅加达", "Asia/Manila": "马尼拉",
        "Asia/Kolkata": "加尔各答", "Asia/Calcutta": "加尔各答", "Asia/Dubai": "迪拜",
        "Europe/London": "伦敦", "Europe/Paris": "巴黎", "Europe/Berlin": "柏林",
        "Europe/Rome": "罗马", "Europe/Madrid": "马德里", "Europe/Amsterdam": "阿姆斯特丹",
        "Europe/Zurich": "苏黎世", "Europe/Stockholm": "斯德哥尔摩",
        "Europe/Moscow": "莫斯科", "Europe/Istanbul": "伊斯坦布尔",
        "America/Los_Angeles": "洛杉矶", "America/Denver": "丹佛",
        "America/Chicago": "芝加哥", "America/New_York": "纽约", "America/Phoenix": "凤凰城",
        "America/Anchorage": "安克雷奇", "America/Vancouver": "温哥华", "America/Toronto": "多伦多",
        "America/Mexico_City": "墨西哥城", "America/Sao_Paulo": "圣保罗",
        "Australia/Sydney": "悉尼", "Australia/Melbourne": "墨尔本",
        "Australia/Brisbane": "布里斯班", "Australia/Perth": "珀斯", "Pacific/Auckland": "奥克兰",
        "Pacific/Honolulu": "檀香山", "Africa/Cairo": "开罗", "Africa/Johannesburg": "约翰内斯堡"
    ]
}

struct TimeZoneReadout: View {
    let zone: TimeZone
    var clockSize: CGFloat = 26
    var clockDesign: Font.Design = .monospaced

    var body: some View {
        let choice = ZoneChoice(zone)
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let time = TimeZoneClock.timeString(context.date, in: zone, showSeconds: true)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).font(.headline)
                    Text(choice.offset(at: context.date))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .help(zone.identifier)
                Spacer(minLength: 0)
                Text(time)
                    .font(.system(size: clockSize, weight: .medium, design: clockDesign))
                    .lineLimit(1)
                    .monospacedDigit()
                    .accessibilityLabel("当前时区时间")
                    .accessibilityValue(time)
            }
        }
    }
}

struct ZonePicker: View {
    let currentTimeZoneID: String
    let onCancel: () -> Void
    let onSelect: (String) -> Void
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var selection: String?

    private var filtered: [ZoneChoice] { ZoneChoice.forQuery(query) }
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Button(action: onCancel) {
                        Label("返回", systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    Text("选择时区")
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索城市或时区", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityLabel("搜索城市或时区")
                        .onSubmit {
                            if isSearching && filtered.count == 1 { choose(filtered[0].id) }
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            searchFocused = true
                        } label: {
                            Label("清除搜索", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(9)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(13)

            Divider()
            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Text("没有找到时区").font(.headline)
                    Text("试试城市名或时区标识。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    if isSearching {
                        ForEach(filtered) { zone in row(zone) }
                    } else {
                        Section("常用时区") {
                            ForEach(ZoneChoice.popularIDs.compactMap { id in
                                filtered.first { $0.id == id }
                            }) { zone in row(zone) }
                        }
                        Section("全部时区") {
                            ForEach(filtered.filter { !ZoneChoice.popularIDs.contains($0.id) }) { zone in
                                row(zone)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
            Divider()
            HStack {
                Text("应用于所有已添加的应用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("设定时区") {
                    if let selection { choose(selection) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
            .padding(10)
        }
        .onAppear {
            selection = currentTimeZoneID
            searchFocused = true
        }
        .onChange(of: query) { _ in
            if let selection, !filtered.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
        }
    }

    private func row(_ zone: ZoneChoice) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(zone.title).fontWeight(.medium)
                Text(zone.id).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(zone.offset(at: .now))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .tag(zone.id)
        .onTapGesture(count: 2) { choose(zone.id) }
    }

    private func choose(_ id: String) {
        onSelect(id)
    }
}
