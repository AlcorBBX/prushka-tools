import AppKit
import SwiftUI

/// Dates, statuses and publishing copy of one video.
struct ContentEditorSheet: View {
    @Environment(ContentStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    var id: String
    @State private var language = "en"
    @State private var note = ""
    @State private var copied: String?

    private var video: ContentVideo { store.video(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if let error = store.error {
                ErrorBanner(message: error)
            } else if let notice = store.notice {
                NoticeBanner(message: notice) { store.notice = nil }
            }
            GroupedCard {
                ForEach(ContentPlatform.allCases) { platform in
                    if platform != ContentPlatform.allCases.first { CardDivider() }
                    row(platform)
                }
            }
            TextField("Note", text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(2...4)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LauncherTheme.field(scheme)))
            HStack(spacing: 8) {
                if let file = video.videos[language] {
                    PillButton(title: String(localized: "Show video"), symbol: "folder") { reveal(file) }
                }
                if let file = video.covers[language] {
                    PillButton(title: String(localized: "Show cover"), symbol: "photo") { reveal(file) }
                }
                Spacer(minLength: 0)
                PillButton(title: String(localized: "Done"), kind: .filled(LauncherTheme.tint(.content))) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear {
            note = store.plan[id].note ?? ""
            language = video.languages.first ?? "en"
        }
        .onDisappear { store.setNote(note, video: id) }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ContentCoverImage(url: video.covers[language] ?? video.cover, width: 72, height: 108)
            VStack(alignment: .leading, spacing: 5) {
                Text(video.copy[language]?[.youtube]?.title ?? video.title)
                    .font(.system(size: 17, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(video.seriesTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !video.exists {
                    StatusChip(title: String(localized: "Project folder not found"), tint: .orange)
                } else if !video.isReady {
                    StatusChip(title: String(localized: "In progress"), tint: .secondary)
                }
                if video.languages.count > 1 {
                    Picker("Language", selection: $language) {
                        ForEach(video.languages, id: \.self) { Text($0.uppercased()).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Language of the copied text and of the files")
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func row(_ platform: ContentPlatform) -> some View {
        let slot = store.plan[id][platform]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(platform.title)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 76, alignment: .leading)
                Picker("Status", selection: Binding(
                    get: { store.plan[id][platform]?.status },
                    set: { store.setStatus($0, video: id, platforms: [platform]) }
                )) {
                    Text("No date").tag(ContentStatus?.none)
                    ForEach(ContentStatus.allCases, id: \.self) { Text($0.title).tag(ContentStatus?.some($0)) }
                }
                .labelsHidden()
                .frame(width: 190)
                if let slot {
                    DatePicker("Date", selection: Binding(
                        get: { store.plan[id][platform]?.date ?? slot.date },
                        set: { store.setDate($0, video: id, platform: platform) }
                    ))
                    .labelsHidden()
                }
                Spacer(minLength: 0)
                if slot?.isOverdue(now: Date()) == true {
                    StatusChip(title: String(localized: "Overdue"), tint: .orange)
                }
            }
            HStack(spacing: 6) {
                if let copy = video.copy[language]?[platform] {
                    copyButton(String(localized: "Title"), copy.title, platform)
                    copyButton(String(localized: "Description"), copy.description, platform)
                    copyButton(String(localized: "Tags"), copy.tags.joined(separator: ", "), platform)
                    copyButton(String(localized: "Caption"), copy.caption, platform)
                }
                Spacer(minLength: 0)
                PillButton(title: String(localized: "Open \(platform.title)"), symbol: "arrow.up.right") {
                    NSWorkspace.shared.open(platform.studioURL)
                }
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private func copyButton(_ title: String, _ text: String, _ platform: ContentPlatform) -> some View {
        if !text.isEmpty {
            let key = "\(platform.rawValue).\(title)"
            PillButton(title: title, symbol: copied == key ? "checkmark" : "doc.on.doc") {
                store.copy(text)
                copied = key
            }
            .help("Copy to the clipboard")
        }
    }

    private func reveal(_ file: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}
