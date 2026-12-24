import Foundation

/// What a workspace folder supports, detected from files on disk.
///
/// - Services / Logs: a registry next to `up.sh`, `down.sh`, `status.sh`.
/// - Tools: registry `tools`.
/// - Checks: registry `jobs`, or conventional commands from Package.swift,
///   package.json, go.mod, Cargo.toml, Makefile, `.husky/`.
/// - Git: the root and nested repos (two levels deep).
/// - Audio QA: the Prushka web audio-qa feature folder.
/// - Demos: the Prushka web `scripts/demo-admin.mjs` CLI.
/// - Content: the promo videos folder `front/promo/series`.
struct WorkspaceProfile: Sendable, Equatable {
    var root: URL
    var registry: RegistryFile?
    /// Registry path relative to root, e.g. `scripts/registry.json`.
    var registryPath: String?
    var registryError: String?
    /// Folder that holds `up.sh` / `down.sh` / `status.sh` (registry folder) when all exist.
    var scriptsDir: URL?
    var serviceGroups: [ServiceGroupInfo] = []
    var qualityGroups: [QualityGroupInfo] = []
    var checksSource: ChecksSource = .none
    var tools: [RegistryTool] = []
    var gitRepos: [NestedGitRepo] = []
    var hasAudioQa = false
    var hasDemos = false
    var hasContent = false
    var stacks: [String] = []

    enum ChecksSource: String, Sendable {
        case registry
        case detected
        case none
    }

    static func empty(root: URL) -> WorkspaceProfile {
        WorkspaceProfile(root: root)
    }

    var hasServices: Bool { scriptsDir != nil && !serviceGroups.isEmpty }

    var serviceFamilies: [ServiceFamily] { serviceGroups.flatMap(\.families) }

    var unitIDs: [String] { serviceFamilies.flatMap { $0.variants.map(\.id) } }

    var qualityFamilies: [QualityFamily] { qualityGroups.flatMap(\.families) }

    var qualityJobs: [QualityJob] {
        qualityFamilies.flatMap { family in
            family.variants.compactMap { family.job(variantID: $0.id) }
        }
    }

    var defaultUp: [String]? {
        guard hasServices, let args = registry?.defaultUp, !args.isEmpty else { return nil }
        return args
    }

    func supports(_ section: AppSection) -> Bool {
        switch section {
        case .services, .logs: hasServices
        case .checks: !qualityGroups.isEmpty
        case .git: !gitRepos.isEmpty
        case .tools: !tools.isEmpty
        case .audioQa: hasAudioQa
        case .demos: hasDemos
        case .content: hasContent
        case .settings: true
        }
    }

    var sections: [AppSection] {
        AppSection.allCases.filter(supports)
    }

    func serviceFamily(containingUnitID id: String) -> ServiceFamily? {
        serviceFamilies.first { family in family.variants.contains { $0.id == id } }
    }

    func qualityFamily(containingJobID id: String) -> QualityFamily? {
        qualityFamilies.first { family in family.variants.contains { $0.id == id } }
    }

    func qualityJob(id: String) -> QualityJob? {
        qualityJobs.first { $0.id == id }
    }

    func gitRepo(id: String) -> NestedGitRepo? {
        gitRepos.first { $0.id == id }
    }

    func unitTitle(_ id: String) -> String {
        serviceFamily(containingUnitID: id)?.title ?? id
    }

    func unitChip(_ id: String) -> String {
        guard let family = serviceFamily(containingUnitID: id), family.variants.count > 1 else { return "" }
        return family.variant(id: id)?.chip ?? ""
    }

    /// Short capability badges for Settings and the switcher.
    var badges: [String] {
        var result: [String] = []
        if hasServices {
            result.append("Services \(unitIDs.count)")
        } else if registryPath != nil {
            result.append("Registry")
        }
        result.append(contentsOf: stacks)
        if !gitRepos.isEmpty {
            result.append(gitRepos.count == 1 ? "Git" : "Git ×\(gitRepos.count)")
        }
        if !tools.isEmpty {
            result.append("Tools \(tools.count)")
        }
        if hasDemos {
            result.append("Demos")
        }
        if hasContent {
            result.append("Content")
        }
        if hasAudioQa {
            result.append("Audio QA")
        }
        return result
    }
}

enum WorkspaceProbe {
    /// Registry locations, in priority order.
    static let registryCandidates = ["scripts/registry.json", ".launcher/registry.json"]
    static let serviceScripts = ["up.sh", "down.sh", "status.sh"]
    static let audioQaMarker = "front/apps/web/src/features/audio-qa"
    static let demosMarker = DemoPaths.script

    static func probe(root: URL) -> WorkspaceProfile {
        let root = root.standardizedFileURL
        var profile = WorkspaceProfile.empty(root: root)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return profile
        }

        loadRegistry(into: &profile)

        if let jobs = profile.registry?.jobs, !jobs.isEmpty {
            profile.qualityGroups = QualityCatalog.fromRegistry(jobs.filter { Safety.isSafeID($0.id) })
            profile.checksSource = .registry
            // Still report the stack for badges.
            profile.stacks = QualityCatalog.detect(root: root).stacks
        } else {
            let detected = QualityCatalog.detect(root: root)
            profile.qualityGroups = detected.groups
            profile.stacks = detected.stacks
            profile.checksSource = detected.groups.isEmpty ? .none : .detected
        }

        profile.gitRepos = GitCatalog.discover(root: root)
        profile.hasAudioQa = FileManager.default.fileExists(
            atPath: root.appendingPathComponent(audioQaMarker).path
        )
        profile.hasDemos = FileManager.default.fileExists(
            atPath: root.appendingPathComponent(demosMarker).path
        )
        profile.hasContent = FileManager.default.fileExists(
            atPath: root.appendingPathComponent(ContentCatalog.marker).path
        )
        return profile
    }

    private static func loadRegistry(into profile: inout WorkspaceProfile) {
        let fm = FileManager.default
        for candidate in registryCandidates {
            let url = profile.root.appendingPathComponent(candidate)
            guard fm.fileExists(atPath: url.path) else { continue }
            profile.registryPath = candidate
            do {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode(RegistryFile.self, from: data)
                // Drop entries with unsafe ids so they never reach argv or file paths.
                let units = decoded.units.filter { Safety.isSafeID($0.id) }
                let tools = decoded.tools.filter { tool in
                    Safety.isSafeID(tool.id)
                        && (try? Safety.validateTool(tool, root: profile.root).get()) != nil
                }
                profile.registry = RegistryFile(
                    version: decoded.version,
                    name: decoded.name,
                    units: units,
                    jobs: decoded.jobs,
                    tools: tools,
                    defaultUp: decoded.defaultUp,
                    defaultUpSummary: decoded.defaultUpSummary
                )
                profile.tools = tools
                let dir = url.deletingLastPathComponent()
                if serviceScripts.allSatisfy({ fm.fileExists(atPath: dir.appendingPathComponent($0).path) }) {
                    profile.scriptsDir = dir
                    profile.serviceGroups = ServiceCatalog.build(units: units)
                }
            } catch {
                profile.registryError = "\(candidate): \(error.localizedDescription)"
            }
            return
        }
    }
}
