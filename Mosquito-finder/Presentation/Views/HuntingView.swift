import AVFoundation
import SwiftUI

struct HuntingView: View {
    @StateObject private var vm = HuntingViewModel()
    @Environment(\.locale) private var l
    @Environment(\.verticalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @AppStorage("scanDiagnostics") private var diagnostics = false
    @State private var destination: Panel?
    @State private var pinching: CGFloat?
    @State private var wasLive = false

    private enum Panel: String, Identifiable {
        case settings, history, reference
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            Color.scanInk.ignoresSafeArea()
            if let frame = vm.review {
                ReviewFrame(frame: frame, answer: vm.respond, closeUp: vm.closeUp) { vm.respond(.unsure) }
            } else if vm.status == .live {
                viewfinder
            } else {
                introduction
            }
        }
        .tint(.scanMint)
        .onAppear { vm.enter() }
        .onDisappear { vm.suspend() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) {
            _ in
            vm.camera.trimMemory()
            vm.forgetReference()
        }
        .onChange(of: phase) { _, p in
            if p == .background { vm.suspend() }
            if p == .active, destination == nil, vm.status != .starting, vm.review == nil { vm.enter() }
        }
        .sheet(
            item: $destination,
            onDismiss: {
                if wasLive && !vm.demo && phase == .active { vm.enter() }
                wasLive = false
            }
        ) { panel in
            NavigationStack {
                Group {
                    switch panel {
                    case .settings: ScanSettings()
                    case .history: ScanHistory(reference: vm.reference, forget: vm.forgetReference)
                    case .reference:
                        if let ref = vm.reference {
                            ReviewFrame(frame: ref, history: true, answer: { _ in }, closeUp: {}) {
                                destination = nil
                            }
                        }
                    }
                }
                .toolbar {
                    if panel != .reference {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(l.scan("完成", "Done")) { destination = nil }
                        }
                    }
                }
            }.tint(.scanMint).preferredColorScheme(.dark).presentationDragIndicator(.visible)
        }
    }

    private func open(_ panel: Panel) {
        if vm.status == .live && !vm.demo {
            wasLive = true
            vm.suspend()
        }
        destination = panel
    }

    private var introduction: some View {
        VStack {
            HStack {
                Label(l.scan("猎蚊者", "Mosquito Finder"), systemImage: "viewfinder")
                    .font(.headline).foregroundStyle(Color.scanMint)
                Spacer()
                ScanButton(icon: "clock.arrow.circlepath", title: l.scan("历史", "History")) { open(.history) }
                ScanButton(icon: "gearshape", title: l.scan("设置", "Settings")) { open(.settings) }
            }
            ScrollView {
                VStack(spacing: 18) {
                    ZStack {
                        Circle().fill(
                            RadialGradient(
                                colors: [Color.scanMint.opacity(0.16), .clear], center: .center, startRadius: 0,
                                endRadius: 110))
                        ScanMark().stroke(Color.scanMint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .frame(width: 155, height: 155)
                        Image(systemName: vm.status == .denied ? "lock.fill" : "camera.fill")
                            .font(.system(size: 50, weight: .light)).foregroundStyle(Color.scanMint)
                    }.frame(height: 220).padding(.top, 24).accessibilityHidden(true)
                    Text(introTitle).font(.title.bold()).multilineTextAlignment(.center)
                    Text(introText).font(.body).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).lineSpacing(5).frame(maxWidth: 325)
                }.frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
            if vm.status == .starting {
                ProgressView().padding(18)
            } else {
                Button {
                    switch vm.status {
                    case .denied: if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    case .welcome: Task { await vm.authorize() }
                    default: vm.enter()
                    }
                } label: {
                    Text(
                        vm.status == .denied
                            ? l.scan("前往系统设置", "Open Settings")
                            : vm.status == .failed ? l.scan("重试", "Try again") : l.scan("打开相机", "Open camera"))
                }.buttonStyle(PrimaryScanAction()).accessibilityIdentifier("startScan")
                #if DEBUG && targetEnvironment(simulator)
                    Button(l.scan("模拟器 · 体验操作", "Simulator · Try controls"), action: vm.demonstrate)
                        .padding(.vertical, 9)
                #endif
            }
            Label(l.scan("本机识别，画面不上传", "Processed on this device"), systemImage: "lock")
                .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 9)
        }.padding(20).frame(maxWidth: 540)
    }

    private var introTitle: String {
        switch vm.status {
        case .denied: return l.scan("需要相机权限", "Camera access needed")
        case .failed: return l.scan("相机暂时不可用", "Camera unavailable")
        case .starting: return l.scan("正在打开相机", "Opening camera")
        default: return l.scan("从浅色墙面开始", "Start with a light wall")
        }
    }

    private var introText: String {
        switch vm.status {
        case .denied: return l.scan("请允许访问相机，回来后即可扫描。", "Allow camera access, then return here to scan.")
        case .failed: return l.scan("请确认后置相机可用，然后重试。", "Check the rear camera and try again.")
        default:
            return l.scan(
                "慢慢扫过墙面，看到黄圈后靠近并稳住。相机会帮你放大可疑位置。",
                "Sweep slowly. Move closer to the yellow ring and hold still for a closer look.")
        }
    }

    private var viewfinder: some View {
        ZStack {
            GeometryReader { g in
                ZStack {
                    CameraSurface(camera: vm.camera)
                    #if DEBUG && targetEnvironment(simulator)
                        if vm.demo {
                            Image(decorative: DemoWall.background, scale: 1)
                                .resizable().scaledToFill().frame(width: g.size.width, height: g.size.height)
                                .clipped()
                        }
                    #endif
                    LinearGradient(
                        colors: [.black.opacity(0.35), .clear, .clear, .black.opacity(0.48)],
                        startPoint: .top, endPoint: .bottom
                    ).allowsHitTesting(false)
                    if vm.mode == .handheld {
                        ScanMark().stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: 128, height: 128).shadow(radius: 2)
                        if let target = vm.observation.target {
                            let rect = FrameGeometry.projected(
                                target.boundingBox, image: vm.observation.imageSize, viewport: g.size, fill: true)
                            TargetRing(box: rect)
                            let dx = rect.midX - g.size.width / 2
                            let dy = rect.midY - g.size.height / 2
                            if hypot(dx, dy) > 80 || vm.observation.guidance == .centerCandidate {
                                let theta = atan2(dy, dx)
                                Image(systemName: "arrow.right").font(.headline)
                                    .rotationEffect(.radians(theta)).padding(9)
                                    .foregroundStyle(Color.scanAmber).background(
                                        .black.opacity(0.65), in: Circle()
                                    )
                                    .offset(x: cos(theta) * 58, y: sin(theta) * 58)
                            }
                        }
                    } else if let flight = vm.observation.flight {
                        FlightTrackOverlay(output: flight)
                    }
                }.frame(width: g.size.width, height: g.size.height).clipped().contentShape(Rectangle())
                    .onTapGesture { point in
                        guard vm.mode == .handheld, !vm.demo else { return }
                        vm.camera.inspect(point, viewport: g.size)
                    }
                    .gesture(
                        MagnifyGesture().onChanged { value in
                            guard vm.mode == .handheld else { return }
                            if pinching == nil { pinching = vm.zoom }
                            let next = min(vm.maxZoom, max(1, (pinching ?? 1) * value.magnification))
                            if abs(next - vm.zoom) > 0.08 { vm.setZoom(next) }
                        }.onEnded { _ in pinching = nil })
            }.ignoresSafeArea()
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    ScanButton(
                        icon: vm.light ? "flashlight.on.fill" : "flashlight.off.fill",
                        title: l.scan("补光", "Light"), active: vm.light, action: vm.camera.toggleTorch
                    )
                    .disabled(!vm.hasTorch).opacity(vm.hasTorch ? 1 : 0.5)
                    Spacer()
                    StatusTag(
                        title: vm.demo
                            ? l.scan("模拟演示", "Demo")
                            : vm.mode == .fixed ? l.scan("固定监测", "Monitor") : l.scan("猎蚊者", "Mosquito Finder"))
                    Spacer()
                    ScanButton(icon: "gearshape", title: l.scan("设置", "Settings")) { open(.settings) }
                }
                if diagnostics && !vm.demo {
                    let o = vm.observation
                    Text(
                        "\(o.candidates)  ·  \(o.processingMS) ms  ·  \(o.lastScore.map { String(format:"p %.3f",$0) } ?? "—")  ·  \(o.footprintMiB) MiB"
                    )
                    .font(.caption.monospaced()).padding(7).background(.black.opacity(0.7), in: Capsule())
                }
                if vm.observation.reducedLoad {
                    Text(l.scan("内存紧张，已切换轻量扫描", "Low memory · Lightweight scan"))
                        .font(.caption).padding(7).background(.black.opacity(0.7), in: Capsule())
                }
                HStack {
                    if let ref = vm.reference {
                        Button {
                            open(.reference)
                        } label: {
                            VStack(spacing: 6) {
                                MarkedFrame(frame: ref).frame(width: 78, height: sizeClass == .compact ? 46 : 96)
                                    .clipped()
                                Text(l.scan("上次位置", "Last view")).font(.caption.bold()).foregroundStyle(.white)
                            }.padding(8).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 15))
                        }.accessibilityLabel(l.scan("查看上次位置", "Show last position"))
                    }
                    Spacer()
                    if let close = vm.observation.nearImage {
                        ScanDetail(image: close).frame(
                            width: sizeClass == .compact ? 68 : 105, height: sizeClass == .compact ? 68 : 105)
                    }
                }
                Spacer(minLength: 0)
                StatusTag(
                    title: hint, color: vm.observation.target == nil ? .white : .scanAmber,
                    symbol: vm.mode == .fixed ? "waveform.path" : vm.observation.guidance.systemImage)
                controls
            }.padding(.horizontal, 18).padding(.vertical, 12)
        }
    }

    private var hint: String {
        if vm.observation.classifierUnavailable {
            return l.scan("暂时无法识别，可手动定格", "Recognition unavailable · Freeze manually")
        }
        if vm.mode == .fixed {
            guard let output = vm.observation.flight, output.isSceneStable else {
                return l.scan("请固定手机，保持静止", "Keep the phone still")
            }
            if output.diagnostics.calibrationProgress < 1 { return l.scan("正在记录背景", "Learning the background") }
            return output.primaryTrack?.isFlightLike == true
                ? l.scan("发现飞行轨迹", "Following movement") : l.scan("监测中，请勿移动手机", "Watching · Keep phone still")
        }
        switch vm.observation.guidance {
        case .centerCandidate: return l.scan("沿箭头移动手机", "Follow the arrow")
        case .candidateFound, .holdStill: return l.scan("稳住手机", "Hold still")
        case .confirming, .confirmed: return l.scan("保持不动，正在复核", "Keep still · Checking")
        case .zoomIn: return l.scan("靠近一点，让目标更清晰", "Move closer for detail")
        case .noSignal: return l.scan("未确认，请继续扫描", "Keep scanning")
        case .scanning: return l.scan("慢扫浅色墙面，点按可放大定格", "Sweep slowly · Tap to inspect")
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if vm.mode == .handheld {
                HStack(spacing: 4) {
                    ForEach([CGFloat(1), 1.5, 2, 3].filter { $0 <= vm.maxZoom }, id: \.self) { value in
                        let active = abs(vm.zoom - value) < 0.06
                        Button {
                            vm.setZoom(value)
                        } label: {
                            Text(String(format: "%g×", Double(value))).font(.subheadline.bold().monospacedDigit())
                                .frame(width: 49, height: 43)
                                .foregroundStyle(active ? Color.scanInk : .white)
                                .background(active ? Color.scanMint : .clear, in: Capsule())
                        }
                    }
                }.buttonStyle(.plain).padding(4).background(.black.opacity(0.7), in: Capsule())
            }
            HStack {
                ScanButton(icon: "clock.arrow.circlepath", title: l.scan("历史记录", "History")) { open(.history) }
                Spacer()
                if vm.mode == .handheld || vm.demo {
                    Button(action: vm.freeze) {
                        Circle().fill(Color.scanMint).frame(width: 62, height: 62)
                            .overlay(
                                Image(systemName: "viewfinder").font(.title2.bold()).foregroundStyle(Color.scanInk)
                            )
                            .padding(5).overlay(Circle().stroke(.white, lineWidth: 2))
                    }.buttonStyle(.plain).accessibilityLabel(l.scan("定格位置", "Freeze position"))
                } else {
                    Button(l.scan("重新校准", "Recalibrate")) { vm.camera.resume(ignoring: nil) }
                        .font(.headline).padding().background(.black.opacity(0.68), in: Capsule())
                }
                Spacer()
                let hand = vm.mode == .handheld
                ScanButton(
                    icon: hand ? "iphone.gen3.radiowaves.left.and.right" : "hand.raised",
                    title: hand ? l.scan("固定监测", "Monitor") : l.scan("手持扫描", "Scan")
                ) {
                    vm.setMode(hand ? .fixed : .handheld)
                }.overlay(alignment: .bottom) {
                    Text(hand ? l.scan("固定监测", "Monitor") : l.scan("手持扫描", "Scan"))
                        .foregroundStyle(.white).font(.caption2.bold()).fixedSize().offset(y: 18).shadow(radius: 2)
                        .allowsHitTesting(false)
                }
            }.padding(.horizontal, 15).padding(.bottom, 14)
        }.frame(maxWidth: 490)
    }
}

#Preview { HuntingView() }
