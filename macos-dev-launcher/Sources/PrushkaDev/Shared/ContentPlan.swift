import Foundation

enum ContentPlatform: String, CaseIterable, Codable, Identifiable, Sendable {
    case youtube
    case tiktok
    case instagram

    var id: String { rawValue }

    /// Brand names are not translated.
    var title: String {
        switch self {
        case .youtube: "YouTube"
        case .tiktok: "TikTok"
        case .instagram: "Instagram"
        }
    }

    var badge: String {
        switch self {
        case .youtube: "YT"
        case .tiktok: "TT"
        case .instagram: "IG"
        }
    }

    /// Fixed upload pages; the launcher never opens a URL taken from the plan file.
    var studioURL: URL {
        switch self {
        case .youtube: URL(string: "https://studio.youtube.com/")!
        case .tiktok: URL(string: "https://www.tiktok.com/tiktokstudio/upload")!
        case .instagram: URL(string: "https://www.instagram.com/")!
        }
    }
}

enum ContentStatus: String, CaseIterable, Codable, Sendable {
    /// A date in this plan only.
    case planned
    /// Uploaded, and the same date is set on the platform.
    case scheduled
    case published

    var title: String {
        switch self {
        case .planned: String(localized: "Planned")
        case .scheduled: String(localized: "Scheduled on platform")
        case .published: String(localized: "Published")
        }
    }
}

struct ContentSlot: Codable, Equatable, Sendable {
    var date: Date
    var status: ContentStatus = .planned

    func isOverdue(now: Date) -> Bool {
        status != .published && date < now
    }
}

struct ContentEntry: Codable, Equatable, Sendable {
    var youtube: ContentSlot?
    var tiktok: ContentSlot?
    var instagram: ContentSlot?
    var note: String?

    subscript(platform: ContentPlatform) -> ContentSlot? {
        get {
            switch platform {
            case .youtube: youtube
            case .tiktok: tiktok
            case .instagram: instagram
            }
        }
        set {
            switch platform {
            case .youtube: youtube = newValue
            case .tiktok: tiktok = newValue
            case .instagram: instagram = newValue
            }
        }
    }

    var plannedPlatforms: [ContentPlatform] {
        ContentPlatform.allCases.filter { self[$0] != nil }
    }

    var isEmpty: Bool { plannedPlatforms.isEmpty && (note ?? "").isEmpty }
}

/// Release dates of promo videos. Entries are keyed by `<series>/<video>`.
struct ContentPlan: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = ContentPlan.currentVersion
    /// Marks the calendar events that belong to this plan.
    var id = UUID().uuidString.lowercased()
    var entries: [String: ContentEntry] = [:]

    subscript(video: String) -> ContentEntry {
        get { entries[video] ?? ContentEntry() }
        set { entries[video] = newValue.isEmpty ? nil : newValue }
    }

    /// Moves slots to another day and keeps their time of day. A past day means the video is
    /// already out. Returns platforms whose own schedule no longer matches the plan.
    mutating func move(
        _ video: String, platforms: [ContentPlatform], to day: Date, now: Date, calendar: Calendar
    ) -> [ContentPlatform] {
        var stale: [ContentPlatform] = []
        for platform in platforms {
            guard let slot = self[video][platform], !calendar.isDate(slot.date, inSameDayAs: day) else { continue }
            var moved = ContentDates.slot(
                on: day, timeOf: slot.date, status: slot.status, now: now, calendar: calendar
            )
            if moved.status == .scheduled {
                moved.status = .planned
                stale.append(platform)
            }
            self[video][platform] = moved
        }
        return stale
    }

    /// Fills every platform that has no date yet.
    mutating func planMissing(_ video: String, with slot: ContentSlot) {
        for platform in ContentPlatform.allCases where self[video][platform] == nil {
            self[video][platform] = slot
        }
    }

    /// Returns true when the date on the platform has to be changed by hand.
    @discardableResult
    mutating func setDate(_ date: Date, video: String, platform: ContentPlatform) -> Bool {
        guard var slot = self[video][platform], slot.date != date else { return false }
        slot.date = date
        let stale = slot.status == .scheduled
        if stale { slot.status = .planned }
        self[video][platform] = slot
        return stale
    }

    mutating func setStatus(
        _ status: ContentStatus?, video: String, platform: ContentPlatform, defaultDate: Date, now: Date
    ) {
        guard let status else {
            self[video][platform] = nil
            return
        }
        var slot = self[video][platform] ?? ContentSlot(date: status == .published ? now : defaultDate)
        slot.status = status
        if status == .published, slot.date > now { slot.date = now }
        self[video][platform] = slot
    }
}

