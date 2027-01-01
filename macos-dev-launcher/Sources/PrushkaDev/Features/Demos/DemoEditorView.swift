import SwiftUI

/// Editor for one demo (or a new one): cover, catalog card, tab import settings, actions, output.
struct DemoEditorView: View {
    @Environment(DemoStore.self) private var store
    let env: DemoEnv

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 18) {
            DemoEditorHeader()
            DemoCoverWell(env: env)
                .agentTarget("demo-cover")

            section("Catalog card") {
                if store.isNew {
                    DemoTextField(title: "Title", text: $store.draft.title, placeholder: "Man In The Box")
                        .onChange(of: store.draft.title) { old, _ in store.titleChanged(from: old) }
                    DemoTextField(title: "Slug", text: $store.draft.slug, placeholder: "man-in-the-box",
                                  hint: "File name and URL id. Cannot be changed later.")
                } else {
                    DemoTextField(title: "Title", text: $store.draft.title, placeholder: "Title")
                }
                DemoTextField(title: "Artist", text: $store.draft.artist, placeholder: "Alice In Chains")
                VStack(alignment: .leading, spacing: 6) {
                    fieldTitle("Tags")
                    DemoTagsField(tags: $store.draft.tags, suggestions: allTags)
                }
            }

            section("Song") {
                HStack(alignment: .top, spacing: 12) {
                    DemoTextField(title: "Album", text: $store.draft.album, placeholder: "Facelift (1990)")
                    DemoTextField(title: "Key", text: $store.draft.key, placeholder: "E minor")
                        .frame(maxWidth: 140)
                    DemoTextField(title: "Tempo", text: $store.draft.tempo, placeholder: "auto")
                        .frame(maxWidth: 90)
                }
                Text("Key is \"<note> major|minor\", e.g. Eb minor. Tempo is only used by the next fill; empty takes it from the tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            section("Tab source") {
                HStack(alignment: .top, spacing: 12) {
                    DemoTextField(title: "Song id", text: $store.draft.songID, placeholder: "9489",
                                  hint: cacheHint)
                        .frame(maxWidth: 200)
                    if !store.isNew {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldTitle("Lyric timing")
                            Picker("Lyric timing", selection: $store.draft.lyricTiming) {
                                ForEach(DemoLyricTiming.allCases) { timing in
                                    Text(timing.title).tag(timing)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 220)
                            Text(store.draft.lyricTiming.hint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !store.isNew {
                    Toggle(isOn: $store.draft.keepDraft) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Keep lyrics draft")
                                .font(.system(size: 13, weight: .medium))
                            Text("Fill leaves the existing lyrics and annotations and only applies the arrangement.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                }
                DisclosureGroup("Track numbers (optional)") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            DemoTextField(title: "Rhythm", text: $store.draft.guitar, placeholder: "auto")
                            DemoTextField(title: "Lead", text: $store.draft.leadGuitar, placeholder: "auto")
                            DemoTextField(title: "Bass", text: $store.draft.bass, placeholder: "auto")
                            DemoTextField(title: "Drums", text: $store.draft.drums, placeholder: "auto")
                            DemoTextField(title: "Vocals", text: $store.draft.vocals, placeholder: "auto")
                        }
                        DemoTextField(title: "Extra guitars", text: $store.draft.extraGuitars, placeholder: "3, 4",
                                      hint: "Tab track numbers from Download output. Empty picks the tab's popular tracks.")
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 13, weight: .medium))
            }

            if !store.isNew {
                DemoTracksSection()
                    .task(id: store.selectedID) { await store.loadTracks(env: env) }
                DemoImportCard(env: env)
                    .agentTarget("demo-import")
            } else {
                Text("Create writes the config, an empty project (web + package copy), the catalog entry and the import, then downloads the tab and fills lyrics and arrangement from it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DemoOutputPane()
        }
    }

    private var cacheHint: String {
        guard let cache = store.selected?.cache, !store.isNew, String(cache.songId) == store.draft.songID.trimmed else {
            return "Number from the tab catalog URL."
        }
        return "Tab \(cache.songId) is downloaded."
    }

    private var allTags: [String] {
        Array(Set(store.demos.flatMap(\.tags))).sorted()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            GroupedCard {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .padding(14)
            }
        }
    }

    private func fieldTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

/// Title, slug, unsaved mark and issues. Separate from the editor so that dragging a lane slider,
/// which changes `isDirty` inputs on every tick, does not rebuild the whole form.
private struct DemoEditorHeader: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(store.isNew ? "New demo" : store.draft.title.isEmpty ? (store.selectedID ?? "") : store.draft.title)
                    .font(.system(size: 22, weight: .bold))
                    .lineLimit(1)
                if let id = store.selectedID, !store.isNew {
                    Text(id)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                if store.isDirty && !store.isNew {
                    StatusChip(title: "Unsaved", tint: .orange)
                }
            }
            if !store.isNew, let issues = store.selected?.issues, !issues.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(issues, id: \.self) { StatusChip(title: $0, tint: .orange) }
                }
            }
        }
    }
}

/// Live output of the running import step. Reads the log here, not in the editor body.
private struct DemoOutputPane: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
        if !store.log.isEmpty || store.busy != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel(store.logTitle.isEmpty ? "Output" : store.logTitle)
                    if store.busy != nil { ProgressView().controlSize(.small) }
                }
                GroupedCard {
                    ConsolePane(
                        text: store.log,
                        revision: store.logRevision,
                        isLive: store.busy != nil,
                        emptyPlaceholder: "Working…"
                    )
                    .frame(height: 220)
                    .padding(8)
                }
            }
        }
    }
}

/// Labeled single-line text field in the launcher style.
struct DemoTextField: View {
    let title: String
    @Binding var text: String
    var placeholder = ""
    var hint = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LauncherTheme.field(scheme)))
                .accessibilityLabel(title)
            if !hint.isEmpty {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
