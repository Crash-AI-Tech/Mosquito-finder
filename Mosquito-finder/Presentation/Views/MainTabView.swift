import SwiftUI

struct MainTabView: View {
    @AppStorage("appLanguage") private var appLanguage: String = ""

    private var currentLocale: Locale {
        switch appLanguage {
        case "en": return Locale(identifier: "en_US")
        case "zh-Hans": return Locale(identifier: "zh-Hans")
        default:
            let code = Locale.current.language.languageCode?.identifier ?? "en"
            return code.hasPrefix("zh") ? Locale(identifier: "zh-Hans") : Locale(identifier: "en_US")
        }
    }
    
    var body: some View {
        HuntingView()
            .preferredColorScheme(.dark)
            .environment(\.locale, currentLocale)
    }
}

struct SettingsView: View {
    @Environment(\.locale) private var l
    @AppStorage("detectionModelMode") private var detectionModelMode = RuntimeModelMode.preferredDefault.rawValue
    @AppStorage("classicDetectionPreset") private var classicDetectionPresetRaw = ClassicDetectionPreset.balanced.rawValue
    @AppStorage("stage2ConfidenceThreshold") private var stage2ConfidenceThreshold = Double(RuntimeDetectionSettings.current.stage2ConfidenceThreshold)
    @AppStorage("minZoomFactor") private var minZoomFactor = Double(RuntimeDetectionSettings.current.minZoomFactor)
    @AppStorage("centerRegionRatio") private var centerRegionRatio = Double(RuntimeDetectionSettings.current.centerRegionRatio)
    @AppStorage("minTargetSize") private var minTargetSize = Double(RuntimeDetectionSettings.current.minTargetSize)
    @AppStorage("stableFrameCount") private var stableFrameCount = RuntimeDetectionSettings.current.stableFrameCount
    @AppStorage("stage2Cooldown") private var stage2Cooldown = RuntimeDetectionSettings.current.stage2Cooldown
    @AppStorage("maxStage1Detections") private var maxStage1Detections = RuntimeDetectionSettings.current.maxStage1Detections
    @AppStorage("stage1LocalContrastThreshold") private var stage1LocalContrastThreshold = Double(RuntimeDetectionSettings.current.stage1LocalContrastThreshold)
    @AppStorage("stage1BackgroundVarianceThreshold") private var stage1BackgroundVarianceThreshold = Double(RuntimeDetectionSettings.current.stage1BackgroundVarianceThreshold)
    @AppStorage("detectorNmsIouThreshold") private var detectorNmsIouThreshold = Double(RuntimeDetectionSettings.current.detectorNmsIouThreshold)
    @State private var showDeveloperLab = false

    var body: some View {
        ScrollView {
            VStack(spacing:14) {
                detectionProfileSection
                pipelineSection
                developerLabSection
            }.padding()
        }
        .background(Color.scanInk.ignoresSafeArea())
        .navigationTitle(l.scan("高级识别参数", "Advanced detection"))
        .onAppear {
            validateSelectedModel()
            centerRegionRatio = Double(RuntimeDetectionSettings.current.centerRegionRatio)
        }
    }

    private var selectedModelMode: RuntimeModelMode {
        RuntimeModelMode.fromStoredValue(detectionModelMode)
    }

    private var selectedClassicPreset: ClassicDetectionPreset {
        ClassicDetectionPreset.fromStoredValue(classicDetectionPresetRaw)
    }

    private var orderedProfiles: [RuntimeModelMode] {
        [.detectorDfine, .detectorYolox, .classic]
    }

