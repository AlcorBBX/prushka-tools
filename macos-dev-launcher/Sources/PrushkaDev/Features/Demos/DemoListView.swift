import SwiftUI

/// Searchable list of demos with covers, plus the "New demo" entry.
struct DemoListView: View {
    @Environment(DemoStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    var onOpen: () -> Void

    var body: some View {
        @Bindable var store = store
        let demos = store.filtered
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search demos", text: $store.search)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LauncherTheme.field(scheme)))

            Button {
                if store.request(.new) { onOpen() }
            } label: {
                Label("New demo", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(store.isNew ? LauncherTheme.tint(.demos).opacity(0.18) : Color.primary.opacity(0.04))
                    }
            }
            .buttonStyle(PressStyle())
            .foregroundStyle(LauncherTheme.tint(.demos))

            ScrollView {
                GroupedCard {
                    if demos.isEmpty {
                        Text(store.loaded ? "No demos match." : "Loading…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(14)
                    } else {
                        let firstID = demos.first?.id
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(demos) { demo in
                                VStack(spacing: 0) {
                                    if demo.id != firstID { CardDivider() }
                                    DemoListRow(
                                        demo: demo,
                                        active: !store.isNew && store.selectedID == demo.id,
                                        onOpen: onOpen
                                    )
                                    .equatable()
                                }
                            }
                        }
                    }
                }
                .agentTarget("demos")
            }
            Text("\(store.demos.count) demos")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

}

/// One demo in the list. Equatable, so a selection change redraws two rows instead of all of them.
private struct DemoListRow: View, Equatable {
    @Environment(DemoStore.self) private var store
    let demo: DemoRecord
    let active: Bool
    let onOpen: () -> Void

    nonisolated static func == (lhs: DemoListRow, rhs: DemoListRow) -> Bool {
        lhs.active == rhs.active && lhs.demo == rhs.demo
    }

    var body: some View {
        Button {
            if store.request(.demo(demo.id)) { onOpen() }
        } label: {
            HStack(spacing: 10) {
                DemoCoverImage(path: demo.poster?.file, version: demo.poster?.updatedAt ?? 0, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(demo.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(demo.artist.isEmpty ? demo.id : demo.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !demo.issues.isEmpty {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .help(demo.issues.joined(separator: "\n"))
                        .accessibilityLabel("Needs attention: \(demo.issues.joined(separator: ", "))")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? LauncherTheme.tint(.demos).opacity(0.16) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Square cover from a local WebP/PNG, with a placeholder when missing.
struct DemoCoverImage: View {
    var path: String?
    /// Changes when the file contents change (modification time).
    var version: Double
    var size: CGFloat
    @State private var loaded: CGImage?

    private var pixels: Int { Int(size * 2) }

    var body: some View {
        Group {
            if let path, let image = ImageThumbnails.cached(path: path, version: version, pixels: pixels) ?? loaded {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LauncherTheme.tint(.demos).opacity(0.14)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(LauncherTheme.tint(.demos))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(6, size * 0.14), style: .continuous))
        .accessibilityHidden(true)
        .task(id: "\(path ?? "")@\(version)") {
            guard let path else {
                loaded = nil
                return
            }
            let image = await ImageThumbnails.load(path: path, version: version, pixels: pixels)
            if !Task.isCancelled { loaded = image }
        }
    }
}
