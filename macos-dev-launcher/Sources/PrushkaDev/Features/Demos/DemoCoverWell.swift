import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Cover drop zone: drag an image (file or from a browser), paste with ⌘V, or choose a file.
struct DemoCoverWell: View {
    @Environment(DemoStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let env: DemoEnv
    @State private var targeted = false
    @FocusState private var focused: Bool

    private var coverPath: String? {
        if store.isNew { return store.pendingCover?.path }
        return store.selected?.poster?.file
    }

    private var coverVersion: Double {
        if store.isNew { return Double(store.coverRevision) }
        return store.selected?.poster?.updatedAt ?? 0
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            DemoCoverImage(path: coverPath, version: coverVersion, size: 112)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            targeted || focused ? LauncherTheme.tint(.demos) : LauncherTheme.stroke(scheme),
                            style: StrokeStyle(lineWidth: targeted || focused ? 2 : 1, dash: coverPath == nil ? [5, 4] : [])
                        )
                }
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onTapGesture { focused = true }
                .onPasteCommand(of: [.image, .fileURL]) { _ in paste() }
                .onDrop(of: [.fileURL, .image], isTargeted: $targeted, perform: drop)
                .accessibilityLabel("Cover. Drop an image here, or paste with Command V.")

            VStack(alignment: .leading, spacing: 8) {
                Text("Cover")
                    .font(.system(size: 15, weight: .semibold))
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Choose…", action: choose)
                    Button("Paste", action: paste)
                        .help("Use the image on the clipboard (⌘V when the cover is focused)")
                }
                .controlSize(.small)
                .disabled(store.busy != nil)
            }
        }
    }

    private var caption: String {
        if store.isNew && store.pendingCover != nil {
            return "Saved when you create the demo."
        }
        if let poster = store.selected?.poster, !store.isNew {
            return "Square crop, \(poster.sizes.map(String.init).joined(separator: " / ")) px WebP. Drop, paste or choose to replace."
        }
        return "Drop an image, paste it (⌘V), or choose a file. It is cropped to a square and saved as 144–640 px WebP."
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a cover image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await store.setCover(file: url, env: env) }
    }

    private func paste() {
        Task { await store.setCover(from: .general, env: env) }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in await store.setCover(file: url, env: env) }
            }
            return true
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in
                    guard let image = NSImage(data: data) else {
                        store.error = "The dropped item is not a readable image."
                        return
                    }
                    // Reuse the pasteboard path so dropped images and pasted ones are saved the same way.
                    let board = NSPasteboard(name: NSPasteboard.Name("prushka-cover-drop"))
                    board.clearContents()
                    board.writeObjects([image])
                    await store.setCover(from: board, env: env)
                }
            }
            return true
        }
        return false
    }
}
