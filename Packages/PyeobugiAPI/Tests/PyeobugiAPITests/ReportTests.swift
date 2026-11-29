import Foundation
import Testing
@testable import PyeobugiAPI

// The same cases and expected values as the server's report tests.
// Now is Thursday 2026-10-08 21:00 KST; that week runs Monday 10-05 to Sunday 10-11
private let now = KST.date(from: "2026-10-08T21:00:00+09:00")!
private let session = UUID()

private func kst(_ local: String) -> Date {
    KST.date(from: "\(local)+09:00")!
}

private func segment(_ startedAt: String, _ duration: Int, _ bad: Int, _ mild: Int? = nil) -> Event {
    let start = kst(startedAt)
    return Event(sessionId: session, payload: .usageSegment(UsageSegment(
        startedAt: start, endedAt: start.addingTimeInterval(Double(duration)),
        durationSec: duration, badDurationSec: bad, mildDurationSec: mild)))
}

private func event(_ payload: EventPayload, _ occurredAt: String) -> Event {
    Event(sessionId: session, payload: payload, occurredAt: kst(occurredAt))
}

private func report(_ events: [Event], _ date: String? = nil) -> ReportSummary {
    ReportCalculator.summarize(events, date: date.map { kst("\($0)T00:00:00") } ?? now, now: now)
}

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

// MARK: - Formulas

@Test func keepRateRoundsHalfUpOnceAtTheEnd() {
    #expect(ReportCalculator.keepRate(usage: 0, bad: 0) == nil)
    #expect(ReportCalculator.keepRate(usage: 200, bad: 43) == 79)
    #expect(ReportCalculator.keepRate(usage: 200, bad: 45) == 78)
    #expect(ReportCalculator.keepRate(usage: 3, bad: 1) == 67)
    #expect(ReportCalculator.keepRate(usage: 3, bad: 2) == 33)
    #expect(ReportCalculator.keepRate(usage: 60, bad: 0) == 100)
    #expect(ReportCalculator.keepRate(usage: 60, bad: 60) == 0)
}

@Test func distributionGoodRateEqualsKeepRate() throws {
    let d = try #require(ReportCalculator.distribution(usage: 200, bad: 43, mild: 0))
    #expect(d == Distribution(goodSeconds: 157, mildSeconds: 0, turtleSeconds: 43, goodRate: 79, mildRate: 0, turtleRate: 21))
}

@Test func distributionLeftoverGoesToLargerRemainder() throws {
    let d1 = try #require(ReportCalculator.distribution(usage: 200, bad: 43, mild: 13))
    #expect((d1.mildSeconds, d1.turtleSeconds, d1.goodRate, d1.mildRate, d1.turtleRate) == (13, 30, 79, 6, 15))
    let d2 = try #require(ReportCalculator.distribution(usage: 200, bad: 43, mild: 30))
    #expect((d2.mildRate, d2.turtleRate) == (15, 6))
    let d3 = try #require(ReportCalculator.distribution(usage: 100, bad: 40, mild: 40))
    #expect((d3.mildRate, d3.turtleRate, d3.turtleSeconds) == (40, 0, 0))
    #expect(ReportCalculator.distribution(usage: 0, bad: 0, mild: 0) == nil)
}

@Test func distributionRatesAlwaysSumTo100() throws {
    for usage in 1...120 {
        for bad in 0...usage {
            for mild in 0...bad {
                let d = try #require(ReportCalculator.distribution(usage: usage, bad: bad, mild: mild))
                #expect(d.goodRate + d.mildRate + d.turtleRate == 100)
                #expect(d.goodRate == ReportCalculator.keepRate(usage: usage, bad: bad))
                #expect(d.mildRate >= 0 && d.turtleRate >= 0)
            }
        }
    }
}

@Test func peakHoursNeedTwoAndIncludeTies() {
    func times(_ hhmm: String...) -> [Date] { hhmm.map { kst("2026-10-08T\($0):00") } }
    #expect(ReportCalculator.peakHours(times("19:00", "14:05", "10:47", "14:30", "19:10")) == [14, 19])
    #expect(ReportCalculator.peakHours(times("09:00", "09:30", "09:59", "15:00", "15:01")) == [9])
    #expect(ReportCalculator.peakHours(times("09:00", "15:00")) == [])
    #expect(ReportCalculator.peakHours([]) == [])
}

