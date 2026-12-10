import AppKit
import Foundation
import XCTest

@testable import PrushkaDevCore

final class DemoTests: XCTestCase {
    func testSlugRulesMatchDemoAdmin() {
        XCTAssertTrue(DemoPaths.isSlug("man-in-the-box"))
        XCTAssertTrue(DemoPaths.isSlug("would"))
        XCTAssertFalse(DemoPaths.isSlug("Would"))
        XCTAssertFalse(DemoPaths.isSlug("a--b"))
        XCTAssertFalse(DemoPaths.isSlug("-a"))
        XCTAssertFalse(DemoPaths.isSlug("a/b"))
        XCTAssertFalse(DemoPaths.isSlug(""))
    }

    func testSlugFromTitle() {
        XCTAssertEqual(DemoPaths.slug(from: "Would?"), "would")
        XCTAssertEqual(DemoPaths.slug(from: "What's in the Eye"), "whats-in-the-eye")
        XCTAssertEqual(DemoPaths.slug(from: "Don\u{2019}t Stay"), "dont-stay")
        XCTAssertEqual(DemoPaths.slug(from: "  Café  Tacvba "), "cafe-tacvba")
    }

    func testDecodesListAndBuildsDraft() throws {
        let json = """
        {"root":"/x","demos":[{"id":"rooster","title":"Rooster","artist":"Alice In Chains","tags":["grunge"],
        "config":{"id":"rooster","songId":9489,"lyricTiming":"keep","keepDraft":true,
          "indexes":{"guitar":1,"extraGuitars":[3,4]},"meta":{"album":"Dirt","key":"Eb minor","tempo":72,"keys":[]},
          "lyricCleanup":{"breakAt":[1]}},
        "projectMeta":null,
        "files":{"config":true,"webAsset":true,"packageAsset":true,"packageInSync":true,"imported":true},
        "poster":{"file":"/p/rooster-320.webp","sizes":[144,320,512,640],"updatedAt":1},
        "cache":{"songId":9489,"dir":"x"},"issues":[]}]}
        """
        let list = try JSONDecoder().decode(DemoListResponse.self, from: Data(json.utf8))
        let draft = DemoDraft(record: try XCTUnwrap(list.demos.first))
        XCTAssertEqual(draft.songID, "9489")
        XCTAssertEqual(draft.lyricTiming, .keep)
        XCTAssertTrue(draft.keepDraft)
        XCTAssertEqual(draft.tempo, "72")
        XCTAssertEqual(draft.extraGuitars, "3, 4")
        XCTAssertNil(draft.validationError(isNew: false))
    }

    func testPatchCarriesEditsAndClearsEmptyIndexes() throws {
        var draft = DemoDraft()
        draft.title = " Creep "
        draft.artist = "Radiohead"
        draft.songID = "97"
        draft.tags = ["alt rock"]
        let patch = draft.patch()
        let catalog = try XCTUnwrap(patch["catalog"] as? [String: Any])
        XCTAssertEqual(catalog["title"] as? String, "Creep")
        let config = try XCTUnwrap(patch["config"] as? [String: Any])
        XCTAssertEqual(config["songId"] as? Int, 97)
        XCTAssertTrue(config["indexes"] is NSNull)
    }

    func testValidationCatchesBadInput() {
        var draft = DemoDraft()
        draft.title = "New Song"
        draft.artist = "Band"
        draft.slug = "New Song"
        draft.songID = "12"
        XCTAssertNotNil(draft.validationError(isNew: true))
        draft.slug = "new-song"
        XCTAssertNil(draft.validationError(isNew: true))
        draft.songID = "abc"
        XCTAssertNotNil(draft.validationError(isNew: true))
        draft.songID = "12"
        draft.extraGuitars = "3, x"
        XCTAssertNotNil(draft.validationError(isNew: true))
        draft.extraGuitars = "3, 4"
        draft.bass = "two"
        XCTAssertNotNil(draft.validationError(isNew: true))
    }

