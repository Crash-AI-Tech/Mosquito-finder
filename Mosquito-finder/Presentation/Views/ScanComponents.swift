import AVFoundation
import SwiftUI

extension Locale {
    func scan(_ chinese: String, _ english: String) -> String {
        language.languageCode?.identifier == "zh" ? chinese : english
    }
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
            Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                .foregroundStyle(active ? Color.scanInk : .white)
                .frame(width: 46, height: 46)
                .background(active ? Color.scanYellow : .scanOverlay, in: Circle())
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
    var highlighted = false
    var symbol = "magnifyingglass"
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(highlighted ? Color.scanInk : .scanYellow)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(highlighted ? Color.scanInk : .white)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(highlighted ? Color.scanYellow : .scanOverlay, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
    }
}

struct TargetRing: View {
    let box: CGRect
    var tone = Color.scanYellow
    var miniature = false
    var body: some View {
        let side = miniature ? 15 : max(43, max(box.width, box.height) + 17)
        Circle().stroke(Color.scanInk.opacity(0.9), lineWidth: miniature ? 3.5 : 5)
            .overlay(Circle().stroke(tone, lineWidth: miniature ? 1.8 : 3))
            .frame(width: side, height: side)
            .overlay(alignment: .top) {
                if !miniature {
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10, weight: .black))
                        .foregroundStyle(tone).padding(5).background(Color.scanInk, in: Circle()).offset(y: -24)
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
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.scanInk, lineWidth: 6))
            .overlay(Circle().strokeBorder(Color.scanYellow, lineWidth: 3))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus.magnifyingglass").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.scanInk).padding(6).background(Color.scanYellow, in: Circle())
                    .overlay(Circle().strokeBorder(Color.scanInk, lineWidth: 1.5))
            }
            .shadow(color: .black.opacity(0.22), radius: 9, y: 4)
    }
}

struct PrimaryScanAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline.bold()).foregroundStyle(Color.scanInk)
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 56)
            .background(
                Color.scanYellow.opacity(configuration.isPressed ? 0.76 : 1),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    box: rect, tone: inspection == nil ? .scanYellow : .white, miniature: g.size.width < 120)
                if inspection != nil {
                    TargetRing(
                        box: FrameGeometry.projected(frame.box, image: frame.size, viewport: g.size, fill: false),
                        tone: .scanYellow, miniature: true)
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
    @Environment(\.verticalSizeClass) private var sizeClass
    @Environment(\.locale) private var l
    let frame: LocationFrame
    var history = false
    var answer: (HuntingViewModel.Outcome) -> Void
    var closeUp: () -> Void
    var close: () -> Void
    var body: some View {
        Group {
            if sizeClass == .compact {
                HStack(spacing: 16) {
                    image
                    ScrollView {
                        VStack(spacing: 12) {
                            header
                            actions
                        }
                    }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: 325)
                }
            } else {
                VStack(spacing: 16) {
                    header
                    image
                    actions
                }
                .frame(maxWidth: 670)
            }
        }
        .padding(18).background(Color.scanInk)
    }

    private var header: some View {
        HStack {
            StatusTag(
                title: history
                    ? l.scan("上次位置", "Last position")
                    : frame.fixed
                        ? l.scan("可能落点", "Possible landing")
                        : frame.score != nil
                            ? l.scan("疑似蚊子", "Likely mosquito") : l.scan("手动定格", "Still image"),
                highlighted: true, symbol: history ? "clock.arrow.circlepath" : "scope")
            Spacer()
            Text(frame.timestamp, style: .time).monospacedDigit().font(.subheadline).foregroundStyle(
                .secondary)
            ScanButton(icon: "xmark", title: l.scan("关闭", "Close"), action: close)
        }
    }

    private var image: some View {
        MarkedFrame(frame: frame, inspectable: true)
            .background(Color.scanPanel, in: RoundedRectangle(cornerRadius: 22))
            .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    @ViewBuilder private var actions: some View {
        if history {
            Text(l.scan("静帧参考 · 请对照墙面参照物", "Saved view · Match landmarks on the wall"))
                .font(.subheadline).foregroundStyle(Color.scanSecondary)
        } else if frame.fixed {
            Button(
                l.scan("带着位置去近拍", "Keep this view and scan closer"), systemImage: "viewfinder", action: closeUp
            )
            .buttonStyle(PrimaryScanAction())
            Button(l.scan("继续监测", "Resume monitoring"), action: close).frame(minHeight: 42)
        } else {
            Text(l.scan("黄圈标出原位置，点按其他位置可放大", "Yellow marks the original spot. Tap anywhere to inspect."))
                .font(.subheadline).foregroundStyle(Color.scanSecondary).multilineTextAlignment(.center)
            Button(l.scan("找到了", "Found it"), systemImage: "checkmark") { answer(.found) }
                .buttonStyle(PrimaryScanAction())
            HStack(spacing: 24) {
                Button(l.scan("不是蚊子", "Not a mosquito")) { answer(.other) }.frame(minHeight: 44)
                Divider().frame(height: 16)
                Button(l.scan("没看清", "Try again")) { answer(.unsure) }.frame(minHeight: 44)
            }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).foregroundStyle(.white)
        }
    }
}

#Preview("Scan controls") {
    VStack {
        StatusTag(title: "缓慢扫过浅色墙面")
        ScanMark().stroke(Color.scanYellow, lineWidth: 2).frame(width: 130, height: 130)
        Button("开始扫描") {}.buttonStyle(PrimaryScanAction())
    }.padding().background(Color.scanInk)
}
