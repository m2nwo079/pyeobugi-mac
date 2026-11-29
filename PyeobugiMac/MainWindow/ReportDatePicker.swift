import PyeobugiAPI
import SwiftUI

// The date button of the report header. It only toggles `open` and reports its bounds through
// DatePickerAnchor; the report screen draws the calendar in a layer above everything else
struct ReportDatePicker: View {
    // `YYYY-MM-DD`
    let date: String
    @Binding var open: Bool

    var body: some View {
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(Self.label(for: date)).textStyle(.labelBold)
                    Text("(\(date.replacingOccurrences(of: "-", with: ".")))").textStyle(.label)
                }
                Chevron().rotationEffect(.degrees(open ? 90 : 0))
            }
            .foregroundStyle(Color.grey900)
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 12)
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: DatePickerAnchor.self, value: .bounds) { $0 }
    }

    // Today and yesterday by name, other days by weekday
    private static func label(for date: String) -> String {
        let now = Date.now
        if date == KST.dayString(of: now) { return "오늘" }
        if date == KST.dayString(of: now.addingTimeInterval(-24 * 60 * 60)) { return "어제" }
        guard let day = KST.date(from: "\(date)T00:00:00+09:00") else { return date }
        return "\(Month.weekdays[Month.calendar.component(.weekday, from: day) - 1])요일"
    }
}

// Where the date button is, so the calendar can be placed under it
struct DatePickerAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

// A month of the KST calendar
struct Month: Equatable {
    static let weekdays = ["일", "월", "화", "수", "목", "금", "토"]
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    var year: Int
    var month: Int

    // From a `YYYY-MM-DD` date
    init(day: String) {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        year = parts.count > 1 ? parts[0] : 2026
        month = parts.count > 1 ? parts[1] : 1
    }

    private init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    // `YYYY-MM`, which sorts in month order
    var key: String { String(format: "%04d-%02d", year, month) }

    func adding(_ months: Int) -> Month {
        let index = year * 12 + (month - 1) + months
        return Month(year: index / 12, month: index % 12 + 1)
    }

    // From the Sunday of the week holding the 1st, five weeks, or six when the month needs them
    var grid: [Date] {
        let calendar = Self.calendar
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first)?.count else { return [] }
        let lead = calendar.component(.weekday, from: first) - 1
        let weeks = max(5, (lead + days + 6) / 7)
        return (0..<weeks * 7).compactMap { calendar.date(byAdding: .day, value: $0 - lead, to: first) }
    }
}

// 276pt wide: seven 36pt days with 4pt gaps. Each time it opens it starts at the selected date's month
struct ReportCalendar: View {
    let selected: String
    let recorded: Set<String>
    let select: (String) -> Void

    @State private var month: Month

    init(selected: String, recorded: Set<String>, select: @escaping (String) -> Void) {
        self.selected = selected
        self.recorded = recorded
        self.select = select
        _month = State(initialValue: Month(day: selected))
    }

    var body: some View {
        let today = KST.dayString(of: .now)
        // A day not yet come has no record, so neither it nor a later month can be picked
        let atCurrentMonth = month.key >= String(today.prefix(7))
        VStack(spacing: 16) {
            HStack {
                Button { month = month.adding(-1) } label: {
                    Chevron().rotationEffect(.degrees(180)).frame(width: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("이전 달")
                Spacer()
                Text("\(String(month.year))년 \(month.month)월").textStyle(.labelBold)
                Spacer()
                Button { month = month.adding(1) } label: {
                    Chevron().frame(width: 36).contentShape(Rectangle())
                }
                .disabled(atCurrentMonth)
                .opacity(atCurrentMonth ? 0.3 : 1)
                .accessibilityLabel("다음 달")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.grey900)
            .frame(width: 276, height: 20)
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(Month.weekdays, id: \.self) { weekday in
                        Text(weekday).textStyle(.caption).foregroundStyle(Color.grey500).frame(width: 36)
                    }
                }
                .frame(height: 20)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 4), count: 7), spacing: 4) {
                    ForEach(month.grid, id: \.self) { date in
                        cell(date, today: today)
                    }
                }
                .frame(width: 276)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 16)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color(red: 26 / 255, green: 40 / 255, blue: 46 / 255).opacity(0.12), radius: 12, x: 4, y: 4)
    }

    // States: another month or the future, today, recorded, not recorded. The selected day other than today is ringed
    private func cell(_ date: Date, today: String) -> some View {
        let id = KST.dayString(of: date)
        let outside = Month.calendar.component(.month, from: date) != month.month
        let future = id > today
        let isToday = id == today
        let style: TextStyle = !outside && !future && !isToday && recorded.contains(id) ? .labelBold : .label
        let color: Color = outside || future ? .grey300 : isToday ? .white : recorded.contains(id) ? .main3 : .grey700
        return Button {
            select(id)
        } label: {
            Text("\(Month.calendar.component(.day, from: date))")
                .textStyle(style)
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(isToday && !outside ? Color.main2 : .clear, in: Circle())
                .overlay {
                    if id == selected && !isToday {
                        Circle().strokeBorder(Color.main3, lineWidth: 2).padding(-2)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(future)
    }
}

// A 20pt right-pointing chevron
private struct Chevron: View {
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 7.5, y: 5))
            path.addLine(to: CGPoint(x: 12.5, y: 10))
            path.addLine(to: CGPoint(x: 7.5, y: 15))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.2))
        .frame(width: 20, height: 20)
    }
}
