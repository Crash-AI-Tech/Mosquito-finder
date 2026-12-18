import AVFoundation
import Combine
import SwiftUI

@MainActor
final class HuntingViewModel: ObservableObject {
    enum Status { case welcome, starting, live, denied, failed, paused }
    enum Outcome { case found, other, unsure }
    @Published private(set) var status = Status.welcome
    @Published private(set) var mode = ScanMode.handheld
    @Published private(set) var observation = ScanObservation()
    @Published private(set) var review: LocationFrame?
    @Published private(set) var reference: LocationFrame?
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var maxZoom: CGFloat = 4
    @Published private(set) var light = false
    @Published private(set) var hasTorch = false
    @Published private(set) var hits = 0
    @Published private(set) var demo = false

    let camera = CameraController()
    private let motion = MotionDetector()
    private let haptics = HapticsEngine()
    private var motionObserver: AnyCancellable?
    private var generation = UUID()
    private var model = RuntimeModelMode.preferredDefault
    private var suspects = Set<UUID>()
    private var lastHaptic = Date.distantPast
    private var hasSession = false

    init() {
        motionObserver = motion.$isShaking.combineLatest(motion.$isApproaching)
            .sink { [weak self] shake, approach in
                self?.camera.setMotion(shaking: shake, approaching: approach)
            }
    }

    func enter() {
        guard !demo, review == nil, status != .starting, status != .live else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: start()
        case .notDetermined: status = .welcome
        default: status = .denied
        }
    }

    func authorize() async {
        guard status == .welcome else { return }
        status = .starting
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard status == .starting else { return }
        if allowed { start() } else { status = .denied }
    }

    func start() {
        guard !demo, review == nil else { return }
        generation = UUID()
        let id = generation
        status = .starting
        observation = ScanObservation()
        zoom = 1
        light = false
        let defaults = UserDefaults.standard
        let settings = RuntimeDetectionSettings.current
        model = settings.modelMode
        haptics.isEnabled = defaults.object(forKey: "enableHaptics") as? Bool ?? true
        camera.start(
            mode: mode, settings: settings, autoLight: defaults.object(forKey: "autoFlashlight") as? Bool ?? true
        ) { [weak self] event in
            guard let self, self.generation == id else { return }
            self.handle(event)
        }
    }

    private func handle(_ event: CameraController.Event) {
        switch event {
        case .ready(let torch, let maximum):
            hasTorch = torch
            maxZoom = maximum
            status = .live
            motion.start()
            if !hasSession {
                hits = 0
                suspects = []
                hasSession = true
                HuntingStatsStore.shared.beginSession()
            }
        case .failed:
            stop()
            status = AVCaptureDevice.authorizationStatus(for: .video) == .authorized ? .failed : .denied
        case .light(let active): light = active
        case .zoom(let value): zoom = value
        case .observation(let value):
            guard status == .live, review == nil else { return }
            observation = value
            if let location = value.location {
                review = location
                if location.score != nil {
                    haptics.mosquitoConfirmed()
                } else if location.fixed {
                    haptics.targetEngaging()
                }
            } else if let target = value.target, target.isStable, suspects.insert(target.id).inserted,
                Date().timeIntervalSince(lastHaptic) > 2.5
            {
                lastHaptic = Date()
                haptics.suspectDetected()
            }
        }
    }

    func setMode(_ newMode: ScanMode) {
        guard newMode != mode else { return }
        if demo {
            mode = newMode
            observation = ScanObservation()
            return
        }
        stop()
        mode = newMode
        enter()
    }

    func stop() {
        generation = UUID()
        camera.stop()
        motion.stop()
        if hasSession {
            HuntingStatsStore.shared.endSession(
                suspectsFound: suspects.count, confirmedMosquitoes: hits, modelMode: model)
            hasSession = false
        }
        light = false
        demo = false
        status = .paused
        observation = ScanObservation()
    }

    func suspend() {
        if demo {
            review = nil
            reference = nil
        }
        if status == .live || status == .starting { stop() }
    }

    func setZoom(_ factor: CGFloat) {
        if demo {
            zoom = factor
            return
        }
        camera.zoom(factor)
    }

    func freeze() {
        guard status == .live, review == nil else { return }
        #if DEBUG && targetEnvironment(simulator)
            if demo {
                review = DemoWall.location(fixed: mode == .fixed)
                return
            }
        #endif
        camera.capture()
    }

    func respond(_ outcome: Outcome) {
        guard let current = review else { return }
        if outcome == .found {
            if !demo {
                HuntingStatsStore.shared.recordMosquito(confidence: current.score ?? 0, modelMode: model)
                haptics.targetEngaging()
            }
            hits += 1
        }
        if outcome != .other { reference = current }
        review = nil
        observation = ScanObservation()
        if demo { return }
        if status != .live {
            enter()
            return
        }
        camera.resume(ignoring: outcome == .unsure ? nil : current.box)
    }

    func closeUp() {
        guard let current = review else { return }
        review = nil
        reference = current
        setMode(.handheld)
    }

    func forgetReference() {
        reference = nil
    }

    #if DEBUG && targetEnvironment(simulator)
        func demonstrate() {
            stop()
            demo = true
            mode = .handheld
            hits = 0
            zoom = 1
            hasTorch = false
            status = .live
        }
    #endif
}
