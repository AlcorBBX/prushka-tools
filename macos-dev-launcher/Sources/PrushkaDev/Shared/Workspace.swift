import Foundation
import Observation

/// A saved project folder the launcher can switch to.
struct Workspace: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var path: String
    var addedAt: Date
    var lastOpenedAt: Date?
    /// Last section shown for this workspace (restored on switch).
    var section: String?
    /// Last nested git repo selected in Git.
    var gitRepoID: String?

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        addedAt: Date = Date(),
        lastOpenedAt: Date? = nil,
        section: String? = nil,
        gitRepoID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.addedAt = addedAt
        self.lastOpenedAt = lastOpenedAt
        self.section = section
        self.gitRepoID = gitRepoID
    }

    var url: URL { URL(fileURLWithPath: path).standardizedFileURL }

    var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// `~/…` form for compact UI.
    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    static func defaultName(for path: String) -> String {
        let last = URL(fileURLWithPath: path).standardizedFileURL.lastPathComponent
        return last.isEmpty ? path : last
    }
}

/// Persists the workspace list and the active one in `UserDefaults`.
@MainActor
@Observable
final class WorkspaceStore {
    static let listKey = "workspaces.v1"
    static let activeKey = "workspaces.activeID"
    /// Pre-workspace builds stored one checkout path here.
    static let legacyRootKey = "repoRoot"

    private(set) var workspaces: [Workspace] = []
    private(set) var activeID: UUID?

    @ObservationIgnored
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    var active: Workspace? {
        guard let activeID else { return nil }
        return workspaces.first { $0.id == activeID }
    }

    /// Most recently opened first; stable for menus and ⌃⌘ shortcuts.
    var ordered: [Workspace] { workspaces }

    func workspace(id: UUID) -> Workspace? {
        workspaces.first { $0.id == id }
    }

    func workspace(path: String) -> Workspace? {
        let normalized = Self.normalize(path)
        return workspaces.first { $0.path == normalized }
    }

    /// Adds (or returns the existing) workspace for `path`.
    @discardableResult
    func add(path: String, name: String? = nil) -> Workspace {
        let normalized = Self.normalize(path)
        if let existing = workspace(path: normalized) {
            return existing
        }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let created = Workspace(
            name: trimmedName.isEmpty ? Workspace.defaultName(for: normalized) : trimmedName,
            path: normalized
        )
        workspaces.append(created)
        save()
        return created
    }

    func remove(id: UUID) {
        workspaces.removeAll { $0.id == id }
        if activeID == id {
            activeID = workspaces.first?.id
        }
        save()
    }

    func rename(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id: id) { $0.name = trimmed }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        workspaces.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func activate(id: UUID) {
        guard workspaces.contains(where: { $0.id == id }) else { return }
        activeID = id
        update(id: id) { $0.lastOpenedAt = Date() }
    }

    func update(id: UUID, _ change: (inout Workspace) -> Void) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        var copy = workspaces[index]
        change(&copy)
        guard copy != workspaces[index] else { return }
        workspaces[index] = copy
        save()
    }

    private func load() {
        if let data = defaults.data(forKey: Self.listKey),
           let decoded = try? JSONDecoder().decode([Workspace].self, from: data) {
            workspaces = decoded
        }
        if let raw = defaults.string(forKey: Self.activeKey), let id = UUID(uuidString: raw),
           workspaces.contains(where: { $0.id == id }) {
            activeID = id
        } else {
            activeID = workspaces.first?.id
        }
        migrateLegacyRoot()
    }

    /// One-time import of the single `repoRoot` setting from older builds.
    private func migrateLegacyRoot() {
        guard let legacy = defaults.string(forKey: Self.legacyRootKey) else { return }
        defaults.removeObject(forKey: Self.legacyRootKey)
        let normalized = Self.normalize(legacy)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: normalized, isDirectory: &isDir), isDir.boolValue else { return }
        let workspace = add(path: normalized)
        if activeID == nil {
            activeID = workspace.id
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(workspaces) {
            defaults.set(data, forKey: Self.listKey)
        }
        if let activeID {
            defaults.set(activeID.uuidString, forKey: Self.activeKey)
        } else {
            defaults.removeObject(forKey: Self.activeKey)
        }
    }

    nonisolated static func normalize(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}

/// Finds candidate workspaces in a parent folder (one level deep).
enum WorkspaceDiscovery {
    /// Child folders that look like projects: registry, git, or a known manifest.
    static func candidates(in parent: URL) -> [URL] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return children
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { looksLikeProject($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func looksLikeProject(_ url: URL) -> Bool {
        let fm = FileManager.default
        let markers = WorkspaceProbe.registryCandidates + [
            ".git", "Package.swift", "package.json", "go.mod", "Cargo.toml", "Makefile"
        ]
        if markers.contains(where: { fm.fileExists(atPath: url.appendingPathComponent($0).path) }) {
            return true
        }
        let entries = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        return entries.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
    }
}