    func testProbeEnablesDemosOnlyWithTheScript() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("prushka-demos-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertFalse(WorkspaceProbe.probe(root: root).supports(.demos))
        let script = root.appendingPathComponent(DemoPaths.script)
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: script)
        XCTAssertTrue(WorkspaceProbe.probe(root: root).supports(.demos))
    }

    @MainActor
    func testPasteboardImageBecomesPngFile() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("prushka-demo-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertNil(DemoStore.imageFile(from: board))

        let image = NSImage(size: NSSize(width: 40, height: 30))
        image.lockFocus()
        NSColor.systemPink.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 30).fill()
        image.unlockFocus()
        board.clearContents()
        board.writeObjects([image])

        let file = try XCTUnwrap(DemoStore.imageFile(from: board))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(file.pathExtension, "png")
        XCTAssertNotNil(NSImage(contentsOf: file))
    }

    @MainActor
    func testPasteboardImageFileUrlIsUsedDirectly() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("prushka-demo-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let file = URL(fileURLWithPath: "/tmp/cover.jpg")
        board.clearContents()
        board.writeObjects([file as NSURL])
        XCTAssertEqual(DemoStore.imageFile(from: board), file)
    }

    func testTrackChangeListsOnlyEditedFields() throws {
        let raw = """
        {"demo":"creep","tracks":[{"id":"track-lead","kind":"instrumental","name":"Lead Guitar","muted":false,
        "hidden":false,"volume":0.4,"pan":0,"arrangementKind":"guitar-tab","instrument":"guitar-electric",
        "instruments":[{"id":"guitar-electric","label":"Electric clean"},{"id":"guitar-nylon","label":"Acoustic nylon"}],
        "blocks":3,"removable":true}]}
        """
        let response = try JSONDecoder().decode(DemoTracksResponse.self, from: Data(raw.utf8))
        let base = try XCTUnwrap(response.tracks.first)
        XCTAssertEqual(base.kindLabel, "Guitar")
        XCTAssertEqual(base.instrumentLabel, "Electric clean")
        XCTAssertNil(base.change(from: base))

        var edited = base
        edited.name = " Solo "
        edited.muted = true
        edited.volume = 0.71234
        edited.instrument = "guitar-nylon"
        let change = try XCTUnwrap(edited.change(from: base))
        XCTAssertEqual(change["id"] as? String, "track-lead")
        XCTAssertEqual(change["name"] as? String, "Solo")
        XCTAssertEqual(change["muted"] as? Bool, true)
        XCTAssertEqual(change["volume"] as? Double, 0.712)
        XCTAssertEqual(change["instrument"] as? String, "guitar-nylon")
        XCTAssertNil(change["pan"])
    }

    func testLevelTextParsing() {
        XCTAssertEqual(DemoLevel.volumeText(0.75), "75%")
        XCTAssertEqual(DemoLevel.parseVolume("90"), 0.9)
        XCTAssertEqual(DemoLevel.parseVolume(" 55 % "), 0.55)
        XCTAssertEqual(DemoLevel.parseVolume("150"), 1)
        XCTAssertEqual(DemoLevel.parseVolume("12,5"), 0.125)
        XCTAssertNil(DemoLevel.parseVolume("loud"))

        XCTAssertEqual(DemoLevel.panText(0), "C")
        XCTAssertEqual(DemoLevel.panText(-0.3), "L30")
        XCTAssertEqual(DemoLevel.panText(0.25), "R25")
        XCTAssertEqual(DemoLevel.parsePan("c"), 0)
        XCTAssertEqual(DemoLevel.parsePan("L30"), -0.3)
        XCTAssertEqual(DemoLevel.parsePan("r 40"), 0.4)
        XCTAssertEqual(DemoLevel.parsePan("-20"), -0.2)
        XCTAssertEqual(DemoLevel.parsePan("R250"), 1)
        XCTAssertNil(DemoLevel.parsePan("left"))
    }
}
