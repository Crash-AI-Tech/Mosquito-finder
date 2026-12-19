import CoreGraphics
import Foundation

nonisolated struct TriggerEvaluator {
    private let settings: RuntimeDetectionSettings
    init(settings: RuntimeDetectionSettings = .strict) { self.settings = settings }

    func isTargetInCenter(_ target: TrackedTarget, screenSize: CGSize) -> Bool {
        let distance = hypot(target.center.x - screenSize.width / 2, target.center.y - screenSize.height / 2)
        return distance <= min(screenSize.width, screenSize.height) * settings.centerRegionRatio
    }

    /// Approaching may help acquire a target, but motion alone is never proof.
    /// A resolved target can be verified at 1x, even after the user stops moving.
    func shouldActivateStage2(
        target: TrackedTarget, zoomFactor: CGFloat, isApproaching: Bool,
        screenSize: CGSize
    ) -> Bool {
        guard target.isStable, target.framesMissed == 0, target.state != .dismissed,
            isTargetInCenter(target, screenSize: screenSize)
        else { return false }
        let side = max(target.size.width, target.size.height)
        let resolved =
            side
            >= (settings.modelMode.isDetectorMode ? settings.minTargetSize : max(18, settings.minTargetSize * 1.5))
        return side >= settings.minTargetSize
            && (resolved || zoomFactor >= settings.minZoomFactor || (isApproaching && side >= 14))
    }
}

nonisolated enum FrameGeometry {
    static func square(around box: CGRect, side: CGFloat, in size: CGSize) -> CGRect {
        let edge = min(ceil(side), size.width, size.height)
        return CGRect(
            x: min(max(0, round(box.midX - edge / 2)), size.width - edge),
            y: min(max(0, round(box.midY - edge / 2)), size.height - edge), width: edge, height: edge)
    }

    static func crops(around box: CGRect, in size: CGSize) -> [CGRect] {
        let span = max(box.width, box.height)
        let tight = square(around: box, side: max(48, span * 2.2), in: size)
        let wide = square(around: box, side: max(96, span * 3.6), in: size)
        let context = square(around: box, side: max(160, span * 5), in: size)
        var crops = [tight]
        if wide != tight { crops.append(wide) }
        if context != wide { crops.append(context) }
        return crops
    }

    static func projected(_ rect: CGRect, image: CGSize, viewport: CGSize, fill: Bool) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let sx = viewport.width / image.width
        let sy = viewport.height / image.height
        let scale = fill ? max(sx, sy) : min(sx, sy)
        return rect.applying(
            CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: (viewport.width - image.width * scale) / 2, ty: (viewport.height - image.height * scale) / 2))
    }

    static func imagePoint(_ tap: CGPoint, image: CGSize, viewport: CGSize, fill: Bool) -> CGPoint? {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0,
            CGRect(origin: .zero, size: viewport).contains(tap)
        else { return nil }
        let rect = projected(CGRect(origin: .zero, size: image), image: image, viewport: viewport, fill: fill)
        guard rect.contains(tap) else { return nil }
        return CGPoint(
            x: (tap.x - rect.minX) * image.width / rect.width,
            y: (tap.y - rect.minY) * image.height / rect.height)
    }

    // Video output is rotated clockwise 90° from the back camera's device space.
    static func focusPoint(_ center: CGPoint, image: CGSize, rotation: CGFloat = 90) -> CGPoint {
        let x = min(1, max(0, center.x / image.width))
        let y = min(1, max(0, center.y / image.height))
        switch rotation {
        case 0: return CGPoint(x: x, y: y)
        case 180: return CGPoint(x: 1 - x, y: 1 - y)
        case 270: return CGPoint(x: 1 - y, y: x)
        default: return CGPoint(x: y, y: 1 - x)
        }
    }
}

/// Positive votes must be adjacent, fresh and spatially consistent.
nonisolated struct ConfirmationVotes {
    private var prior: (id: UUID, box: CGRect, time: TimeInterval)?
    mutating func reset() { prior = nil }

    mutating func push(id: UUID, box: CGRect, positive: Bool, time: TimeInterval) -> Bool {
        guard positive else {
            reset()
            return false
        }
        defer { prior = (id, box, time) }
        guard let prior, prior.id == id, time > prior.time, time - prior.time <= 1.25 else { return false }
        return hypot(box.midX - prior.box.midX, box.midY - prior.box.midY)
            <= max(8, min(30, max(box.width, box.height) * 0.55))
    }
}
