import PyeobugiAPI
import SwiftUI

// Everything the report screen can show. The screen only draws a state; whoever loads the report
// (local events now, the server later) produces it, so the screen never touches storage or the network
enum ReportState {
    case loading
    case empty
    case failed(offline: Bool)
    // A day with usage time
    case ready(ReportSummary)
}

struct ReportScreen: View {
    let state: ReportState
    // `YYYY-MM-DD`
    let date: String
    let recordedDays: Set<String>
    let select: (String) -> Void
    var retry: () -> Void = {}
    var retrying = false

    @State private var calendarOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack {
                Text("자세 리포트").textStyle(.title).foregroundStyle(Color.grey900)
                Spacer()
                ReportDatePicker(date: date, open: $calendarOpen)
            }
            content
        }
        // The calendar is drawn in a layer over the whole report, under the date button's right edge.
        // The clear layer under it closes the calendar on a click anywhere else on the report,
        // and that click does not reach what is under it
        .overlayPreferenceValue(DatePickerAnchor.self) { anchor in
            if calendarOpen, let anchor {
                GeometryReader { proxy in
                    let button = proxy[anchor]
                    ZStack(alignment: .topTrailing) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { calendarOpen = false }
                        ReportCalendar(selected: date, recorded: recordedDays) { day in
                            calendarOpen = false
                            select(day)
                        }
                        .padding(.top, button.maxY + 8)
                        .padding(.trailing, proxy.size.width - button.maxX)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            ReportPanel {
                VStack(spacing: 16) {
                    Spinner()
                    Text("기록을 불러오는 중...").textStyle(.heading).foregroundStyle(Color.grey900)
                }
            }
        case .empty:
            ReportPanel {
                Image("ReportEmpty")
                    .resizable()
                    .frame(width: 300, height: 300)
                    .accessibilityHidden(true)
                messages("아직 기록이 없어요", "자세 감지를 시작하고, 펴부기와 함께 기록을 쌓아가봐요!")
            }
        case .ready(let summary):
            ReportData(summary: summary)
        case .failed(let offline):
            ReportPanel {
                // The picture includes the Wi-Fi mark above the character
                Image("ReportError")
                    .resizable()
                    .frame(width: 300, height: 404)
                    .accessibilityHidden(true)
                messages("기록을 불러올 수 없어요",
                         (offline ? "인터넷 연결을 확인한 뒤 다시 시도해 주세요." : "잠시 뒤에 다시 시도해 주세요.")
                             + "\n그동안의 자세 기록은 기기에 저장해 두었다가 연결되면 자동으로 동기화해요.")
                Button(action: retry) {
                    HStack(spacing: 4) {
                        Text("다시 시도")
                        Image("IconRefresh").renderingMode(.template)
                    }
                }
                .buttonStyle(FilledButtonStyle(fill: false))
                .disabled(retrying)
            }
        }
    }

    private func messages(_ title: String, _ message: String) -> some View {
        VStack(spacing: 8) {
            Text(title).textStyle(.heading).foregroundStyle(Color.grey900)
            Text(message).textStyle(.body).foregroundStyle(Color.grey500)
        }
        .multilineTextAlignment(.center)
    }
}

// Card shared by the loading, empty and error states
private struct ReportPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Card(alignment: .center, height: 699) {
            content
        }
    }
}
