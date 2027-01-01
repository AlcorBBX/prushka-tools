import SwiftUI

/// Demos section: list of bundled demos beside the editor for the selected one.
/// Narrow windows show one of the two at a time.
struct DemosView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(DemoStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wide = true
    @State private var showsEditor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let env = DemoEnv(model: model) {
                // Outside the scroll views, so results of Save stay visible anywhere in the form.
                banners
                if wide {
                    HStack(alignment: .top, spacing: 20) {
                        DemoListView(onOpen: open)
                            .frame(width: 236)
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
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Only the breakpoint is state: storing the width would rebuild the section on every resize step.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 680 } action: { wide = $0 }
        .modifier(DemoUnsavedDialog(onSwitched: open))
        .task(id: model.workspaceRevision) {
            guard let env = DemoEnv(model: model) else { return }
            await store.reload(env: env)
        }
        // Wide windows show both panes, so there is nothing to animate.
        .animation(reduceMotion || wide ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: showsEditor)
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
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    DemoEditorView(env: env)
                        .agentTarget("demo-editor")
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 16)
                }
                // A new identity per demo also starts its form at the top.
                .id(store.isNew ? "new" : (store.selectedID ?? ""))
                Divider()
                DemoSaveBar(env: env)
                    .padding(.top, 12)
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

/// Asks what to do with unsaved edits before another demo replaces them.
private struct DemoUnsavedDialog: ViewModifier {
    @Environment(LauncherModel.self) private var model
    @Environment(DemoStore.self) private var store
    var onSwitched: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            title,
            isPresented: Binding(
                get: { store.pendingTarget != nil },
                set: { if !$0 { store.pendingTarget = nil } }
            ),
            presenting: store.pendingTarget
        ) { target in
            // Creating a demo also imports its tab, which is too much for a side effect of switching.
            if !store.isNew {
                Button("Save") {
                    guard let env = DemoEnv(model: model) else { return }
                    Task {
                        if await store.saveThenOpen(target, env: env) { onSwitched() }
                    }
                }
            }
            Button("Discard changes", role: .destructive) {
                store.open(target)
                onSwitched()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They are lost if you open another demo without saving.")
        }
    }

    private var title: Text {
        if store.isNew { return Text("The new demo is not created yet") }
        return Text("Unsaved changes in \(store.selected?.title ?? store.selectedID ?? "")")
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
