import Accelerate
import CoreImage
import CoreML
import CoreVideo
import Foundation

/// Each model owns a single fixed-size input. The camera queue is serial and
/// prediction is synchronous. A model never sees or retains a camera surface.
nonisolated final class ModelInput {
    private var buffer: CVPixelBuffer?
    private var planarContext: CIContext?

    func resize(_ source: CVPixelBuffer, region: CGRect? = nil, side: Int) -> CVPixelBuffer? {
        let bounds = CGRect(
            x: 0, y: 0, width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        let r = (region ?? bounds).integral.intersection(bounds)
        guard !r.isEmpty, r.width >= 1, r.height >= 1, (1...1024).contains(side) else { return nil }
        if buffer.map(CVPixelBufferGetWidth) != side {
            var newBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                nil, side, side, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &newBuffer)
            if status != kCVReturnSuccess {
                guard
                    CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, nil, &newBuffer)
                        == kCVReturnSuccess
                else { return nil }
            }
            buffer = newBuffer
        }
        guard let buffer else { return nil }
        if CVPixelBufferIsPlanar(source) {
            // Fixed mode uses NV12. It needs one conversion only at a possible landing.
            if planarContext == nil { planarContext = CIContext(options: [.cacheIntermediates: false]) }
            let rect = CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
            let image = CIImage(cvPixelBuffer: source).cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(side) / r.width, y: CGFloat(side) / r.height))
            planarContext?.render(image, to: buffer)
            return buffer
        }
        guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
            CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let sourceBase = CVPixelBufferGetBaseAddress(source),
            let targetBase = CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        let row = CVPixelBufferGetBytesPerRow(source)
        var input = vImage_Buffer(
            data: sourceBase.advanced(by: Int(r.minY) * row + Int(r.minX) * 4),
            height: vImagePixelCount(r.height), width: vImagePixelCount(r.width), rowBytes: row)
        var output = vImage_Buffer(
            data: targetBase, height: vImagePixelCount(side), width: vImagePixelCount(side),
            rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        guard vImageScale_ARGB8888(&input, &output, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }
        return buffer
    }
}

/// The two binary classifiers share the same schema but have different input sizes.
/// The 96 px model ranks candidates. Only the 64 px classifier can confirm one.
nonisolated final class CandidateClassifier {
    private let url: URL?
    private let input = ModelInput()
    private var model: MLModel?
    private var retryAfter = Date.distantPast

    init(modelURL: URL? = Bundle.main.url(forResource: "CandidateSearchClassifier", withExtension: "mlmodelc")) {
        url = modelURL
    }

    func unload() { model = nil }

    func score(region: CGRect, in pixelBuffer: CVPixelBuffer) -> Float? {
        guard let url, Date() >= retryAfter else { return nil }
        return autoreleasepool {
            do {
                if model == nil {
                    let configuration = MLModelConfiguration()
                    configuration.computeUnits = .cpuOnly
                    model = try MLModel(contentsOf: url, configuration: configuration)
                }
                guard let model,
                    let image = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
                    image.pixelsWide == image.pixelsHigh,
                    let name = model.modelDescription.predictedProbabilitiesName,
                    let resized = input.resize(pixelBuffer, region: region, side: image.pixelsWide)
                else { return nil }
                let data = try MLDictionaryFeatureProvider(dictionary: [
                    "image": MLFeatureValue(pixelBuffer: resized)
                ])
                let prediction = try model.prediction(from: data)
                guard let score = prediction.featureValue(for: name)?.dictionaryValue["mosquito"]?.floatValue,
                    score.isFinite, (0...1).contains(score)
                else { return nil }
                return score
            } catch {
                retryAfter = Date().addingTimeInterval(5)
                return nil
            }
        }
    }
}
