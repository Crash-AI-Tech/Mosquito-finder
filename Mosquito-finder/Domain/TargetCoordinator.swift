import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

nonisolated enum ScanMode: String, Identifiable {
    case handheld, fixed
    var id: String { rawValue }
}

nonisolated struct LocationFrame: Identifiable {
    let id = UUID()
    let image: CGImage
    let box: CGRect
    var score: Float?
    var fixed: Bool
    let timestamp = Date()
    var size: CGSize { CGSize(width: image.width, height: image.height) }
}

nonisolated struct ScanObservation {
    var imageSize: CGSize = .zero
    var guidance: GuidanceState = .scanning
    var target: TrackedTarget?
    var flight: StationaryDetectorOutput?
    var location: LocationFrame?
    var manual = false
    var classifierUnavailable = false
    var candidates = 0
    var processingMS = 0
    var nearImage: CGImage?
    var lastScore: Float?
    var footprintMiB = 0
    var reducedLoad = false
}

/// Owned exclusively by the camera's serial frame queue.
nonisolated final class TargetCoordinator {
    let search = CandidateSearchEngine()
    private let tracker = ObjectTracker()
    let classifier: Stage2Classifier
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let trigger: TriggerEvaluator
    private let settings: RuntimeDetectionSettings
    private var lockedID: UUID?
    private var votes = ConfirmationVotes()
    private var lastFrame: TimeInterval?
    private var lastVerification = -Double.infinity
    private var ignored: [(box: CGRect, until: TimeInterval)] = []
    private var rejections = 0
    private var bestFrame: (detail: Int, frame: LocationFrame)?
    private var pendingTarget: TrackedTarget?
    private var priorZoom: CGFloat?
    private var unresolvedSince: TimeInterval?

    init(settings: RuntimeDetectionSettings, classifier: Stage2Classifier = Stage2Classifier()) {
        self.settings = settings
        self.classifier = classifier
        trigger = TriggerEvaluator(settings: settings)
        tracker.requiredStableFrames = settings.stableFrameCount
        tracker.useVisionTracking = false
        search.modelMode = settings.modelMode
        search.maxCandidates = min(16, max(1, settings.maxStage1Detections))
        search.detectorCandidateThreshold =
            settings.modelMode.isDetectorMode
            ? min(0.24, max(0.08, settings.stage2ConfidenceThreshold * 0.42)) : 0.35
        search.detectorNmsIouThreshold = settings.detectorNmsIouThreshold
        search.localContrastThreshold = settings.stage1LocalContrastThreshold
        search.backgroundVarianceThreshold = settings.stage1BackgroundVarianceThreshold
        search.frameInterval = settings.modelMode.isDetectorMode ? 0.13 : 0.11
        search.candidateClassifierWeight = settings.modelMode.isDetectorMode ? 0.22 : 0.28
    }

    func trimMemory() {
        reset()
        search.trimMemory()
        context.clearCaches()
    }

    private func clearEvidence() {
        votes.reset()
        bestFrame = nil
        rejections = 0
        unresolvedSince = nil
        lastVerification = -.infinity
    }

    func reset() {
        tracker.reset()
        search.reset()
        ignored = []
        pendingTarget = nil
        lockedID = nil
        lastFrame = nil
        clearEvidence()
    }

    func ignore(_ box: CGRect, at time: TimeInterval, duration: TimeInterval = 2.5) {
        let side = max(40, min(110, max(box.width, box.height) * 1.6))
        ignored.append(
            (CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side), time + duration))
        if let lockedID { tracker.removeTarget(lockedID) }
        lockedID = nil
        pendingTarget = nil
        clearEvidence()
    }

    private func priority(_ t: TrackedTarget, size: CGSize) -> Double {
        let d = hypot(t.center.x - size.width / 2, t.center.y - size.height / 2)
        let proximity = 1 - min(1, d / (min(size.width, size.height) * 0.52))
        return Double(t.trackingConfidence) * 0.36 + proximity * 0.55 + (t.isStable ? 0.18 : 0)
    }

    private func chooseTarget(size: CGSize, time: TimeInterval) -> TrackedTarget? {
        ignored.removeAll { $0.until < time }
        let candidates = tracker.trackedTargets.filter { t in
            t.framesMissed == 0 && t.detectedFrameCount >= 2 && t.trackingConfidence >= 0.14
                && !ignored.contains { $0.box.contains(t.center) }
        }
        let best = candidates.max { priority($0, size: size) < priority($1, size: size) }
        if let current = candidates.first(where: { $0.id == lockedID }), let best,
            priority(best, size: size) < priority(current, size: size) + 0.09
        {
            return current
        }
        return best
    }

    private func crop(_ box: CGRect, from buffer: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: buffer)
        let rect = CGRect(x: box.minX, y: image.extent.height - box.maxY, width: box.width, height: box.height)
        return context.createCGImage(image, from: rect)
    }

    func freeze(_ frame: CVPixelBuffer, box: CGRect, score: Float?, fixed: Bool = false) -> LocationFrame? {
        let image = CIImage(cvPixelBuffer: frame)
        guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
        return LocationFrame(image: cg, box: box, score: score, fixed: fixed)
    }

    /// A user-selected point is an inspection, never an automatic confirmation.
    func inspect(_ frame: CVPixelBuffer, at tap: CGPoint, viewport: CGSize) -> ScanObservation? {
        let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
        guard let point = FrameGeometry.imagePoint(tap, image: size, viewport: viewport, fill: true) else {
            return nil
        }
        let box = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
            .intersection(CGRect(origin: .zero, size: size))
        guard let location = freeze(frame, box: box, score: nil) else { return nil }
        return ScanObservation(imageSize: size, location: location, manual: true)
    }

    func processFrame(
        _ buffer: CVPixelBuffer, time: TimeInterval, zoom: CGFloat,
        approaching: Bool, focusing: Bool, manual: Bool = false
    ) -> ScanObservation? {
        if (priorZoom != nil && priorZoom != zoom) || (lastFrame.map { time < $0 || time - $0 > 1.25 } ?? false) {
            reset()
        }
        priorZoom = zoom
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        var result = ScanObservation(imageSize: size)
        if manual {
            let box =
                pendingTarget?.boundingBox
                ?? CGRect(x: size.width / 2 - 18, y: size.height / 2 - 18, width: 36, height: 36)
            result.location = freeze(buffer, box: box, score: nil)
            result.manual = true
            return result
        }
        guard let detections = search.search(pixelBuffer: buffer) else { return nil }
        lastFrame = time
        tracker.update(with: detections, in: buffer)
        result.candidates = detections.count
        let candidate = chooseTarget(size: size, time: time)
        if candidate?.id != lockedID { clearEvidence() }
        lockedID = candidate?.id
        pendingTarget = candidate
        guard var target = candidate else {
            result.guidance = .scanning
            return result
        }
        result.target = target
        guard target.isStable else {
            result.guidance = .candidateFound
            return result
        }
        guard trigger.isTargetInCenter(target, screenSize: size) else {
            clearEvidence()
            result.guidance = .centerCandidate
            return result
        }
        guard let detail = WallSpotSearch.detail(in: buffer, near: target.boundingBox) else {
            clearEvidence()
            result.guidance = .zoomIn
            ignore(target.boundingBox, at: time, duration: 1.2)
            return result
        }
        if detail.straightEdges || (detail.solid && min(detail.box.width, detail.box.height) >= 8) {
            ignore(target.boundingBox, at: time)
            result.target = nil
            result.guidance = .noSignal
            return result
        }
        target.boundingBox = detail.box
        result.target = target
        pendingTarget = target
        let closeBox = FrameGeometry.square(
            around: detail.box, side: max(80, max(detail.box.width, detail.box.height) * 2.6), in: size)
        result.nearImage = crop(closeBox, from: buffer)
        guard !focusing, detail.clear,
            trigger.shouldActivateStage2(
                target: target, zoomFactor: zoom, isApproaching: approaching, screenSize: size)
        else {
            votes.reset()
            bestFrame = nil
            result.guidance = focusing ? .holdStill : .zoomIn
            if unresolvedSince == nil { unresolvedSince = time }
            if time - (unresolvedSince ?? time) > 2.8 { ignore(target.boundingBox, at: time) }
            return result
        }
        unresolvedSince = nil
        result.guidance = .confirming
        guard time - lastVerification >= min(0.35, settings.stage2Cooldown / 2) else { return result }
        lastVerification = time
        guard
            let match = classifier.verify(
                box: target.boundingBox, in: buffer, threshold: settings.stage2ConfidenceThreshold)
        else {
            clearEvidence()
            result.classifierUnavailable = true
            return result
        }
        result.lastScore = match.confidence
        let agrees = votes.push(id: target.id, box: target.boundingBox, positive: match.isMosquito, time: time)
        if match.isMosquito {
            rejections = 0
            if !agrees || detail.edge >= (bestFrame?.detail ?? 0) {
                if let frame = freeze(buffer, box: target.boundingBox, score: match.confidence) {
                    bestFrame = (detail.edge, frame)
                } else if !agrees {
                    bestFrame = nil
                }
            }
            if agrees, let bestFrame {
                result.location = bestFrame.frame
                result.guidance = .confirmed
            }
        } else {
            bestFrame = nil
            rejections += 1
            if rejections >= 2 {
                ignore(target.boundingBox, at: time)
                result.target = nil
                result.nearImage = nil
                result.guidance = .noSignal
            }
        }
        return result
    }
}
