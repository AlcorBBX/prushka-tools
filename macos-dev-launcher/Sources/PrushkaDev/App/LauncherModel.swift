import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class LauncherModel {
    public init() {}

    var section: AppSection = .services {
        didSet {
            guard section != oldValue, let id = workspaces.activeID else { return }
            workspaces.update(id: id) { $0.section = section.rawValue }
        }
    }
    let workspaces = WorkspaceStore()
    /// What the active workspace supports (registry, scripts, git, checks…).
    var profile = WorkspaceProfile.empty(root: URL(fileURLWithPath: "/"))
    /// Bumped on every workspace switch; async work started before a switch drops its result.
    public internal(set) var workspaceRevision = 0
    var isProbing = false
    var units: [UnitStatus] = []
    var checkedAt = ""
    var statusError: String?
    var actionError: String?
    var busyIDs: Set<String> = []
    var selectedToolID = ""
    var agentToolText: [String: String] = [:]
    var agentToolFlags: [String: Bool] = [:]
    var agentToolRevision = 0
    var toolOutput = ""
    var toolOutputTitle = ""
    var selectedLogID = ""
    var logText = ""
    var expandedQualityJobID: String?
    var qualityRuns: [String: QualityRunState] = [:]
    var expandedServiceFamilyID: String?
    var serviceLogs: [String: ServiceLogState] = [:]

    // MARK: Git
    var selectedGitRepoID = ""
    var gitBranch = ""
    var gitUpstream: String?
    var gitAhead = 0
    var gitBehind = 0
    var gitEntries: [GitFileEntry] = []
    var gitUnpushedCommits: [GitCommitEntry] = []
    var gitSelectedPaths: Set<String> = []
    var commitMessageDraft = ""
    var gitBusy = false
    var gitGenerating = false
    var gitStatusError: String?
    var commitAgent = CommitAgentConfig.load()

    /// Plain `git push` only works with a tracked upstream that is behind local.
    var canPushGit: Bool { gitHasUpstream && gitAhead > 0 }

    var gitStagedCount: Int { gitEntries.filter { $0.kind == .staged || $0.kind == .both }.count }

    var gitHasUpstream: Bool { gitUpstream != nil }

    // MARK: Self-rebuild
    var isRebuilding = false
    var rebuildLog = ""

    private var didBoot = false
    private var loginPath = ""
    private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var lastStatusCheck = ContinuousClock.now
    private static let idleStatusInterval: Duration = .seconds(10)
    private var serviceLogPollTask: Task<Void, Never>?
    private var statusChain: Task<Void, Never>?
    private var activeProcess: ManagedProcess?
    private var rebuildProcess: ManagedProcess?

    var activeWorkspace: Workspace? { workspaces.active }

    var workspaceName: String { activeWorkspace?.name ?? "No workspace" }

    var repoRoot: String { activeWorkspace?.path ?? "" }

    var rootIsValid: Bool { validatedRoot != nil }

    var validatedRoot: URL? {
        if case .success(let url) = Safety.validateRepo(repoRoot) {
            return url
        }
        return nil
    }

    var registry: RegistryFile? { profile.registry }

    var tools: [RegistryTool] { profile.tools }

    /// Sections shown in the sidebar for the active workspace (Settings always).
    var availableSections: [AppSection] {
        rootIsValid ? profile.sections : [.settings]
    }

    func supports(_ section: AppSection) -> Bool {
        availableSections.contains(section)
    }

    var selectedTool: RegistryTool? {
        tools.first { $0.id == selectedToolID } ?? tools.first
    }

    var selectedGitRepo: NestedGitRepo? {
        profile.gitRepo(id: selectedGitRepoID) ?? profile.gitRepos.first
    }

    func gitRepoIsAvailable(_ repo: NestedGitRepo) -> Bool {
        guard let root = validatedRoot else { return false }
        return Safety.gitRepoAvailable(repo: repo, root: root)
    }

    /// Login-shell PATH used for `git` / `agent` / `lazygit` resolution.
    var loginShellPath: String { loginPath }

    /// Resolves lazygit binary + nested-repo cwd for the in-app PTY sheet.
    func prepareLazygitSession() -> Result<(executable: String, cwd: URL, repo: NestedGitRepo), Safety.Failure> {
        guard let root = validatedRoot, let repo = selectedGitRepo else {
            return .failure(.invalidRepo)
        }
        let cwd: URL
        switch Safety.gitRepoURL(repo: repo, root: root) {
        case .failure(let error):
            return .failure(error)
        case .success(let url):
            cwd = url
        }
        switch Safety.requireBinaryOnPath("lazygit", extraPath: loginPath) {
        case .failure(let error):
            return .failure(error)
        case .success(let executable):
            return .success((executable, cwd, repo))
        }
    }

    var checkedLabel: String {
        guard !checkedAt.isEmpty else { return "Waiting for status" }
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: checkedAt) else { return checkedAt }
        return date.formatted(date: .omitted, time: .standard)
    }

    public func bootstrap() async {
        guard !didBoot else { return }
        didBoot = true
        if workspaces.workspaces.isEmpty, let detected = RepoRoot.detect() {
            let created = workspaces.add(path: detected.path)
            workspaces.activate(id: created.id)
        } else if let id = workspaces.activeID {
            workspaces.activate(id: id)
        }
        loginPath = await ProcessRunner.captureLoginPath()
        await loadActiveWorkspace()
        startPolling()
    }

    // MARK: - Workspaces

    /// Anything a switch would interrupt (tool runs, checks, commit-message drafts).
    var runningWorkDescription: String? {
        var parts: [String] = []
        let tools = busyIDs.filter { $0.hasPrefix("tool:") }.count
        let checks = qualityRuns.values.filter(\.isRunning).count
        if tools > 0 { parts.append(tools == 1 ? "a tool" : "\(tools) tools") }
        if checks > 0 { parts.append(checks == 1 ? "a check" : "\(checks) checks") }
        if gitGenerating { parts.append("commit message generation") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Switches the active workspace. Services keep running; in-app jobs are stopped.
    @discardableResult
    func switchWorkspace(to id: UUID, confirmed: Bool = false) async -> Bool {
        guard id != workspaces.activeID, let target = workspaces.workspace(id: id) else { return false }
        if let running = runningWorkDescription {
            if !confirmed {
                let ok = Confirm.ask(
                    title: "Switch to \(target.name)?",
                    message: "Stops \(running) running in \(workspaceName). Services keep running in the background.",
                    confirm: "Stop & Switch",
                    style: .warning
                )
                guard ok else { return false }
            }
            cancelInAppWork()
        }
        workspaces.activate(id: id)
        await loadActiveWorkspace()
        return true
    }

    /// Adds a folder as a workspace and (optionally) switches to it.
    @discardableResult
    func addWorkspace(path: String, activate: Bool = true) async -> Workspace? {
        switch Safety.validateRepo(path) {
        case .failure(let error):
            actionError = error.localizedDescription
            return nil
        case .success(let url):
            let name = WorkspaceProbe.probe(root: url).registry?.name
            let workspace = workspaces.add(path: url.path, name: name)
            actionError = nil
            if activate {
                if workspaces.activeID == nil || workspaces.activeID == workspace.id {
                    workspaces.activate(id: workspace.id)
                    await loadActiveWorkspace()
                } else {
                    await switchWorkspace(to: workspace.id)
                }
            }
            return workspace
        }
    }

    func removeWorkspace(id: UUID) async {
        let wasActive = workspaces.activeID == id
        if wasActive, runningWorkDescription != nil {
            cancelInAppWork()
        }
        workspaces.remove(id: id)
        if wasActive {
            if let next = workspaces.activeID {
                workspaces.activate(id: next)
            }
            await loadActiveWorkspace()
        }
    }

    func renameWorkspace(id: UUID, to name: String) {
        workspaces.rename(id: id, to: name)
    }

    /// Re-reads registry / scripts / git layout for the active workspace.
    func rescanWorkspace() async {
        await reloadProfile()
        await refreshStatus()
        if supports(.git) {
            await refreshGitStatus()
        }
    }

    func revealWorkspace(_ workspace: Workspace) {
        NSWorkspace.shared.activateFileViewerSelecting([workspace.url])
    }

    private func cancelInAppWork() {
        activeProcess?.terminate()
        for run in qualityRuns.values where run.isRunning {
            run.process?.terminate()
        }
    }

    private func loadActiveWorkspace() async {
        workspaceRevision &+= 1
        resetWorkspaceState()
        await reloadProfile()
        let saved = activeWorkspace
        if let raw = saved?.section, let restored = AppSection(rawValue: raw), supports(restored) {
            section = restored
        } else if !supports(section) {
            section = availableSections.first ?? .settings
        }
        if let repoID = saved?.gitRepoID, profile.gitRepo(id: repoID) != nil {
            selectedGitRepoID = repoID
        } else {
            selectedGitRepoID = profile.gitRepos.first?.id ?? ""
        }
        await refreshStatus()
        if section == .git {
            await refreshGitStatus()
        }
    }

    private func resetWorkspaceState() {
        units = []
        checkedAt = ""
        statusError = nil
        actionError = nil
        busyIDs = []
        toolOutput = ""
        toolOutputTitle = ""
        agentToolText = [:]
        agentToolFlags = [:]
        logText = ""
        expandedQualityJobID = nil
        qualityRuns = [:]
        expandedServiceFamilyID = nil
        stopServiceLogPolling()
        serviceLogs = [:]
        gitSelectedPaths = []
        commitMessageDraft = ""
        gitStatusError = nil
        clearGitSnapshot()
    }

    func unit(id: String) -> UnitStatus? {
        units.first { $0.id == id }
    }

    func label(for id: String) -> String {
        unit(id: id)?.label ?? registry?.units.first { $0.id == id }?.label ?? id
    }

    func unitTitle(_ id: String) -> String { profile.unitTitle(id) }

    func unitChip(_ id: String) -> String { profile.unitChip(id) }

    /// Ids the local agent API may address in this workspace.
    var agentKnownIDs: AgentKnownIDs {
        AgentKnownIDs(
            units: Set(profile.unitIDs),
            checks: Set(profile.qualityJobs.map(\.id)),
            gitRepos: Set(profile.gitRepos.map(\.id)),
            tools: Set(profile.tools.map(\.id))
        )
    }

    /// Log tabs: units reported by status, else the registry order.
    var logUnitIDs: [String] {
        let fromStatus = units.map(\.id).filter { profile.unitIDs.contains($0) }
        return fromStatus.isEmpty ? profile.unitIDs : fromStatus
    }

    func isBusy(_ id: String) -> Bool {
        busyIDs.contains(id) || busyIDs.contains("bundle")
    }

    func refreshStatus() async {
        let previous = statusChain
        let task = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            await self.loadStatus()
        }
        statusChain = task
        await task.value
    }

    func start(unitID: String) async {
        switch Safety.validateUnitID(unitID, known: profile.unitIDs) {
        case .failure(let error):
            actionError = error.localizedDescription
        case .success(let id):
            await runScript(name: "up.sh", arguments: [id, "--bg"], busy: id)
        }
    }

    func stop(unitID: String, confirmed: Bool = false) async {
        switch Safety.validateUnitID(unitID, known: profile.unitIDs) {
        case .failure(let error):
            actionError = error.localizedDescription
        case .success(let id):
            if unit(id: id)?.showsExternalBadge == true && !confirmed {
                let ok = Confirm.ask(
                    title: "Stop external process?",
                    message: "\(unitTitle(id)) was not started by Prushka L. Stopping it will terminate whatever is on that port.",
                    confirm: "Stop",
                    style: .warning
                )
                guard ok else { return }
            }
            await runScript(name: "down.sh", arguments: [id], busy: id)
        }
    }

    func startDefault() async {
        guard let args = profile.defaultUp else {
            actionError = "This workspace registry has no defaultUp."
            return
        }
        await runScript(name: "up.sh", arguments: args, busy: "bundle")
    }

    func stopAll(confirmed: Bool = false) async {
        if !confirmed {
            let ok = Confirm.ask(
                title: "Stop all services?",
                message: "This stops every known unit in \(workspaceName), including processes started outside the launcher if they match the usual ports.",
                confirm: "Stop all",
                style: .warning
            )
            guard ok else { return }
        }
        await runScript(name: "down.sh", arguments: [], busy: "bundle")
    }

    func openTarget(for id: String) -> String? {
        if let openURL = registry?.units.first(where: { $0.id == id })?.openUrl {
            return openURL
        }
        return unit(id: id)?.url
    }

    func open(urlString: String?) {
        guard let urlString else { return }
        switch Safety.openableURL(urlString) {
        case .success(let url):
            NSWorkspace.shared.open(url)
        case .failure(let error):
            actionError = error.localizedDescription
        }
    }

    func selectLog(_ id: String) {
        if case .success = Safety.validateUnitID(id, known: profile.unitIDs) {
            selectedLogID = id
            reloadLog()
        }
    }

    func serviceLog(for unitID: String) -> ServiceLogState {
        if let existing = serviceLogs[unitID] {
            return existing
        }
        let created = ServiceLogState()
        serviceLogs[unitID] = created
        return created
    }

    func showService(unitID: String) {
        guard let family = profile.serviceFamily(containingUnitID: unitID) else { return }
        if expandedServiceFamilyID != family.id {
            expandedServiceFamilyID = family.id
            startServiceLogPolling()
        }
        refreshServiceLog(unitID: unitID)
    }

    func showCheck(id: String) {
        guard let family = profile.qualityFamily(containingJobID: id) else { return }
        expandedQualityJobID = family.id
    }

    func toggleServiceExpansion(_ familyID: String) {
        if expandedServiceFamilyID == familyID {
            expandedServiceFamilyID = nil
            stopServiceLogPolling()
        } else {
            expandedServiceFamilyID = familyID
            startServiceLogPolling()
        }
    }

    func refreshServiceLog(unitID: String) {
        guard let root = validatedRoot else {
            serviceLog(for: unitID).clear()
            return
        }
        let preferred = unit(id: unitID)?.logFile
        switch Safety.logFileURL(unitID: unitID, root: root, preferred: preferred) {
        case .success(let url):
            serviceLog(for: unitID).applyFileTail(LogTail.read(path: url.path))
        case .failure:
            serviceLog(for: unitID).clear()
        }
    }

    func run(tool: RegistryTool, text: [String: String], flags: [String: Bool]) async {
        guard let root = validatedRoot else {
            actionError = Self.noWorkspaceMessage
            return
        }
        let busy = "tool:\(tool.id)"
        guard !busyIDs.contains(busy) else { return }

        let prepared: (command: [String], cwd: URL)
        switch Safety.validateTool(tool, root: root) {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let value):
            prepared = value
        }

        var arguments = prepared.command
        for arg in tool.args {
            if arg.type == "boolean" {
                if flags[arg.name] == true {
                    arguments.append(arg.flag)
                }
                continue
            }
            let raw = text[arg.name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if raw.isEmpty {
                if arg.required {
                    actionError = "\(tool.label) needs \(arg.name)."
                    return
                }
                continue
            }
            switch Safety.sanitizeToolValue(raw, type: arg.type) {
            case .failure(let error):
                actionError = error.localizedDescription
                return
            case .success(let value):
                arguments.append(arg.flag)
                arguments.append(value)
            }
        }

        busyIDs.insert(busy)
        actionError = nil
        toolOutput = ""
        toolOutputTitle = tool.label
        let output = await ProcessRunner.run(
            arguments: arguments,
            cwd: prepared.cwd,
            extraPath: loginPath,
            onChunk: { [weak self] chunk in
                Task { @MainActor in
                    self?.appendToolOutput(chunk)
                }
            },
            onStart: { [weak self] process in
                Task { @MainActor in
                    self?.activeProcess = process
                }
            }
        )
        busyIDs.remove(busy)
        activeProcess = nil
        if output.cancelled {
            appendToolOutput("\nStopped.\n")
            return
        }
        if output.code != 0 {
            actionError = output.combined.isEmpty
                ? "\(tool.label) failed (\(output.code))"
                : nil
            if toolOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                toolOutput = output.combined
            }
        }
    }

    func cancelTool() {
        activeProcess?.terminate()
    }

    func toolIsRunning(_ id: String) -> Bool {
        busyIDs.contains("tool:\(id)")
    }

    func qualityRun(for id: String) -> QualityRunState {
        if let existing = qualityRuns[id] {
            return existing
        }
        let created = QualityRunState()
        qualityRuns[id] = created
        return created
    }

    func toggleQualityExpansion(_ id: String) {
        if expandedQualityJobID == id {
            expandedQualityJobID = nil
        } else {
            expandedQualityJobID = id
        }
    }

    func runQuality(_ job: QualityJob) async {
        guard let root = validatedRoot else {
            actionError = Self.noWorkspaceMessage
            return
        }
        let busy = "quality:\(job.id)"
        guard !busyIDs.contains(busy) else { return }

        let prepared: (command: [String], cwd: URL)
        switch Safety.validateQualityJob(job, root: root, known: profile.qualityJobs) {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let value):
            prepared = value
        }

        let state = qualityRun(for: job.id)
        if state.isRunning {
            return
        }
        state.resetForRun()
        busyIDs.insert(busy)
        actionError = nil

        let output = await ProcessRunner.run(
            arguments: prepared.command,
            cwd: prepared.cwd,
            extraPath: loginPath,
            coalesce: .milliseconds(120),
            onChunk: { [weak self] chunk in
                Task { @MainActor in
                    self?.qualityRun(for: job.id).append(chunk)
                }
            },
            onStart: { [weak self] process in
                Task { @MainActor in
                    guard let self else { return }
                    // Resolve once up front so later coalesced chunks don't recreate dictionary entries.
                    self.qualityRun(for: job.id).process = process
                }
            }
        )

        busyIDs.remove(busy)
        state.process = nil
        state.exitCode = output.code
        if output.cancelled {
            state.outcome = .cancelled
            state.append("\nCancelled.\n")
        } else if output.code == 0 {
            state.outcome = .succeeded
            if state.lastLine.isEmpty || state.lastLine == "Starting…" {
                state.lastLine = "Finished successfully"
            }
        } else {
            state.outcome = .failed
            if state.consoleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                state.append(output.combined.isEmpty ? "Failed (\(output.code))\n" : output.combined + "\n")
            }
            if state.lastLine.isEmpty || state.lastLine == "Starting…" {
                state.lastLine = "Failed (\(output.code))"
            }
        }
    }

    func cancelQuality(_ id: String) {
        qualityRun(for: id).process?.terminate()
    }

    // MARK: - Git

    func selectGitRepo(_ id: String) {
        guard prepareGitRepo(id) else { return }
        Task { await refreshGitStatus() }
    }

    func selectGitRepoAwaitingRefresh(_ id: String) async {
        guard prepareGitRepo(id) else { return }
        await refreshGitStatus()
    }

    private func prepareGitRepo(_ id: String) -> Bool {
        guard profile.gitRepo(id: id) != nil else { return false }
        selectedGitRepoID = id
        if let workspaceID = workspaces.activeID {
            workspaces.update(id: workspaceID) { $0.gitRepoID = id }
        }
        gitSelectedPaths = []
        commitMessageDraft = ""
        gitStatusError = nil
        clearGitSnapshot()
        return true
    }

    func toggleGitPath(_ path: String) {
        if gitSelectedPaths.contains(path) {
            gitSelectedPaths.remove(path)
        } else {
            gitSelectedPaths.insert(path)
        }
    }

    func selectAllGitPaths() {
        gitSelectedPaths = Set(gitEntries.map(\.path))
    }

    func clearGitPathSelection() {
        gitSelectedPaths = []
    }

    func refreshGitStatus() async {
        guard let root = validatedRoot, let repo = selectedGitRepo else {
            clearGitSnapshot()
            gitStatusError = Self.noWorkspaceMessage
            return
        }
        guard !gitBusy else { return }
        gitBusy = true
        defer { gitBusy = false }
        await refreshGitStatusUnlocked(root: root, repo: repo)
    }

    func stageGit(all: Bool) async {
        await mutateGit(all ? .stageAll : .stage(paths: Array(gitSelectedPaths)))
    }

    func unstageGit(all: Bool) async {
        await mutateGit(all ? .unstageAll : .unstage(paths: Array(gitSelectedPaths)))
    }

    func generateCommitMessage() async {
        guard let root = validatedRoot, let repo = selectedGitRepo else {
            actionError = Self.noWorkspaceMessage
            return
        }
        guard !gitGenerating else { return }
        gitGenerating = true
        actionError = nil
        defer { gitGenerating = false }

        let statusOut = await GitRunner.run(action: .status, repo: repo, root: root, extraPath: loginPath)
        let diffOut = await GitRunner.run(action: .cachedDiff, repo: repo, root: root, extraPath: loginPath)
        let logOut = await GitRunner.run(action: .shortLog, repo: repo, root: root, extraPath: loginPath)

        let statusText: String
        switch statusOut {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let output):
            statusText = output.stdout
        }

        let cachedDiff: String
        switch diffOut {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let output):
            cachedDiff = output.stdout
        }

        let shortLog: String
        switch logOut {
        case .failure:
            shortLog = ""
        case .success(let output):
            shortLog = output.code == 0 ? output.stdout : ""
        }

        switch await CommitMessageGenerator.generate(
            workspaceName: workspaceName,
            repo: repo,
            root: root,
            agent: commitAgent,
            extraPath: loginPath,
            statusText: statusText,
            cachedDiff: cachedDiff,
            shortLog: shortLog,
            stagedPaths: gitEntries.filter { $0.kind == .staged || $0.kind == .both }.map(\.path)
        ) {
        case .failure(let error):
            actionError = error.localizedDescription
        case .success(let message):
            commitMessageDraft = message
        }
    }

    /// Switches the commit-message agent and loads that provider's saved binary path.
    func setCommitAgentProvider(_ provider: CommitAgentProvider) {
        UserDefaults.standard.set(provider.rawValue, forKey: CommitAgentProvider.defaultsKey)
        commitAgent = CommitAgentConfig.load()
    }

    func setCommitAgentPath(_ path: String) {
        commitAgent.customPath = path
        commitAgent.save()
        commitAgent = CommitAgentConfig.load()
    }

    /// Empty restores the provider default (`haiku` for Claude Code, `auto` for Cursor).
    func setCommitAgentModel(_ value: String) {
        commitAgent.model = value
        commitAgent.save()
        commitAgent = CommitAgentConfig.load()
    }

    /// Resolved binary for the Settings status line, or the reason it is missing.
    var commitAgentStatus: Result<String, Safety.Failure> {
        commitAgent.resolveExecutable(extraPath: loginPath)
    }

    func copyCommitMessage() {
        let text = commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func commitWithDraft(confirmed: Bool = false) async {
        guard let root = validatedRoot, let repo = selectedGitRepo else {
            actionError = Self.noWorkspaceMessage
            return
        }
        let message = commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            actionError = "Generate or type a commit message first."
            return
        }
        if !confirmed {
            let ok = Confirm.ask(
                title: "Create commit?",
                message: "Commits staged changes in \(repo.displayName) with the message in the editor. Git hooks still run.",
                confirm: "Commit",
                style: .informational
            )
            guard ok else { return }
        }

        guard !gitBusy else { return }
        gitBusy = true
        actionError = nil
        defer { gitBusy = false }

        switch await GitRunner.run(
            action: .commit(message: message),
            repo: repo,
            root: root,
            extraPath: loginPath
        ) {
        case .failure(let error):
            actionError = error.localizedDescription
        case .success(let output):
            if output.code != 0 {
                actionError = output.combined.isEmpty
                    ? Safety.Failure.gitFailed("exit \(output.code)").localizedDescription
                    : Safety.Failure.gitFailed(Self.clip(output.combined, fallback: "exit \(output.code)")).localizedDescription
            } else {
                commitMessageDraft = ""
            }
        }
        await refreshGitStatusUnlocked(root: root, repo: repo)
    }

    func pushGit(confirmed: Bool = false) async {
        guard let root = validatedRoot, let repo = selectedGitRepo else {
            actionError = Self.noWorkspaceMessage
            return
        }
        if !confirmed {
            let ok = Confirm.ask(
                title: "Push to remote?",
                message: "Runs git push for \(repo.displayName) (current branch upstream). No --force.",
                confirm: "Push",
                style: .informational
            )
            guard ok else { return }
        }

        guard !gitBusy else { return }
        gitBusy = true
        actionError = nil
        defer { gitBusy = false }

        switch await GitRunner.run(action: .push, repo: repo, root: root, extraPath: loginPath) {
        case .failure(let error):
            actionError = error.localizedDescription
        case .success(let output):
            if output.code != 0 {
                actionError = output.combined.isEmpty
                    ? Safety.Failure.gitFailed("exit \(output.code)").localizedDescription
                    : Safety.Failure.gitFailed(Self.clip(output.combined, fallback: "exit \(output.code)")).localizedDescription
            }
        }
        await refreshGitStatusUnlocked(root: root, repo: repo)
    }

    // MARK: - Self-rebuild

    /// Launcher source tree for Rebuild & Relaunch (not tied to the workspace).
    var launcherSourcesURL: URL? { LauncherSources.locate() }

    func rebuildAndRelaunch() async {
        guard let launcherRoot = launcherSourcesURL else {
            actionError = Safety.Failure.missingLauncherSources.localizedDescription
            return
        }
        guard !isRebuilding else { return }

        let prepared: (script: URL, cwd: URL, app: URL)
        switch Safety.launcherPackageScript(launcherRoot: launcherRoot) {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let value):
            prepared = value
        }

        isRebuilding = true
        actionError = nil
        rebuildLog = "Rebuilding Prushka L…\n"
        defer {
            isRebuilding = false
            rebuildProcess = nil
        }

        let output = await ProcessRunner.run(
            arguments: ["/bin/bash", prepared.script.path],
            cwd: prepared.cwd,
            extraPath: loginPath,
            timeout: .seconds(600),
            coalesce: .milliseconds(100),
            onChunk: { [weak self] chunk in
                Task { @MainActor in
                    self?.appendRebuildLog(chunk)
                }
            },
            onStart: { [weak self] process in
                Task { @MainActor in
                    self?.rebuildProcess = process
                }
            }
        )

        if output.cancelled {
            appendRebuildLog("\nCancelled.\n")
            return
        }
        if output.code != 0 {
            if rebuildLog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                appendRebuildLog(output.combined)
            }
            actionError = Safety.Failure.rebuildFailed(
                output.combined.isEmpty ? "exit \(output.code)" : Self.clip(output.combined, fallback: "exit \(output.code)")
            ).localizedDescription
            return
        }

        appendRebuildLog("\nOpening new instance…\n")
        do {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            try await NSWorkspace.shared.openApplication(at: prepared.app, configuration: config)
        } catch {
            actionError = Safety.Failure.rebuildFailed(
                "Built OK, but could not open \(prepared.app.path): \(error.localizedDescription)"
            ).localizedDescription
            return
        }

        // Give the new instance a moment to start, then quit this process.
        try? await Task.sleep(for: .milliseconds(400))
        NSApp.terminate(nil)
    }

    func cancelRebuild() {
        rebuildProcess?.terminate()
    }

    private func appendRebuildLog(_ chunk: String) {
        rebuildLog += chunk
        if rebuildLog.count > 200_000 {
            rebuildLog.removeFirst(rebuildLog.count - 160_000)
        }
    }

    private func mutateGit(_ action: GitRunner.Action) async {
        guard let root = validatedRoot, let repo = selectedGitRepo else {
            actionError = Self.noWorkspaceMessage
            return
        }
        if case .stage(let paths) = action, paths.isEmpty {
            actionError = "Select at least one file to stage."
            return
        }
        if case .unstage(let paths) = action, paths.isEmpty {
            actionError = "Select at least one file to unstage."
            return
        }
        guard !gitBusy else { return }
        gitBusy = true
        actionError = nil
        defer { gitBusy = false }

        switch await GitRunner.run(action: action, repo: repo, root: root, extraPath: loginPath) {
        case .failure(let error):
            actionError = error.localizedDescription
        case .success(let output):
            if output.code != 0 {
                actionError = output.combined.isEmpty
                    ? Safety.Failure.gitFailed("exit \(output.code)").localizedDescription
                    : Safety.Failure.gitFailed(Self.clip(output.combined, fallback: "exit \(output.code)")).localizedDescription
            }
        }
        // Refresh outside busy lock via recursive call would nest; call status while still busy then clear.
        await refreshGitStatusUnlocked(root: root, repo: repo)
    }

    private func refreshGitStatusUnlocked(root: URL, repo: NestedGitRepo) async {
        let revision = workspaceRevision
        let result = await GitRunner.run(action: .status, repo: repo, root: root, extraPath: loginPath)
        guard revision == workspaceRevision else { return }
        switch result {
        case .failure(let error):
            clearGitSnapshot()
            gitStatusError = error.localizedDescription
        case .success(let output):
            if output.code != 0 {
                clearGitSnapshot()
                gitStatusError = output.combined.isEmpty
                    ? Safety.Failure.gitFailed("exit \(output.code)").localizedDescription
                    : Safety.Failure.gitFailed(Self.clip(output.combined, fallback: "exit \(output.code)")).localizedDescription
                return
            }
            let snapshot = GitPorcelain.parse(output.stdout)
            applyGitSnapshot(snapshot)
            gitStatusError = nil
            await loadUnpushedCommits(repo: repo, root: root, snapshot: snapshot)
        }
    }

    private func applyGitSnapshot(_ snapshot: GitStatusSnapshot) {
        gitBranch = snapshot.branch
        gitUpstream = snapshot.upstream
        gitAhead = snapshot.ahead
        gitBehind = snapshot.behind
        gitEntries = snapshot.entries
        gitSelectedPaths = gitSelectedPaths.intersection(Set(snapshot.entries.map(\.path)))
    }

    private func clearGitSnapshot() {
        gitBranch = ""
        gitUpstream = nil
        gitAhead = 0
        gitBehind = 0
        gitEntries = []
        gitUnpushedCommits = []
    }

    private func loadUnpushedCommits(
        repo: NestedGitRepo,
        root: URL,
        snapshot: GitStatusSnapshot
    ) async {
        let action: GitRunner.Action = snapshot.hasUpstream ? .unpushedLog : .localOnlyLog
        let revision = workspaceRevision
        let result = await GitRunner.run(action: action, repo: repo, root: root, extraPath: loginPath)
        guard revision == workspaceRevision else { return }
        switch result {
        case .failure:
            gitUnpushedCommits = []
        case .success(let output):
            // Missing upstream makes @{u}..HEAD fail — fall back to local-only.
            if output.code != 0, snapshot.hasUpstream {
                switch await GitRunner.run(action: .localOnlyLog, repo: repo, root: root, extraPath: loginPath) {
                case .success(let fallback) where fallback.code == 0:
                    gitUnpushedCommits = GitPorcelain.parseCommitLines(fallback.stdout)
                default:
                    gitUnpushedCommits = []
                }
                return
            }
            gitUnpushedCommits = output.code == 0 ? GitPorcelain.parseCommitLines(output.stdout) : []
        }
    }

    private func appendToolOutput(_ chunk: String) {
        toolOutput += chunk
        if toolOutput.count > 200_000 {
            toolOutput.removeFirst(toolOutput.count - 160_000)
        }
    }

    private func reloadProfile() async {
        guard let root = validatedRoot else {
            profile = .empty(root: URL(fileURLWithPath: repoRoot.isEmpty ? "/" : repoRoot))
            return
        }
        let revision = workspaceRevision
        isProbing = true
        let probed = await Task.detached(priority: .userInitiated) {
            WorkspaceProbe.probe(root: root)
        }.value
        guard revision == workspaceRevision else { return }
        isProbing = false
        profile = probed
        if !probed.tools.contains(where: { $0.id == selectedToolID }) {
            selectedToolID = probed.tools.first?.id ?? ""
        }
        if !probed.unitIDs.contains(selectedLogID) {
            selectedLogID = probed.unitIDs.first ?? ""
        }
        if probed.gitRepo(id: selectedGitRepoID) == nil {
            selectedGitRepoID = probed.gitRepos.first?.id ?? ""
        }
        if !supports(section) {
            section = availableSections.first ?? .settings
        }
    }

    private func loadStatus() async {
        defer { lastStatusCheck = .now }
        guard let root = validatedRoot else {
            statusError = activeWorkspace == nil ? nil : Safety.Failure.invalidRepo.localizedDescription
            units = []
            reloadLog()
            return
        }
        guard profile.hasServices, let scriptsDir = profile.scriptsDir else {
            statusError = nil
            units = []
            return
        }
        switch Safety.scriptURL(named: "status.sh", scriptsDir: scriptsDir) {
        case .failure(let error):
            statusError = error.localizedDescription
            reloadLog()
        case .success(let script):
            let revision = workspaceRevision
            let output = await ProcessRunner.run(
                arguments: ["/bin/bash", script.path, "--json"],
                cwd: root,
                extraPath: loginPath
            )
            guard revision == workspaceRevision else { return }
            guard output.code == 0, let document = Self.decodeStatus(output.stdout) else {
                statusError = Self.clip(output.combined, fallback: "status.sh failed (\(output.code))")
                reloadLog()
                return
            }
            statusError = nil
            let known = Set(profile.unitIDs)
            let fresh = document.units.filter { known.contains($0.id) }
            // Assign only real changes: every write redraws the views that read it.
            if units != fresh { units = fresh }
            checkedAt = document.checkedAt
            reloadLog()
            for unit in units where unit.isRunning {
                refreshServiceLog(unitID: unit.id)
            }
            if expandedServiceFamilyID != nil {
                refreshExpandedServiceLogs()
            }
        }
    }

    private func runScript(name: String, arguments: [String], busy: String) async {
        guard let root = validatedRoot else {
            actionError = Self.noWorkspaceMessage
            return
        }
        guard !busyIDs.contains(busy) else { return }

        guard let scriptsDir = profile.scriptsDir else {
            actionError = "\(workspaceName) has no up.sh / down.sh / status.sh next to its registry."
            return
        }
        let scriptURL: URL
        switch Safety.scriptURL(named: name, scriptsDir: scriptsDir) {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let url):
            scriptURL = url
        }

        let safeArgs: [String]
        let allowed = Set(profile.unitIDs).union(profile.defaultUp ?? [])
        switch Safety.validateScriptArguments(arguments, allowed: allowed) {
        case .failure(let error):
            actionError = error.localizedDescription
            return
        case .success(let args):
            safeArgs = args
        }

        busyIDs.insert(busy)
        actionError = nil
        let output = await ProcessRunner.run(
            arguments: ["/bin/bash", scriptURL.path] + safeArgs,
            cwd: root,
            extraPath: loginPath
        )
        busyIDs.remove(busy)
        if !output.cancelled, output.code != 0 {
            actionError = Self.clip(output.combined, fallback: "\(name) failed (\(output.code))")
        }
        await refreshStatus()
    }

    private func reloadLog() {
        guard let root = validatedRoot, profile.unitIDs.contains(selectedLogID) else {
            logText = ""
            return
        }
        let preferred = unit(id: selectedLogID)?.logFile
        switch Safety.logFileURL(unitID: selectedLogID, root: root, preferred: preferred) {
        case .success(let url):
            let text = LogTail.read(path: url.path)
            if logText != text { logText = text }
        case .failure:
            logText = ""
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                // Avoid fighting the UI while a long tool/check is streaming output.
                if !busyIDs.isEmpty { continue }
                // status.sh costs about 0.25 s of CPU, so poll slowly while nobody looks at it.
                let watched = NSApp.isActive && (section == .services || section == .logs)
                if !watched, ContinuousClock.now - lastStatusCheck < Self.idleStatusInterval { continue }
                await refreshStatus()
            }
        }
    }

    private func startServiceLogPolling() {
        serviceLogPollTask?.cancel()
        serviceLogPollTask = Task { @MainActor in
            while !Task.isCancelled {
                refreshExpandedServiceLogs()
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
            }
        }
    }

    private func stopServiceLogPolling() {
        serviceLogPollTask?.cancel()
        serviceLogPollTask = nil
    }

    private func refreshExpandedServiceLogs() {
        guard let familyID = expandedServiceFamilyID,
              let family = profile.serviceFamilies.first(where: { $0.id == familyID })
        else { return }
        for variant in family.variants {
            refreshServiceLog(unitID: variant.id)
        }
    }

    static let noWorkspaceMessage = "Choose a workspace folder (workspace menu or Settings)."

    private static func clip(_ text: String, fallback: String) -> String {
        let cleaned = text.replacingOccurrences(
            of: #"\u{1B}\[[0-9;]*[A-Za-z]"#,
            with: "",
            options: .regularExpression
        )
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? fallback : trimmed
        if value.count <= 1_200 {
            return value
        }
        return String(value.prefix(1_200)) + "…"
    }

    private static func decodeStatus(_ raw: String) -> StatusDocument? {
        let decoder = JSONDecoder()
        if let direct = try? decoder.decode(StatusDocument.self, from: Data(raw.utf8)) {
            return direct
        }
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}") else {
            return nil
        }
        return try? decoder.decode(StatusDocument.self, from: Data(raw[start...end].utf8))
    }
}

enum Confirm {
    @MainActor
    static func ask(title: String, message: String, confirm: String, style: NSAlert.Style) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

enum LogTail {
    static func read(path: String, maxBytes: Int = 64_000) -> String {
        guard FileManager.default.fileExists(atPath: path),
              let handle = FileHandle(forReadingAtPath: path)
        else {
            return ""
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        let data = handle.readDataToEndOfFile()
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
    }
}
