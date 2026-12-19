import CoreGraphics
import CoreVideo
import Foundation

/// Look between the coarse 12/18 px grids. A dark point must have local support
/// and a relatively even surround. This proposes locations, never species.
nonisolated enum WallSpotSearch {
    static func detect(
        bytes: UnsafePointer<UInt8>, stride row: Int, width: Int, height: Int,
        contrast: Float, limit: Int
    ) -> [SuspectRegion] {
        guard width >= 64, height >= 64, limit > 0 else { return [] }
        let minimum = max(14, Int(contrast * 255))
        var hits: [SuspectRegion] = []
        // Use the green channel to find seeds. Refine in luma on the original pixels.
        for y in stride(from: 14, to: height - 26, by: 12) {
            for x in stride(from: 14, to: width - 26, by: 12) {
                var low = 256
                var high = 0
                var px = x
                var py = y
                for dy in stride(from: 0, to: 12, by: 2) {
                    let line = bytes.advanced(by: (y + dy) * row + 1)
                    for dx in stride(from: 0, to: 12, by: 2) {
                        let v = Int(line[(x + dx) * 4])
                        if v < low {
                            low = v
                            px = x + dx
                            py = y + dy
                        }
                        high = max(high, v)
                    }
                }
                guard high - low >= minimum else { continue }
                func green(_ dx: Int, _ dy: Int) -> Int { Int(bytes[(py + dy) * row + (px + dx) * 4 + 1]) }
                let a = green(-12, 0)
                let b = green(12, 0)
                let c = green(0, -12)
                let d = green(0, 12)
                let floor = min(a, b, c, d)
                guard floor > 28, floor - low >= minimum, max(a, b, c, d) - floor < 32 else { continue }
                var sx = 0
                var sy = 0
                var count = 0
                for dy in -4...4 {
                    for dx in -4...4 where green(dx, dy) < floor - minimum / 2 {
                        sx += px + dx
                        sy += py + dy
                        count += 1
                    }
                }
                guard (3...65).contains(count) else { continue }
                let point = CGPoint(x: CGFloat(sx) / CGFloat(count) + 0.5, y: CGFloat(sy) / CGFloat(count) + 0.5)
                let score = min(0.92, Float(floor - low) / 170 + 0.20)
                hits.append(
                    SuspectRegion(
                        boundingBox: CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20),
                        confidence: score, source: .darkSpot))
            }
        }
        return Array(hits.sorted { $0.confidence > $1.confidence }.prefix(limit * 3))
    }

    struct Detail {
        let box: CGRect
        let edge: Int
        let darkPixels: Int
        let sampleArea: CGFloat
        let straightEdges: Bool
        // Dense filled blobs (nails, ink dots) can receive very high ML scores.
        var solid: Bool { CGFloat(darkPixels) > sampleArea * 0.68 }
        var clear: Bool { edge >= 10 && darkPixels >= 7 && !solid && !straightEdges }
    }

    /// Refine the seed against a local background. Keep the center near the
    /// tracked point so that a distant, darker object cannot steal a crop.
    static func detail(in buffer: CVPixelBuffer, near box: CGRect) -> Detail? {
        let planar = CVPixelBufferIsPlanar(buffer)
        guard planar || CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
            CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer)
        guard let bytes = base?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let x = Int(box.midX)
        let y = Int(box.midY)
        let radius = min(80, max(14, Int(max(box.width, box.height) * 0.65)))
        guard x > radius + 2, x + radius + 2 < w, y > radius + 2, y + radius + 2 < h else { return nil }
        func value(_ x: Int, _ y: Int) -> Int {
            if planar { return Int(bytes[y * row + x]) }
            let i = y * row + x * 4
            return (29 * Int(bytes[i]) + 150 * Int(bytes[i + 1]) + 77 * Int(bytes[i + 2])) >> 8
        }
        var rim: [Int] = []
        for i in stride(from: -radius, through: radius, by: max(1, radius / 5)) {
            rim += [
                value(x + i, y - radius), value(x + i, y + radius), value(x - radius, y + i),
                value(x + radius, y + i),
            ]
        }
        rim.sort()
        let cutoff = rim[rim.count / 2] - max(12, (rim[rim.count * 3 / 4] - rim[rim.count / 4]) / 2)
        var left = w
        var top = h
        var right = 0
        var bottom = 0
        var longestRow = 0
        var columns = [Int](repeating: 0, count: radius * 2 + 1)
        var n = 0
        var edge = 0
        for j in y - radius...y + radius {
            var rowCount = 0
            for i in x - radius...x + radius {
                let luma = value(i, j)
                guard luma < cutoff else { continue }
                left = min(left, i)
                right = max(right, i)
                top = min(top, j)
                bottom = max(bottom, j)
                n += 1
                columns[i - x + radius] += 1
                rowCount += 1
                edge = max(
                    edge, value(i + 1, j) - luma, value(i, j + 1) - luma, value(i - 1, j) - luma,
                    value(i, j - 1) - luma)
            }
            longestRow = max(longestRow, rowCount)
        }
        guard n >= 3 else { return nil }
        let visible = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        // Flat wall seams and perpendicular joints can give a confident crop.
        let straightEdges =
            min(visible.width, visible.height) >= 8
            && CGFloat(longestRow) >= visible.width * 0.94
            && CGFloat(columns.max() ?? 0) >= visible.height * 0.94
        let useRefined =
            hypot(visible.midX - box.midX, visible.midY - box.midY) < CGFloat(radius) * 0.65
            && max(visible.width, visible.height) < CGFloat(radius) * 1.95
        // Density and area must refer to the same pixels. A clipped wing or
        // surrounding texture outside the tracked box should not turn it into a solid dot.
        return Detail(
            box: useRefined ? visible : box, edge: edge, darkPixels: n, sampleArea: visible.width * visible.height,
            straightEdges: straightEdges)
    }
}
