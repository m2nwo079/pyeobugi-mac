import AppKit
import AVFoundation
import Observation
import PostureCore
import os

@Observable
final class PostureMonitor {
    enum CameraStatus {
        // unavailable: no camera is connected; failed: a camera exists but could not be opened
        case idle, running, denied, unavailable, failed
    }

    enum CalibrationStatus: Equatable {
        case idle, collecting(remainingSeconds: Int), failed, saved
    }

    private static let baselineKey = "baseline"
    private static let onboardedKey = "onboarded"
    // Preview drawing: exponential smoothing time constant, and how long a lost face stays drawn
    private static let previewSmoothingTime: TimeInterval = 0.15
    private static let previewHoldTime: TimeInterval = 0.3
    // Only counts, face presence and outcomes are logged; never pitch, size or coordinates
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PyeobugiMac", category: "calibration")
    // Reaction timing only: when posture events happen on the FaceCapture clock, never pitch, size or score
    static let postureLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PyeobugiMac", category: "posture")

    static var isOnboarded: Bool { UserDefaults.standard.bool(forKey: onboardedKey) }

    private(set) var camera = CameraStatus.idle
    // The camera can be open for the calibration screen without detection; only detection scores posture
    private(set) var isDetecting = false
    private(set) var faceMarks: FaceMarks?
    private(set) var feedback = PostureFeedback.initial
    private(set) var calibration = CalibrationStatus.idle
    private(set) var baseline: Baseline?
    // Detection time for the sidebar timer, in memory only: pausing keeps it, ending resets it
    private(set) var detectingSince: Date?
    private(set) var detectedBefore: TimeInterval = 0
    // Menu bar pause; detection and the camera are off until it ends or detection is started again
    private(set) var pause = DetectionPause()
    // Detection was stopped because the face was missing too long; cleared by the next start
    private(set) var stoppedForAway = false
    // Sitting distance compared with the baseline; read by polling, so not observed
    @ObservationIgnored private(set) var distance = DistanceState.initial
    // Moves the entry angle; applied from the next sample without resetting the engine
    @ObservationIgnored var sensitivity = Sensitivity.default
    // The away setting: stop detection and the camera once the face is missing for Timing.awayStopAfter
    @ObservationIgnored var awayPause = false
    // Called after detection stops for being away, to tell the user
    @ObservationIgnored var onAwayStopped: (() -> Void)?
    // Called after a baseline is saved and onboarding is marked complete
    @ObservationIgnored var onBaselineSaved: (() -> Void)?
    // Called when a pause starts or ends, since the overlay hides while paused
    @ObservationIgnored var onPauseChanged: (() -> Void)?
    // Receives usage, bad posture and calibration events; set by the app before detection starts
    @ObservationIgnored var recorder: EventRecorder?

    @ObservationIgnored private var engine = EngineState.initial
    @ObservationIgnored private var calibrationRun: CalibrationRun?
    // Ends the attempt at its deadline when samples stop arriving
    @ObservationIgnored private var calibrationWatch: Task<Void, Never>?
    @ObservationIgnored private var capture: FaceCapture!
    @ObservationIgnored private var isPreviewing = false
    // True while a window that uses the camera is open
    @ObservationIgnored private var isCameraHeld = false
    // Waits for the end of a timed pause
    @ObservationIgnored private var resumeWatch: Task<Void, Never>?
    // First faceless sample while detecting, for the away stop
    @ObservationIgnored private var faceMissingSince: TimeInterval?

    var session: AVCaptureSession { capture.session }

    // When the score first crossed the entry line; nil once confirmed, because the engine then reuses the field for recovery
    var candidateSince: TimeInterval? { engine.bad ? nil : engine.pendingSince }

    var isCalibrating: Bool {
        if case .collecting = calibration { return true }
        return false
    }

