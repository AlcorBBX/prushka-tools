import XCTest
@testable import PrushkaDevCore

final class ContentTests: XCTestCase {
    private var root: URL!
    private var calendar = Calendar(identifier: .gregorian)

    override func setUpWithError() throws {
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        calendar.firstWeekday = 2
        root = FileManager.default.temporaryDirectory.appendingPathComponent("prushka-content-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(ContentCatalog.marker), withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func day(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func write(_ relative: String, _ text: String = "") throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testCatalogPicksNewestFilesAndSkipsSharedFolders() throws {
        let base = ContentCatalog.marker + "/fun"
        try write("\(base)/series.json", #"{"title": "Fun"}"#)
        try write("\(base)/shared/piano.mjs")
        try write("\(base)/draft-one/project.json", "{}")
        try write("\(base)/song/publish.json", #"{"copy": {"en": {"youtube": {"title": "Hi", "tags": ["a"]}, "tiktok": {"caption": "C"}}}}"#)
        for file in ["song_mobile_en_v02.mp4", "song_mobile_en_v10.mp4", "song_cover_en_v01.png", "song_cover_ru_v03.png"] {
            try write("\(base)/song/output/\(file)")
        }
        let videos = ContentCatalog.scan(root: root)
        XCTAssertEqual(videos.map(\.id), ["fun/draft-one", "fun/song"])
        XCTAssertEqual(videos[0].title, "Draft one")
        XCTAssertFalse(videos[0].isReady)
        XCTAssertEqual(videos[1].title, "Hi")
        XCTAssertEqual(videos[1].seriesTitle, "Fun")
        XCTAssertTrue(videos[1].isReady)
        XCTAssertEqual(videos[1].videos["en"]?.lastPathComponent, "song_mobile_en_v10.mp4")
        XCTAssertEqual(videos[1].cover?.lastPathComponent, "song_cover_en_v01.png")
        XCTAssertEqual(videos[1].copy["en"]?[.tiktok]?.caption, "C")
    }

    func testPlanRoundTripAndDamagedFile() throws {
        XCTAssertTrue(try ContentPlanFile.load(root: root).entries.isEmpty)
        var plan = ContentPlan()
        plan.planMissing("fun/song", with: ContentSlot(date: day(12, 28, 18)))
        plan["fun/song"].note = "Check the claim"
        try ContentPlanFile.save(plan, root: root)
        XCTAssertEqual(try ContentPlanFile.load(root: root), plan)

        try write(ContentPlanFile.path, "{ broken")
        XCTAssertThrowsError(try ContentPlanFile.load(root: root))
        try write(ContentPlanFile.path, #"{"version": 2, "id": "x", "entries": {}}"#)
        XCTAssertThrowsError(try ContentPlanFile.load(root: root))
    }

    func testMoveKeepsTimeAndReportsPlatformDates() {
        let now = day(12, 24, 12)
        var plan = ContentPlan()
        plan["a/b"].youtube = ContentSlot(date: day(12, 26, 18, 30), status: .scheduled)
        plan["a/b"].tiktok = ContentSlot(date: day(12, 26, 19))
        plan["a/b"].instagram = ContentSlot(date: day(12, 20, 19), status: .published)
        let stale = plan.move("a/b", platforms: [.youtube, .tiktok], to: day(12, 30), now: now, calendar: calendar)
        XCTAssertEqual(stale, [.youtube])
        XCTAssertEqual(plan["a/b"].youtube, ContentSlot(date: day(12, 30, 18, 30), status: .planned))
        XCTAssertEqual(plan["a/b"].tiktok?.date, day(12, 30, 19))
        XCTAssertEqual(plan["a/b"].instagram?.date, day(12, 20, 19))
        // The same day changes nothing, so a platform date stays confirmed.
        plan["a/b"].youtube?.status = .scheduled
        XCTAssertEqual(plan.move("a/b", platforms: [.youtube], to: day(12, 30), now: now, calendar: calendar), [])
        XCTAssertEqual(plan["a/b"].youtube?.status, .scheduled)
    }

    func testDropDates() {
        let now = day(12, 24, 19, 10)
        let six = day(1, 1, 18)
        func slot(_ target: Date, _ status: ContentStatus? = nil, now: Date) -> ContentSlot {
            ContentDates.slot(on: target, timeOf: six, status: status, now: now, calendar: calendar)
        }
        XCTAssertEqual(slot(day(12, 25), now: now), ContentSlot(date: day(12, 25, 18)))
        XCTAssertEqual(slot(day(12, 24), now: now), ContentSlot(date: day(12, 24, 20)))
        XCTAssertEqual(slot(day(3, 5), now: now), ContentSlot(date: day(3, 5, 18), status: .published))
        // Too late today for another full hour.
        XCTAssertEqual(slot(day(12, 24), now: day(12, 24, 23, 30)).status, .published)
        // A published video stays published today and never gets a future time.
        XCTAssertEqual(
            slot(day(12, 24), .published, now: day(12, 24, 9)), ContentSlot(date: day(12, 24, 9), status: .published)
        )
    }

    func testMoveBetweenPastAndFuture() {
        let now = day(12, 24, 12)
        var plan = ContentPlan()
        plan["a/b"].youtube = ContentSlot(date: day(12, 26, 18), status: .scheduled)
        XCTAssertEqual(plan.move("a/b", platforms: [.youtube], to: day(11, 3), now: now, calendar: calendar), [])
        XCTAssertEqual(plan["a/b"].youtube, ContentSlot(date: day(11, 3, 18), status: .published))
        _ = plan.move("a/b", platforms: [.youtube], to: day(10, 2), now: now, calendar: calendar)
        XCTAssertEqual(plan["a/b"].youtube, ContentSlot(date: day(10, 2, 18), status: .published))
        _ = plan.move("a/b", platforms: [.youtube], to: day(12, 28), now: now, calendar: calendar)
        XCTAssertEqual(plan["a/b"].youtube, ContentSlot(date: day(12, 28, 18), status: .planned))
    }

    func testStatusChanges() {
        let now = day(12, 24, 12)
        var plan = ContentPlan()
        plan.setStatus(.planned, video: "a/b", platform: .youtube, defaultDate: day(12, 25, 18), now: now)
        XCTAssertEqual(plan["a/b"].youtube?.date, day(12, 25, 18))
        plan.setStatus(.published, video: "a/b", platform: .youtube, defaultDate: now, now: now)
        XCTAssertEqual(plan["a/b"].youtube?.date, now)
        plan.setStatus(nil, video: "a/b", platform: .youtube, defaultDate: now, now: now)
        XCTAssertTrue(plan.entries.isEmpty)
    }

    func testMonthGridCoversWholeWeeks() {
        let days = ContentDates.monthGrid(containing: day(12, 24), calendar: calendar)
        XCTAssertEqual(days.first, day(11, 30))
        XCTAssertEqual(days.count, 35)
        // The month with the clock change keeps one entry per day.
        XCTAssertEqual(ContentDates.monthGrid(containing: day(10, 10), calendar: calendar).count, 35)
    }

    func testDayGrouping() {
        let now = day(12, 24, 12)
        var plan = ContentPlan()
        plan["a/b"].youtube = ContentSlot(date: day(12, 26, 18))
        plan["a/b"].tiktok = ContentSlot(date: day(12, 26, 17))
        plan["a/b"].instagram = ContentSlot(date: day(12, 23, 17))
        let groups = ContentDayItem.group(plan, now: now, calendar: calendar)
        XCTAssertEqual(groups[day(12, 26)]?.first?.platforms, [.youtube, .tiktok])
        XCTAssertEqual(groups[day(12, 26)]?.first?.date, day(12, 26, 17))
        XCTAssertEqual(groups[day(12, 23)]?.first?.overdue, true)
    }

    func testDragPayload() {
        let drag = ContentDrag(video: "a/b", platforms: [.youtube, .instagram])
        XCTAssertEqual(ContentDrag(text: drag.text), drag)
        XCTAssertEqual(ContentDrag(text: ContentDrag(video: "a/b").text)?.platforms, [])
        XCTAssertNil(ContentDrag(text: "some text"))
    }

    func testCalendarHasOneEventPerVideo() {
        let window = day(6, 1)...day(12, 31)
        var plan = ContentPlan()
        plan.planMissing("a/b", with: ContentSlot(date: day(12, 26, 18)))
        plan["a/old"].tiktok = ContentSlot(date: day(1, 1), status: .published)
        var specs = ContentEventSpec.desired(plan: plan, titles: ["a/b": "Song"], window: window)
        XCTAssertEqual(specs.map(\.title), ["Song · YT, TT, IG"])
        XCTAssertEqual(specs[0].key, "prushka-content://\(plan.id)/a/b")
        XCTAssertEqual(specs[0].start, day(12, 26, 18))
        XCTAssertEqual(specs[0].alarms, [-3600, 0])

        // Different dates: still one event, at the next release, with a reminder for each one.
        plan["a/b"].youtube = ContentSlot(date: day(12, 20, 18), status: .published)
        plan["a/b"].instagram = ContentSlot(date: day(12, 27, 18), status: .scheduled)
        specs = ContentEventSpec.desired(plan: plan, titles: [:], window: window)
        XCTAssertEqual(specs.count, 1)
        XCTAssertEqual(specs[0].start, day(12, 26, 18))
        XCTAssertEqual(specs[0].alarms, [-3600, 0, 86_400])

        for platform in ContentPlatform.allCases { plan["a/b"][platform]?.status = .published }
        specs = ContentEventSpec.desired(plan: plan, titles: ["a/b": "Song"], window: window)
        XCTAssertEqual(specs.map(\.title), ["✓ Song · YT, TT, IG"])
        XCTAssertEqual(specs[0].start, day(12, 20, 18))
        XCTAssertEqual(specs[0].alarms, [])
    }

    func testProbeEnablesContentWithTheSeriesFolder() throws {
        XCTAssertTrue(WorkspaceProbe.probe(root: root).supports(.content))
        try FileManager.default.removeItem(at: root.appendingPathComponent(ContentCatalog.marker))
        XCTAssertFalse(WorkspaceProbe.probe(root: root).supports(.content))
    }
}
