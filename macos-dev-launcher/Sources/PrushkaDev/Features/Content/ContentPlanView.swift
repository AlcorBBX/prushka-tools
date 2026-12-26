import AppKit
import ImageIO
import SwiftUI

enum ContentMode: String {
    static let key = "content.mode"
    case calendar
    case list
}

/// Content section: release calendar of promo videos, or the same plan as a list.
struct ContentPlanView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(ContentStore.self) private var store
    @AppStorage(ContentMode.key) private var mode = ContentMode.calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = store.error {
                ErrorBanner(message: error)
            } else if let notice = store.notice {
                NoticeBanner(message: notice) { store.notice = nil }
            }
            if let error = store.calendarError {
                ErrorBanner(message: error)
            }
            toolbar
            switch mode {
            case .calendar:
                ContentMonthGrid()
            case .list:
                ContentListView()
            }
        }
        .task(id: model.workspaceRevision) {
            guard let root = model.validatedRoot else { return }
            await store.reload(root: root)
        }
        .sheet(isPresented: Binding(
            get: { store.editingID != nil },
            set: { if !$0 { store.editingID = nil } }
        )) {
            if let id = store.editingID {
                ContentEditorSheet(id: id)
            }
        }
    }

    private var toolbar: some View {
        @Bindable var store = store
        return FlowLayout(spacing: 12, lineSpacing: 10) {
            Picker("View", selection: $mode) {
                Text("Calendar").tag(ContentMode.calendar)
                Text("List").tag(ContentMode.list)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            DatePicker("New videos at", selection: $store.defaultTime, displayedComponents: .hourAndMinute)
                .fixedSize()
                .help("Time of day for videos dropped on the calendar")

            Toggle("Sync to macOS Calendar", isOn: Binding(
                get: { store.calendarEnabled },
                set: { enabled in Task { await store.setCalendarEnabled(enabled) } }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .disabled(store.connectingCalendar)
            .help("Keeps releases in a separate Prushka calendar with reminders. Turning it off leaves existing events.")

            PillButton(title: String(localized: "Refresh"), symbol: "arrow.clockwise") {
                guard let root = model.validatedRoot else { return }
                Task { await store.reload(root: root) }
            }
        }
    }
}

/// Videos with no date yet, pinned under the scrolling calendar so any week is within reach.
struct ContentShelf: View {
    @Environment(ContentStore.self) private var store
    @AppStorage(ContentMode.key) private var mode = ContentMode.calendar

    var body: some View {
        if mode == .calendar, store.loaded, !store.unplanned.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SectionLabel(String(localized: "No date yet"))
                    Text("Drag onto a day. Past days are saved as published.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                GroupedCard {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 4) {
                            ForEach(store.unplanned) { card($0) }
                        }
                        .padding(8)
                    }
                    .frame(height: 84)
                }
            }
        }
    }

    private func card(_ video: ContentVideo) -> some View {
        Button {
            store.editingID = video.id
        } label: {
            HStack(spacing: 8) {
                ContentCoverImage(url: video.cover, width: 40, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(video.isReady ? 3 : 2)
                        .multilineTextAlignment(.leading)
                    if !video.isReady {
                        StatusChip(title: String(localized: "In progress"), tint: .secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(width: 164)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .draggable(ContentDrag(video: video.id).text)
        .contextMenu { ContentStatusMenu(video: video.id, platforms: ContentPlatform.allCases) }
        .help("\(video.title)\n\(video.seriesTitle)")
    }
}

/// Quick actions shared by the shelf, the grid and the list.
struct ContentStatusMenu: View {
    @Environment(ContentStore.self) private var store
    var video: String
    var platforms: [ContentPlatform]

    var body: some View {
        Button("Edit…") { store.editingID = video }
        Divider()
        Button("Mark as scheduled on platform") { store.setStatus(.scheduled, video: video, platforms: platforms) }
        Button("Mark as published") { store.setStatus(.published, video: video, platforms: platforms) }
        if platforms.contains(where: { store.plan[video][$0] != nil }) {
            Button("Remove date") { store.setStatus(nil, video: video, platforms: platforms) }
        }
    }
}

struct ContentPlatformBadge: View {
    var platform: ContentPlatform
    var status: ContentStatus?
    var overdue = false

    private var tint: Color {
        if overdue { return .orange }
        return switch status {
        case .published: .green
        case .scheduled: LauncherTheme.tint(.logs)
        case .planned: LauncherTheme.tint(.content)
        case nil: .secondary
        }
    }

    var body: some View {
        Text(platform.badge)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .foregroundStyle(tint)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint.opacity(0.18)))
            .opacity(status == nil ? 0.55 : 1)
            .help(help)
            .accessibilityLabel(help)
    }

    private var help: String {
        let state = overdue ? String(localized: "Overdue") : status?.title ?? String(localized: "No date")
        return "\(platform.title): \(state)"
    }
}

/// Vertical cover, downsampled: the originals are 1080×1920 PNG files.
struct ContentCoverImage: View {
    var url: URL?
    var width: CGFloat
    var height: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            LauncherTheme.tint(.content).opacity(0.14)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "film")
                    .font(.system(size: width * 0.35, weight: .semibold))
                    .foregroundStyle(LauncherTheme.tint(.content))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: max(4, width * 0.12), style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            image = url.flatMap { ContentThumbnails.image(for: $0, pixels: 640) }
        }
    }
}

/// The picture inside a cover, as wide as its container: covers keep their artwork in a card
/// below the title (`front/promo/docs/publishing.md`), and only that part is readable in a day cell.
struct ContentCoverArt: View {
    var url: URL?
    @State private var image: NSImage?

    /// Vertical centre of the artwork card, as a fraction of the cover height.
    private static let center: CGFloat = 0.535
    /// Hides the margins around the card (960 of 1080 px wide).
    private static let zoom: CGFloat = 1.15

    var body: some View {
        Color.clear
            .aspectRatio(3 / 2, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    if let image, image.size.width > 0 {
                        let width = proxy.size.width * Self.zoom
                        let height = width * image.size.height / image.size.width
                        let shift = height * Self.center - proxy.size.height / 2
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: width, height: height)
                            .offset(x: (proxy.size.width - width) / 2, y: -min(max(shift, 0), max(height - proxy.size.height, 0)))
                    } else {
                        Image(systemName: "film")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LauncherTheme.tint(.content))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .background(LauncherTheme.tint(.content).opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
            .task(id: url) {
                image = url.flatMap { ContentThumbnails.image(for: $0, pixels: 640) }
            }
    }
}

@MainActor
private enum ContentThumbnails {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for url: URL, pixels: Int) -> NSImage? {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        let key = "\(url.path)@\(modified?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let image = NSImage(cgImage: thumbnail, size: .zero)
        cache.setObject(image, forKey: key)
        return image
    }
}
