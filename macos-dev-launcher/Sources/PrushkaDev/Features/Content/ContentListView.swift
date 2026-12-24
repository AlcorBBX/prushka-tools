import SwiftUI

/// Every video with its date on each platform: upcoming, without a date, published.
struct ContentListView: View {
    @Environment(ContentStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var store = store
        let groups = grouped
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search videos", text: $store.search)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LauncherTheme.field(scheme)))

            section(String(localized: "Upcoming"), groups.upcoming)
            section(String(localized: "No date yet"), groups.unplanned)
            section(String(localized: "Published"), groups.published)
            if groups.upcoming.isEmpty, groups.unplanned.isEmpty, groups.published.isEmpty {
                Text(store.loaded ? "No videos match." : "Loading videos…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var grouped: (upcoming: [ContentVideo], unplanned: [ContentVideo], published: [ContentVideo]) {
        let query = store.search.trimmed.lowercased()
        var upcoming: [(date: Date, video: ContentVideo)] = []
        var unplanned: [ContentVideo] = []
        var published: [(date: Date, video: ContentVideo)] = []
        for video in store.allVideos {
            guard query.isEmpty || video.title.lowercased().contains(query)
                || video.id.contains(query) || video.seriesTitle.lowercased().contains(query)
            else { continue }
            let entry = store.plan[video.id]
            let slots = entry.plannedPlatforms.compactMap { entry[$0] }
            if let next = slots.filter({ $0.status != .published }).map(\.date).min() {
                upcoming.append((next, video))
            } else if let last = slots.map(\.date).max() {
                published.append((last, video))
            } else {
                unplanned.append(video)
            }
        }
        return (
            upcoming.sorted { $0.date < $1.date }.map(\.video),
            unplanned.filter(\.isReady) + unplanned.filter { !$0.isReady },
            published.sorted { $0.date > $1.date }.map(\.video)
        )
    }

    @ViewBuilder
    private func section(_ title: String, _ videos: [ContentVideo]) -> some View {
        if !videos.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title)
                GroupedCard {
                    ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                        if index > 0 { CardDivider() }
                        row(video)
                    }
                }
            }
        }
    }

    private func row(_ video: ContentVideo) -> some View {
        let entry = store.plan[video.id]
        return Button {
            store.editingID = video.id
        } label: {
            HStack(spacing: 12) {
                ContentCoverImage(url: video.cover, width: 30, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle(video))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                ForEach(ContentPlatform.allCases) { platform in
                    let slot = entry[platform]
                    VStack(spacing: 3) {
                        ContentPlatformBadge(
                            platform: platform, status: slot?.status,
                            overdue: slot?.isOverdue(now: Date()) ?? false
                        )
                        Text(slot?.date.formatted(.dateTime.day().month(.abbreviated)) ?? "–")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 48)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .contextMenu { ContentStatusMenu(video: video.id, platforms: ContentPlatform.allCases) }
    }

    private func subtitle(_ video: ContentVideo) -> String {
        if !video.exists { return String(localized: "Project folder not found") }
        return video.isReady ? video.seriesTitle : "\(video.seriesTitle) · \(String(localized: "In progress"))"
    }
}
