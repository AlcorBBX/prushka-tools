import EventKit
import Foundation

/// Event the plan wants in the macOS calendar: one per video, whatever the number of platforms.
struct ContentEventSpec: Equatable, Sendable {
    /// Stored in the event URL; finds the event again after a move or a rename.
    var key: String
    var title: String
    var start: Date
    var notes: String
    /// Offsets from the start, in seconds.
    var alarms: [TimeInterval]

    static func keyPrefix(planID: String) -> String { "prushka-content://\(planID)/" }

    static func desired(
        plan: ContentPlan, titles: [String: String], window: ClosedRange<Date>
    ) -> [ContentEventSpec] {
        plan.entries.sorted { $0.key < $1.key }.compactMap { video, entry in
            let slots = entry.plannedPlatforms.compactMap { platform in
                entry[platform].map { (platform: platform, slot: $0) }
            }
            let open = slots.map(\.slot).filter { $0.status != .published }
            // The event sits at the next release; a fully published video stays at its first one.
            guard let start = (open.isEmpty ? slots.map(\.slot) : open).map(\.date).min(),
                  window.contains(start)
            else { return nil }
            let badges = slots.map(\.platform.badge).joined(separator: ", ")
            var notes = slots.map { item in
                let date = item.slot.date.formatted(date: .abbreviated, time: .shortened)
                return "\(item.platform.title): \(item.slot.status.title), \(date)"
            }
            if let note = entry.note, !note.isEmpty { notes += ["", note] }
            return ContentEventSpec(
                key: keyPrefix(planID: plan.id) + video,
                title: "\(open.isEmpty ? "✓ " : "")\(titles[video] ?? video) · \(badges)",
                start: start,
                notes: notes.joined(separator: "\n"),
                alarms: alarms(for: open, start: start)
            )
        }
    }

    /// Reminders for every open release, also those later than the event itself. Platforms that
    /// share a time share a reminder. A planned release still needs an upload by hand, so it
    /// also gets an early one.
    private static func alarms(for slots: [ContentSlot], start: Date) -> [TimeInterval] {
        let offsets = slots.flatMap { slot -> [TimeInterval] in
            let offset = slot.date.timeIntervalSince(start)
            return slot.status == .planned ? [offset - 3600, offset] : [offset]
        }
        return Set(offsets).sorted()
    }
}

/// One-way sync of the plan into a separate "Prushka" calendar.
/// Only events that carry this plan's key are ever changed or removed.
@MainActor
final class ContentCalendarSync {
    enum SyncError: LocalizedError {
        case denied
        case noCalendar(String)

        var errorDescription: String? {
            switch self {
            case .denied:
                String(localized: "No access to Calendar. Allow full access for Prushka L in System Settings → Privacy & Security → Calendars.")
            case .noCalendar(let reason):
                String(localized: "Could not create the Prushka calendar: \(reason)")
            }
        }
    }

    static let calendarTitle = "Prushka"
    private static let calendarIDKey = "content.calendarID"
    private static let duration: TimeInterval = 15 * 60
    private let store = EKEventStore()

    static var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async throws {
        if Self.isAuthorized { return }
        let granted = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            store.requestFullAccessToEvents { @Sendable granted, _ in done.resume(returning: granted) }
        }
        guard granted else { throw SyncError.denied }
        store.reset()
    }

    func sync(plan: ContentPlan, titles: [String: String], now: Date = Date()) throws {
        guard Self.isAuthorized else { throw SyncError.denied }
        let calendar = try targetCalendar()
        let year: TimeInterval = 365 * 86_400
        let window = now.addingTimeInterval(-year)...now.addingTimeInterval(2 * year)
        let desired = ContentEventSpec.desired(plan: plan, titles: titles, window: window)

        // Search wider than the window, so an event at its edge is not created twice.
        let predicate = store.predicateForEvents(
            withStart: window.lowerBound.addingTimeInterval(-30 * 86_400),
            end: window.upperBound.addingTimeInterval(30 * 86_400),
            calendars: [calendar]
        )
        let prefix = ContentEventSpec.keyPrefix(planID: plan.id)
        var existing: [String: [EKEvent]] = [:]
        for event in store.events(matching: predicate) {
            guard let key = event.url?.absoluteString, key.hasPrefix(prefix) else { continue }
            existing[key, default: []].append(event)
        }

        do {
            for spec in desired {
                var matches = existing.removeValue(forKey: spec.key) ?? []
                let event = matches.isEmpty ? EKEvent(eventStore: store) : matches.removeFirst()
                if apply(spec, to: event, calendar: calendar) {
                    try store.save(event, span: .thisEvent, commit: false)
                }
                for extra in matches { try store.remove(extra, span: .thisEvent, commit: false) }
            }
            for event in existing.values.flatMap({ $0 }) {
                try store.remove(event, span: .thisEvent, commit: false)
            }
            try store.commit()
        } catch {
            store.reset()
            throw error
        }
    }

    /// Returns false when the event already matches.
    private func apply(_ spec: ContentEventSpec, to event: EKEvent, calendar: EKCalendar) -> Bool {
        let offsets = (event.alarms ?? []).map(\.relativeOffset).sorted()
        if !event.isNew, event.title == spec.title, event.startDate == spec.start,
           (event.notes ?? "") == spec.notes, offsets == spec.alarms.sorted() {
            return false
        }
        if event.isNew { event.calendar = calendar }
        event.url = URL(string: spec.key)
        event.title = spec.title
        event.startDate = spec.start
        event.endDate = spec.start.addingTimeInterval(Self.duration)
        event.notes = spec.notes
        event.alarms = spec.alarms.map { EKAlarm(relativeOffset: $0) }
        return true
    }

    private func targetCalendar() throws -> EKCalendar {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: Self.calendarIDKey), let found = store.calendar(withIdentifier: id),
           found.allowsContentModifications {
            return found
        }
        if let found = store.calendars(for: .event).first(where: {
            $0.title == Self.calendarTitle && $0.allowsContentModifications
        }) {
            defaults.set(found.calendarIdentifier, forKey: Self.calendarIDKey)
            return found
        }
        // The default account first (usually iCloud, so the phone gets the events).
        // Some accounts, such as Google, refuse new calendars; then try the next one.
        var sources = [store.defaultCalendarForNewEvents?.source].compactMap { $0 }
        sources += store.sources.filter { $0.sourceType == .calDAV } + store.sources.filter { $0.sourceType == .local }
        var reason = String(localized: "no calendar account accepts new calendars")
        for source in sources {
            let calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = Self.calendarTitle
            calendar.source = source
            do {
                try store.saveCalendar(calendar, commit: true)
                defaults.set(calendar.calendarIdentifier, forKey: Self.calendarIDKey)
                return calendar
            } catch {
                reason = error.localizedDescription
                store.reset()
            }
        }
        throw SyncError.noCalendar(reason)
    }
}