@Test func commentThresholdsAreEightyAndFifty() {
    #expect(ReportCalculator.comment(usage: 60, keepRate: 100)?.mood == .good)
    #expect(ReportCalculator.comment(usage: 60, keepRate: 80) == ReportComment(message: "오늘 잘했어요", mood: .good))
    #expect(ReportCalculator.comment(usage: 60, keepRate: 79) == ReportComment(message: "조금만 더 신경 써 볼까요?", mood: .normal))
    #expect(ReportCalculator.comment(usage: 60, keepRate: 50)?.mood == .normal)
    #expect(ReportCalculator.comment(usage: 60, keepRate: 49) == ReportComment(message: "목을 쭉 펴 볼 시간이에요", mood: .bad))
    #expect(ReportCalculator.comment(usage: 60, keepRate: 0)?.mood == .bad)
    #expect(ReportCalculator.comment(usage: 0, keepRate: nil) == nil)
}

// MARK: - Whole report

@Test func dayHourlyAndCommentForToday() {
    let r = report([
        segment("2026-10-08T09:00:00", 60, 18),
        segment("2026-10-08T09:01:00", 60, 18),
        segment("2026-10-08T14:00:00", 60, 0),
        // Runs into 21:00 but counts in hour 20
        segment("2026-10-08T20:59:30", 60, 30),
        event(.postureBad(.mild), "2026-10-08T09:00:30"),
        event(.postureBad(.severe), "2026-10-08T14:00:10"),
        event(.pomodoroCompleted, "2026-10-08T14:25:00"),
    ])
    #expect(r.hasData)
    #expect(r.generatedAt == "2026-10-08T21:00:00+09:00")
    #expect(r.date == "2026-10-08")
    #expect(r.day == PeriodSummary(postureKeepRate: 73, turtleNeckCount: 2, pomodoroCount: 1, usageSeconds: 240))
    #expect(r.hourly.map(\.hour) == Array(0..<24))
    #expect(r.hourly[0].postureKeepRate == nil)
    #expect(r.hourly[9].postureKeepRate == 70)
    #expect(r.hourly[14].postureKeepRate == 100)
    #expect(r.hourly[20].postureKeepRate == 50)
    #expect(r.hourly[21].postureKeepRate == nil)
    #expect(r.comment == ReportComment(message: "조금만 더 신경 써 볼까요?", mood: .normal))
}

@Test func weekIsMondayToDateAndUsesSums() {
    let events = [
        segment("2026-10-05T10:00:00", 60, 0),
        segment("2026-10-07T10:00:00", 60, 60),
        segment("2026-10-07T10:01:00", 60, 60),
        segment("2026-10-08T10:00:00", 60, 30),
    ]
    let wednesday = report(events, "2026-10-07")
    #expect(wednesday.date == "2026-10-07")
    #expect(wednesday.day.postureKeepRate == 0)
    #expect(wednesday.day.usageSeconds == 120)
    #expect(wednesday.week.postureKeepRate == 33)
    #expect(wednesday.week.usageSeconds == 180)
    #expect(wednesday.comment?.mood == .bad)
    let today = report(events)
    #expect(today.week.postureKeepRate == 38)
    #expect(today.week.usageSeconds == 240)
}

@Test func sundayBelongsToPreviousWeek() {
    let events = [segment("2026-10-04T10:00:00", 60, 0), segment("2026-10-05T10:00:00", 60, 60)]
    #expect(report(events, "2026-10-04").week.usageSeconds == 60)
    #expect(report(events, "2026-10-04").week.postureKeepRate == 100)
    #expect(report(events, "2026-10-05").week.usageSeconds == 60)
    #expect(report(events, "2026-10-05").week.postureKeepRate == 0)
}

@Test func dayWithoutRecordsHasNoDataButWeekKeepsOtherDays() {
    let r = report([segment("2026-10-05T10:00:00", 60, 6)], "2026-10-06")
    #expect(!r.hasData)
    #expect(r.day.postureKeepRate == nil)
    #expect(r.day.usageSeconds == 0)
    #expect(r.week.postureKeepRate == 90)
    #expect(r.week.usageSeconds == 60)
    #expect(r.hourly.count == 24 && r.hourly.allSatisfy { $0.postureKeepRate == nil })
    #expect(r.comment == nil)
}

@Test func postureBadOnlyDayHasDataWithoutRateOrComment() {
    let r = report([event(.postureBad(.mild), "2026-10-08T10:00:00")])
    #expect(r.hasData)
    #expect(r.day.turtleNeckCount == 1)
    #expect(r.day.postureKeepRate == nil)
    #expect(r.comment == nil)
}

