import Foundation

// GET /api/reports/summary response. Keys match the server JSON; values the server sends as null decode as nil
public struct ReportSummary: Codable, Equatable, Sendable {
    // Something to report on `date`: usage time, a bad posture or a completed pomodoro
    public var hasData: Bool
    public var generatedAt: String
    // The KST date `YYYY-MM-DD` the report is for
    public var date: String
    public var day: PeriodSummary
    // The day before `date`, across a week boundary too
    public var yesterday: PeriodSummary
    // Monday of the week of `date` through `date`
    public var week: PeriodSummary
    // Monday of the previous week through the same weekday as `date`
    public var lastWeek: PeriodSummary
    // Always 24 entries, hour 0 to 23
    public var hourly: [HourlyRate]
    public var turtleNeckTimeline: TurtleNeckTimeline
    // nil when `date` has no usage time
    public var distribution: Distribution?
    // nil when `date` has no usage time
    public var comment: ReportComment?
}

public struct PeriodSummary: Codable, Equatable, Sendable {
    // nil when there is no usage time
    public var postureKeepRate: Int?
    // POSTURE_BAD count, mild ones included
    public var turtleNeckCount: Int
    public var pomodoroCount: Int
    public var usageSeconds: Int
}

public struct HourlyRate: Codable, Equatable, Sendable {
    public var hour: Int
    // nil when the hour has no usage time
    public var postureKeepRate: Int?
}

public struct TurtleNeckTimeline: Codable, Equatable, Sendable {
    // KST times of POSTURE_BAD on `date`, in time order
    public var occurredAt: [String]
    // Hours with the most detections, at least two, ties included, ascending
    public var peakHours: [Int]
}

// Bad posture is mild plus turtle neck. The three rates always add up to 100 and goodRate equals the keep rate
public struct Distribution: Codable, Equatable, Sendable {
    public var goodSeconds: Int
    public var mildSeconds: Int
    public var turtleSeconds: Int
    public var goodRate: Int
    public var mildRate: Int
    public var turtleRate: Int
}

public struct ReportComment: Codable, Equatable, Sendable {
    public var message: String
    public var mood: Mood
}

public enum Mood: String, Codable, Sendable {
    case good = "GOOD"
    case normal = "NORMAL"
    case bad = "BAD"
}

// Computes the report from events the same way the server aggregates the events it stored.
// A segment counts on the KST date and hour it started, every other event on its occurredAt
enum ReportCalculator {
    static let goodFrom = 80
    static let normalFrom = 50
    static let peakMinCount = 2
    // The earliest day a report reads: Monday of the previous week is at most 13 days before the date
    static let lookbackDays = 13

    struct Totals {
        var usage = 0
        var bad = 0
        var mild = 0
        var turtle = 0
        var pomodoro = 0

        var hasData: Bool { usage > 0 || turtle > 0 || pomodoro > 0 }
    }

    // `date` is any time on the report's KST date
    static func summarize(_ events: [Event], date: Date, now: Date) -> ReportSummary {
        let start = KST.startOfDay(date)
        let day = KST.dayString(of: start)
        let generatedAt = KST.string(from: now)
        // A future date gets the empty report, as on the server
        guard day <= KST.dayString(of: now) else {
            let empty = PeriodSummary(postureKeepRate: nil, turtleNeckCount: 0, pomodoroCount: 0, usageSeconds: 0)
            return ReportSummary(hasData: false, generatedAt: generatedAt, date: day, day: empty, yesterday: empty,
                                 week: empty, lastWeek: empty, hourly: hourly([]),
                                 turtleNeckTimeline: TurtleNeckTimeline(occurredAt: [], peakHours: []),
                                 distribution: nil, comment: nil)
        }
        let weekStart = start.addingTimeInterval(-Double(daysSinceMonday(start)) * KST.day)
        let dayTotals = totals(events, from: day, through: day)
        let dayEvents = events.filter { $0.reportDay == day }
        let turtleTimes = dayEvents.filter { if case .postureBad = $0.payload { true } else { false } }
            .map(\.occurredAt)
            .sorted()
        let summary = period(dayTotals)
        return ReportSummary(
            hasData: dayTotals.hasData,
            generatedAt: generatedAt,
            date: day,
            day: summary,
            yesterday: period(totals(events, from: shift(start, -1), through: shift(start, -1))),
            week: period(totals(events, from: KST.dayString(of: weekStart), through: day)),
            lastWeek: period(totals(events, from: shift(weekStart, -7), through: shift(start, -7))),
            hourly: hourly(dayEvents),
            turtleNeckTimeline: TurtleNeckTimeline(occurredAt: turtleTimes.map(KST.string(from:)),
                                                   peakHours: peakHours(turtleTimes)),
            distribution: distribution(usage: dayTotals.usage, bad: dayTotals.bad, mild: dayTotals.mild),
            comment: comment(usage: summary.usageSeconds, keepRate: summary.postureKeepRate))
    }

