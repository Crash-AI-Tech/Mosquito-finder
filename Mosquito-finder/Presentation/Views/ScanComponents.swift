import AVFoundation
import SwiftUI

extension Locale {
    func scan(_ chinese: String, _ english: String) -> String {
        language.languageCode?.identifier == "zh" ? chinese : english
    }
}

extension Color {
    static let scanMint = Color(red: 0.48, green: 0.96, blue: 0.78)
    static let scanAmber = Color(red: 1, green: 0.78, blue: 0.33)
    static let scanInk = Color(red: 0.045, green: 0.069, blue: 0.078)
}

struct CameraSurface: UIViewRepresentable {
    let camera: CameraController

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var updateAngle: ((CGFloat) -> Void)?
        private var previousAngle: CGFloat?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let scene = window?.windowScene else { return }
            let angle: CGFloat
            switch scene.effectiveGeometry.interfaceOrientation {
            case .landscapeRight: angle = 0
            case .landscapeLeft: angle = 180
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if let c = preview.connection, c.isVideoRotationAngleSupported(angle), c.videoRotationAngle != angle {
                c.videoRotationAngle = angle
            }
            if angle != previousAngle {
                previousAngle = angle
                updateAngle?(angle)
            }
        }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = camera.captureSession
        view.updateAngle = { [weak camera] degrees in camera?.setRotation(degrees) }
        return view
    }

    func updateUIView(_ uiView: Preview, context: Context) { uiView.setNeedsLayout() }
}

struct ScanButton: View {
    let icon: String
    let title: String
    var active = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .foregroundStyle(active ? Color.scanInk : .white)
                .frame(width: 46, height: 46)
                .background(active ? Color.scanMint : .black.opacity(0.6), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }
}

struct ScanMark: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        let d = min(r.width, r.height) * 0.19
        for (x, y, a, b) in [
            (r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0),
            (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0),
        ] {
            path.move(to: CGPoint(x: x + d * a, y: y))
            path.addQuadCurve(to: CGPoint(x: x, y: y + d * b), control: CGPoint(x: x, y: y))
        }
        return path
    }
}

struct StatusTag: View {
    let title: String
    var color = Color.scanMint
    var symbol = "viewfinder"
    var body: some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color).lineLimit(2)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(.black.opacity(0.72), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.23)))
    }
}

struct TargetRing: View {
    let box: CGRect
    var tone = Color.scanAmber
    var miniature = false
    var body: some View {
        let side = miniature ? 15 : max(43, max(box.width, box.height) + 17)
        Circle().stroke(tone, lineWidth: 2)
            .frame(width: side, height: side)
            .overlay(alignment: .top) {
                if !miniature {
                    Image(systemName: "arrowtriangle.down.fill").font(.caption).foregroundStyle(tone).offset(
                        y: -15)
                }
            }
            .shadow(color: .black.opacity(0.75), radius: 1)
            .position(x: box.midX, y: box.midY)
            .allowsHitTesting(false)
    }
}

struct ScanDetail: View {
    let image: CGImage
    var body: some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
            .clipShape(Circle()).overlay(Circle().stroke(.white, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.22), radius: 9, y: 4)
    }
}

struct PrimaryScanAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Color.scanInk)
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.scanMint.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
    }
}

/// Always show a saved location against its own pixels, never as a stale
/// absolute coordinate on top of a new camera frame.
struct MarkedFrame: View {
    let frame: LocationFrame
    var inspectable = false
    @State private var inspection: CGRect?
    var body: some View {
        GeometryReader { g in
            let box = inspection ?? frame.box
            let rect = FrameGeometry.projected(box, image: frame.size, viewport: g.size, fill: false)
            let crop = FrameGeometry.square(
                around: box, side: max(80, max(box.width, box.height) * 2.6), in: frame.size)
            ZStack {
                Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                    .frame(width: g.size.width, height: g.size.height)
                TargetRing(
                    box: rect, tone: inspection == nil ? .scanAmber : .scanMint, miniature: g.size.width < 120)
                if inspection != nil {
                    TargetRing(
                        box: FrameGeometry.projected(frame.box, image: frame.size, viewport: g.size, fill: false),
                        tone: .scanAmber, miniature: true)
                }
                if g.size.width >= 120, let detail = frame.image.cropping(to: crop) {
                    let side = min(128, min(g.size.width, g.size.height) * 0.34)
                    ScanDetail(image: detail).frame(width: side, height: side)
                        .position(
                            x: rect.midX < g.size.width / 2 ? g.size.width - side * 0.6 : side * 0.6,
                            y: rect.midY < g.size.height / 2 ? g.size.height - side * 0.6 : side * 0.6)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { tap in
                guard inspectable,
                    let point = FrameGeometry.imagePoint(
                        tap, image: frame.size,
                        viewport: g.size, fill: false)
                else { return }
                inspection =
                    hypot(point.x - frame.box.midX, point.y - frame.box.midY) < 16
                    ? nil : CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20)
            }
            .allowsHitTesting(inspectable)
        }
    }
}

struct ReviewFrame: View {
    @Environment(\.locale) private var l
    let frame: LocationFrame
    var history = false
    var answer: (HuntingViewModel.Outcome) -> Void
    var closeUp: () -> Void
    var close: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                StatusTag(
                    title: history
                        ? l.scan("上次位置", "Last position")
                        : frame.fixed
                            ? l.scan("可能落点", "Possible landing")
                            : frame.score != nil
                                ? l.scan("疑似蚊子", "Likely mosquito") : l.scan("手动定格", "Still image"),
                    symbol: "scope")
                Spacer()
                Text(frame.timestamp, style: .time).monospacedDigit().font(.subheadline).foregroundStyle(
                    .secondary)
                ScanButton(icon: "xmark", title: l.scan("关闭", "Close"), action: close)
            }
            MarkedFrame(frame: frame, inspectable: true)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 22))
                .clipShape(RoundedRectangle(cornerRadius: 22))
            if history {
                Text(l.scan("静帧参考 · 请对照墙面参照物", "Saved view · Match landmarks on the wall"))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if frame.fixed {
                Button(
                    l.scan("带着位置去近拍", "Keep this view and scan closer"), systemImage: "viewfinder", action: closeUp
                )
                .buttonStyle(PrimaryScanAction())
                Button(l.scan("继续监测", "Resume monitoring"), action: close).frame(minHeight: 42)
            } else {
                Text(l.scan("黄圈标出原位置，点按其他位置可放大", "Yellow marks the original spot. Tap anywhere to inspect."))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(l.scan("找到了", "Found it"), systemImage: "checkmark") { answer(.found) }
                    .buttonStyle(PrimaryScanAction())
                HStack(spacing: 24) {
                    Button(l.scan("不是蚊子", "Not a mosquito")) { answer(.other) }
                    Divider().frame(height: 16)
                    Button(l.scan("没看清", "Try again")) { answer(.unsure) }
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44).foregroundStyle(.white)
            }
        }.padding(18).frame(maxWidth: 670).background(Color.scanInk)
    }
}

#Preview("Scan controls") {
    VStack {
        StatusTag(title: "缓慢扫过浅色墙面")
        ScanMark().stroke(Color.scanMint, lineWidth: 2).frame(width: 130, height: 130)
        Button("开始扫描") {}.buttonStyle(PrimaryScanAction())
    }.padding().background(Color.scanInk)
}
