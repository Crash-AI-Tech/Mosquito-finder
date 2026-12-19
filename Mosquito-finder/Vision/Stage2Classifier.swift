import CoreML
import CoreVideo
import Foundation

/// All requests run serially on the capture queue. Only this model supplies
/// species scores. Neither the detector nor the background label can confirm.
nonisolated final class Stage2Classifier {
    private let classifier: CandidateClassifier

    init(modelURL: URL? = Bundle.main.url(forResource: "MosquitoClassifier", withExtension: "mlmodelc")) {
        classifier = CandidateClassifier(modelURL: modelURL)
    }

    func classify(region: CGRect, in pixelBuffer: CVPixelBuffer, threshold: Float) -> ClassificationResult? {
        let start = Date()
        guard let score = classifier.score(region: region, in: pixelBuffer) else { return nil }
        return ClassificationResult(
            isMosquito: score > 0.5 && score >= threshold,
            confidence: score, processingTime: Date().timeIntervalSince(start))
    }

    func verify(box: CGRect, in frame: CVPixelBuffer, threshold: Float) -> ClassificationResult? {
        let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
        let crops = FrameGeometry.crops(around: box, in: size)
        let results = crops.compactMap { classify(region: $0, in: frame, threshold: threshold) }
        guard results.count == crops.count else { return nil }
        // The larger crop can recover a clipped wing. A lone confident vote
        // still has to survive the temporal check before the UI freezes.
        return results.max { $0.confidence < $1.confidence }
    }
}
