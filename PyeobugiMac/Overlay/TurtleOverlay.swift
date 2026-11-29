import AppKit
import Observation
import PostureCore
import PyeobugiAPI
import os

// Owns the overlay panel, feeds posture into the turtle's neck and shows speech bubbles and the study timer
@Observable
final class TurtleOverlay {
    static let visibleKey = "showTurtle"
    static let sensitivityKey = "sensitivity"
    static let studyTimerKey = "studyTimer"
    static let stretchReminderKey = "stretchReminder"
    static let overFullScreenKey = "showOverFullScreen"
    static let turtleSizeKey = "turtleSize"
    static let awayPauseKey = "awayPause"
    // How often posture is turned into a neck length
    static let updateInterval: TimeInterval = 0.1

    var isVisible: Bool {
        didSet {
            UserDefaults.standard.set(isVisible, forKey: Self.visibleKey)
            apply()
            recordSettings()
        }
    }

    // How far the head must drop for bad posture (passed to the monitor) and how soon the neck starts growing.
    // Stored as Sensitivity.rawValue
    var sensitivity: Sensitivity {
        didSet {
            UserDefaults.standard.set(sensitivity.rawValue, forKey: Self.sensitivityKey)
            monitor.sensitivity = sensitivity
        }
    }

    // Runs regardless of detection, since it times study rather than posture
    var studyTimerOn: Bool {
        didSet {
            UserDefaults.standard.set(studyTimerOn, forKey: Self.studyTimerKey)
            timer.setRunning(studyTimerOn)
            apply()
            recordSettings()
        }
    }

    var stretchReminder: Bool {
        didSet {
            UserDefaults.standard.set(stretchReminder, forKey: Self.stretchReminderKey)
            recordSettings()
        }
    }

    // Stops detection and the camera after a long absence (passed to the monitor)
    var awayPause: Bool {
        didSet {
            UserDefaults.standard.set(awayPause, forKey: Self.awayPauseKey)
            monitor.awayPause = awayPause
            recordSettings()
        }
    }

    // Whether both panels also appear on another app's full-screen Space; applied to open panels right away
    var overFullScreen: Bool {
        didSet {
            UserDefaults.standard.set(overFullScreen, forKey: Self.overFullScreenKey)
            if let panel { Self.setOverFullScreen(overFullScreen, on: panel) }
            corner.overFullScreen = overFullScreen
        }
    }

    // Stored as TurtleScale.rawValue and applied to a shown turtle right away
    var turtleSize: TurtleScale {
        didSet {
            UserDefaults.standard.set(turtleSize.rawValue, forKey: Self.turtleSizeKey)
            model?.setMaximumSize(turtleSize.maximum)
        }
    }

    @ObservationIgnored private let monitor: PostureMonitor
    @ObservationIgnored private let timer: StudyTimer
    @ObservationIgnored private let bubbles: TurtleBubbles
    @ObservationIgnored private let corner: TimerCorner
    @ObservationIgnored private let recalibrate: () -> Void
    @ObservationIgnored private let recorder: EventRecorder
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var model: TurtleModel?
    @ObservationIgnored private var view: TurtleView?
    @ObservationIgnored private var pointer: TurtlePointer?
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var candidateSince: TimeInterval?
    // Whether "neck requested" was logged for the current candidate
    @ObservationIgnored private var neckLogged = false

