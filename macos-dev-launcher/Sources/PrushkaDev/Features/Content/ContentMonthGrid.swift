import SwiftUI

/// Month of releases. Chips are dragged between days; the time of day is kept.
struct ContentMonthGrid: View {
    @Environment(ContentStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var targeted: Date?

    private let calendar = Calendar.current

    var body: some View {
        // Re-evaluated every minute, so overdue marks and "today" stay correct.
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 10) {
                header
                grid(now: context.date)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(store.month.formatted(.dateTime.month(.wide).year()))
                .font(.system(size: 17, weight: .semibold))
            Spacer(minLength: 0)
            PillButton(title: String(localized: "Today")) { store.month = Date() }
            step(-1, symbol: "chevron.left", label: String(localized: "Previous month"))
            step(1, symbol: "chevron.right", label: String(localized: "Next month"))
        }
        .padding(.horizontal, 4)
    }

    private func step(_ months: Int, symbol: String, label: String) -> some View {
        Button {
            store.month = calendar.date(byAdding: .month, value: months, to: store.month) ?? store.month
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(PressStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    private func grid(now: Date) -> some View {
        let days = ContentDates.monthGrid(containing: store.month, calendar: calendar)
        let items = ContentDayItem.group(store.plan, now: now, calendar: calendar)
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
        return GroupedCard {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            ForEach(weeks, id: \.first) { week in
                Divider()
                HStack(alignment: .top, spacing: 0) {
                    ForEach(week, id: \.self) { day in
                        cell(day, items: items[calendar.startOfDay(for: day)] ?? [], now: now)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cell(_ day: Date, items: [ContentDayItem], now: Date) -> some View {
        let today = calendar.isDate(day, inSameDayAs: now)
        let inMonth = calendar.isDate(day, equalTo: store.month, toGranularity: .month)
        let tint = LauncherTheme.tint(.content)
        return VStack(alignment: .leading, spacing: 4) {
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 12, weight: today ? .bold : .medium))
                .foregroundStyle(today ? Color.white : (inMonth ? Color.primary : Color.secondary.opacity(0.6)))
                .frame(minWidth: 20, minHeight: 20)
                .background { if today { Circle().fill(tint) } }
            ForEach(items) { ContentDayChip(item: $0) }
            Spacer(minLength: 0)
        }
        .padding(5)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .background(targeted == day ? tint.opacity(0.16) : Color.clear)
        .overlay(alignment: .leading) {
            Rectangle().fill(LauncherTheme.stroke(scheme)).frame(width: 1)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { texts, _ in
            guard let drag = texts.lazy.compactMap({ ContentDrag(text: $0) }).first else { return false }
            return store.drop(drag, on: day)
        } isTargeted: { over in
            targeted = over ? day : (targeted == day ? nil : targeted)
        }
    }
}

private struct ContentDayChip: View {
    @Environment(ContentStore.self) private var store
    var item: ContentDayItem

    private var tint: Color {
        if item.published { return .green }
        return item.overdue ? .orange : LauncherTheme.tint(.content)
    }

    var body: some View {
        if item.published {
            chip
        } else {
            chip.draggable(ContentDrag(video: item.video, platforms: item.platforms).text)
        }
    }

    private var chip: some View {
        let video = store.video(item.video)
        let entry = store.plan[item.video]
        return Button {
            store.editingID = item.video
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(video.title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(item.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack(spacing: 2) {
                    ForEach(item.platforms) { platform in
                        ContentPlatformBadge(
                            platform: platform,
                            status: entry[platform]?.status,
                            overdue: entry[platform]?.isOverdue(now: Date()) ?? false
                        )
                    }
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.opacity(0.13)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .contextMenu { ContentStatusMenu(video: item.video, platforms: item.platforms) }
        .help(video.title)
    }
}
