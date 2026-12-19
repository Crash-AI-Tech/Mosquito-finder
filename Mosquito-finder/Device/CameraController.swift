import AVFoundation
import CoreGraphics
import Darwin
import Foundation
import QuartzCore

/// Session configuration, capture callbacks and vision state all share this
/// serial queue. SwiftUI receives values, never mutable tracker references.
nonisolated final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
    @unchecked Sendable
{
    enum Event {
        case ready(Bool, CGFloat)
        case failed
        case light(Bool)
        case zoom(CGFloat)
        case observation(ScanObservation)
    }
    typealias Sink = @MainActor @Sendable (Event) -> Void

    let captureSession = AVCaptureSession()
    private let queue = DispatchQueue(
        label: "com.mosquitofinder.capture", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let output = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var processor: TargetCoordinator?
    private var monitor: StationaryMonitor?
    private var sink: Sink?
    private var mode = ScanMode.handheld
    private var paused = false
    private var manual = false
    private var inspection: (point: CGPoint, viewport: CGSize)?
    private var shaking = false
    private var lastMemoryCheck = -Double.infinity
    private var footprintMiB = 0
    private var framesAnalyzed = 0
    private var cropsScored = 0
    private var targetsVerified = 0
    private let reportMemory = ProcessInfo.processInfo.arguments.contains("--scan-metrics")
    private var pendingPreview = false
    private var approaching = false
    private var lastFocus: CGPoint?
    private var lastFocusTime = -Double.infinity
    private var settleUntil: TimeInterval = 0
    private var rotation: CGFloat = 90
    private var shouldLight = false
    private var darkFrames = 0
    private var lastPresentation = -Double.infinity
    private var restoreLight = false
    private var lightCheckCount = 0

    private func post(_ event: Event) {
        guard let sink else { return }
        // Drop redundant UI previews if the main thread is busy. A review
        // image or a session event must always be delivered.
        if case .observation(let value) = event, value.location == nil {
            guard !pendingPreview else { return }
            pendingPreview = true
            DispatchQueue.main.async { [weak self] in
                sink(event)
                self?.queue.async { [weak self] in self?.pendingPreview = false }
            }
        } else {
            DispatchQueue.main.async { sink(event) }
        }
    }

    func start(mode: ScanMode, settings: RuntimeDetectionSettings, autoLight: Bool, sink: @escaping Sink) {
        queue.async { [self] in
            self.sink = sink
            inspection = nil
            framesAnalyzed = 0
            cropsScored = 0
            targetsVerified = 0
            lastMemoryCheck = -.infinity
            guard configure(mode), let device else {
                post(.failed)
                return
            }
            self.mode = mode
            let analyzer = TargetCoordinator(settings: settings)
            processor = analyzer
            monitor =
                mode == .fixed
                ? StationaryMonitor(analyzer: analyzer, threshold: settings.stage2ConfidenceThreshold) : nil
            paused = false
            manual = false
            shaking = false
            approaching = false
            lastFocus = nil
            lastFocusTime = -.infinity
            lastPresentation = -.infinity
            restoreLight = false
            shouldLight = autoLight
            darkFrames = 0
            lightCheckCount = 0
            changeZoom(1)
            if !captureSession.isRunning { captureSession.startRunning() }
            guard captureSession.isRunning else {
                post(.failed)
                return
            }
            post(.ready(device.hasTorch, min(6, device.maxAvailableVideoZoomFactor)))
        }
    }

    private func resetMonitor() {
        if monitor?.locked == true { configureFocus(point: CGPoint(x: 0.5, y: 0.5), locked: false) }
        monitor?.reset()
    }

    func stop() {
        queue.async { [self] in
            sink = nil
            paused = true
            setTorch(false)
            if captureSession.isRunning { captureSession.stopRunning() }
            monitor = nil
            processor = nil
        }
    }

    func setMotion(shaking: Bool, approaching: Bool) {
        queue.async { [self] in
            if shaking && !self.shaking {
                processor?.reset()
                resetMonitor()
                lastFocus = nil
            }
            self.shaking = shaking
            self.approaching = approaching
        }
    }

    func capture() { queue.async { self.manual = true } }

    func inspect(_ point: CGPoint, viewport: CGSize) {
        queue.async { [self] in
            guard mode == .handheld, !paused else { return }
            inspection = (point, viewport)
            manual = true
        }
    }

    func trimMemory() {
        queue.async { [self] in
            processor?.trimMemory()
            resetMonitor()
        }
    }

    // Only sample scalar counters. The opt-in field check writes no images,
    // locations or user data and stops logging after 90 samples.
    private var samplesLogged = 0
    private func sampleMemory(at time: TimeInterval, analyzer: TargetCoordinator) {
        guard time - lastMemoryCheck >= 1 else { return }
        lastMemoryCheck = time
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let rc = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard rc == KERN_SUCCESS else { return }
        footprintMiB = Int(info.phys_footprint / 1_048_576)
        if footprintMiB > 450 && !analyzer.search.reducedLoad {
            analyzer.trimMemory()
        }
        if reportMemory && samplesLogged < 90 {
            samplesLogged += 1
            print(
                "SCAN_METRICS mode=\(mode.rawValue) frames=\(framesAnalyzed) MiB=\(footprintMiB) crops=\(cropsScored) checks=\(targetsVerified) reduced=\(analyzer.search.reducedLoad)"
            )
            fflush(stdout)
        }
    }

    func resume(ignoring box: CGRect?) {
        queue.async { [self] in
            processor?.reset()
            resetMonitor()
            if restoreLight {
                setTorch(true)
                restoreLight = false
            }
            inspection = nil
            if let box { processor?.ignore(box, at: CACurrentMediaTime()) }
            paused = false
            manual = false
            settleUntil = CACurrentMediaTime() + 0.15
        }
    }

    func zoom(_ factor: CGFloat) { queue.async { self.changeZoom(factor) } }

    private func changeZoom(_ factor: CGFloat) {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let value = min(max(1, factor), device.maxAvailableVideoZoomFactor, 6)
            device.videoZoomFactor = value
            processor?.reset()
            lastFocus = nil
            settleUntil = CACurrentMediaTime() + 0.25
            post(.zoom(value))
        } catch { post(.zoom(device.videoZoomFactor)) }
    }

    func toggleTorch() {
        queue.async { [self] in
            shouldLight = false
            setTorch(device?.torchMode != .on)
        }
    }

    private func setTorch(_ on: Bool) {
        guard let device, device.hasTorch else { return }
        resetMonitor()
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if on { try device.setTorchModeOn(level: 0.38) } else { device.torchMode = .off }
            processor?.reset()
            settleUntil = CACurrentMediaTime() + 0.32
        } catch {}
        post(.light(device.torchMode == .on))
    }

    func setRotation(_ degrees: CGFloat) {
        queue.async { [self] in
            guard rotation != degrees else { return }
            rotation = degrees
            if inspection != nil {
                inspection = nil
                manual = false
            }
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(degrees)
            {
                connection.videoRotationAngle = degrees
                processor?.reset()
                resetMonitor()
                lastFocus = nil
                settleUntil = CACurrentMediaTime() + 0.3
            }
        }
    }

    private func configure(_ mode: ScanMode) -> Bool {
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }
        if device == nil {
            // Avoid the virtual triple camera's ultra-wide 1x on small targets.
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                let input = try? AVCaptureDeviceInput(device: camera), captureSession.canAddInput(input)
            else { return false }
            captureSession.addInput(input)
            guard captureSession.canAddOutput(output) else {
                captureSession.removeInput(input)
                return false
            }
            captureSession.addOutput(output)
            device = camera
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
        }
        if captureSession.canSetSessionPreset(.hd1920x1080) { captureSession.sessionPreset = .hd1920x1080 }
        if let device, mode == .fixed {
            let ranges = device.activeFormat.videoSupportedFrameRateRanges
            if ranges.contains(where: { $0.minFrameRate <= 60 && $0.maxFrameRate >= 60 }),
                (try? device.lockForConfiguration()) != nil
            {
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 60)
                device.unlockForConfiguration()
            }
        } else if let device, (try? device.lockForConfiguration()) != nil {
            device.activeVideoMinFrameDuration = .invalid
            device.activeVideoMaxFrameDuration = .invalid
            device.unlockForConfiguration()
        }
        let pixelFormat =
            mode == .fixed ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_32BGRA
        let supported = output.availableVideoPixelFormatTypes
        let format = supported.contains(pixelFormat) ? pixelFormat : kCVPixelFormatType_32BGRA
        guard supported.contains(format) else { return false }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(rotation)
        else { return false }
        connection.videoRotationAngle = rotation
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        configureFocus(point: CGPoint(x: 0.5, y: 0.5), locked: false)
        return true
    }

    private func configureFocus(point: CGPoint, locked: Bool) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if !locked {
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
        }
        let focus: AVCaptureDevice.FocusMode = locked ? .locked : .continuousAutoFocus
        let exposure: AVCaptureDevice.ExposureMode = locked ? .locked : .continuousAutoExposure
        let white: AVCaptureDevice.WhiteBalanceMode = locked ? .locked : .continuousAutoWhiteBalance
        if device.isFocusModeSupported(focus) { device.focusMode = focus }
        if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
        if device.isWhiteBalanceModeSupported(white) { device.whiteBalanceMode = white }
    }

    private func assistFocus(_ observation: ScanObservation, time: TimeInterval) {
        guard let t = observation.target, t.isStable, time - lastFocusTime > 0.85 else { return }
        let point = FrameGeometry.focusPoint(t.center, image: observation.imageSize, rotation: rotation)
        if let old = lastFocus, hypot(old.x - point.x, old.y - point.y) < 0.08 { return }
        lastFocus = point
        lastFocusTime = time
        configureFocus(point: point, locked: false)
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        autoreleasepool { processSample(sampleBuffer) }
    }

    private func processSample(_ sampleBuffer: CMSampleBuffer) {
        guard !paused, let processor, let device, let frame = CMSampleBufferGetImageBuffer(sampleBuffer),
            CACurrentMediaTime() >= settleUntil
        else { return }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let time = timestamp.isFinite ? timestamp : CACurrentMediaTime()
        sampleMemory(at: time, analyzer: processor)
        if shouldLight && device.hasTorch {
            lightCheckCount += 1
            if device.iso > 350 || CMTimeGetSeconds(device.exposureDuration) > 0.045 { darkFrames += 1 }
            if darkFrames >= 6 {
                shouldLight = false
                setTorch(true)
                return
            }
            if lightCheckCount >= 28 { shouldLight = false }
        }
        if shaking && !manual {
            if time - lastPresentation > 0.2 {
                post(.observation(ScanObservation(guidance: .holdStill)))
                lastPresentation = time
            }
            return
        }
        let started = CACurrentMediaTime()
        var observation: ScanObservation?
        if let tap = inspection {
            inspection = nil
            manual = false
            observation = processor.inspect(frame, at: tap.point, viewport: tap.viewport)
        } else if let monitor {
            let previous = monitor.locked
            observation = monitor.process(frame, time: time)
            if previous != monitor.locked {
                configureFocus(point: CGPoint(x: 0.5, y: 0.5), locked: monitor.locked)
            }
        } else {
            guard CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA else { return }
            observation = processor.processFrame(
                frame, time: time, zoom: device.videoZoomFactor,
                approaching: approaching, focusing: device.isAdjustingFocus, manual: manual)
        }
        guard var value = observation else { return }
        framesAnalyzed += 1
        if mode == .handheld && !value.manual {
            cropsScored += processor.search.lastScoredCount
            if value.lastScore != nil { targetsVerified += 1 }
        }
        value.footprintMiB = footprintMiB
        value.reducedLoad = processor.search.reducedLoad
        manual = false
        if value.location != nil {
            paused = true
            if device.torchMode == .on {
                restoreLight = true
                setTorch(false)
            }
        } else if mode == .handheld {
            assistFocus(value, time: time)
        } else if time - lastPresentation < 1.0 / 20 {
            return
        }
        value.processingMS = Int((CACurrentMediaTime() - started) * 1000)
        lastPresentation = time
        post(.observation(value))
    }
}