    private var detectionProfileSection: some View {
        SettingsPanel(title: "Detection Profile", systemImage: "scope") {
            VStack(spacing: 10) {
                ForEach(orderedProfiles) { mode in
                    Button {
                        guard mode.isBundled && mode.isProductionReady else { return }
                        applyProfile(mode)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: profileIcon(for: mode))
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(profileColor(for: mode))
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(profileTitle(for: mode))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                    if mode == .detectorDfine {
                                        Text("Recommended")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.scanYellow)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(profileSubtitle(for: mode))
                                    .font(.caption)
                                    .foregroundColor(.scanSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer()

                            if selectedModelMode == mode {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.scanYellow)
                            } else {
                                Text(profileActionTitle(for: mode))
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(mode.isBundled ? .scanSecondary : .scanYellow)
                            }
                        }
                        .padding(12)
                        .background(profileBackground(for: mode))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selectedModelMode == mode ? profileColor(for: mode).opacity(0.8) : Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .opacity(mode.isBundled && mode.isProductionReady ? 1 : 0.55)
                    }
                    .buttonStyle(.plain)
                    .disabled(!mode.isBundled || !mode.isProductionReady)
                }

                if selectedModelMode == .classic {
                    classicPresetControl
                }
            }
        }
    }

    private var classicPresetControl: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.below.rectangle")
                    .foregroundColor(.scanYellow)
                Text("Classic Parameter Preset")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            Picker("Classic Parameter Preset", selection: $classicDetectionPresetRaw) {
                ForEach(ClassicDetectionPreset.allCases) { preset in
                    Text(preset.localizedTitleKey).tag(preset.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: classicDetectionPresetRaw) { _, newValue in
                applyClassicPreset(ClassicDetectionPreset.fromStoredValue(newValue))
            }

            Text(selectedClassicPreset.localizedDescriptionKey)
                .font(.caption)
                .foregroundColor(.scanSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.scanRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var pipelineSection: some View {
        SettingsPanel(title: LocalizedStringKey(l.scan("识别流程", "Detection steps")), systemImage: "point.3.connected.trianglepath.dotted") {
            VStack(spacing: 12) {
                pipelineStageRow(
                    number: "1",
                    title: "Candidate Generation",
                    value: stage1PipelineName(for: selectedModelMode),
                    detail: stage1PipelineDetail(for: selectedModelMode),
                    tint: .scanYellow
                )

                Divider().overlay(Color.white.opacity(0.08))

                pipelineStageRow(
                    number: "2",
                    title: "Confirmation",
                    value: stage2PipelineName,
                    detail: stage2PipelineDetail,
                    tint: .scanYellow
                )

                Divider().overlay(Color.white.opacity(0.08))

                HStack(spacing: 8) {
                    parameterChip(title: "Confirm", value: percentText(stage2ConfidenceThreshold), tint: .scanYellow)
                    parameterChip(title: "Stable", value: "\(stableFrameCount)f", tint: .white)
                    parameterChip(title: "Candidates", value: "\(maxStage1Detections)", tint: .scanYellow)
                }
            }
        }
    }

    private var developerLabSection: some View {
        SettingsPanel(title: "Developer Lab", systemImage: "terminal") {
            DisclosureGroup(isExpanded: $showDeveloperLab) {
                VStack(spacing: 10) {
                    NavigationLink {
                        Stage1TuningView(
                            mode: selectedModelMode,
                            maxStage1Detections: $maxStage1Detections,
                            stage1LocalContrastThreshold: $stage1LocalContrastThreshold,
                            stage1BackgroundVarianceThreshold: $stage1BackgroundVarianceThreshold,
                            detectorNmsIouThreshold: $detectorNmsIouThreshold
                        )
                    } label: {
                        tuningRow(
                            title: "Stage 1 Search",
                            subtitle: stage1PipelineName(for: selectedModelMode),
                            systemImage: "viewfinder",
                            tint: .scanYellow
                        )
                    }

                    NavigationLink {
                        Stage2TuningView(
                            stage2ConfidenceThreshold: $stage2ConfidenceThreshold,
                            stableFrameCount: $stableFrameCount,
                            stage2Cooldown: $stage2Cooldown
                        )
                    } label: {
                        tuningRow(
                            title: "Stage 2 Confirmation",
                            subtitle: stage2PipelineName,
                            systemImage: "checkmark.seal",
                            tint: .scanYellow
                        )
                    }

                    NavigationLink {
                        TriggerTuningView(
                            minZoomFactor: $minZoomFactor,
                            centerRegionRatio: $centerRegionRatio,
                            minTargetSize: $minTargetSize
                        )
                    } label: {
                        tuningRow(
                            title: "Guidance Gates",
                            subtitle: "Center, zoom, and target size",
                            systemImage: "dot.scope",
                            tint: .white
                        )
                    }

                    NavigationLink {
                        PipelineDiagnosticsView(
                            mode: selectedModelMode,
                            stage2ConfidenceThreshold: stage2ConfidenceThreshold,
                            minZoomFactor: minZoomFactor,
                            centerRegionRatio: centerRegionRatio,
                            minTargetSize: minTargetSize,
                            stableFrameCount: stableFrameCount,
                            stage2Cooldown: stage2Cooldown,
                            maxStage1Detections: maxStage1Detections,
                            stage1LocalContrastThreshold: stage1LocalContrastThreshold,
                            stage1BackgroundVarianceThreshold: stage1BackgroundVarianceThreshold,
                            detectorNmsIouThreshold: detectorNmsIouThreshold
                        )
                    } label: {
                        tuningRow(
                            title: "Diagnostics",
                            subtitle: "Runtime values and model inventory",
                            systemImage: "waveform.path.ecg",
                            tint: .scanYellow
                        )
                    }

                    VStack(spacing: 8) {
                        ModelStatusRow(mode: .detectorDfine)
                        ModelStatusRow(mode: .detectorYolox)
                        ModelStatusRow(mode: .classic)
                    }
                    .padding(.top, 2)
                }
                .padding(.top, 10)
                .buttonStyle(.plain)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Advanced model and threshold tools")
                        .font(.subheadline.weight(.semibold))
                    Text("Use this only when testing model behavior or collecting diagnostics.")
                        .font(.caption)
                        .foregroundColor(.scanSecondary)
                }
            }
            .tint(.scanYellow)
        }
    }

    private func validateSelectedModel() {
        if !selectedModelMode.isBundled || !selectedModelMode.isProductionReady {
            applyPreset(RuntimeModelMode.preferredDefault)
        }
    }

    private func applyProfile(_ mode: RuntimeModelMode) {
        if mode == .classic {
            applyClassicPreset(selectedClassicPreset)
        } else {
            applyPreset(mode)
        }
    }

    private func applyClassicPreset(_ preset: ClassicDetectionPreset) {
        RuntimeDetectionSettings.applyClassicPreset(preset)
        classicDetectionPresetRaw = preset.rawValue
        syncRuntimeSettingsFromDefaults()
    }

    private func applyPreset(_ mode: RuntimeModelMode) {
        RuntimeDetectionSettings.applyPreset(mode)
        syncRuntimeSettingsFromDefaults()
    }

    private func syncRuntimeSettingsFromDefaults() {
        let settings = RuntimeDetectionSettings.current
        detectionModelMode = settings.modelMode.rawValue
        stage2ConfidenceThreshold = Double(settings.stage2ConfidenceThreshold)
        minZoomFactor = Double(settings.minZoomFactor)
        centerRegionRatio = Double(settings.centerRegionRatio)
        minTargetSize = Double(settings.minTargetSize)
        stableFrameCount = settings.stableFrameCount
        stage2Cooldown = settings.stage2Cooldown
        maxStage1Detections = settings.maxStage1Detections
        stage1LocalContrastThreshold = Double(settings.stage1LocalContrastThreshold)
        stage1BackgroundVarianceThreshold = Double(settings.stage1BackgroundVarianceThreshold)
        detectorNmsIouThreshold = Double(settings.detectorNmsIouThreshold)
    }

    private func pipelineStageRow(
        number: String,
        title: LocalizedStringKey,
        value: LocalizedStringKey,
        detail: LocalizedStringKey,
        tint: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundColor(.black)
                .frame(width: 24, height: 24)
                .background(tint)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.scanSecondary)
                    .textCase(.uppercase)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.scanSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
    }

    private func parameterChip(title: LocalizedStringKey, value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundColor(.scanSecondary)
            Text(value)
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.scanRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func tuningRow(title: LocalizedStringKey, subtitle: LocalizedStringKey, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.scanSecondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundColor(.scanSecondary)
        }
        .padding(12)
        .background(Color.scanRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func settingsValueRow(title: LocalizedStringKey, value: String, systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundColor(.scanSecondary)
                .frame(width: 24)
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.scanSecondary)
                .font(.system(.footnote, design: .monospaced))
        }
    }

    private func profileTitle(for mode: RuntimeModelMode) -> LocalizedStringKey {
        switch mode {
        case .detectorDfine: return "D-FINE"
        case .detectorYolox: return "YOLOX"
        case .classic: return "Classic"
        }
    }

    private func profileSubtitle(for mode: RuntimeModelMode) -> String {
        switch mode {
        case .detectorDfine: return l.scan("重点查找画面中央的小目标", "Prioritizes small targets near the center")
        case .detectorYolox: return l.scan("在整幅画面中查找目标", "Searches across the full frame")
        case .classic: return l.scan("根据墙面明暗差异查找暗点", "Finds dark spots by local contrast")
        }
    }

    private func profileIcon(for mode: RuntimeModelMode) -> String {
        switch mode {
        case .detectorDfine: return "scope"
        case .detectorYolox: return "smallcircle.filled.circle"
        case .classic: return "circle.grid.cross"
        }
    }

    private func profileColor(for mode: RuntimeModelMode) -> Color {
        selectedModelMode == mode ? .scanYellow : .scanSecondary
    }

    private func profileBackground(for mode: RuntimeModelMode) -> Color {
        selectedModelMode == mode ? profileColor(for: mode).opacity(0.15) : Color.scanRaised
    }

    private func profileActionTitle(for mode: RuntimeModelMode) -> LocalizedStringKey {
        mode.isBundled ? "Select" : LocalizedStringKey(l.scan("未安装", "Missing"))
    }

    private func stage1PipelineName(for mode: RuntimeModelMode) -> LocalizedStringKey {
        switch mode {
        case .detectorDfine: return LocalizedStringKey(l.scan("D-FINE 与暗点筛选", "D-FINE and dark spots"))
        case .detectorYolox: return LocalizedStringKey(l.scan("YOLOX 与暗点筛选", "YOLOX and dark spots"))
        case .classic: return LocalizedStringKey(l.scan("墙面暗点筛选", "Wall contrast"))
        }
    }

    private func stage1PipelineDetail(for mode: RuntimeModelMode) -> LocalizedStringKey {
        if mode == .classic {
            return LocalizedStringKey(l.scan("按局部对比度找出暗点，优先跟踪稳定的目标。", "Find dark spots by contrast and track stable candidates."))
        }
        return LocalizedStringKey(l.scan("合并检测框和墙面暗点，优先跟踪稳定的目标。", "Combine detections with dark spots and track stable candidates."))
    }

    private var stage2PipelineName: LocalizedStringKey {
        LocalizedStringKey(l.scan("局部放大复核", "Magnified crop check"))
    }

    private var stage2PipelineDetail: LocalizedStringKey {
        LocalizedStringKey(l.scan("对焦后放大目标细节，连续两次通过复核才会自动定格。", "Check the focused area at several scales. Freeze after two consecutive matches."))
    }

    private func percentText(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }
}

