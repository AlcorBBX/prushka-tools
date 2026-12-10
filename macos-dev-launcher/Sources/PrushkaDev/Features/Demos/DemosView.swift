import SwiftUI

/// Demos section: list of bundled demos beside the editor for the selected one.
/// Narrow windows show one of the two at a time.
struct DemosView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(DemoStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 800
    @State private var showsEditor = false

    private var wide: Bool { width >= 700 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let env = DemoEnv(model: model) {
                banners
                if wide {
                    HStack(alignment: .top, spacing: 20) {
                        DemoListView(onOpen: open)
                            .frame(width: 250)
                            .agentTarget("demos")
                        editor(env: env)
                    }
                } else if showsEditor && store.hasEditor {
                    backButton
                    editor(env: env)
                } else {
                    DemoListView(onOpen: open)
                }
            } else {
                GroupedCard {
                    Text("Add the Prushka checkout as a workspace. Demos are managed from front/apps/web.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: model.workspaceRevision) {
            guard let env = DemoEnv(model: model) else { return }
            await store.reload(env: env)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: showsEditor)
    }

    @ViewBuilder
    private var banners: some View {
        if let error = store.error {
            ErrorBanner(message: error)
        } else if let notice = store.notice {
            NoticeBanner(message: notice) { store.notice = nil }
        }
    }

    @ViewBuilder
    private func editor(env: DemoEnv) -> some View {
        if store.hasEditor {
            DemoEditorView(env: env)
                .id(store.isNew ? "new" : (store.selectedID ?? ""))
                .agentTarget("demo-editor")
        } else {
            GroupedCard {
                Text(store.loaded ? "Pick a demo, or create a new one." : "Loading demos…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
        }
    }

    private var backButton: some View {
        Button {
            showsEditor = false
        } label: {
            Label("All demos", systemImage: "chevron.left")
                .font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(LauncherTheme.tint(.demos))
        .pointingHandCursor()
    }

    private func open() {
        showsEditor = true
    }
}

/// Dismissable success / info line.
struct NoticeBanner: View {
    let message: String
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(Color.green.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
