import CoreVideo
import Foundation

/// State owned by the capture queue. A motion endpoint is a location hint,
/// never a confirmed species. Handheld review can use the retained reference.
nonisolated final class StationaryMonitor {
    private let detector = StationaryFlightDetector()
    private let analyzer: TargetCoordinator
    private let threshold: Float
    private(set) var locked = false

    init(analyzer: TargetCoordinator, threshold: Float) {
        self.analyzer = analyzer
        self.threshold = threshold
    }

    func reset() {
        detector.reset()
        locked = false
    }

    func process(_ frame: CVPixelBuffer, time: TimeInterval) -> ScanObservation? {
        guard let output = detector.process(pixelBuffer: frame, timestamp: time) else { return nil }
        locked = output.isSceneStable && output.diagnostics.calibrationProgress >= 1
        var result = ScanObservation(imageSize: output.diagnostics.frameSize, flight: output)
        guard let landing = output.landingCandidate else { return result }
        let box = FrameGeometry.square(
            around: CGRect(origin: landing.lastMotionPoint, size: .zero), side: 24, in: result.imageSize)
        let detail = WallSpotSearch.detail(in: frame, near: box)
        let target = detail?.box ?? box
        if detail?.clear == true {
            result.lastScore = analyzer.classifier.verify(box: target, in: frame, threshold: threshold)?.confidence
        }
        result.location = analyzer.freeze(frame, box: target, score: nil, fixed: true)
        return result
    }
}
