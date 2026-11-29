import Foundation

// Where the report screen gets its data. The local source computes from stored events;
// a server source can replace it without touching the screen or the code that records events
@MainActor
public protocol ReportSource {
    // The report of one KST date, `YYYY-MM-DD`
    func summary(for date: String) async throws -> ReportSummary
    // KST dates whose report has data, for marking the calendar
    func recordedDays() async throws -> Set<String>
}

public enum ReportSourceError: Error, Equatable {
    case invalidDate(String)
}

// Computes reports from events on the device. Reading files and computing run off the main actor;
// only the open segment snapshot is taken on it, since the recorder owns the tracker
@MainActor
public final class LocalReportSource: ReportSource {
    // Events whose report day is within the two KST dates; must be safe to call off the main actor
    public typealias Reader = @Sendable (_ firstDay: String, _ lastDay: String) throws -> [Event]

    private let read: Reader
    private let openSegments: () -> [Event]
    private let now: () -> Date

    // `openSegments` is the segment still being measured, counted as if it closed now but never stored
    public init(read: @escaping Reader, openSegments: @escaping () -> [Event] = { [] }, now: @escaping () -> Date = { .now }) {
        self.read = read
        self.openSegments = openSegments
        self.now = now
    }

    public func summary(for date: String) async throws -> ReportSummary {
        guard date.count == 10, let day = KST.date(from: "\(date)T00:00:00+09:00") else {
            throw ReportSourceError.invalidDate(date)
        }
        return try await Self.summarize(read: read, open: openSegments(), day: day, now: now())
    }

    public func recordedDays() async throws -> Set<String> {
        try await Self.recordedDays(read: read, open: openSegments(), now: now())
    }

    @concurrent
    private static func summarize(read: Reader, open: [Event], day: Date, now: Date) async throws -> ReportSummary {
        let first = KST.dayString(of: day.addingTimeInterval(-Double(ReportCalculator.lookbackDays) * KST.day))
        let events = try read(first, KST.dayString(of: day)) + open
        return ReportCalculator.summarize(events, date: day, now: now)
    }

    // Reads every stored day, at most the retention period
    @concurrent
    private static func recordedDays(read: Reader, open: [Event], now: Date) async throws -> Set<String> {
        let today = KST.dayString(of: now)
        let events = try read("0000-01-01", today) + open
        let days = Dictionary(grouping: events, by: \.reportDay)
            .filter { day, events in day <= today && ReportCalculator.totals(events, from: day, through: day).hasData }
            .keys
        return Set(days)
    }
}
