import SwiftUI

struct GitView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showLazygit = false
    @State private var lazygitExecutable = ""
    @State private var lazygitCwd: URL?
    @State private var lazygitRepoLabel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let actionError = model.actionError {
                ErrorBanner(message: actionError)
            }
            if !model.rootIsValid {
                GroupedCard {
                    Text("Pick a workspace folder in the workspace menu or Settings. Git finds the root repo and nested repos.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
            } else {
                repoPicker
                messageCard
                statusCard
                unpushedCard
                lazygitCard
            }
        }
        .onAppear {
            Task { await model.refreshGitStatus() }
        }
        .onChange(of: model.repoRoot) { _, _ in
            Task { await model.refreshGitStatus() }
        }
        .sheet(isPresented: $showLazygit, onDismiss: {
            Task { await model.refreshGitStatus() }
        }) {
            if let cwd = lazygitCwd, !lazygitExecutable.isEmpty {
                LazygitSheet(
                    executable: lazygitExecutable,
                    workingDirectory: cwd,
                    repoLabel: lazygitRepoLabel,
                    extraPath: model.loginShellPath,
                    onClose: { showLazygit = false }
                )
                .frame(minWidth: 860, minHeight: 560)
            } else {
                VStack(spacing: 12) {
                    Text("Could not prepare lazygit session.")
                        .font(.callout)
                    Button("Close") { showLazygit = false }
                        .buttonStyle(PressStyle())
                }
                .padding(24)
            }
        }
    }

    private var repoPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SectionLabel("Repository")
                Spacer(minLength: 0)
                if model.gitBusy {
                    ProgressView().controlSize(.small)
                }
            }
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(model.profile.gitRepos) { repo in
                    let available = model.gitRepoIsAvailable(repo)
                    let selected = model.selectedGitRepoID == repo.id
                    Button {
                        model.selectGitRepo(repo.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: repo.isRoot ? "folder.fill" : "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .semibold))
                                .opacity(0.8)
                            Text(repo.isRoot ? repo.label : repo.relativePath)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .foregroundStyle(selected ? .white : (available ? .primary : .secondary))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background {
                            Capsule(style: .continuous)
                                .fill(selected ? LauncherTheme.tint(.git) : LauncherTheme.card(scheme))
                        }
                        .overlay {
                            Capsule(style: .continuous)
                                .stroke(selected ? Color.clear : LauncherTheme.stroke(scheme), lineWidth: 1)
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!available)
                    .opacity(available ? 1 : 0.45)
                    .agentTarget("git-repo-\(repo.id)")
                    .help(available ? repo.displayName : "No .git under \(repo.displayName)")
                }
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                SectionLabel(model.gitEntries.isEmpty ? "Changes" : "Changes · \(model.gitEntries.count)")
                Spacer(minLength: 0)
                if !model.gitBranch.isEmpty {
                    Text(model.gitBranch)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                if let upstream = model.gitUpstream {
                    Text(upstream)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.04)))
                }
                if model.gitAhead > 0 {
                    metaChip("↑\(model.gitAhead)", tint: LauncherTheme.tint(.git))
                }
                if model.gitBehind > 0 {
                    metaChip("↓\(model.gitBehind)", tint: Color(red: 0.94, green: 0.38, blue: 0.30))
                }
            }
            if let gitStatusError = model.gitStatusError {
                ErrorBanner(message: gitStatusError)
            }
            GroupedCard {
                VStack(alignment: .leading, spacing: 12) {
                    actionsRow
                    if !model.gitEntries.isEmpty {
                        HStack {
                            Text("\(model.gitStagedCount) staged · \(model.gitEntries.count - model.gitStagedCount) not staged")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 0)
                            selectAllButton
                        }
                    }
                    if model.gitEntries.isEmpty {
                        Text(model.gitStatusError == nil ? "Working tree clean." : " ")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    } else {
                        fileList
                    }
                }
                .padding(14)
            }
        }
    }

    @ViewBuilder
    private var unpushedCard: some View {
        if !model.gitUnpushedCommits.isEmpty || (!model.gitHasUpstream && model.gitStatusError == nil && !model.gitBranch.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(model.gitHasUpstream ? "Unpushed" : "Local only")
                GroupedCard {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.gitUnpushedCommits.isEmpty {
                            Text(
                                model.gitHasUpstream
                                    ? "Nothing to push — branch matches upstream."
                                    : "No upstream set. Local commits not on any remote will show here."
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(14)
                        } else {
                            ForEach(Array(model.gitUnpushedCommits.enumerated()), id: \.element.id) { index, commit in
                                if index > 0 {
                                    CardDivider()
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(commit.hash)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(LauncherTheme.tint(.git))
                                        .frame(width: 56, alignment: .leading)
                                    Text(commit.subject)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                            }
                        }
                    }
                }
                if !model.gitHasUpstream {
                    Text("Set upstream (git push -u) in lazygit before Push works from here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private var actionsRow: some View {
        let busy = model.gitBusy
        let noSelection = model.gitSelectedPaths.isEmpty
        let empty = model.gitEntries.isEmpty
        return HStack(alignment: .top, spacing: 8) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                PillButton(title: noSelection ? "Stage" : "Stage \(model.gitSelectedPaths.count)", symbol: "plus") {
                    Task { await model.stageGit(all: false) }
                }
                .disabled(noSelection || busy)
                .agentTarget("git-stage")
                PillButton(title: "Stage all", symbol: "plus.circle") {
                    Task { await model.stageGit(all: true) }
                }
                .disabled(busy || empty)
                .agentTarget("git-stage-all")
                PillButton(title: noSelection ? "Unstage" : "Unstage \(model.gitSelectedPaths.count)", symbol: "minus") {
                    Task { await model.unstageGit(all: false) }
                }
                .disabled(noSelection || busy)
                .agentTarget("git-unstage")
                PillButton(title: "Unstage all", symbol: "minus.circle") {
                    Task { await model.unstageGit(all: true) }
                }
                .disabled(busy || model.gitStagedCount == 0)
                .agentTarget("git-unstage-all")
            }
            Spacer(minLength: 0)
            Button {
                Task { await model.refreshGitStatus() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle())
            .disabled(busy)
            .help("Refresh")
            .agentTarget("git-refresh")
        }
    }

    private var selectAllButton: some View {
        let allSelected = !model.gitEntries.isEmpty && model.gitSelectedPaths.count == model.gitEntries.count
        return Button(allSelected ? "Clear selection" : "Select all") {
            if allSelected {
                model.clearGitPathSelection()
            } else {
                model.selectAllGitPaths()
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
        .pointingHandCursor()
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.gitEntries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    CardDivider()
                }
                Button {
                    model.toggleGitPath(entry.path)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: model.gitSelectedPaths.contains(entry.path) ? "checkmark.square.fill" : "square")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(
                                model.gitSelectedPaths.contains(entry.path)
                                    ? LauncherTheme.tint(.git)
                                    : Color.secondary
                            )
                        Text(entry.codeLabel)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .leading)
                        Text(entry.path)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        StatusChip(title: entry.statusLabel, tint: statusTint(entry.kind))
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
            }
        }
    }

    private var messageCard: some View {
        let draftEmpty = model.commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                SectionLabel("Commit")
                Spacer(minLength: 0)
                if model.gitStagedCount > 0 {
                    metaChip("\(model.gitStagedCount) staged", tint: Color(red: 0.20, green: 0.72, blue: 0.48))
                }
            }
            GroupedCard {
                VStack(alignment: .leading, spacing: 10) {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: Bindable(model).commitMessageDraft)
                            .font(.system(size: 13, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                        if draftEmpty {
                            Text("type(scope): Title\n\nDescription")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(minHeight: 96, maxHeight: 180)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LauncherTheme.field(scheme))
                    )
                    .agentTarget("git-message")

                    HStack(alignment: .center, spacing: 8) {
                        FlowLayout(spacing: 6, lineSpacing: 6) {
                            PillButton(
                                title: model.gitGenerating ? "Generating…" : "Generate",
                                symbol: "sparkles",
                                kind: .filled(LauncherTheme.tint(.git))
                            ) {
                                Task { await model.generateCommitMessage() }
                            }
                            .disabled(model.gitBusy || model.gitGenerating || model.gitStagedCount == 0)
                            .agentTarget("git-generate")

                            PillButton(title: "Commit", symbol: "checkmark", kind: .filled(Color(red: 0.20, green: 0.66, blue: 0.45))) {
                                Task { await model.commitWithDraft() }
                            }
                            .disabled(model.gitBusy || model.gitGenerating || draftEmpty || model.gitStagedCount == 0)
                            .agentTarget("git-commit")

                            if model.canPushGit {
                                PillButton(
                                    title: model.gitAhead > 1 ? "Push \(model.gitAhead)" : "Push",
                                    symbol: "arrow.up",
                                    kind: .filled(Color(red: 0.22, green: 0.48, blue: 0.98))
                                ) {
                                    Task { await model.pushGit() }
                                }
                                .disabled(model.gitBusy || model.gitGenerating)
                                .agentTarget("git-push")
                            }

                            PillButton(title: "Copy", symbol: "doc.on.doc") {
                                model.copyCommitMessage()
                            }
                            .disabled(draftEmpty)
                        }
                        Spacer(minLength: 0)
                        if model.gitGenerating || model.gitBusy {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .padding(12)
            }
            Text("Drafts with \(model.commitAgent.provider.label) from the staged diff as type(scope): Title + description. Commit runs git commit -F (hooks run); Push never forces.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var lazygitCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("lazygit")
            GroupedCard {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        lazygitText
                        Spacer(minLength: 12)
                        lazygitButton
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        lazygitText
                        lazygitButton
                    }
                }
                .padding(14)
            }
        }
    }

    private var lazygitText: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Full TUI for \(model.selectedGitRepo?.displayName ?? "the selected repo")")
                .font(.callout.weight(.medium))
            Text("Branches, rebase, stash, force-push — in an embedded terminal.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var lazygitButton: some View {
        PillButton(title: "Open lazygit", symbol: "terminal", kind: .tinted(LauncherTheme.tint(.git))) {
            openLazygitSheet()
        }
        .disabled(model.selectedGitRepo.map { !model.gitRepoIsAvailable($0) } ?? true)
    }

    private func openLazygitSheet() {
        switch model.prepareLazygitSession() {
        case .failure(let error):
            model.actionError = error.localizedDescription
        case .success(let session):
            model.actionError = nil
            lazygitExecutable = session.executable
            lazygitCwd = session.cwd
            lazygitRepoLabel = session.repo.label
            showLazygit = true
        }
    }

    private func statusTint(_ kind: GitPathKind) -> Color {
        switch kind {
        case .staged: Color(red: 0.20, green: 0.72, blue: 0.48)
        case .both: LauncherTheme.tint(.git)
        case .unstaged: Color(red: 0.95, green: 0.62, blue: 0.22)
        case .untracked: .secondary
        }
    }

    private func metaChip(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
    }
}
