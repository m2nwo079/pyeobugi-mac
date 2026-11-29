import Foundation
import Observation
import PyeobugiAPI

// Loads the report for the screen. It knows only a ReportSource, so the screen keeps working unchanged
// when the local source is replaced by a server one
@Observable
final class ReportModel {
    // The KST date shown, `YYYY-MM-DD`
    private(set) var date = KST.dayString(of: .now)
    private(set) var state = ReportState.loading
    // Dates with data, for marking the calendar; refreshed after every load
    private(set) var recordedDays: Set<String> = []
    private(set) var retrying = false

    @ObservationIgnored private let source: any ReportSource
    @ObservationIgnored private var task: Task<Void, Never>?

    init(source: any ReportSource) {
        self.source = source
    }

    // Every visit to the report starts on today
    func open() {
        state = .loading
        select(KST.dayString(of: .now))
    }

    // The previous report stays on screen until the new one is ready
    func select(_ date: String) {
        self.date = date
        load()
    }

    func retry() {
        retrying = true
        load()
    }

    private func load() {
        task?.cancel()
        let date = date
        task = Task {
            let next: ReportState
            do {
                let summary = try await source.summary(for: date)
                // A day with only a bad posture or a pomodoro has no usage to draw, so it shows as empty
                next = summary.hasData && summary.day.usageSeconds > 0 ? .ready(summary) : .empty
            } catch {
                next = .failed(offline: false)
            }
            guard !Task.isCancelled else { return }
            state = next
            retrying = false
            if let days = try? await source.recordedDays(), !Task.isCancelled {
                recordedDays = days
            }
        }
    }
}
