import SwiftUI

/// Save / revert / delete plus the tab import steps (download, fill, notes) for the selected demo.
struct DemoActionsBar: View {
    @Environment(DemoStore.self) private var store
    let env: DemoEnv
    @Binding var forceDownload: Bool
    @Binding var downloadOnFill: Bool

    private var idle: Bool { store.busy == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !store.isNew {
                importCard
                    .agentTarget("demo-import")
            }
            HStack(spacing: 10) {
                primaryButton(store.isNew ? "Create & import" : "Save", enabled: idle && store.isDirty) {
                    Task { await store.save(env: env) }
                }
                .keyboardShortcut("s", modifiers: .command)
                if store.isDirty && !store.isNew {
                    Button("Revert") { store.revert() }
                        .disabled(!idle)
                }
                if let busy = store.busy {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.callout).foregroundStyle(.secondary)
                    if store.logTitle == busy {
                        Button("Stop") { store.cancel() }
                            .foregroundStyle(.red)
                    }
                }
                Spacer(minLength: 0)
                if !store.isNew {
                    deleteControl
                }
            }
            if store.isNew {
                Text("Create writes the config, an empty project (web + package copy), the catalog entry and the import, then downloads the tab and fills lyrics and arrangement from it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var importCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Import from tab")
            GroupedCard {
                VStack(alignment: .leading, spacing: 0) {
                    step(
                        "Download",
                        "Save the tab to the local cache. The demo does not change.",
                        toggle: ("Force", $forceDownload)
                    ) {
                        Task { await store.fetch(force: forceDownload, env: env) }
                    }
                    CardDivider()
                    step(
                        "Fill",
                        "Rebuild the demo from the cached tab with the saved settings.",
                        toggle: ("Download first", $downloadOnFill)
                    ) {
                        Task { await store.fill(download: downloadOnFill, env: env) }
                    }
                    CardDivider()
                    step("Notes from lead", "Put each karaoke word on the pitch the Lead Vocals MIDI sings.", toggle: nil) {
                        Task { await store.notesFromLead(env: env) }
                    }
                    if let files = store.selected?.files, files.webAsset, !files.packageInSync {
                        CardDivider()
                        step("Sync package copy", "Copy the web project into packages/demo-songs.", toggle: nil) {
                            Task { await store.syncPackageCopy(env: env) }
                        }
                    }
                }
            }
        }
    }

    private func step(
        _ title: String,
        _ summary: String,
        toggle: (String, Binding<Bool>)?,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let toggle {
                Toggle(toggle.0, isOn: toggle.1)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
            Button("Run", action: action)
                .disabled(!idle)
                .help(store.isDirty ? "Save first: this reads the saved settings." : title)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var deleteControl: some View {
        if store.confirmingDelete {
            HStack(spacing: 8) {
                Text("Delete everywhere?")
                    .font(.callout)
                    .foregroundStyle(.red)
                Button("Delete") { Task { await store.delete(env: env) } }
                    .foregroundStyle(.red)
                Button("Cancel") { store.confirmingDelete = false }
            }
        } else {
            Button {
                store.confirmingDelete = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red.opacity(0.85))
            .disabled(!idle)
            .help("Removes the config, both project files, the catalog entry, the import and the covers")
            .pointingHandCursor()
        }
    }

    private func primaryButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule(style: .continuous).fill(LauncherTheme.tint(.demos).opacity(enabled ? 1 : 0.4)))
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
    }
}
