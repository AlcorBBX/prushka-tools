import AppKit
import SwiftUI
import XCTest

@testable import PrushkaDevCore

/// Same identity rule as `DemosView`: the editor is rebuilt for every demo.
private struct EditorHost: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
        ScrollView {
            DemoTracksSection().id(store.selectedID ?? "")
        }
    }
}

@MainActor
final class DemoLaneEditingTests: XCTestCase {
    private func lane(_ id: String, volume: Double = 0.5) -> DemoTrack {
        DemoTrack(
            id: id, kind: "instrumental", name: id, muted: false, hidden: false, volume: volume, pan: 0,
            arrangementKind: nil, instrument: nil, instruments: [], blocks: 1, removable: true
        )
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields)
    }

    private func spin(_ seconds: TimeInterval = 0.3) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The first selection after launch swaps the editor with an animation, so the old rows outlive
    /// their lanes. A focused level field then wrote into the emptied array and crashed the app.
    func testClearingLanesWhileLevelFieldIsFocusedDoesNotCrash() throws {
        let store = DemoStore()
        store.tracks = [lane("a"), lane("b")]
        store.trackDraft = store.tracks
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: EditorHost().environment(store).environment(AgentCoordinator())
        )
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        spin()

        let fields = textFields(in: try XCTUnwrap(window.contentView))
        let volume = try XCTUnwrap(fields.last { $0.stringValue == "50%" })
        XCTAssertTrue(window.makeFirstResponder(volume))
        spin()

        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { store.select("other") }
        spin(1)
        XCTAssertTrue(store.trackDraft.isEmpty)
    }

    func testLaneEditsAreIgnoredForAnotherDemo() {
        let store = DemoStore()
        store.tracks = [lane("lead")]
        store.trackDraft = store.tracks
        store.tracksDemoID = "b"
        store.updateLane("lead", of: "a") { $0.volume = 1 }
        store.updateLane("missing", of: "b") { $0.volume = 1 }
        XCTAssertFalse(store.tracksDirty)
        store.updateLane("lead", of: "b") { $0.volume = 1 }
        XCTAssertEqual(store.trackDraft.first?.volume, 1)
    }

    /// Switching while Save still runs must save both edits of the first demo and leave the second alone.
    func testSwitchingDuringSaveKeepsBothDemosRight() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("prushka-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let scripts = root.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data(Self.fakeAdmin.utf8).write(to: scripts.appendingPathComponent("demo-admin.mjs"))
        let env = DemoEnv(webDir: root, extraPath: "")

        let store = DemoStore()
        await store.reload(env: env)
        guard store.loaded else { throw XCTSkip("node is not available: \(store.error ?? "")") }
        await store.loadTracks(env: env)
        XCTAssertEqual(store.tracksDemoID, "a")
        store.draft.title = "Renamed"
        store.updateLane("lead", of: "a") { $0.volume = 0.9 }

        let save = Task { await store.save(env: env) }
        while store.busy == nil { await Task.yield() }
        XCTAssertTrue(store.request(.demo("b")), "edits being saved need no question")
        await store.loadTracks(env: env)
        let saved = await save.value

        XCTAssertTrue(saved)
        XCTAssertEqual(store.selectedID, "b")
        XCTAssertEqual(store.tracksDemoID, "b")
        XCTAssertEqual(store.trackDraft.map(\.name), ["lane of b"])
        XCTAssertFalse(store.isDirty)
        let calls = try String(contentsOf: root.appendingPathComponent("calls.log"), encoding: .utf8)
        XCTAssertTrue(calls.contains("save --demo a"), calls)
        XCTAssertTrue(calls.contains("tracks-save --demo a"), calls)
        XCTAssertFalse(calls.contains("save --demo b"), calls)
    }

    func testSwitchingAsksBeforeDroppingEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("prushka-ask-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let scripts = root.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data(Self.fakeAdmin.utf8).write(to: scripts.appendingPathComponent("demo-admin.mjs"))
        let env = DemoEnv(webDir: root, extraPath: "")
        let store = DemoStore()
        await store.reload(env: env)
        guard store.loaded else { throw XCTSkip("node is not available: \(store.error ?? "")") }

        store.draft.title = "Renamed"
        XCTAssertTrue(store.request(.demo("a")))
        XCTAssertEqual(store.draft.title, "Renamed", "choosing the open demo keeps its edits")
        XCTAssertFalse(store.request(.demo("b")))
        XCTAssertEqual(store.pendingTarget, .demo("b"))
        XCTAssertEqual(store.selectedID, "a")

        // A failed save stays on the demo with the edits.
        store.draft.title = ""
        let failed = await store.saveThenOpen(.demo("b"), env: env)
        XCTAssertFalse(failed)
        XCTAssertEqual(store.selectedID, "a")

        store.draft.title = "Renamed"
        let switched = await store.saveThenOpen(.demo("b"), env: env)
        XCTAssertTrue(switched)
        XCTAssertEqual(store.selectedID, "b")
        XCTAssertNotNil(store.notice)

        store.draft.title = "Other"
        XCTAssertFalse(store.request(.new))
        store.open(.new)
        XCTAssertTrue(store.isNew)
        XCTAssertNil(store.pendingTarget)
    }

    private static let fakeAdmin = """
    import fs from 'node:fs';
    const [command, , id] = process.argv.slice(2);
    fs.appendFileSync('calls.log', process.argv.slice(2).join(' ') + '\\n');
    const files = { config: true, webAsset: true, packageAsset: true, packageInSync: true, imported: true };
    const demo = (id) => ({ id, title: id, artist: 'x', tags: [], config: { songId: 1 }, files, issues: [] });
    const tracks = [{ id: 'lead', kind: 'midi', name: 'lane of ' + id, muted: false, hidden: false,
      volume: 0.5, pan: 0, instruments: [], blocks: 1, removable: true }];
    if (command.includes('save')) await new Promise((done) => setTimeout(done, 300));
    console.log(JSON.stringify(command === 'list' ? { demos: [demo('a'), demo('b')] } : { demo: id, tracks }));
    """
}
