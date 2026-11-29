import PostureCore
import SwiftUI

// Binds to the overlay's settings, which the menu also uses, so a change on either side shows on both
struct SettingsScreen: View {
    @Bindable var overlay: TurtleOverlay
    let monitor: PostureMonitor
    let recalibrate: () -> Void

    var body: some View {
        Text("설정").textStyle(.title).foregroundStyle(Color.grey900)

        Card {
            Text("자세 교정").textStyle(.bodyBold).foregroundStyle(Color.grey900)
            VStack(alignment: .leading, spacing: 24) {
                labels("교정 강도", "강할수록 조금만 숙여도 바로 알려줘요")
                StepSlider(value: $overlay.sensitivity, steps: Sensitivity.allCases, name: "교정 강도", label: \.label)
            }
            HStack {
                labels("기준 자세", "자리나 모니터 위치가 바뀌었다면 다시 잡아주세요")
                Spacer()
                Button(action: recalibrate) {
                    HStack(spacing: 4) {
                        Text("기준 다시 잡기")
                        Image("IconRefresh").renderingMode(.template)
                    }
                }
                .buttonStyle(FilledButtonStyle(fill: false))
                .disabled(monitor.camera == .denied)
            }
        }

        Card {
            Text("기능").textStyle(.bodyBold).foregroundStyle(Color.grey900)
            feature("공부 타이머", "뽀모도로 타이머를 함께 사용해요", $overlay.studyTimerOn)
            feature("스트레칭 알림", "오래 앉아 있으면 스트레칭을 권해요", $overlay.stretchReminder)
            feature("자리비움 시 카메라 꺼짐", "자리를 비우면 카메라를 자동으로 꺼요", $overlay.awayPause)
            feature("거북이 오버레이 표시", "자세가 무너지면 화면 위에 거북이가 나타나요", $overlay.isVisible)
            feature("전체 화면에서도 표시", "다른 앱을 전체 화면으로 쓸 때도 거북이와 타이머를 띄워요", $overlay.overFullScreen)
            VStack(alignment: .leading, spacing: 24) {
                labels("거북이 크기", "화면 위에 나타나는 거북이 크기를 정해요")
                StepSlider(value: $overlay.turtleSize, steps: TurtleScale.allCases, name: "거북이 크기", label: \.label)
            }
        }
    }

    private func labels(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).textStyle(.bodyBold).foregroundStyle(Color.grey900)
            Text(description).textStyle(.label).foregroundStyle(Color.grey700)
        }
    }

    private func feature(_ title: String, _ description: String, _ isOn: Binding<Bool>) -> some View {
        HStack {
            labels(title, description)
            Spacer()
            Toggle(title, isOn: isOn).toggleStyle(PillToggleStyle())
        }
    }
}

// 52×30 pill with a 24-point knob inset by 3
struct PillToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? Color.main2 : .grey300)
                .frame(width: 52, height: 30)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .frame(width: 24, height: 24)
                        .shadow(color: Color(red: 26 / 255, green: 40 / 255, blue: 46 / 255).opacity(0.05), radius: 8, x: 4, y: 4)
                        .padding(3)
                }
                .animation(.easeInOut(duration: 0.2), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

// Three steps: drag or click the track, click a step name, or use the arrow keys
private struct StepSlider<Step: Hashable>: View {
    @Binding var value: Step
    let steps: [Step]
    // Spoken name of the slider
    let name: String
    let label: (Step) -> String

    private let animation = Animation.easeOut(duration: 0.15)

    private var index: Int { steps.firstIndex(of: value) ?? 0 }

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geometry in
                let x = geometry.size.width * CGFloat(index) / CGFloat(steps.count - 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.grey300).frame(height: 8)
                    Capsule().fill(Color.main3).frame(width: x, height: 9).offset(y: -0.5)
                    Circle()
                        .fill(.white)
                        .overlay(Circle().strokeBorder(Color.main3, lineWidth: 2))
                        .frame(width: 16, height: 16)
                        .offset(x: x - 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let ratio = drag.location.x / max(geometry.size.width, 1)
                    select(Int((ratio * CGFloat(steps.count - 1)).rounded()))
                })
            }
            .frame(height: 8)
            HStack {
                ForEach(Array(steps.enumerated()), id: \.offset) { offset, step in
                    if offset > 0 { Spacer() }
                    Button(label(step)) { select(offset) }
                        .buttonStyle(.plain)
                        .textStyle(offset <= index ? .labelBold : .label)
                        .foregroundStyle(offset <= index ? Color.grey900 : .grey700)
                }
            }
        }
        .animation(animation, value: value)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { select(index - 1); return .handled }
        .onKeyPress(.rightArrow) { select(index + 1); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(label(value))
        .accessibilityAdjustableAction { direction in
            select(index + (direction == .increment ? 1 : -1))
        }
    }

    private func select(_ offset: Int) {
        let step = steps[min(max(offset, 0), steps.count - 1)]
        if step != value { value = step }
    }
}

extension Sensitivity {
    var label: String {
        switch self {
        case .loose: "느슨하게"
        case .normal: "보통"
        case .strict: "엄격하게"
        }
    }
}

extension TurtleScale {
    var label: String {
        switch self {
        case .small: "작게"
        case .medium: "보통"
        case .large: "크게"
        }
    }
}