private struct SettingsPanel<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let content: Content

    init(title: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline.weight(.semibold))
                .foregroundColor(.scanYellow)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.scanPanel)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct SettingSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String
    var detail: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundColor(.scanSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Text(String(format: format, value))
                    .foregroundColor(.scanSecondary)
                    .font(.system(.footnote, design: .monospaced))
            }
            Slider(value: $value, in: range)
                .tint(.scanYellow)
        }
        .padding(12)
        .background(Color.scanRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct Stage1TuningView: View {
    @Environment(\.locale) private var l
    let mode: RuntimeModelMode
    @Binding var maxStage1Detections: Int
    @Binding var stage1LocalContrastThreshold: Double
    @Binding var stage1BackgroundVarianceThreshold: Double
    @Binding var detectorNmsIouThreshold: Double

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SettingsPanel(title: "Stage 1", systemImage: "viewfinder") {
                    VStack(spacing: 12) {
                        Stepper("Max Candidates: \(maxStage1Detections)", value: $maxStage1Detections, in: 1...16)
                            .padding(12)
                            .background(Color.scanRaised)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        if mode.isDetectorMode {
                            SettingSlider(
                                title: "Detector NMS IoU",
                                value: $detectorNmsIouThreshold,
                                range: 0.20...0.70,
                                format: "%.2f",
                                detail: mode == .detectorYolox ? "Used by YOLOX box suppression." : "Stored for detector profiles."
                            )

                            detectorThresholdRow
                        } else {
                            SettingSlider(
                                title: "Local Contrast",
                                value: $stage1LocalContrastThreshold,
                                range: 0.04...0.16,
                                format: "%.2f",
                                detail: "Minimum dark-point contrast against local background."
                            )

                            SettingSlider(
                                title: "Background Variance",
                                value: $stage1BackgroundVarianceThreshold,
                                range: 0.008...0.040,
                                format: "%.3f",
                                detail: "Lower values prefer smoother wall/background regions."
                            )
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.scanInk.ignoresSafeArea())
        .navigationTitle("Stage 1")
    }

    private var detectorThresholdRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Candidate Threshold")
                .font(.subheadline)
            Text(l.scan("随复核阈值调整，最高为 0.24。", "Based on the confirmation threshold, up to 0.24."))
                .font(.caption)
                .foregroundColor(.scanSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.scanRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct Stage2TuningView: View {
    @Environment(\.locale) private var l
    @Binding var stage2ConfidenceThreshold: Double
    @Binding var stableFrameCount: Int
    @Binding var stage2Cooldown: Double

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SettingsPanel(title: "Stage 2", systemImage: "checkmark.seal") {
                    VStack(spacing: 12) {
                        SettingSlider(
                            title: LocalizedStringKey(l.scan("蚊子复核阈值", "Mosquito score threshold")),
                            value: $stage2ConfidenceThreshold,
                            range: 0.50...0.99,
                            format: "%.2f",
                            detail: confidenceDetail
                        )

                        Stepper("Stable Frames: \(stableFrameCount)", value: $stableFrameCount, in: 2...12)
                            .padding(12)
                            .background(Color.scanRaised)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        SettingSlider(
                            title: "Cooldown",
                            value: $stage2Cooldown,
                            range: 0.10...1.00,
                            format: "%.2fs",
                            detail: "Minimum time between confirmation attempts."
                        )
                    }
                }
            }
            .padding(16)
        }
        .background(Color.scanInk.ignoresSafeArea())
        .navigationTitle("Stage 2")
    }

    private var confidenceDetail: LocalizedStringKey {
        LocalizedStringKey(l.scan("分类器会复核目标局部画面。连续两次通过才会自动定格。", "Two consecutive crop checks must pass before the frame freezes."))
    }
}

private struct TriggerTuningView: View {
    @Environment(\.locale) private var l
    @Binding var minZoomFactor: Double
    @Binding var centerRegionRatio: Double
    @Binding var minTargetSize: Double

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SettingsPanel(title: "Trigger Gates", systemImage: "dot.scope") {
                    VStack(spacing: 12) {
                        SettingSlider(
                            title: "Min Zoom",
                            value: $minZoomFactor,
                            range: 1.0...5.0,
                            format: "%.1fx",
                            detail: LocalizedStringKey(l.scan("目标很小时需要放大，清晰的大目标可用 1×。", "Zoom in on small targets. Clear large targets can pass at 1×."))
                        )

                        SettingSlider(
                            title: "Center Region",
                            value: $centerRegionRatio,
                            range: 0.08...0.36,
                            format: "%.2f",
                            detail: "Radius relative to the shorter frame edge."
                        )

                        SettingSlider(
                            title: "Min Target Size",
                            value: $minTargetSize,
                            range: 6...60,
                            format: "%.0fpx",
                            detail: "Smallest tracked box allowed to trigger confirmation."
                        )
                    }
                }
            }
            .padding(16)
        }
        .background(Color.scanInk.ignoresSafeArea())
        .navigationTitle("Trigger Gates")
    }
}

