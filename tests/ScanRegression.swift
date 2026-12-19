import CoreGraphics
import CoreVideo
import Foundation

@main
struct ScanRegression {
    static func main() {
        let size = CGSize(width: 1080, height: 1920)
        let settings = RuntimeDetectionSettings.dfineHighPrecision
        let trigger = TriggerEvaluator(settings: settings)
        var t = TrackedTarget(boundingBox: CGRect(x: 529, y: 949, width: 22, height: 22), detectedFrameCount: 6)
        func eligible(_ zoom: CGFloat, _ approaching: Bool = false) -> Bool {
            trigger.shouldActivateStage2(target: t, zoomFactor: zoom, isApproaching: approaching, screenSize: size)
        }
        precondition(eligible(1) && eligible(1, true) && eligible(1.5))
        t.framesMissed = 1
        precondition(!eligible(2))
        t.framesMissed = 0
        t.detectedFrameCount = 1
        precondition(!eligible(2))
        t.detectedFrameCount = 6
        t.boundingBox = CGRect(x: 532, y: 952, width: 16, height: 16)
        precondition(eligible(1) && eligible(1, true) && eligible(1.5))
        t.boundingBox = CGRect(x: 534, y: 954, width: 12, height: 12)
        precondition(eligible(1))
        t.boundingBox = CGRect(x: 536, y: 956, width: 8, height: 8)
        precondition(!eligible(1) && !eligible(2))
        t.boundingBox = CGRect(x: 10, y: 20, width: 64, height: 64)
        precondition(!eligible(3))
        let bounds = CGRect(origin: .zero, size: size)
        for b in [t.boundingBox, CGRect(x: 1062, y: 1901, width: 17, height: 18), bounds] {
            for c in FrameGeometry.crops(around: b, in: size) {
                precondition(
                    c.width == c.height && bounds.contains(c) && c.contains(CGPoint(x: b.midX, y: b.midY)))
            }
        }
        let centerCrop = Stage1Detector.detectorRegion(bounds: bounds, mode: .detectorDfine)
        precondition(centerCrop == CGRect(x: 270, y: 690, width: 540, height: 540))
        precondition(Stage1Detector.detectorRegion(bounds: bounds, mode: .classic) == bounds)
        let smallFrame = CGRect(x: 0, y: 0, width: 360, height: 640)
        precondition(Stage1Detector.detectorRegion(bounds: smallFrame, mode: .detectorDfine) == smallFrame)
        let viewport = CGSize(width: 390, height: 844)
        for fill in [true, false] {
            let rect = FrameGeometry.projected(bounds, image: size, viewport: viewport, fill: fill)
            precondition(abs(rect.midX - 195) < 0.001 && abs(rect.midY - 422) < 0.001)
            precondition(fill ? rect.width > viewport.width : rect.height < viewport.height)
            let imagePoint = FrameGeometry.imagePoint(
                CGPoint(x: 195, y: 422), image: size, viewport: viewport, fill: fill)!
            precondition(abs(imagePoint.x - 540) < 0.01 && abs(imagePoint.y - 960) < 0.01)
            let tap = CGPoint(x: 107, y: 232)
            let source = FrameGeometry.imagePoint(tap, image: size, viewport: viewport, fill: fill)!
            let projected = FrameGeometry.projected(
                CGRect(origin: source, size: .zero), image: size, viewport: viewport, fill: fill)
            precondition(hypot(projected.minX - tap.x, projected.minY - tap.y) < 0.01)
            if !fill {
                precondition(
                    FrameGeometry.imagePoint(CGPoint(x: 195, y: 12), image: size, viewport: viewport, fill: fill)
                        == nil)
            }
        }
        let point = CGPoint(x: 270, y: 480)
        precondition(FrameGeometry.focusPoint(point, image: size) == CGPoint(x: 0.25, y: 0.75))
        precondition(FrameGeometry.focusPoint(point, image: size, rotation: 270) == CGPoint(x: 0.75, y: 0.25))
        var votes = ConfirmationVotes()
        let a = UUID()
        let b = UUID()
        precondition(!votes.push(id: a, box: bounds, positive: true, time: 1))
        precondition(!votes.push(id: b, box: bounds, positive: true, time: 1.3))
        precondition(!votes.push(id: b, box: bounds, positive: false, time: 1.5))
        precondition(!votes.push(id: b, box: bounds, positive: true, time: 1.8))
        precondition(!votes.push(id: b, box: bounds, positive: true, time: 4))
        precondition(!votes.push(id: b, box: t.boundingBox, positive: true, time: 4.2))
        precondition(votes.push(id: b, box: t.boundingBox, positive: true, time: 4.6))
        var raw: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &raw)
        let frame = raw!
        CVPixelBufferLockBaseAddress(frame, [])
        let row = CVPixelBufferGetBytesPerRow(frame)
        let pixels = CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to: UInt8.self)
        memset(pixels, 202, row * 240)
        let spot = CGRect(x: 149, y: 115, width: 5, height: 5)
        for y in 115..<120 { memset(pixels.advanced(by: row * y + 149 * 4), 10, 5 * 4) }
        let seeds = WallSpotSearch.detect(
            bytes: pixels, stride: row, width: 320, height: 240, contrast: 0.06, limit: 10)
        precondition(seeds.contains { spot.contains($0.center) })
        CVPixelBufferUnlockBaseAddress(frame, [])
        precondition(WallSpotSearch.detail(in: frame, near: spot)?.solid == true)
        let input = ModelInput()
        let scaled = input.resize(frame, region: spot, side: 64)!
        CVPixelBufferLockBaseAddress(scaled, .readOnly)
        precondition(CVPixelBufferGetBaseAddress(scaled)!.load(as: UInt8.self) == 10)
        CVPixelBufferUnlockBaseAddress(scaled, .readOnly)
        let repeated = input.resize(frame, region: CGRect(x: 0, y: 0, width: 100, height: 100), side: 64)!
        precondition(repeated === scaled)
        CVPixelBufferLockBaseAddress(repeated, .readOnly)
        precondition(CVPixelBufferGetBaseAddress(repeated)!.load(as: UInt8.self) == 202)
        CVPixelBufferUnlockBaseAddress(repeated, .readOnly)
        precondition(input.resize(frame, region: CGRect(x: -20, y: -30, width: 10, height: 10), side: 96) == nil)
        let engine = CandidateSearchEngine()
        engine.frameInterval = 30
        engine.candidateClassifierEnabled = false
        precondition(engine.search(pixelBuffer: frame)?.isEmpty == false)
        precondition(engine.search(pixelBuffer: frame) == nil)
        engine.frameInterval = 0
        CVPixelBufferLockBaseAddress(frame, [])
        memset(pixels, 202, row * 240)
        CVPixelBufferUnlockBaseAddress(frame, [])
        precondition(engine.search(pixelBuffer: frame)?.isEmpty == true)
        precondition(WallSpotSearch.detail(in: frame, near: spot) == nil)
        CVPixelBufferLockBaseAddress(frame, [])
        for y in 92..<148 { memset(pixels.advanced(by: row * y + 159 * 4), 5, 2 * 4) }
        for y in 119..<121 { memset(pixels.advanced(by: row * y + 132 * 4), 5, 56 * 4) }
        CVPixelBufferUnlockBaseAddress(frame, [])
        let joint = CGRect(x: 148, y: 108, width: 24, height: 24)
        let lines = WallSpotSearch.detail(in: frame, near: joint)
        precondition(lines?.straightEdges == true && lines?.clear == false)
        let scanner = TargetCoordinator(settings: settings)
        scanner.search.frameInterval = 0
        let selection = scanner.inspect(
            frame, at: CGPoint(x: 160, y: 120), viewport: CGSize(width: 320, height: 240))
        precondition(selection?.manual == true && selection?.location?.score == nil)
        precondition(selection?.location?.box.midX == 160 && selection?.location?.box.midY == 120)
        for i in 0..<12 {
            let output = scanner.processFrame(
                frame, time: Double(i) * 0.2, zoom: 1, approaching: false, focusing: false)
            precondition(output != nil && output?.location == nil && scanner.search.lastScoredCount <= 4)
        }
        scanner.trimMemory()
        precondition(scanner.search.reducedLoad && !scanner.search.candidateClassifierEnabled)
        precondition(scanner.search.search(pixelBuffer: frame) != nil)
        precondition(scanner.search.lastScoredCount == 0)
        print("PASS fixed-size buffer reuse, offscreen crops, tap projection, joins, low-memory fallback")
        print("PASS trigger, projection, focus, votes, small spots, solid blobs, skipped frames and stale tracks")
    }
}
