import AppKit
import Foundation
import Observation

/// State of the Content section: promo videos found on disk plus their release plan.
@MainActor
@Observable
public final class ContentStore {
    public init() {}

    private(set) var videos: [ContentVideo] = []
    private(set) var plan = ContentPlan()
    private(set) var loaded = false
    var month = Date()
    var search = ""
    var editingID: String?
    var error: String?
    var notice: String?
    private(set) var calendarError: String?
    private(set) var calendarEnabled = UserDefaults.standard.bool(forKey: ContentStore.calendarKey)
    private(set) var connectingCalendar = false

    private static let calendarKey = "content.calendarSync"
    private static let timeKey = "content.defaultMinutes"

    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private lazy var calendarSync = ContentCalendarSync()

    /// Time of day for newly planned videos, in minutes from midnight.
    private(set) var defaultMinutes = UserDefaults.standard.object(forKey: ContentStore.timeKey) as? Int ?? 18 * 60

    var defaultTime: Date {
        get {
            Calendar.current.date(
                bySettingHour: defaultMinutes / 60, minute: defaultMinutes % 60, second: 0, of: Date()
            ) ?? Date()
        }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            defaultMinutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
            UserDefaults.standard.set(defaultMinutes, forKey: Self.timeKey)
        }
    }

    /// Drops state that belongs to the previous workspace.
    public func reset() {
        syncTask?.cancel()
        syncTask = nil
        root = nil
        videos = []
        plan = ContentPlan()
        loaded = false
        month = Date()
        search = ""
        editingID = nil
        error = nil
        notice = nil
        calendarError = nil
    }

    func video(_ id: String) -> ContentVideo {
        videos.first { $0.id == id } ?? .missing(id: id)
    }

    /// Videos without a single date, finished ones first.
    var unplanned: [ContentVideo] {
        let open = videos.filter { plan[$0.id].plannedPlatforms.isEmpty }
        return open.filter(\.isReady) + open.filter { !$0.isReady }
    }

    /// Every video, plus plan entries whose folder is gone.
    var allVideos: [ContentVideo] {
        let known = Set(videos.map(\.id))
        return videos + plan.entries.keys.filter { !known.contains($0) }.sorted().map { .missing(id: $0) }
    }

    // MARK: - Loading

    func reload(root: URL) async {
        self.root = root
        let found = await Task.detached { ContentCatalog.scan(root: root) }.value
        guard self.root == root else { return }
        videos = found
        do {
            plan = try ContentPlanFile.load(root: root)
            loaded = true
            error = nil
            scheduleSync()
        } catch {
            loaded = false
            report(error)
        }
    }

    // MARK: - Changes

    /// Applies a change to the file's current content, so edits made outside the app survive.
    private func update(_ change: (inout ContentPlan) -> Void) {
        guard let root else { return }
        do {
            var fresh = try ContentPlanFile.load(root: root)
            // The first save keeps the id already used in memory.
            if fresh.entries.isEmpty, !FileManager.default.fileExists(
                atPath: root.appendingPathComponent(ContentPlanFile.path).path
            ) { fresh.id = plan.id }
            change(&fresh)
            try ContentPlanFile.save(fresh, root: root)
            plan = fresh
            loaded = true
            error = nil
            scheduleSync()
        } catch {
            report(error)
        }
    }

    /// Handles a drop on a day. Returns false when the drop makes no sense there.
    func drop(_ drag: ContentDrag, on day: Date) -> Bool {
        let now = Date()
        let calendar = Calendar.current
        guard ContentDates.date(on: day, timeOf: defaultTime, now: now, calendar: calendar) != nil else {
            notice = nil
            error = String(localized: "Pick a future time. To record a past release, open the video and set it to Published.")
            return false
        }
        if drag.platforms.isEmpty {
            guard let date = ContentDates.date(on: day, timeOf: defaultTime, now: now, calendar: calendar) else {
                return false
            }
            update { $0.planMissing(drag.video, at: date) }
        } else {
            var stale: [ContentPlatform] = []
            update { stale = $0.move(drag.video, platforms: drag.platforms, to: day, now: now, calendar: calendar) }
            remind(stale)
        }
        return error == nil
    }

    func setDate(_ date: Date, video: String, platform: ContentPlatform) {
        var stale = false
        update { stale = $0.setDate(date, video: video, platform: platform) }
        remind(stale ? [platform] : [])
    }

    func setStatus(_ status: ContentStatus?, video: String, platforms: [ContentPlatform]) {
        let now = Date()
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let date = ContentDates.date(on: tomorrow, timeOf: defaultTime, now: now, calendar: calendar) ?? tomorrow
        update { plan in
            for platform in platforms {
                plan.setStatus(status, video: video, platform: platform, defaultDate: date, now: now)
            }
        }
    }

    func setNote(_ note: String, video: String) {
        let value = note.trimmed.isEmpty ? nil : note
        guard plan[video].note != value else { return }
        update { $0[video].note = value }
    }

    private func remind(_ platforms: [ContentPlatform]) {
        guard error == nil else { return }
        guard !platforms.isEmpty else {
            notice = nil
            return
        }
        let names = platforms.map(\.title).joined(separator: ", ")
        notice = String(localized: "Date changed in the plan. Change it on the platform too: \(names).")
    }

    private func report(_ error: Error) {
        notice = nil
        self.error = String(localized: "Content plan: \(error.localizedDescription)")
    }

    // MARK: - macOS calendar

    func setCalendarEnabled(_ enabled: Bool) async {
        calendarError = nil
        if enabled {
            connectingCalendar = true
            defer { connectingCalendar = false }
            do {
                try await calendarSync.requestAccess()
            } catch {
                calendarError = error.localizedDescription
                return
            }
        }
        calendarEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.calendarKey)
        if enabled { scheduleSync() } else { syncTask?.cancel() }
    }

    /// Waits a moment, so typing a date does not write an event for every keystroke.
    private func scheduleSync() {
        syncTask?.cancel()
        guard calendarEnabled, loaded else { return }
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, self.loaded else { return }
            do {
                let titles = Dictionary(self.videos.map { ($0.id, $0.title) }) { first, _ in first }
                try self.calendarSync.sync(plan: self.plan, titles: titles)
                self.calendarError = nil
            } catch {
                self.calendarError = error.localizedDescription
            }
        }
    }

    // MARK: - Helpers

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
