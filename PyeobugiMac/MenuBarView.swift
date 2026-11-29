import AppKit
import PostureCore
import PyeobugiAPI
import SwiftUI

struct MenuBarView: View {
    let monitor: PostureMonitor
    @Bindable var overlay: TurtleOverlay
    let onboarding: OnboardingWindow
    let main: MainWindow

    var body: some View {
        Text(monitor.title)
        Divider()
        if monitor.camera == .denied {
            Text("카메라 권한이 꺼져 있습니다.")
            Text("시스템 설정에서 펴부기의 카메라 접근을 허용해 주세요.")
            Button("시스템 설정에서 카메라 열기…") {
                NSWorkspace.shared.openCameraSettings()
            }
            Divider()
        }
        if let message = calibrationMessage {
            Text(message)
        }
        if monitor.stoppedForAway {
            Text(PostureMonitor.awayStoppedNotice)
        }
        if monitor.pause.isPaused {
            Button(resumeLabel) {
                Task { await monitor.start() }
            }
        } else {
            Button(monitor.isDetecting ? "감지 정지" : "감지 시작") {
                Task { await monitor.toggleDetection() }
            }
        }
        if monitor.isDetecting {
            Menu("일시정지") {
                ForEach(PauseOption.allCases, id: \.self) { option in
                    Button(option.label) { monitor.pause(option) }
                }
            }
        }
        Button("펴부기 열기") {
            main.show()
        }
        Button("기준 잡기") {
            onboarding.show(calibrationOnly: true)
        }
        .disabled(monitor.camera == .denied)
        Toggle("거북이 표시", isOn: $overlay.isVisible)
        Divider()
        Button("종료") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    // The end time is shown in KST as HH:MM
    private var resumeLabel: String {
        guard let until = monitor.pause.until else { return "감지 다시 시작" }
        let clock = KST.string(from: Date(timeIntervalSinceReferenceDate: until)).dropFirst(11).prefix(5)
        return "감지 다시 시작 (\(clock)까지 일시정지)"
    }

    private var calibrationMessage: String? {
        switch monitor.calibration {
        case .idle:
            return monitor.isDetecting && monitor.baseline == nil ? "바르게 앉은 뒤 기준 잡기를 눌러 주세요." : nil
        case .collecting(let remaining):
            return "기준 잡는 중… \(remaining)초 동안 바르게 앉아 계세요."
        case .failed:
            return "기준 잡기 실패. 움직이지 말고 다시 시도해 주세요."
        case .saved:
            return "기준을 저장했습니다."
        }
    }
}

extension PostureMonitor {
    static let awayStoppedNotice = "자리를 비우셔서 감지를 멈췄어요. 기록은 저장했어요."

    // Every name here was checked to load with NSImage(systemSymbolName:)
    var symbolName: String {
        if pause.isPaused { return "pause.circle.fill" }
        if stoppedForAway { return "person.slash" }
        switch camera {
        case .idle: return "pause.circle"
        case .denied: return "lock"
        case .unavailable, .failed: return "video.slash"
        case .running: break
        }
        guard isDetecting else { return "pause.circle" }
        switch feedback.phase {
        case .uncalibrated: return "scope"
        case .unavailable: return "magnifyingglass"
        case .good: return "checkmark.circle"
        case .pendingBad: return "hourglass"
        case .bad: return "exclamationmark.triangle.fill"
        case .recovering: return "arrow.up.circle"
        }
    }

    var title: String {
        if pause.isPaused { return "일시정지 중" }
        if stoppedForAway { return "자리비움으로 감지 멈춤" }
        switch camera {
        case .idle: return "감지 꺼짐"
        case .denied: return "카메라 권한 필요"
        case .unavailable: return "카메라 없음"
        case .failed: return "카메라 오류"
        case .running: break
        }
        guard isDetecting else { return "감지 꺼짐" }
        switch feedback.phase {
        case .uncalibrated: return "기준 필요"
        case .unavailable: return "얼굴 찾는 중"
        case .good: return "바른 자세"
        case .pendingBad: return "자세 확인 중"
        case .recovering: return "회복 중"
        case .bad:
            switch feedback.severity {
            case .severe: return "거북목 (심함)"
            case .moderate: return "거북목 (중간)"
            case .mild, nil: return "거북목 (가벼움)"
            }
        }
    }
}

extension PauseOption {
    var label: String {
        switch self {
        case .thirtyMinutes: "30분"
        case .oneHour: "1시간"
        case .untilResumed: "다시 켤 때까지"
        }
    }
}