private struct PipelineDiagnosticsView: View {
    @Environment(\.locale) private var l
    let mode: RuntimeModelMode
    let stage2ConfidenceThreshold: Double
    let minZoomFactor: Double
    let centerRegionRatio: Double
    let minTargetSize: Double
    let stableFrameCount: Int
    let stage2Cooldown: Double
    let maxStage1Detections: Int
    let stage1LocalContrastThreshold: Double
    let stage1BackgroundVarianceThreshold: Double
    let detectorNmsIouThreshold: Double

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SettingsPanel(title: "Runtime Values", systemImage: "terminal") {
                    VStack(spacing: 10) {
                        diagnosticRow("Mode", mode.displayName)
                        diagnosticRow(LocalizedStringKey(l.scan("识别流程", "Pipeline")), mode.isDetectorMode ? l.scan("检测与复核", "Detector and verification") : l.scan("经典与复核", "Classic and verification"))
                        diagnosticRow("Stage 2 Threshold", String(format: "%.2f", stage2ConfidenceThreshold))
                        diagnosticRow("Stable Frames", "\(stableFrameCount)")
                        diagnosticRow("Cooldown", String(format: "%.2fs", stage2Cooldown))
                        diagnosticRow("Max Stage 1 Candidates", "\(maxStage1Detections)")
                        diagnosticRow("Min Zoom", String(format: "%.1fx", minZoomFactor))
                        diagnosticRow("Center Region", String(format: "%.2f", centerRegionRatio))
                        diagnosticRow("Min Target Size", String(format: "%.0fpx", minTargetSize))
                        diagnosticRow("Local Contrast", String(format: "%.2f", stage1LocalContrastThreshold))
                        diagnosticRow("Background Variance", String(format: "%.3f", stage1BackgroundVarianceThreshold))
                        diagnosticRow("Detector NMS IoU", String(format: "%.2f", detectorNmsIouThreshold))
                    }
                }