enum ContentPlanFile {
    static let path = "front/promo/content-plan.json"

    struct UnsupportedVersion: LocalizedError {
        var version: Int
        var errorDescription: String? {
            String(localized: "content-plan.json has version \(version); update Prushka L to edit it.")
        }
    }

    /// A missing file is an empty plan. A damaged file throws, so it is never overwritten.
    static func load(root: URL) throws -> ContentPlan {
        let url = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return ContentPlan() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let plan = try decoder.decode(ContentPlan.self, from: Data(contentsOf: url))
        guard plan.version == ContentPlan.currentVersion else { throw UnsupportedVersion(version: plan.version) }
        return plan
    }

    static func save(_ plan: ContentPlan, root: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(plan).write(to: root.appendingPathComponent(path), options: .atomic)
    }
}

enum ContentDates {
    /// Slot for a video put on `day` at the time of day of `time`.
    /// Past days are releases that already happened, future days are plans. Today, a plan whose
    /// time is gone moves to the next full hour.
    static func slot(
        on day: Date, timeOf time: Date, status: ContentStatus?, now: Date, calendar: Calendar
    ) -> ContentSlot {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        let date = calendar.date(
            bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day
        ) ?? day
        if calendar.isDate(day, inSameDayAs: now) {
            if status == .published { return ContentSlot(date: min(date, now), status: .published) }
            if date <= now {
                guard let hour = calendar.dateInterval(of: .hour, for: now)?.end,
                      calendar.isDate(hour, inSameDayAs: now)
                else { return ContentSlot(date: date, status: .published) }
                return ContentSlot(date: hour, status: status ?? .planned)
            }
        }
        if date <= now { return ContentSlot(date: date, status: .published) }
        return ContentSlot(date: date, status: status == .scheduled ? .scheduled : .planned)
    }

    /// Whole weeks that cover the month, starting on the calendar's first weekday.
    static func monthGrid(containing date: Date, calendar: Calendar) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let last = calendar.date(byAdding: .day, value: -1, to: month.end),
              let start = calendar.dateInterval(of: .weekOfYear, for: month.start)?.start,
              let end = calendar.dateInterval(of: .weekOfYear, for: last)?.end
        else { return [] }
        var days: [Date] = []
        var day = start
        while day < end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            days.append(day)
            day = next
        }
        return days
    }
}

/// Slots of one video that share a day: one chip in the month grid.
struct ContentDayItem: Identifiable, Equatable, Sendable {
    var video: String
    var day: Date
    var platforms: [ContentPlatform]
    /// Earliest release of the group.
    var date: Date
    var published: Bool
    var overdue: Bool

    var id: String { "\(video)@\(day.timeIntervalSince1970)" }

    static func group(_ plan: ContentPlan, now: Date, calendar: Calendar) -> [Date: [ContentDayItem]] {
        var result: [Date: [ContentDayItem]] = [:]
        for (video, entry) in plan.entries {
            let byDay = Dictionary(grouping: entry.plannedPlatforms) { platform in
                calendar.startOfDay(for: entry[platform]?.date ?? now)
            }
            for (day, platforms) in byDay {
                let slots = platforms.compactMap { entry[$0] }
                result[day, default: []].append(ContentDayItem(
                    video: video,
                    day: day,
                    platforms: platforms,
                    date: slots.map(\.date).min() ?? day,
                    published: slots.allSatisfy { $0.status == .published },
                    overdue: slots.contains { $0.isOverdue(now: now) }
                ))
            }
        }
        return result.mapValues { items in
            items.sorted { ($0.date, $0.video) < ($1.date, $1.video) }
        }
    }
}

/// Drag payload. Plain text, so a prefix tells our drags from foreign text.
struct ContentDrag: Equatable {
    private static let prefix = "prushka-content:"
    var video: String
    /// Empty when the video comes from the unplanned shelf.
    var platforms: [ContentPlatform]

    init(video: String, platforms: [ContentPlatform] = []) {
        self.video = video
        self.platforms = platforms
    }

    init?(text: String) {
        guard text.hasPrefix(Self.prefix) else { return nil }
        let parts = text.dropFirst(Self.prefix.count).split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return nil }
        video = String(parts[0])
        platforms = parts[1].split(separator: ",").compactMap { ContentPlatform(rawValue: String($0)) }
    }

    var text: String { Self.prefix + video + "|" + platforms.map(\.rawValue).joined(separator: ",") }
}
