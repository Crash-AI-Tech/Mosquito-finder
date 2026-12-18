import CoreML
import CoreVideo
import Foundation
import Vision

/// All requests run serially on the capture queue. Only this model supplies
/// species scores. Neither the detector nor the background label can confirm.
nonisolated final class Stage2Classifier {
    private var request: VNCoreMLRequest?
    private let modelURL: URL?

    init(modelURL: URL? = Bundle.main.url(forResource: "MosquitoClassifier", withExtension: "mlmodelc")) {
        self.modelURL = modelURL
    }

    func classify(region: CGRect, in pixelBuffer: CVPixelBuffer, threshold: Float) -> ClassificationResult? {
        let start = Date()
        guard let modelURL else { return nil }
        do {
            if request == nil {
                let model = try MLModel(contentsOf: modelURL, configuration: MLModelConfiguration())
                let classifier = VNCoreMLRequest(model: try VNCoreMLModel(for: model))
                classifier.imageCropAndScaleOption = .centerCrop
                request = classifier
            }
            guard let request else { return nil }
            let w = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
            let h = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
            let bounds = CGRect(x: 0, y: 0, width: w, height: h)
            let clipped = region.intersection(bounds)
            guard !clipped.isEmpty else { return nil }
            request.regionOfInterest = CGRect(
                x: clipped.minX / w, y: (h - clipped.maxY) / h,
                width: clipped.width / w, height: clipped.height / h)
            try VNImageRequestHandler(cvPixelBuffer: pixelBuffer).perform([request])
            guard let results = request.results as? [VNClassificationObservation],
                let mosquito = results.first(where: { $0.identifier.lowercased() == "mosquito" })
            else { return nil }
            return ClassificationResult(
                isMosquito: mosquito.confidence >= threshold && results.first == mosquito,
                confidence: mosquito.confidence, processingTime: Date().timeIntervalSince(start))
        } catch {
            print("Mosquito classifier unavailable: \(error.localizedDescription)")
            return nil
        }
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
