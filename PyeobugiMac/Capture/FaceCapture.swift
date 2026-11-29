import AVFoundation
import PostureCore
import Vision
import os

// Vision face geometry for the calibration preview: normalized, top-left origin, unmirrored frame coordinates
nonisolated struct FaceMarks: Sendable {
    var box: CGRect
    // Centers of the left eye, right eye, nose and mouth, in that order; nil where Vision found no region
    var points: [CGPoint?]
    // Frame time the face was last seen, and the last frame time it came with a pitch
    var at: TimeInterval
    var pitchAt: TimeInterval?
    // Frame size in pixels, needed to map marks through aspect-fill scaling
    var frameSize: CGSize

    var hasPitch: Bool { pitchAt != nil }

    // Eases toward a newer detection with a time-based exponential filter, so the drawing does not jump
    // with per-frame noise. A pitch seen within `holdTime` is kept so the capture button does not blink.
    func smoothed(toward next: FaceMarks, timeConstant: TimeInterval, holdTime: TimeInterval) -> FaceMarks {
        let elapsed = next.at - at
        func blend(_ old: CGFloat, _ new: CGFloat) -> CGFloat {
            CGFloat(smoothSignal(Double(old), Double(new), elapsed: elapsed, timeConstant: timeConstant))
        }
        func blend(_ old: CGPoint?, _ new: CGPoint?) -> CGPoint? {
            guard let new else { return old }
            guard let old else { return new }
            return CGPoint(x: blend(old.x, new.x), y: blend(old.y, new.y))
        }
        let keptPitch = pitchAt.flatMap { next.at - $0 <= holdTime ? $0 : nil }
        return FaceMarks(
            box: CGRect(x: blend(box.minX, next.box.minX), y: blend(box.minY, next.box.minY),
                        width: blend(box.width, next.box.width), height: blend(box.height, next.box.height)),
            points: zip(points, next.points).map { blend($0, $1) },
            at: next.at,
            pitchAt: next.pitchAt ?? keptPitch,
            frameSize: next.frameSize
        )
    }
}

