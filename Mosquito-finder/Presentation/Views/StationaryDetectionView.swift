import SwiftUI

struct FlightTrackOverlay: View {
    let output: StationaryDetectorOutput
    var body: some View {
        Canvas { context, size in
            let image = output.diagnostics.frameSize
            for track in output.tracks where track.isFlightLike && track.missedFrames == 0 {
                var trail = Path()
                for (i, p) in track.points.enumerated() {
                    let pt = FrameGeometry.projected(
                        CGRect(origin: p, size: .zero), image: image, viewport: size, fill: true
                    ).origin
                    if i == 0 { trail.move(to: pt) } else { trail.addLine(to: pt) }
                }
                context.stroke(trail, with: .color(.black.opacity(0.8)), lineWidth: 4)
                context.stroke(trail, with: .color(.scanYellow), lineWidth: 2)
                let rect = FrameGeometry.projected(track.boundingBox, image: image, viewport: size, fill: true)
                let ring = Path(ellipseIn: rect.insetBy(dx: -10, dy: -10))
                context.stroke(ring, with: .color(.black.opacity(0.8)), lineWidth: 5)
                context.stroke(ring, with: .color(.scanYellow), lineWidth: 3)
            }
        }.allowsHitTesting(false)
    }
}

#if DEBUG && targetEnvironment(simulator)
    /// Only for screen and navigation checks on simulators, never fed to Core ML.
    enum DemoWall {
        static let background = location(fixed: false).image
        static func location(fixed: Bool) -> LocationFrame {
            let size = CGSize(width: 540, height: 960)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                let c = ctx.cgContext
                let colors = [UIColor(white: 0.86, alpha: 1).cgColor, UIColor(white: 0.57, alpha: 1).cgColor]
                let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)!
                c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 520, y: 960), options: [])
                c.setFillColor(UIColor(white: 0.29, alpha: 1).cgColor)
                c.fill(CGRect(x: 0, y: 0, width: 540, height: 92))
                c.fill(CGRect(x: 0, y: 0, width: 78, height: 960))
                c.setFillColor(UIColor(white: 0.92, alpha: 1).cgColor)
                c.fill(CGRect(x: 78, y: 92, width: 22, height: 868))
                c.setFillColor(UIColor(white: 0.2, alpha: 1).cgColor)
                c.fillEllipse(in: CGRect(x: 266, y: 472, width: 8, height: 16))
                c.setStrokeColor(UIColor(white: 0.16, alpha: 1).cgColor)
                for dx in [-1, 1] {
                    for dy in [-1, 0, 1] {
                        c.move(to: CGPoint(x: 270, y: 480 + dy * 3))
                        c.addLine(to: CGPoint(x: 270 + dx * 10, y: 480 + dy * 9))
                        c.addLine(to: CGPoint(x: 270 + dx * 14, y: 483 + dy * 14))
                    }
                }
                c.strokePath()
            }
            return LocationFrame(
                image: image.cgImage!, box: CGRect(x: 256, y: 466, width: 28, height: 28), fixed: fixed)
        }
    }
#endif
