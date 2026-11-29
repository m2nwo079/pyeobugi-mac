import PyeobugiAPI
import SwiftUI

// The report of a day with usage time: four stat cards, the hourly bars with the posture donut,
// and the turtle neck timeline. Like the state cards it is at least 699pt tall and the middle row takes any extra height
struct ReportData: View {
    let summary: ReportSummary

    var body: some View {
        VStack(spacing: 12) {
            stats
            HStack(spacing: 12) {
                HourlyChart(hourly: summary.hourly)
                PostureDonut(distribution: summary.distribution)
            }
            .frame(maxHeight: .infinity)
            BadTimeline(occurredAt: summary.turtleNeckTimeline.occurredAt,
                        peakHours: summary.turtleNeckTimeline.peakHours,
                        nowHour: Self.nowHour(of: summary.date))
        }
        .frame(minHeight: 699, maxHeight: .infinity)
    }

    private var stats: some View {
        let day = summary.day
        // Yesterday counts as recorded when it had usage time, the same test that decides whether a day's
        // report shows data; without it no card compares with yesterday
        let yesterday: PeriodSummary? = summary.yesterday.usageSeconds > 0 ? summary.yesterday : nil
        let noYesterday = "어제 기록이 없어요"
        return HStack(spacing: 12) {
            StatCard(title: "정자세 유지율",
                     parts: [(day.postureKeepRate.map(String.init) ?? "–", "%")],
                     note: compare(day.postureKeepRate, yesterday?.postureKeepRate, "%p", "올랐어요", "줄었어요") ?? noYesterday)
            StatCard(title: "거북목 횟수",
                     parts: [("\(day.turtleNeckCount)", "회")],
                     note: compare(day.turtleNeckCount, yesterday?.turtleNeckCount, "회", "늘었어요", "줄었어요") ?? noYesterday)
            StatCard(title: "뽀모도로 완료",
                     parts: [("\(day.pomodoroCount)", "개")],
                     note: "이번 주 누적 \(summary.week.pomodoroCount)개")
            StatCard(title: "총 사용 시간",
                     parts: durationParts(day.usageSeconds),
                     note: compare(Self.minutes(day.usageSeconds), yesterday.map { Self.minutes($0.usageSeconds) },
                                   "분", "늘었어요", "줄었어요") ?? noYesterday)
        }
    }

    private static func minutes(_ seconds: Int) -> Int {
        Int((Double(seconds) / 60).rounded())
    }

    // Hours with minutes as a fraction when the report is today's, nil for another day
    private static func nowHour(of date: String) -> Double? {
        let now = Date.now
        guard KST.dayString(of: now) == date else { return nil }
        return now.timeIntervalSince(KST.startOfDay(now)) / 3600
    }

    // nil when there is nothing to compare with
    private func compare(_ today: Int?, _ yesterday: Int?, _ unit: String, _ up: String, _ down: String) -> String? {
        guard let today, let yesterday else { return nil }
        let diff = today - yesterday
        if diff == 0 { return "어제와 같아요" }
        return "어제보다 \(abs(diff))\(unit) \(diff > 0 ? up : down)"
    }

    private func durationParts(_ seconds: Int) -> [(value: String, unit: String)] {
        let minutes = max(0, seconds / 60)
        if minutes < 60 { return [("\(minutes)", "분")] }
        return [("\(minutes / 60)", "시간"), ("\(minutes % 60)", "분")]
    }
}

// "N시간 MM분", "N분" under an hour, "1분 미만" under a minute
private func formatDuration(_ seconds: Int) -> String {
    guard seconds > 0 else { return "0분" }
    let minutes = seconds / 60
    if minutes < 1 { return "1분 미만" }
    let hours = minutes / 60
    if hours == 0 { return "\(minutes)분" }
    return minutes % 60 == 0 ? "\(hours)시간" : "\(hours)시간 \(String(format: "%02d", minutes % 60))분"
}

private struct StatCard: View {
    let title: String
    let parts: [(value: String, unit: String)]
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).textStyle(.bodyBold).foregroundStyle(Color.grey900)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(parts, id: \.unit) { part in
                        HStack(alignment: .bottom, spacing: 4) {
                            Text(part.value).textStyle(.display).foregroundStyle(.black).frame(height: 34)
                            Text(part.unit).textStyle(.body).foregroundStyle(Color.grey700)
                        }
                    }
                }
                Text(note).textStyle(.label).foregroundStyle(Color.grey500)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 140)
        .cardBackground()
    }
}

private struct LegendSwatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
    }
}