@Test func otherEventTypesDoNotCount() {
    let r = report([
        event(.sessionStart, "2026-10-08T10:00:00"),
        event(.calibrationCompleted(isRecalibration: false), "2026-10-08T10:00:05"),
        event(.bubbleShown(.greeting), "2026-10-08T10:00:10"),
    ])
    #expect(!r.hasData)
}

@Test func noEventsGetEmptyReport() {
    let r = report([])
    let empty = PeriodSummary(postureKeepRate: nil, turtleNeckCount: 0, pomodoroCount: 0, usageSeconds: 0)
    #expect(!r.hasData)
    #expect(r.date == "2026-10-08")
    #expect(r.day == empty && r.week == empty && r.yesterday == empty && r.lastWeek == empty)
    #expect(r.hourly.count == 24)
    #expect(r.turtleNeckTimeline == TurtleNeckTimeline(occurredAt: [], peakHours: []))
    #expect(r.distribution == nil)
    #expect(r.comment == nil)
}

@Test func futureDateGetsEmptyReport() {
    let r = report([segment("2026-10-08T10:00:00", 60, 0)], "2026-10-09")
    #expect(!r.hasData)
    #expect(r.date == "2026-10-09")
    #expect(r.week.usageSeconds == 0)
    #expect(r.yesterday.usageSeconds == 0)
    #expect(r.hourly.count == 24)
    #expect(r.turtleNeckTimeline.occurredAt.isEmpty)
    #expect(r.distribution == nil)
}

@Test func yesterdayIsPreviousDayEvenAcrossWeekBoundary() {
    let events = [
        segment("2026-10-04T10:00:00", 60, 30),
        segment("2026-10-07T10:00:00", 60, 6),
        event(.pomodoroCompleted, "2026-10-07T10:30:00"),
    ]
    #expect(report(events).yesterday == PeriodSummary(postureKeepRate: 90, turtleNeckCount: 0, pomodoroCount: 1, usageSeconds: 60))
    #expect(report(events, "2026-10-05").yesterday.postureKeepRate == 50)
}

@Test func lastWeekIsUpToSameWeekdayOfPreviousWeek() {
    let r = report([
        segment("2026-09-28T10:00:00", 60, 0),
        segment("2026-10-01T10:00:00", 60, 60),
        segment("2026-10-02T10:00:00", 60, 60),
        event(.postureBad(.mild), "2026-10-01T10:00:10"),
    ])
    #expect(r.lastWeek == PeriodSummary(postureKeepRate: 50, turtleNeckCount: 1, pomodoroCount: 0, usageSeconds: 120))
    #expect(r.week.usageSeconds == 0)
}

@Test func turtleNeckTimelineIsSortedWithPeakHours() {
    let r = report([
        event(.postureBad(.mild), "2026-10-08T19:00:00"),
        event(.postureBad(.moderate), "2026-10-08T14:05:40"),
        event(.postureBad(.mild), "2026-10-08T10:47:12"),
        event(.postureBad(.severe), "2026-10-08T14:30:00"),
        event(.postureBad(.mild), "2026-10-08T19:10:00"),
        event(.postureBad(.mild), "2026-10-07T14:00:00"),
    ])
    #expect(r.turtleNeckTimeline.occurredAt == [
        "2026-10-08T10:47:12+09:00", "2026-10-08T14:05:40+09:00", "2026-10-08T14:30:00+09:00",
        "2026-10-08T19:00:00+09:00", "2026-10-08T19:10:00+09:00",
    ])
    #expect(r.turtleNeckTimeline.peakHours == [14, 19])
}

@Test func distributionSplitsDayUsageIntoGoodAndTurtle() {
    let r = report([
        segment("2026-10-08T09:00:00", 60, 18),
        segment("2026-10-08T09:01:00", 60, 18),
        segment("2026-10-08T14:00:00", 60, 0),
        segment("2026-10-08T20:59:30", 60, 30),
    ])
    #expect(r.distribution == Distribution(goodSeconds: 174, mildSeconds: 0, turtleSeconds: 66,
                                           goodRate: 73, mildRate: 0, turtleRate: 27))
}

