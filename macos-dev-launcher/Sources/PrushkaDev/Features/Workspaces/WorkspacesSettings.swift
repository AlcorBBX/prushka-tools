import SwiftUI

/// Settings card: saved workspaces, add / scan / rename / remove, and what the
/// active one was detected to support.
struct WorkspacesSettings: View {
    @Environment(LauncherModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var badges: [UUID: [String]] = [:]
    @State private var renamingID: UUID?
    @State private var renameDraft = ""
    @State private var scanParent: URL?
    @State private var scanResults: [URL] = []
    @State private var scanBadges: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Workspaces")
                GroupedCard {
                    if model.workspaces.workspaces.isEmpty {
                        Text("No workspaces yet. Add a project folder: sections appear for what it has (registry scripts, git, Swift / Node / Go checks).")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(14)
                    }
                    ForEach(Array(model.workspaces.workspaces.enumerated()), id: \.element.id) { index, workspace in
                        if index > 0 {
                            CardDivider()
                        }
                        row(workspace, index: index)
                    }
                    CardDivider()
                    HStack(spacing: 10) {
                        Button("Add Folder…") { addFolder() }
                            .buttonStyle(PressStyle())
                        Button("Scan Folder…") { scanFolder() }
                            .buttonStyle(PressStyle())
                            .help("Find project folders one level inside a parent folder")
                        Spacer(minLength: 0)
                        Text("⌃⌘1–9 to switch")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                }
                if !scanResults.isEmpty || scanParent != nil {
                    scanCard
                }
            }

            if model.activeWorkspace != nil {
                detailsCard
            }
        }
        .task(id: model.workspaces.workspaces.map(\.path)) {
            await loadBadges()
        }
        .onChange(of: model.profile) { _, _ in
            if let id = model.workspaces.activeID {
                badges[id] = model.profile.badges
            }
        }
    }

    // MARK: Rows

    private func row(_ workspace: Workspace, index: Int) -> some View {
        let active = workspace.id == model.workspaces.activeID
        return HStack(alignment: .center, spacing: 12) {
            WorkspaceBadge(name: workspace.name, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if renamingID == workspace.id {
                        TextField("Name", text: $renameDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LauncherTheme.field(scheme))
                            }
                            .frame(maxWidth: 220)
                            .onSubmit { commitRename() }
                            .onExitCommand { renamingID = nil }
                    } else {
                        Text(workspace.name)
                            .font(.system(size: 15, weight: .medium))
                            .onTapGesture(count: 2) { beginRename(workspace) }
                    }
                    if active {
                        StatusChip(title: "Active", tint: .green)
                    }
                    if !workspace.exists {
                        StatusChip(title: "Missing", tint: .orange)
                    }
                    if index < 9 {
                        Text("⌃⌘\(index + 1)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(workspace.displayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(workspace.path)
                let list = badges[workspace.id] ?? []
                if !list.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(list, id: \.self) { badge in
                            StatusChip(title: badge, tint: LauncherTheme.tint(.settings))
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                if !active {
                    Button("Open") {
                        Task { await model.switchWorkspace(to: workspace.id) }
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!workspace.exists)
                }
                Menu {
                    Button("Rename") { beginRename(workspace) }
                    Button("Reveal in Finder") { model.revealWorkspace(workspace) }
                        .disabled(!workspace.exists)
                    Divider()
                    Button("Remove from List", role: .destructive) { remove(workspace) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(active ? LauncherTheme.tint(.settings).opacity(0.06) : Color.clear)
    }

    // MARK: Scan

    private var scanCard: some View {
        GroupedCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(scanTitle)
                        .font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                    if scanResults.count > 1 {
                        Button("Add All") { addAll() }
                            .buttonStyle(PressStyle())
                    }
                    Button("Done") {
                        scanResults = []
                        scanParent = nil
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(14)
                ForEach(scanResults, id: \.path) { url in
                    CardDivider()
                    HStack(spacing: 12) {
                        WorkspaceBadge(name: url.lastPathComponent, size: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent)
                                .font(.system(size: 14, weight: .medium))
                            Text(scanBadges[url.path] ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button("Add") {
                            Task {
                                await model.addWorkspace(path: url.path, activate: false)
                                scanResults.removeAll { $0 == url }
                            }
                        }
                        .buttonStyle(PressStyle())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var scanTitle: String {
        let parent = scanParent?.lastPathComponent ?? "folder"
        if scanResults.isEmpty {
            return "No new projects in \(parent)"
        }
        return "\(scanResults.count) new project\(scanResults.count == 1 ? "" : "s") in \(parent)"
    }

    // MARK: Details

    private var detailsCard: some View {
        let profile = model.profile
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("Detected in \(model.workspaceName)")
                Spacer(minLength: 0)
                if model.isProbing {
                    ProgressView().controlSize(.small)
                }
                Button("Rescan") {
                    Task { await model.rescanWorkspace() }
                }
                .buttonStyle(PressStyle())
                .font(.system(size: 12, weight: .semibold))
            }
            GroupedCard {
                detail("Registry", profile.registryPath ?? "None (scripts/registry.json or .launcher/registry.json)", ok: profile.registryPath != nil)
                CardDivider()
                detail(
                    "Services",
                    profile.hasServices
                        ? "\(profile.unitIDs.count) units via up.sh / down.sh / status.sh"
                        : (profile.registryPath == nil ? "Needs a registry with up/down/status scripts" : "up.sh, down.sh, status.sh missing next to registry"),
                    ok: profile.hasServices
                )
                CardDivider()
                detail("Checks", checksText(profile), ok: !profile.qualityGroups.isEmpty)
                CardDivider()
                detail(
                    "Git",
                    profile.gitRepos.isEmpty ? "No repositories found" : profile.gitRepos.map(\.displayName).joined(separator: ", "),
                    ok: !profile.gitRepos.isEmpty
                )
                CardDivider()
                detail("Tools", profile.tools.isEmpty ? "None in registry" : profile.tools.map(\.shortTitle).joined(separator: ", "), ok: !profile.tools.isEmpty)
                if profile.hasDemos {
                    CardDivider()
                    detail("Demos", "front/apps/web demo-admin", ok: true)
                }
                if profile.hasAudioQa {
                    CardDivider()
                    detail("Audio QA", "front/apps/web audio-qa", ok: true)
                }
            }
            if let error = profile.registryError {
                ErrorBanner(message: "Registry could not be read: \(error)")
            }
            Text("Sections in the sidebar follow what is found here. Edit the registry and press Rescan (⇧⌘R) to pick up changes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    private func checksText(_ profile: WorkspaceProfile) -> String {
        let count = profile.qualityJobs.count
        switch profile.checksSource {
        case .registry: return "\(count) from registry jobs"
        case .detected: return "\(count) detected (\(profile.stacks.joined(separator: ", ")))"
        case .none: return "Nothing detected"
        }
    }

    private func detail(_ title: String, _ value: String, ok: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(ok ? Color.green : Color.secondary)
                .font(.system(size: 13))
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 80, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Actions

    private func loadBadges() async {
        let list = model.workspaces.workspaces
        let computed = await Task.detached(priority: .utility) {
            var result: [UUID: [String]] = [:]
            for workspace in list where workspace.exists {
                result[workspace.id] = WorkspaceProbe.probe(root: workspace.url).badges
            }
            return result
        }.value
        badges = computed
    }

    private func beginRename(_ workspace: Workspace) {
        renameDraft = workspace.name
        renamingID = workspace.id
    }

    private func commitRename() {
        if let id = renamingID {
            model.renameWorkspace(id: id, to: renameDraft)
        }
        renamingID = nil
    }

    private func remove(_ workspace: Workspace) {
        let ok = Confirm.ask(
            title: "Remove \(workspace.name)?",
            message: "Removes it from the launcher list only. Files on disk stay untouched.",
            confirm: "Remove",
            style: .informational
        )
        guard ok else { return }
        Task { await model.removeWorkspace(id: workspace.id) }
    }

    private func addFolder() {
        guard let url = WorkspacePicker.chooseFolder(
            message: "Choose a project folder to add as a workspace",
            prompt: "Add",
            startingAt: model.activeWorkspace.map { $0.url.deletingLastPathComponent().path }
        ) else { return }
        Task { await model.addWorkspace(path: url.path) }
    }

    private func scanFolder() {
        guard let parent = WorkspacePicker.chooseFolder(
            message: "Choose a parent folder; projects one level inside it will be listed",
            prompt: "Scan",
            startingAt: model.activeWorkspace.map { $0.url.deletingLastPathComponent().path }
        ) else { return }
        let known = Set(model.workspaces.workspaces.map(\.path))
        scanParent = parent
        let found = WorkspaceDiscovery.candidates(in: parent)
            .filter { !known.contains(WorkspaceStore.normalize($0.path)) }
        scanResults = found
        scanBadges = [:]
        Task {
            let computed = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: found.map {
                    ($0.path, WorkspaceProbe.probe(root: $0).badges.joined(separator: " · "))
                })
            }.value
            scanBadges = computed
        }
    }

    private func addAll() {
        let urls = scanResults
        Task {
            for url in urls {
                await model.addWorkspace(path: url.path, activate: false)
            }
            scanResults = []
            scanParent = nil
        }
    }
}
