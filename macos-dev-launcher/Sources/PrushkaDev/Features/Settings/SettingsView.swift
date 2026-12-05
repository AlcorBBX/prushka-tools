import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var agentPathDraft = ""
    @State private var agentModelDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let actionError = model.actionError {
                ErrorBanner(message: actionError)
            }

            WorkspacesSettings()

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Launcher")
                GroupedCard {
                    row("Poll", value: "Every 2 seconds")
                    CardDivider()
                    row("Discovery", value: "Port and process, not only this app")
                    CardDivider()
                    row("Sandbox", value: "Off")
                }
                Text("Every section reads the active workspace. Switching keeps services running in the background.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }

            commitAgentSection

            rebuildSection
        }
        .onAppear {
            agentPathDraft = model.commitAgent.customPath
            agentModelDraft = model.commitAgent.model
        }
        .onChange(of: model.commitAgent) { _, newValue in
            agentPathDraft = newValue.customPath
            agentModelDraft = newValue.model
        }
    }

    private var commitAgentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Commit agent")
            GroupedCard {
                VStack(alignment: .leading, spacing: 12) {
                    Picker(
                        "Agent",
                        selection: Binding(
                            get: { model.commitAgent.provider },
                            set: { model.setCommitAgentProvider($0) }
                        )
                    ) {
                        ForEach(CommitAgentProvider.allCases) { provider in
                            Text(provider.label).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    TextField(
                        "Binary path (optional, default: \(model.commitAgent.provider.binaryName) on PATH)",
                        text: $agentPathDraft
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, design: .monospaced))
                    .padding(8)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LauncherTheme.field(scheme))
                    }
                    .onSubmit { saveAgentDrafts() }

                    TextField(
                        "Model (default: \(model.commitAgent.provider.defaultModel); \(model.commitAgent.provider.modelHint))",
                        text: $agentModelDraft
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, design: .monospaced))
                    .padding(8)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LauncherTheme.field(scheme))
                    }
                    .onSubmit { saveAgentDrafts() }

                    HStack(spacing: 10) {
                        Button("Save") { saveAgentDrafts() }
                            .buttonStyle(PressStyle())
                        Button("Choose…") { chooseAgentBinary() }
                            .buttonStyle(PressStyle())
                        Spacer(minLength: 0)
                        agentStatusLabel
                    }
                }
                .padding(14)
            }
            Text("Drafts commit messages in Git from the staged diff with model \(model.commitAgent.effectiveModel). Runs read-only with no tools; you still review and commit.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var agentStatusLabel: some View {
        switch model.commitAgentStatus {
        case .success(let path):
            Text(path)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.green)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)
        case .failure(let error):
            Text("Not found")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.orange)
                .help(error.localizedDescription)
        }
    }

    private func saveAgentDrafts() {
        model.setCommitAgentModel(agentModelDraft)
        model.setCommitAgentPath(agentPathDraft)
    }

    private func chooseAgentBinary() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "Choose"
        panel.message = "Select the \(model.commitAgent.provider.label) CLI binary"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        agentPathDraft = url.path
        model.setCommitAgentPath(url.path)
    }

    private var rebuildSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Update")
            GroupedCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(rebuildCaption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        if model.isRebuilding {
                            Button("Cancel") { model.cancelRebuild() }
                                .buttonStyle(PressStyle())
                                .foregroundStyle(.red)
                            ProgressView()
                                .controlSize(.small)
                            Text("Building…")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            Button {
                                Task { await model.rebuildAndRelaunch() }
                            } label: {
                                Text("Rebuild & Relaunch")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 7)
                                    .background(Capsule(style: .continuous).fill(LauncherTheme.tint(.settings)))
                            }
                            .buttonStyle(PressStyle())
                            .disabled(model.launcherSourcesURL == nil)
                        }
                        Spacer(minLength: 0)
                    }

                    if !model.rebuildLog.isEmpty {
                        ScrollView {
                            Text(model.rebuildLog)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(minHeight: 120, maxHeight: 220)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LauncherTheme.field(scheme))
                        )
                    }
                }
                .padding(14)
            }
            Text("Needs swift on your login PATH. Same as ./Scripts/package-app.sh in the launcher tree.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    private var rebuildCaption: String {
        guard let url = model.launcherSourcesURL else {
            return "Launcher sources not found next to this app, so it cannot rebuild itself."
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
        return "Rebuild this app from \(path) (debug), then open a new instance and quit this one."
    }

    private func row(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, weight: .medium))
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