    init(monitor: PostureMonitor, recorder: EventRecorder, recalibrate: @escaping () -> Void) {
        self.monitor = monitor
        self.recorder = recorder
        self.recalibrate = recalibrate
        let timer = StudyTimer(recorder: recorder)
        self.timer = timer
        bubbles = TurtleBubbles(monitor: monitor, timer: timer, recorder: recorder)
        corner = TimerCorner(timer: timer)
        let defaults = UserDefaults.standard
        // bool(forKey:) and integer(forKey:) also read launch arguments such as `-showTurtle NO`, which arrive as strings
        defaults.register(defaults: [Self.visibleKey: true, Self.studyTimerKey: false, Self.stretchReminderKey: true, Self.overFullScreenKey: false, Self.turtleSizeKey: TurtleScale.default.rawValue, Self.awayPauseKey: false])
        isVisible = defaults.bool(forKey: Self.visibleKey)
        sensitivity = (defaults.object(forKey: Self.sensitivityKey) as? Int).flatMap(Sensitivity.init(rawValue:)) ?? .default
        studyTimerOn = defaults.bool(forKey: Self.studyTimerKey)
        stretchReminder = defaults.bool(forKey: Self.stretchReminderKey)
        overFullScreen = defaults.bool(forKey: Self.overFullScreenKey)
        turtleSize = TurtleScale(rawValue: defaults.integer(forKey: Self.turtleSizeKey)) ?? .default
        awayPause = defaults.bool(forKey: Self.awayPauseKey)
        // didSet does not run during init
        monitor.sensitivity = sensitivity
        monitor.awayPause = awayPause
        corner.overFullScreen = overFullScreen
        timer.setRunning(studyTimerOn)
        recorder.settingsLoaded(toggles)
        // The first saved baseline ends onboarding, so the overlay may appear now
        monitor.onBaselineSaved = { [weak self] in self?.apply() }
        monitor.onPauseChanged = { [weak self] in self?.apply() }
        let center = NotificationCenter.default
        // Windows are created once the app has finished launching
        center.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        // The visible frame changes with the Dock, the menu bar and display settings
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fitScreen()
                self?.corner.fitScreen()
            }
        }
    }

    // Only the on/off switches the server knows; sensitivity, full-screen display and turtle size are not sent
    private func recordSettings() {
        recorder.settingsChanged(toggles)
    }

    private var toggles: FeatureToggles {
        FeatureToggles(studyTimer: studyTimerOn, stretch: stretchReminder, awayPause: awayPause, overlay: isVisible)
    }

    // The single place that decides what the overlay shows.
    // Nothing appears before onboarding ends, so the turtle never walks over the calibration window.
    // A menu bar pause hides both panels; the study timer keeps running
    private func apply() {
        let allowed = PostureMonitor.isOnboarded && !monitor.pause.isPaused
        let turtleShown = allowed && isVisible
        if turtleShown, panel == nil {
            show()
        } else if !turtleShown, panel != nil {
            hide()
        }
        // Without the turtle there is no head to put the timer over
        corner.setShown(allowed && !isVisible && studyTimerOn)
    }

    // A transparent click-through panel over every Space
    static func makePanel(_ frame: CGRect, overFullScreen: Bool) -> NSPanel {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Let clicks pass through to the apps underneath
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = collectionBehavior(overFullScreen: overFullScreen)
        panel.isReleasedWhenClosed = false
        return panel
    }

    // Every Space, and another app's full-screen Space only with .fullScreenAuxiliary.
    // Where the panel is left out it stays open, so the timer and bubbles keep running while it is not drawn
    static func collectionBehavior(overFullScreen: Bool) -> NSWindow.CollectionBehavior {
        overFullScreen ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary] : [.canJoinAllSpaces, .stationary]
    }

    // Ordering the panel again makes the window server place it by the new behavior on the current Space
    static func setOverFullScreen(_ on: Bool, on panel: NSPanel) {
        panel.collectionBehavior = collectionBehavior(overFullScreen: on)
        panel.orderFrontRegardless()
    }

    private func show() {
        guard let screen = NSScreen.screens.first else { return }
        let panel = Self.makePanel(screen.visibleFrame, overFullScreen: overFullScreen)
        let model = TurtleModel(screen: screen.visibleFrame.size, maximumSize: turtleSize.maximum, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let view = TurtleView(model: model)
        // TurtleView hosts its own layers, so the bubble is its sibling rather than its subview
        let container = NSView(frame: CGRect(origin: .zero, size: screen.visibleFrame.size))
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        panel.contentView = container
        panel.orderFrontRegardless()

        self.panel = panel
        self.model = model
        self.view = view
        // Pointer tracking exists only while the overlay is shown
        let pointer = TurtlePointer(panel: panel, model: model, view: view)
        pointer.onTap = { [weak self] in self?.recalibrate() }
        self.pointer = pointer
        bubbles.attach(container: container, view: view, pointer: pointer)
        model.start()
        view.start()
        updates = Task { [weak self] in
            while !Task.isCancelled {
                self?.update()
                try? await Task.sleep(for: .seconds(Self.updateInterval))
            }
        }
    }

    private func hide() {
        bubbles.detach()
        pointer?.stop()
        pointer = nil
        updates?.cancel()
        updates = nil
        model?.stop()
        model = nil
        view?.stop()
        view = nil
        panel?.close()
        panel = nil
        candidateSince = nil
        neckLogged = false
    }

    private func fitScreen() {
        guard let panel, let model, let screen = NSScreen.screens.first else { return }
        panel.setFrame(screen.visibleFrame, display: true)
        model.layout(screen.visibleFrame.size)
    }

    private func update() {
        let now = FaceCapture.now()
        let phase = monitor.feedback.phase
        let held = candidateSince
        // Hold the first candidate time through confirmation, because the engine reuses it for recovery.
        // Drop it once posture is good, recovering or unknown so the neck shrinks
        if phase == .pendingBad || petMood(from: phase) == .bad {
            candidateSince = candidateSince ?? monitor.candidateSince ?? now
        } else {
            candidateSince = nil
        }
        let length = neckLength(candidateSince: candidateSince, sensitivity: sensitivity, at: now)
        if let since = candidateSince, length > 0, !neckLogged {
            neckLogged = true
            PostureMonitor.postureLog.debug("neck requested t=\(now, format: .fixed(precision: 3), privacy: .public) +\(now - since, format: .fixed(precision: 3), privacy: .public)s from candidate")
        }
        if let held, candidateSince == nil {
            neckLogged = false
            PostureMonitor.postureLog.debug("recovered t=\(now, format: .fixed(precision: 3), privacy: .public) +\(now - held, format: .fixed(precision: 3), privacy: .public)s from candidate (\(String(describing: phase), privacy: .public))")
        }
        model?.setNeck(length)
        bubbles.update(stretchReminder: stretchReminder)
    }
}