    init() {
        baseline = Self.loadBaseline()
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) {
            camera = .denied
        }
        capture = FaceCapture(
            onSample: { [weak self] sample in self?.ingest(sample) },
            onMarks: { [weak self] time, marks in self?.receive(marks, at: time) }
        )
        // A pause that ended while the Mac was asleep resumes on wake
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.resumeIfDue() }
            }
        }
    }

    // Wall clock, so time asleep counts toward a timed pause
    static func wallClock() -> TimeInterval {
        Date().timeIntervalSinceReferenceDate
    }

    func toggleDetection() async {
        if isDetecting {
            stop()
        } else {
            await start()
        }
    }

    // Any start, from the sidebar, the menu or the end of a pause, ends the pause
    func start() async {
        clearPause()
        stoppedForAway = false
        await openCameraDevice()
        guard camera == .running else { return }
        isDetecting = true
        detectingSince = .now
        capture.scheduleNext(at: FaceCapture.now())
    }

    func elapsed(at now: Date) -> TimeInterval {
        detectedBefore + (detectingSince.map { now.timeIntervalSince($0) } ?? 0)
    }

    // Stops detection and clears the sidebar timer
    func end() {
        clearPause()
        if isDetecting { stop() }
        detectedBefore = 0
    }

    func stop() {
        detectedBefore = elapsed(at: .now)
        detectingSince = nil
        isDetecting = false
        faceMissingSince = nil
        recorder?.flushUsage()
        engine = .initial
        distance = .initial
        feedback = updateFeedback(feedback, engine: engine, at: FaceCapture.now(), calibrated: baseline != nil, transitions: [])
        closeCameraIfUnused()
    }

    // Closes the open usage segment and the camera like stop, keeping the sidebar's elapsed time
    func pause(_ option: PauseOption) {
        guard isDetecting else { return }
        stop()
        pause.start(for: option.duration.map { $0 * FastTimers.scale }, at: Self.wallClock())
        onPauseChanged?()
        guard let until = pause.until else { return }
        resumeWatch = Task { [weak self] in
            // A timer can fire late or early around sleep, so the wall clock is checked again on wake
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(max(0, until - Self.wallClock()) + 0.05))
                guard !Task.isCancelled, let self else { return }
                if await self.resumeIfDue() { return }
            }
        }
    }

    @discardableResult
    private func resumeIfDue() async -> Bool {
        guard pause.endIfDue(at: Self.wallClock()) else { return false }
        pauseEnded()
        await start()
        return true
    }

    private func clearPause() {
        guard pause.isPaused else { return }
        pause.cancel()
        pauseEnded()
    }

    private func pauseEnded() {
        resumeWatch?.cancel()
        resumeWatch = nil
        onPauseChanged?()
    }

    // Opens the camera for a window without starting detection, so nothing is scored or accumulated.
    // Opening can outlast the window (for example during the permission prompt), so the camera is
    // closed again right away if the window was closed in the meantime and detection is off.
    func openCamera() async {
        await openCameraDevice()
        closeCameraIfUnused()
    }

    // Releasing the camera turns the preview off and closes the camera unless detection is using it
    func holdCamera(_ held: Bool) {
        isCameraHeld = held
        guard !held else { return }
        setPreview(false)
        closeCameraIfUnused()
    }

    func setPreview(_ enabled: Bool) {
        isPreviewing = enabled
        capture.setPreview(enabled)
        if !enabled { faceMarks = nil }
    }

    private func openCameraDevice() async {
        guard camera != .running else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                camera = .denied
                return
            }
        default:
            camera = .denied
            return
        }
        if await capture.start() {
            camera = .running
        } else {
            camera = AVCaptureDevice.default(for: .video) == nil ? .unavailable : .failed
        }
    }

    // An attempt in progress is never restarted; it runs until it completes or fails
    func startCalibration() {
        guard camera == .running, calibrationRun == nil else {
            Self.log.debug("Calibration start ignored (camera running: \(self.camera == .running, privacy: .public), in progress: \(self.calibrationRun != nil, privacy: .public))")
            return
        }
        let run = CalibrationRun(startedAt: FaceCapture.now())
        calibrationRun = run
        Self.log.debug("Calibration started (detecting: \(self.isDetecting, privacy: .public))")
        apply(run.evaluate(at: run.startedAt))
        // Take the first calibration sample right away instead of waiting out the current interval
        capture.scheduleNext(at: run.startedAt)
        watchCalibration()
    }

    private func watchCalibration() {
        calibrationWatch?.cancel()
        calibrationWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let run = self.calibrationRun else { return }
                let wait = run.deadline - FaceCapture.now()
                if wait >= 0 {
                    // A sample may move the deadline while this sleeps, so it is re-read on wake
                    try? await Task.sleep(for: .seconds(wait + 0.05))
                    continue
                }
                self.apply(run.evaluate(at: FaceCapture.now()))
            }
        }
    }

    private func apply(_ verdict: CalibrationVerdict) {
        switch verdict.result {
        case .collecting(let remaining):
            Self.log.debug("Calibration collecting (\(remaining, privacy: .public) s left)")
            calibration = .collecting(remainingSeconds: remaining)
        case .failed:
            Self.log.debug("Calibration failed: \(verdict.failure?.rawValue ?? "unknown", privacy: .public)")
            finishCalibration(.failed)
        case .complete(let newBaseline):
            Self.log.debug("Calibration complete")
            // Calibrating again after onboarding, from the menu, the settings or the distance bubble
            recorder?.calibrationCompleted(isRecalibration: Self.isOnboarded)
            baseline = newBaseline
            UserDefaults.standard.set([newBaseline.pitch, newBaseline.size], forKey: Self.baselineKey)
            UserDefaults.standard.set(true, forKey: Self.onboardedKey)
            finishCalibration(.saved)
            onBaselineSaved?()
        }
    }

    private func receive(_ marks: FaceMarks?, at time: TimeInterval) {
        guard isPreviewing else { return }
        guard let marks else {
            // A briefly lost face stays drawn so a dropped frame does not blink
            if let shown = faceMarks, time - shown.at > Self.previewHoldTime { faceMarks = nil }
            return
        }
        guard let shown = faceMarks else {
            faceMarks = marks
            return
        }
        faceMarks = shown.smoothed(toward: marks, timeConstant: Self.previewSmoothingTime, holdTime: Self.previewHoldTime)
    }

    // Not restarted automatically; the open segment was already cut where the face went missing
    private func stopForAway() {
        stop()
        stoppedForAway = true
        onAwayStopped?()
    }

    private func closeCameraIfUnused() {
        guard !isDetecting, !isCameraHeld, camera == .running else { return }
        capture.stop()
        camera = .idle
        finishCalibration(.idle)
    }

    private func ingest(_ sample: Sample) {
        guard camera == .running else { return }
        // Only scoring sees the tuned baseline; distance and storage keep the calibrated one
        let scored = baseline.map { tunedBaseline($0, sensitivity: sensitivity) }
        var (state, transitions) = isDetecting ? stepEngine(engine, sample: sample, baseline: scored) : (state: engine, transitions: [])

        if var run = calibrationRun {
            let verdict = run.add(sample)
            calibrationRun = run
            Self.log.debug("Calibration sample \(run.samples.count, privacy: .public) (face: \(sample.face != nil, privacy: .public))")
            if case .complete = verdict.result, isDetecting {
                let reset = resetPosture(state, at: sample.at)
                state = reset.state
                transitions += reset.transitions
            }
            apply(verdict)
        }

        if isDetecting {
            logReaction(from: engine, to: state, transitions: transitions)
            engine = state
            distance = stepDistance(distance, at: sample.at, size: sample.face?.size, baseline: baseline)
            feedback = updateFeedback(feedback, engine: engine, at: sample.at, calibrated: baseline != nil, transitions: transitions)
            record(sample, transitions: transitions)
            faceMissingSince = missingSince(faceMissingSince, sample: sample)
            if awayPause, let since = faceMissingSince, sample.at - since >= Timing.awayStopAfter * FastTimers.scale {
                stopForAway()
            }
        }
        // nil leaves the gate closed until detection or calibration starts
        if let next = nextDetection(engine, at: sample.at, detecting: isDetecting, calibrating: calibrationRun != nil) {
            capture.scheduleNext(at: next)
        }
    }

    // Bad time counts only while confirmed bad; recovery is not counted again, since entry is already backdated
    private func record(_ sample: Sample, transitions: [Transition]) {
        guard let recorder else { return }
        let now = Date.now
        for case let .badEnter(at, severity) in transitions {
            // From the monotonic capture clock to wall time
            recorder.postureBad(severity, since: now.addingTimeInterval(at - FaceCapture.now()))
        }
        recorder.usageSample(face: sample.face != nil, bad: feedback.phase == .bad, mild: feedback.severity == .mild, at: now)
    }

    private func logReaction(from old: EngineState, to new: EngineState, transitions: [Transition]) {
        let now = FaceCapture.now()
        // The score crossing the entry line and the candidate start are the same sample
        if !old.bad, old.pendingSince == nil, !new.bad, let since = new.pendingSince {
            Self.postureLog.debug("candidate started t=\(since, format: .fixed(precision: 3), privacy: .public) handled=\(now, format: .fixed(precision: 3), privacy: .public)")
        }
        for case let .badEnter(at, _) in transitions {
            Self.postureLog.debug("bad confirmed t=\(now, format: .fixed(precision: 3), privacy: .public) +\(now - at, format: .fixed(precision: 3), privacy: .public)s from candidate")
        }
    }

    private func finishCalibration(_ status: CalibrationStatus) {
        if calibrationRun != nil, status == .idle {
            Self.log.debug("Calibration cancelled because the camera closed")
        }
        calibrationRun = nil
        calibrationWatch?.cancel()
        calibrationWatch = nil
        calibration = status
    }

    private static func loadBaseline() -> Baseline? {
        guard let values = UserDefaults.standard.array(forKey: baselineKey) as? [Double], values.count == 2 else {
            return nil
        }
        return Baseline(pitch: values[0], size: values[1])
    }
}