// Session work and Vision run on `queue`; the only shared state is the lock-protected detection gate
nonisolated final class FaceCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "capture")
    // Earliest time the next frame may go to Vision; infinity while a detection is in flight
    private let nextDetectionAt = OSAllocatedUnfairLock<TimeInterval>(initialState: 0)
    // While on, every frame yields face marks, independent of the detection gate
    private let previewEnabled = OSAllocatedUnfairLock(initialState: false)
    private let onSample: @MainActor @Sendable (Sample) -> Void
    // Detection samples at most 4 Hz, so it does not need the camera's default rate; the preview keeps the default
    static let detectionFrameRate: Int32 = 15
    static let nudgeFrameRate: Int32 = 24
    static let rateTolerance = 4.0
    static let maxRateRetries = 2
    // Seconds between routine logs of the delivered frame rate
    static let rateLogInterval = 10.0
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PyeobugiMac", category: "capture")
    // Frame rate check state, touched only on `queue`
    private var rateTarget = 0.0
    private var rateWindow: (start: CMTime, frames: Int, settled: Bool)?
    private var rateRetries = 0
    private var rateLoggedAt: CMTime?
    // Frame time and the face found in it, if any
    private let onMarks: @MainActor @Sendable (TimeInterval, FaceMarks?) -> Void

    init(onSample: @escaping @MainActor @Sendable (Sample) -> Void,
         onMarks: @escaping @MainActor @Sendable (TimeInterval, FaceMarks?) -> Void) {
        self.onSample = onSample
        self.onMarks = onMarks
    }

    // Monotonic seconds that keep counting while the Mac sleeps, so face-loss timing survives sleep
    static func now() -> TimeInterval {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    func start() async -> Bool {
        nextDetectionAt.withLock { $0 = 0 }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard !session.inputs.isEmpty || configure() else {
                    continuation.resume(returning: false)
                    return
                }
                session.startRunning()
                applyFrameRate()
                continuation.resume(returning: true)
            }
        }
    }

    func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    func scheduleNext(at time: TimeInterval) {
        nextDetectionAt.withLock { $0 = time }
    }

    func setPreview(_ enabled: Bool) {
        previewEnabled.withLock { $0 = enabled }
        queue.async { [self] in applyFrameRate() }
    }

    // Lowers the frame rate while only detection uses frames; an invalid duration restores the device default.
    // Runs on `queue`, after the session has started, since starting may reset the device configuration.
    // The device sometimes skips a request that equals a stale value it reports, so the delivered rate is checked
    // in `checkFrameRate`, and a retry first sets `nudgeFrameRate`, which differs from both targets.
    private func applyFrameRate(nudge: Bool = false) {
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        func supports(_ rate: Int32) -> Bool {
            ranges.contains { $0.minFrameRate <= Double(rate) && Double(rate) <= $0.maxFrameRate }
        }
        let detectionOnly = !previewEnabled.withLock { $0 } && supports(Self.detectionFrameRate)
        guard (try? device.lockForConfiguration()) != nil else { return }
        if nudge, supports(Self.nudgeFrameRate) {
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: Self.nudgeFrameRate)
        }
        device.activeVideoMinFrameDuration = detectionOnly ? CMTime(value: 1, timescale: Self.detectionFrameRate) : .invalid
        device.unlockForConfiguration()
        // The default rate is taken as the format's highest
        rateTarget = detectionOnly ? Double(Self.detectionFrameRate) : ranges.map(\.maxFrameRate).max() ?? 0
        rateWindow = nil
        if !nudge { rateRetries = 0 }
        Self.log.debug("frame rate target \(self.rateTarget, format: .fixed(precision: 0), privacy: .public) fps, retry \(self.rateRetries, privacy: .public)")
    }

    // Counts delivered frames over windows of at least one second; the first window after a change is discarded
    // while the camera settles. A rate off the target by more than `rateTolerance` is retried, at most `maxRateRetries`
    // times per change, so a camera that cannot reach the target is left alone.
    private func checkFrameRate(_ time: CMTime) {
        guard rateTarget > 0, time.isValid else { return }
        guard var window = rateWindow else {
            rateWindow = (start: time, frames: 0, settled: false)
            return
        }
        window.frames += 1
        let elapsed = (time - window.start).seconds
        guard elapsed >= 1 else {
            rateWindow = window
            return
        }
        let rate = Double(window.frames) / elapsed
        rateWindow = (start: time, frames: 0, settled: true)
        guard window.settled else { return }
        let off = abs(rate - rateTarget) > Self.rateTolerance
        if off || rateLoggedAt.map({ (time - $0).seconds >= Self.rateLogInterval }) ?? true {
            rateLoggedAt = time
            Self.log.debug("frame rate measured \(rate, format: .fixed(precision: 1), privacy: .public) fps, target \(self.rateTarget, format: .fixed(precision: 0), privacy: .public)")
        }
        if off, rateRetries < Self.maxRateRetries {
            rateRetries += 1
            applyFrameRate(nudge: true)
        }
    }

    // Built-in camera first, so the baseline angle does not move with whatever camera is nearby;
    // without one, the camera the user picked in the system. Chosen once: the session keeps its input
    // until the app quits, so cameras connected or picked later are not followed
    static func preferredDevice() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified)
            .devices.first ?? AVCaptureDevice.systemPreferredCamera
    }

    private func configure() -> Bool {
        guard let device = Self.preferredDevice(),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        let output = AVCaptureVideoDataOutput()
        session.beginConfiguration()
        session.sessionPreset = .medium
        session.addInput(input)
        output.setSampleBufferDelegate(self, queue: queue)
        let added = session.canAddOutput(output)
        if added { session.addOutput(output) }
        session.commitConfiguration()
        return added
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        checkFrameRate(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = Self.now()
        let due = nextDetectionAt.withLock { next -> Bool in
            guard now >= next else { return false }
            next = .infinity
            return true
        }
        let preview = previewEnabled.withLock { $0 }
        guard due || preview else { return }
        let face = Self.largestFace(in: pixelBuffer)
        if due {
            // A missing face is still delivered so the engine can time out presence and the gate is reopened
            let sample = Sample(at: now, face: face.flatMap(Self.faceSample))
            Task { @MainActor [onSample] in
                onSample(sample)
            }
        }
        if preview {
            let marks = face.map { Self.marks(for: $0, in: pixelBuffer, at: now) }
            Task { @MainActor [onMarks] in
                onMarks(now, marks)
            }
        }
    }

    private static func largestFace(in pixelBuffer: CVPixelBuffer) -> VNFaceObservation? {
        let request = VNDetectFaceRectanglesRequest()
        // Revision 3 is required for pitch
        request.revision = VNDetectFaceRectanglesRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        guard (try? handler.perform([request])) != nil else { return nil }
        // The largest face is the person sitting at the screen
        return request.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height })
    }

    private static func faceSample(_ face: VNFaceObservation) -> FaceSample? {
        guard let pitch = face.pitch else { return nil }
        // Vision reports radians
        return FaceSample(pitch: pitch.doubleValue * 180 / .pi, size: face.boundingBox.height)
    }

    private static func marks(for face: VNFaceObservation, in pixelBuffer: CVPixelBuffer, at time: TimeInterval) -> FaceMarks {
        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = [face]
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        try? handler.perform([request])
        let landmarks = request.results?.first?.landmarks
        let regions = [landmarks?.leftEye, landmarks?.rightEye, landmarks?.nose, landmarks?.outerLips]
        // Vision uses a bottom-left origin; landmark points are relative to the face box
        let box = face.boundingBox
        let points = regions.map { region -> CGPoint? in
            guard let region, region.pointCount > 0 else { return nil }
            let sum = region.normalizedPoints.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
            let count = CGFloat(region.pointCount)
            return CGPoint(x: box.minX + sum.x / count * box.width,
                           y: 1 - (box.minY + sum.y / count * box.height))
        }
        return FaceMarks(
            box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height),
            points: points,
            at: time,
            pitchAt: face.pitch != nil ? time : nil,
            frameSize: CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        )
    }
}