                SettingsPanel(title: "Model Inventory", systemImage: "shippingbox") {
                    VStack(spacing: 12) {
                        ModelStatusRow(mode: .detectorDfine)
                        ModelStatusRow(mode: .detectorYolox)
                        ModelStatusRow(mode: .classic)
                    }
                }
            }
            .padding(16)
        }
        .background(Color.scanInk.ignoresSafeArea())
        .navigationTitle("Diagnostics")
    }

    private func diagnosticRow(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundColor(.scanSecondary)
            Spacer()
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundColor(.primary)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(10)
        .background(Color.scanRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct ModelStatusRow: View {
    @Environment(\.locale) private var l
    let mode: RuntimeModelMode

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(color)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 4) {
                Text(mode.localizedDisplayNameKey)
                    .font(.subheadline.weight(.semibold))
                Text(description)
                    .font(.caption)
                    .foregroundColor(.scanSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Text(badge)
                .font(.caption2.weight(.semibold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var icon: String {
        mode.isBundled && mode.isProductionReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
    }

    private var color: Color {
        mode.isBundled && mode.isProductionReady ? .scanYellow : .scanSecondary
    }

    private var badge: LocalizedStringKey {
        if !mode.isBundled { return LocalizedStringKey(l.scan("未安装", "Missing")) }
        if mode == .detectorDfine { return "Default" }
        if mode.isProductionReady { return "Installed" }
        return "Needs Training"
    }

    private var description: LocalizedStringKey {
        switch mode {
        case .classic:
            return "Classic scanner with Balanced and Strict parameter presets."
        case .detectorYolox:
            return "Full-frame detector profile with YOLOX NMS tuning."
        case .detectorDfine:
            return LocalizedStringKey(l.scan("优先扫描中心区域，再复核目标细节。", "Scans the central area and verifies target details."))
        }
    }
}
