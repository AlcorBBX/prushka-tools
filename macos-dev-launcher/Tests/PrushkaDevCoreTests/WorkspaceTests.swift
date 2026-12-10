import Foundation
import XCTest

@testable import PrushkaDevCore

final class WorkspaceTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("prushka-ws-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    // MARK: Store

    @MainActor
    func testStoreAddsDedupesActivatesAndPersists() throws {
        let suite = "prushka-ws-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = temp.appendingPathComponent("alpha")
        let b = temp.appendingPathComponent("beta")
        try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)

        let store = WorkspaceStore(defaults: defaults)
        XCTAssertTrue(store.workspaces.isEmpty)
        let first = store.add(path: a.path)
        let again = store.add(path: a.path + "/")
        XCTAssertEqual(first.id, again.id)
        XCTAssertEqual(first.name, "alpha")
        let second = store.add(path: b.path, name: "Beta App")
        store.activate(id: second.id)
        store.rename(id: first.id, to: "  Alpha  ")

        let reloaded = WorkspaceStore(defaults: defaults)
        XCTAssertEqual(reloaded.workspaces.map(\.name), ["Alpha", "Beta App"])
        XCTAssertEqual(reloaded.activeID, second.id)
        XCTAssertNotNil(reloaded.active?.lastOpenedAt)

        reloaded.remove(id: second.id)
        XCTAssertEqual(reloaded.activeID, first.id)
    }

    @MainActor
    func testStoreMigratesLegacyRepoRoot() throws {
        let suite = "prushka-ws-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(temp.path, forKey: WorkspaceStore.legacyRootKey)

        let store = WorkspaceStore(defaults: defaults)
        XCTAssertEqual(store.workspaces.count, 1)
        XCTAssertEqual(store.active?.path, temp.standardizedFileURL.path)
        XCTAssertNil(defaults.string(forKey: WorkspaceStore.legacyRootKey))
    }

    // MARK: Probe

    func testSwiftPackageGetsChecksAndGitButNoServices() throws {
        try write("Package.swift", "// swift-tools-version: 6.1")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent(".git"), withIntermediateDirectories: true)

        let profile = WorkspaceProbe.probe(root: temp)
        XCTAssertFalse(profile.hasServices)
        XCTAssertEqual(profile.checksSource, .detected)
        XCTAssertEqual(profile.stacks, ["Swift"])
        XCTAssertEqual(Set(profile.qualityJobs.map(\.id)), ["swift-build", "swift-build-release", "swift-test"])
        XCTAssertEqual(profile.gitRepos.map(\.id), ["."])
        XCTAssertEqual(profile.sections, [.checks, .git, .settings])
        XCTAssertNotNil(profile.qualityJob(id: "swift-test"))

        // Detected commands must pass the same validation the runner uses.
        for job in profile.qualityJobs {
            XCTAssertNotNil(try? Safety.validateQualityJob(job, root: temp, known: profile.qualityJobs).get(), job.id)
        }
    }

    func testNodeScriptsUseLockfileManager() throws {
        try write("package.json", #"{"scripts":{"lint":"x","lint:fix":"x","test":"x","build":"x","dev":"x"}}"#)
        try write("pnpm-lock.yaml", "")
        let profile = WorkspaceProbe.probe(root: temp)
        XCTAssertEqual(profile.stacks, ["Node (pnpm)"])
        let lint = try XCTUnwrap(profile.qualityFamilies.first { $0.id == "node-lint" })
        XCTAssertEqual(lint.variants.map(\.chip), ["Check", "Fix"])
        XCTAssertEqual(profile.qualityJob(id: "node-test")?.command, ["pnpm", "run", "test"])
        XCTAssertNil(profile.qualityJob(id: "node-dev"))
    }

    func testGoWildcardPassesTokenCheck() throws {
        try write("go.mod", "module example.com/x")
        let profile = WorkspaceProbe.probe(root: temp)
        let job = try XCTUnwrap(profile.qualityJob(id: "go-test"))
        XCTAssertNotNil(try? Safety.validateQualityJob(job, root: temp, known: profile.qualityJobs).get())
    }

    func testRegistryWithScriptsEnablesServices() throws {
        try write(".launcher/registry.json", """
        {
          "version": 1,
          "name": "Demo",
          "defaultUp": ["all"],
          "units": [
            { "id": "app-dev", "label": "App", "kind": "service" },
            { "id": "app-prod", "label": "App", "kind": "service" },
            { "id": "db", "label": "Database", "kind": "service", "group": "Data", "chip": "Local" },
            { "id": "../bad", "label": "Bad", "kind": "service" }
          ],
          "jobs": [
            { "id": "unit", "label": "Unit tests", "cwd": ".", "command": ["make", "test"], "family": "test", "chip": "Unit" },
            { "id": "e2e", "label": "E2E", "cwd": ".", "command": ["make", "e2e"], "family": "test", "chip": "E2E" }
          ],
          "tools": [
            { "id": "seed", "label": "Seed DB", "cwd": ".", "command": ["make", "seed"], "args": [] },
            { "id": "evil", "label": "Evil", "cwd": ".", "command": ["curl", "x"], "args": [] }
          ]
        }
        """)
        // Without scripts: registry is read, services stay off.
        var profile = WorkspaceProbe.probe(root: temp)
        XCTAssertEqual(profile.registry?.name, "Demo")
        XCTAssertFalse(profile.hasServices)
        XCTAssertNil(profile.defaultUp)

        for script in WorkspaceProbe.serviceScripts {
            try write(".launcher/\(script)", "#!/bin/bash\n")
        }
        profile = WorkspaceProbe.probe(root: temp)
        XCTAssertTrue(profile.hasServices)
        XCTAssertEqual(profile.unitIDs, ["app-dev", "app-prod", "db"])
        XCTAssertEqual(profile.serviceGroups.map(\.title), ["Services", "Data"])
        let app = try XCTUnwrap(profile.serviceFamily(containingUnitID: "app-prod"))
        XCTAssertEqual(app.variants.map(\.chip), ["Dev", "Prod"])
        XCTAssertEqual(app.defaultVariantID, "app-dev")
        XCTAssertEqual(profile.unitChip("db"), "")
        XCTAssertEqual(profile.defaultUp, ["all"])
        XCTAssertEqual(profile.checksSource, .registry)
        XCTAssertEqual(profile.qualityFamilies.map(\.title), ["Test"])
        XCTAssertEqual(profile.tools.map(\.id), ["seed"])
        XCTAssertEqual(
            profile.sections,
            [.services, .checks, .tools, .logs, .settings]
        )
    }

    func testBrokenRegistryIsReported() throws {
        try write("scripts/registry.json", "{ not json")
        let profile = WorkspaceProbe.probe(root: temp)
        XCTAssertEqual(profile.registryPath, "scripts/registry.json")
        XCTAssertNotNil(profile.registryError)
        XCTAssertFalse(profile.hasServices)
    }

    func testGitDiscoveryFindsNestedReposTwoLevelsDeep() throws {
        for path in ["front/.git", "services/api/.git", "services/api/inner/.git", "node_modules/pkg/.git", "docs"] {
            try FileManager.default.createDirectory(
                at: temp.appendingPathComponent(path),
                withIntermediateDirectories: true
            )
        }
        let repos = GitCatalog.discover(root: temp)
        XCTAssertEqual(repos.map(\.id), ["front", "services/api"])
        XCTAssertEqual(repos.last?.displayName, "services/api/")
    }

    func testDiscoveryListsProjectFolders() throws {
        try write("app/Package.swift", "")
        try write("site/package.json", "{}")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("empty"), withIntermediateDirectories: true)
        let found = WorkspaceDiscovery.candidates(in: temp).map(\.lastPathComponent)
        XCTAssertEqual(found, ["app", "site"])
    }

    /// The real Prushka checkout keeps its old layout through registry fields.
    func testPrushkaCheckoutProfile() throws {
        let root = try XCTUnwrap(RepoRoot.walk(from: URL(fileURLWithPath: #filePath)))
        let profile = WorkspaceProbe.probe(root: root)
        XCTAssertNil(profile.registryError)
        XCTAssertTrue(profile.hasServices)
        XCTAssertEqual(profile.serviceGroups.map(\.title), ["Clients", "Workers", "API"])
        XCTAssertEqual(profile.serviceGroups.first?.families.map(\.title), ["Web", "Desktop", "Mobile"])
        XCTAssertEqual(profile.unitChip("web-prod"), "Prod")
        XCTAssertEqual(profile.unitChip("desktop-dev"), "")
        XCTAssertEqual(profile.checksSource, .registry)
        XCTAssertEqual(profile.qualityGroups.map(\.title), ["Lint", "Format", "Verify", "Git hooks"])
        XCTAssertTrue(profile.gitRepos.contains { $0.id == "front" })
        XCTAssertTrue(profile.gitRepos.contains { $0.id == "tools" })
        XCTAssertEqual(profile.defaultUp, ["dev", "all"])
        // Demo scripts moved from registry tools to the Demos section.
        XCTAssertTrue(profile.tools.isEmpty)
        XCTAssertFalse(profile.supports(.tools))
        XCTAssertTrue(profile.supports(.demos))
    }

    private func write(_ relative: String, _ text: String) throws {
        let url = temp.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
}
