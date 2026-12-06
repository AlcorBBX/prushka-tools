import Foundation
import XCTest

@testable import PrushkaDevCore

final class SafetyTests: XCTestCase {
    func testRejectsShellMetacharactersInToolValues() {
        XCTAssertThrowsErrorish(Safety.sanitizeToolValue("rooster;rm -rf", type: "string"))
        XCTAssertThrowsErrorish(Safety.sanitizeToolValue("$(whoami)", type: "string"))
        XCTAssertThrowsErrorish(Safety.sanitizeToolValue("../../etc/passwd", type: "string"))
        XCTAssertNoThrowish(Safety.sanitizeToolValue("rooster", type: "string"))
        XCTAssertNoThrowish(Safety.sanitizeToolValue("9489", type: "number"))
        XCTAssertThrowsErrorish(Safety.sanitizeToolValue("94a9", type: "number"))
    }

    func testWhichResolvesInProcessPreferringExtraPath() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("which-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("prushka-fake-tool")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let plain = dir.appendingPathComponent("not-executable")
        try Data().write(to: plain)

        XCTAssertEqual(Safety.which("prushka-fake-tool", extraPath: dir.path), tool.path)
        XCTAssertNil(Safety.which("not-executable", extraPath: dir.path))
        XCTAssertNil(Safety.which("prushka-fake-tool", extraPath: nil))
        XCTAssertNil(Safety.which("../prushka-fake-tool", extraPath: dir.path))
        XCTAssertEqual(Safety.which("sh", extraPath: nil), "/bin/sh")
    }

    func testOpenOnlyLocalhost() {
        XCTAssertNoThrowish(Safety.openableURL("http://localhost:5173/"))
        XCTAssertNoThrowish(Safety.openableURL("http://127.0.0.1:8080/docs"))
        XCTAssertThrowsErrorish(Safety.openableURL("https://example.com"))
        XCTAssertThrowsErrorish(Safety.openableURL("file:///etc/passwd"))
    }

    func testScriptAllowlist() throws {
        let root = try XCTUnwrap(RepoRoot.walk(from: URL(fileURLWithPath: #filePath)))
        let scripts = root.appendingPathComponent("scripts")
        XCTAssertNoThrowish(Safety.scriptURL(named: "status.sh", scriptsDir: scripts))
        XCTAssertThrowsErrorish(Safety.scriptURL(named: "evil.sh", scriptsDir: scripts))
        XCTAssertThrowsErrorish(Safety.scriptURL(named: "../up.sh", scriptsDir: scripts))
        let allowed: Set<String> = ["web-dev", "dev", "all"]
        XCTAssertNoThrowish(Safety.validateScriptArguments(["dev", "all"], allowed: allowed))
        XCTAssertThrowsErrorish(Safety.validateScriptArguments(["web-dev", "--bg", ";rm"], allowed: allowed))
        XCTAssertThrowsErrorish(Safety.validateScriptArguments(["api-memory"], allowed: allowed))
    }

    func testWorkspaceIsAnyExistingFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("prushka-safety-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsErrorish(Safety.validateRepo(root.path))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertNoThrowish(Safety.validateRepo(root.path))
        XCTAssertThrowsErrorish(Safety.validateRepo("   "))
    }

    func testSafeIDs() {
        XCTAssertTrue(Safety.isSafeID("web-dev"))
        XCTAssertTrue(Safety.isSafeID("swift-build-release"))
        XCTAssertFalse(Safety.isSafeID("../x"))
        XCTAssertFalse(Safety.isSafeID("-rf"))
        XCTAssertFalse(Safety.isSafeID("a b"))
        XCTAssertFalse(Safety.isSafeID("a;b"))
        XCTAssertTrue(Safety.validateUnitID("web-dev", known: ["web-dev"]).isSuccess)
        XCTAssertFalse(Safety.validateUnitID("web-dev", known: []).isSuccess)
    }

    func testLauncherPackageScriptRequiresSources() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("prushka-rebuild-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertThrowsErrorish(Safety.launcherPackageScript(launcherRoot: root))

        let scripts = root.appendingPathComponent("Scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data("//".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try Data("#!/bin/bash\n".utf8).write(to: scripts.appendingPathComponent("package-app.sh"))
        XCTAssertNoThrowish(Safety.launcherPackageScript(launcherRoot: root))
    }

    func testLauncherSourcesFoundFromThisFile() {
        XCTAssertNotNil(LauncherSources.locate(bundleURL: URL(fileURLWithPath: "/nonexistent")))
    }

    fileprivate func XCTAssertNoThrowish<T>(_ result: Result<T, Safety.Failure>, file: StaticString = #filePath, line: UInt = #line) {
        if case .failure(let error) = result {
            XCTFail("unexpected failure: \(error)", file: file, line: line)
        }
    }

    private func XCTAssertThrowsErrorish<T>(_ result: Result<T, Safety.Failure>, file: StaticString = #filePath, line: UInt = #line) {
        if case .success = result {
            XCTFail("expected failure", file: file, line: line)
        }
    }
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