// The last six hours that have usage time, one bar each
private struct HourlyChart: View {
    static let maxBar: CGFloat = 280
    static let minBar: CGFloat = 4
    static let visibleHours = 6

    let hourly: [HourlyRate]

    // At or above 80 matches the legend
    static func color(_ rate: Int) -> Color {
        rate >= 80 ? .main4 : rate >= 70 ? .main3 : .main2
    }

    var body: some View {
        let bars = hourly.compactMap { h in h.postureKeepRate.map { (hour: h.hour, rate: $0) } }.suffix(Self.visibleHours)
        VStack(spacing: 0) {
            HStack {
                Text("시간대별 정자세 비율").textStyle(.bodyBold).foregroundStyle(Color.grey900)
                Spacer()
                HStack(spacing: 16) {
                    legend("80% 이상", .main4)
                    legend("70 ~ 80%", .main3)
                    legend("70% 미만", .main2)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(bars, id: \.hour) { bar in
                    VStack(spacing: 16) {
                        VStack(spacing: 8) {
                            Text("\(bar.rate)").textStyle(.body).foregroundStyle(Color.grey900)
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Self.color(bar.rate))
                                .frame(height: max(Self.minBar, (CGFloat(bar.rate) / 100 * Self.maxBar).rounded()))
                        }
                        Text("\(bar.hour)시").textStyle(.caption).foregroundStyle(Color.grey700)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardBackground()
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            LegendSwatch(color: color)
            Text(label).textStyle(.label).foregroundStyle(Color.grey700)
        }
    }
}

// A 200pt donut of good, mild and turtle neck seconds with a legend, 276pt wide
private struct PostureDonut: View {
    static let size: CGFloat = 200
    static let stroke: CGFloat = 20
    static let radius: CGFloat = 90
    // The empty gap between slices
    static let gap: CGFloat = 3

    private struct Slice {
        let label: String
        let seconds: Int
        let color: Color
    }

    private let slices: [Slice]
    private let total: Int

    init(distribution: Distribution?) {
        slices = [
            Slice(label: "바른 자세", seconds: distribution?.goodSeconds ?? 0, color: .main4),
            Slice(label: "살짝 숙임", seconds: distribution?.mildSeconds ?? 0, color: .main3),
            Slice(label: "거북목", seconds: distribution?.turtleSeconds ?? 0, color: .main2),
        ]
        total = slices.map(\.seconds).reduce(0, +)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("자세 분포").textStyle(.bodyBold).foregroundStyle(Color.grey900)
                Spacer()
                Text("총 \(formatDuration(total)) 기준").textStyle(.label).foregroundStyle(Color.grey500)
            }
            Spacer(minLength: 0)
            donut
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                ForEach(slices, id: \.label) { slice in
                    HStack(spacing: 0) {
                        HStack(spacing: 6) {
                            LegendSwatch(color: slice.color)
                            Text(slice.label).textStyle(.label).foregroundStyle(Color.grey900)
                        }
                        .frame(width: 70, alignment: .leading)
                        Spacer(minLength: 0)
                        Text(formatDuration(slice.seconds)).textStyle(.label).foregroundStyle(Color.grey500)
                            .frame(width: 80, alignment: .leading)
                        Spacer(minLength: 0)
                        Text("\(percent(slice.seconds))%").textStyle(.body).foregroundStyle(Color.grey900)
                            .frame(width: 50, alignment: .trailing)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 276)
        .frame(maxHeight: .infinity)
        .cardBackground()
    }

    private func percent(_ seconds: Int) -> Int {
        total > 0 ? Int((Double(seconds) / Double(total) * 100).rounded()) : 0
    }

    // Starts at 12 o'clock and runs clockwise in reverse legend order, so the good slice ends at 12.
    // Round caps stick out half the stroke at each end, so each arc is shortened by that much
    private var donut: some View {
        let circumference = 2 * .pi * Self.radius
        let cap = Self.stroke / 2
        let visible = slices.reversed().filter { $0.seconds > 0 }
        var arcs: [(slice: Slice, from: CGFloat, to: CGFloat)] = []
        var cursor: CGFloat = 0
        for slice in visible {
            let full = CGFloat(slice.seconds) / CGFloat(total) * circumference
            // A single slice fills the ring with no gap
            let shown = visible.count > 1 ? full - Self.gap : full
            // A tiny length still draws the round caps as a dot, as a zero-length dash does on the web
            let length = max(0.01, shown - cap * 2)
            let offset = cursor + (full - shown) / 2 + cap
            arcs.append((slice, offset / circumference, (offset + length) / circumference))
            cursor += full
        }
        return ZStack {
            ForEach(arcs, id: \.slice.label) { arc in
                Circle()
                    .trim(from: arc.from, to: arc.to)
                    .stroke(arc.slice.color, style: StrokeStyle(lineWidth: Self.stroke, lineCap: .round))
            }
        }
        .frame(width: Self.radius * 2, height: Self.radius * 2)
        .rotationEffect(.degrees(-90))
        .frame(width: Self.size, height: Self.size)
        .accessibilityElement()
        .accessibilityLabel("자세 분포")
    }
}

// Turtle neck detections as dots on a bar of hours
private struct BadTimeline: View {
    // Default width of the axis in hours, widened when detections spread further
    static let span: Double = 10
    // The window shown when there are no detections
    static let emptyStart: Double = 10
    // Both ends align to this many hours
    static let tick: Double = 2
    static let maxLabels: Double = 6

    let hours: [Double]
    let peakHours: [Int]
    let nowHour: Double?

    init(occurredAt: [String], peakHours: [Int], nowHour: Double?) {
        hours = occurredAt.compactMap { string in
            KST.date(from: string).map { $0.timeIntervalSince(KST.startOfDay($0)) / 3600 }
        }
        self.peakHours = peakHours
        self.nowHour = nowHour
    }

    var body: some View {
        let (start, end) = window()
        let span = end - start
        // More labels than this get crowded, so a wider window spaces the ticks further apart
        let tick = max(Self.tick, (span / Self.maxLabels / Self.tick).rounded(.up) * Self.tick)
        var labels = Array(stride(from: start, through: end, by: tick))
        if labels.last != end { labels.append(end) }
        return VStack(spacing: 24) {
            HStack {
                Text("거북목 감지 시점").textStyle(.bodyBold).foregroundStyle(Color.grey900)
                Spacer()
                Text(hours.isEmpty ? "감지된 거북목이 없어요" : Self.peakText(peakHours))
                    .textStyle(.label).foregroundStyle(Color.grey700)
            }
            VStack(spacing: 16) {
                Capsule()
                    .fill(Color.grey300)
                    .frame(height: 4)
                    .overlay {
                        GeometryReader { geometry in
                            ForEach(Array(hours.enumerated()), id: \.offset) { _, hour in
                                let ratio = (hour - start) / span
                                if ratio >= 0 && ratio <= 1 {
                                    Circle()
                                        .fill(Color.main2)
                                        .frame(width: 12, height: 12)
                                        .position(x: geometry.size.width * ratio, y: geometry.size.height / 2)
                                }
                            }
                        }
                    }
                HStack(spacing: 0) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { index, hour in
                        if index > 0 { Spacer(minLength: 0) }
                        Text("\(Int(hour))시").textStyle(.caption).foregroundStyle(Color.grey700)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .cardBackground()
    }

    // Ends at now (for today) or the last detection, whichever is later, and reaches back ten hours,
    // further if the first detection is earlier, so no dot silently falls off. Both ends align to two hours
    private func window() -> (Double, Double) {
        guard let first = hours.min(), let lastDetection = hours.max() else {
            return (Self.emptyStart, Self.emptyStart + Self.span)
        }
        let clamp = { (h: Double) in min(24, max(0, h)) }
        let last = max(lastDetection, nowHour ?? 0)
        let end = clamp((last / Self.tick).rounded(.up) * Self.tick)
        let start = clamp(min(end - Self.span, (first / Self.tick).rounded(.down) * Self.tick))
        // When the end sits at the left edge and leaves no width, push the end right
        return end - start >= Self.tick ? (start, end) : (start, clamp(start + Self.span))
    }

    // 0 to 23 as "밤 12시대", "오전 9시대", "낮 12시대", "오후 2시대", "저녁 7시대"
    private static func hourBand(_ hour: Int) -> String {
        if hour == 0 { return "밤 12시대" }
        if hour < 12 { return "오전 \(hour)시대" }
        if hour == 12 { return "낮 12시대" }
        if hour < 18 { return "오후 \(hour - 12)시대" }
        return "저녁 \(hour - 12)시대"
    }

    private static func peakText(_ hours: [Int]) -> String {
        var bands: [String] = []
        for band in hours.map({ hourBand($0) }) where !bands.contains(band) { bands.append(band) }
        switch bands.count {
        // Detections that never reach the minimum count in any one hour
        case 0: return "특별히 몰린 시간대는 없어요"
        case 1: return "\(bands[0])에 몰려 있어요"
        default: return "\(bands[0])와 \(bands[1])에 몰려 있어요"
        }
    }
}