@Test func distributionSplitsBadIntoMildAndTurtle() {
    let r = report([
        segment("2026-10-08T09:00:00", 60, 18, 10),
        segment("2026-10-08T09:01:00", 60, 18, 0),
        segment("2026-10-08T14:00:00", 60, 0, 0),
        // No mildDurationSec: all of its bad time is turtle neck
        segment("2026-10-08T20:59:30", 60, 30),
    ])
    #expect(r.day.postureKeepRate == 73)
    #expect(r.distribution == Distribution(goodSeconds: 174, mildSeconds: 10, turtleSeconds: 56,
                                           goodRate: 73, mildRate: 4, turtleRate: 23))
}

// MARK: - Example response

// The example response predates the current shape (`today` instead of `day`, no date, yesterday, lastWeek,
// hourly, timeline or distribution), so only the parts both shapes share are compared:
// the period summaries, the comment and generatedAt
@Test func exampleEventsMatchExampleResponse() throws {
    struct Example: Decodable {
        struct Body: Decodable {
            var hasData: Bool
            var generatedAt: String
            var today: PeriodSummary
            var week: PeriodSummary
            var comment: ReportComment?
        }
        var body: Body
    }
    struct Request: Decodable {
        var events: [Event]
    }
    let expected = try JSONDecoder().decode(Example.self, from: fixture("reports-summary.response")).body
    var events = try JSONDecoder().decode(Request.self, from: fixture("post-events.request")).events
    // The one event of the mixed example batch the server accepts that is not a duplicate
    events.append(Event(sessionId: session, payload: .pomodoroCompleted, occurredAt: kst("2026-11-04T00:01:40")))
    let r = ReportCalculator.summarize(events, date: KST.date(from: expected.generatedAt)!,
                                       now: KST.date(from: expected.generatedAt)!)
    #expect(r.hasData == expected.hasData)
    #expect(r.generatedAt == expected.generatedAt)
    #expect(r.day == expected.today)
    #expect(r.week == expected.week)
    #expect(r.comment == expected.comment)
}

@Test func decodesServerShapeWithNulls() throws {
    let hourly = (0..<24).map { #"{"hour":\#($0),"postureKeepRate":\#($0 == 9 ? "70" : "null")}"# }.joined(separator: ",")
    let json = #"""
    {"hasData":true,"generatedAt":"2026-10-08T21:00:00+09:00","date":"2026-10-08",
     "day":{"postureKeepRate":73,"turtleNeckCount":2,"pomodoroCount":1,"usageSeconds":240},
     "yesterday":{"postureKeepRate":null,"turtleNeckCount":0,"pomodoroCount":0,"usageSeconds":0},
     "week":{"postureKeepRate":73,"turtleNeckCount":2,"pomodoroCount":1,"usageSeconds":240},
     "lastWeek":{"postureKeepRate":null,"turtleNeckCount":0,"pomodoroCount":0,"usageSeconds":0},
     "hourly":[\#(hourly)],
     "turtleNeckTimeline":{"occurredAt":["2026-10-08T09:00:30+09:00"],"peakHours":[]},
     "distribution":null,"comment":null}
    """#
    let r = try JSONDecoder().decode(ReportSummary.self, from: Data(json.utf8))
    #expect(r.yesterday.postureKeepRate == nil)
    #expect(r.hourly.count == 24 && r.hourly[9].postureKeepRate == 70 && r.hourly[10].postureKeepRate == nil)
    #expect(r.distribution == nil && r.comment == nil)
}

// MARK: - Local source

@Test func localSourceCountsOpenSegmentAndListsRecordedDays() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ReportTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FileEventStore(directory: folder, now: now)
    try store.append(segment("2026-10-08T09:00:00", 60, 0))
    try store.append(segment("2026-10-06T09:00:00", 60, 0))
    try store.append(event(.sessionStart, "2026-10-07T09:00:00"))
    let open = segment("2026-10-08T20:00:00", 40, 40)

    let source = await LocalReportSource(read: { try FileEventStore.events(in: folder, from: $0, through: $1) },
                                         openSegments: { [open] }, now: { now })
    let today = try await source.summary(for: "2026-10-08")
    #expect(today.day.usageSeconds == 100)
    #expect(today.day.postureKeepRate == 60)
    #expect(today.week.usageSeconds == 160)
    // 10-07 has only a session start
    #expect(try await source.recordedDays() == ["2026-10-06", "2026-10-08"])
    await #expect(throws: ReportSourceError.invalidDate("2026-10-8")) {
        try await source.summary(for: "2026-10-8")
    }
}