    static func totals(_ events: [Event], from firstDay: String, through lastDay: String) -> Totals {
        var t = Totals()
        for event in events where event.reportDay >= firstDay && event.reportDay <= lastDay {
            switch event.payload {
            case .usageSegment(let segment):
                t.usage += segment.durationSec
                t.bad += segment.badDurationSec
                // A segment without mildDurationSec counts all of its bad time as turtle neck
                t.mild += segment.mildDurationSec ?? 0
            case .postureBad: t.turtle += 1
            case .pomodoroCompleted: t.pomodoro += 1
            default: break
            }
        }
        return t
    }

    // (usage - bad) / usage * 100, rounded half up once at the end. nil without usage
    static func keepRate(usage: Int, bad: Int) -> Int? {
        guard usage > 0 else { return nil }
        return Int((Double(usage - bad) * 100 / Double(usage)).rounded())
    }

    // goodRate is the keep rate; the rest is split mild : turtle by largest remainder, a tie going to turtle
    static func distribution(usage: Int, bad: Int, mild: Int) -> Distribution? {
        guard let goodRate = keepRate(usage: usage, bad: bad) else { return nil }
        let turtle = bad - mild
        let rest = 100 - goodRate
        var mildRate = 0
        var turtleRate = 0
        if bad > 0 {
            mildRate = rest * mild / bad
            turtleRate = rest * turtle / bad
            if mildRate + turtleRate < rest {
                if rest * mild % bad > rest * turtle % bad {
                    mildRate += 1
                } else {
                    turtleRate += 1
                }
            }
        }
        return Distribution(goodSeconds: usage - bad, mildSeconds: mild, turtleSeconds: turtle,
                            goodRate: goodRate, mildRate: mildRate, turtleRate: turtleRate)
    }

    static func peakHours(_ times: [Date]) -> [Int] {
        let counts = Dictionary(grouping: times, by: hour(of:)).mapValues(\.count)
        guard let top = counts.values.max(), top >= peakMinCount else { return [] }
        return counts.filter { $0.value == top }.keys.sorted()
    }

    static func comment(usage: Int, keepRate: Int?) -> ReportComment? {
        guard usage > 0, let keepRate else { return nil }
        if keepRate >= goodFrom { return ReportComment(message: "오늘 잘했어요", mood: .good) }
        if keepRate >= normalFrom { return ReportComment(message: "조금만 더 신경 써 볼까요?", mood: .normal) }
        return ReportComment(message: "목을 쭉 펴 볼 시간이에요", mood: .bad)
    }

    private static func period(_ t: Totals) -> PeriodSummary {
        PeriodSummary(postureKeepRate: keepRate(usage: t.usage, bad: t.bad), turtleNeckCount: t.turtle,
                      pomodoroCount: t.pomodoro, usageSeconds: t.usage)
    }

    // A segment counts entirely in the hour it started, even when it runs into the next hour
    private static func hourly(_ dayEvents: [Event]) -> [HourlyRate] {
        var usage = [Int](repeating: 0, count: 24)
        var bad = [Int](repeating: 0, count: 24)
        for event in dayEvents {
            guard case .usageSegment(let segment) = event.payload, segment.durationSec > 0 else { continue }
            let h = hour(of: segment.startedAt)
            usage[h] += segment.durationSec
            bad[h] += segment.badDurationSec
        }
        return (0..<24).map { HourlyRate(hour: $0, postureKeepRate: keepRate(usage: usage[$0], bad: bad[$0])) }
    }

    static func hour(of date: Date) -> Int {
        Int(date.timeIntervalSince(KST.startOfDay(date)) / 3600)
    }

    // 1970-01-01 was a Thursday, three days after a Monday
    private static func daysSinceMonday(_ startOfDay: Date) -> Int {
        let days = Int(((startOfDay.timeIntervalSince1970 + KST.offset) / KST.day).rounded(.down))
        return ((days + 3) % 7 + 7) % 7
    }

    private static func shift(_ day: Date, _ days: Int) -> String {
        KST.dayString(of: day.addingTimeInterval(Double(days) * KST.day))
    }
}
