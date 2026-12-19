import SwiftUI

struct ScanSettings: View {
    @Environment(\.locale) private var l
    @AppStorage("enableHaptics") private var haptics = true
    @AppStorage("autoFlashlight") private var light = true
    @AppStorage("appLanguage") private var language = ""
    @AppStorage("scanDiagnostics") private var diagnostics = false
    var body: some View {
        Form {
            Section {
                Toggle(isOn: $light) {
                    Label(l.scan("暗处自动补光", "Automatic low-light torch"), systemImage: "flashlight.on.fill")
                }
                Toggle(isOn: $haptics) {
                    Label(l.scan("轻触反馈", "Haptics"), systemImage: "iphone.radiowaves.left.and.right")
                }
                Picker(selection: $language) {
                    Text(l.scan("跟随系统", "System")).tag("")
                    Text(verbatim: "简体中文").tag("zh-Hans")
                    Text(verbatim: "English").tag("en")
                } label: {
                    Label(l.scan("语言", "Language"), systemImage: "globe")
                }
            }.listRowBackground(Color.scanPanel)
            Section(l.scan("扫描技巧", "How to scan")) {
                Label(
                    l.scan("先扫浅色墙面，沿箭头把黄圈移到中央。", "Scan a light wall. Center the yellow ring."),
                    systemImage: "viewfinder")
                Label(
                    l.scan(
                        "轻点画面任意位置可定格放大，定格后还能点按其他位置查看。",
                        "Tap a spot to freeze and magnify it. Tap the frozen image to inspect elsewhere."),
                    systemImage: "scope")
                Label(
                    l.scan(
                        "监测飞行时固定手机。可能落点需要近拍核对。",
                        "For flight monitoring, prop up your phone. Check possible landings up close."),
                    systemImage: "waveform.path")
            }.font(.subheadline).listRowBackground(Color.scanPanel).listRowSpacing(4)
            Section {
                Toggle(isOn: $diagnostics) {
                    Label(l.scan("显示检测数据", "Show diagnostics"), systemImage: "chart.bar.fill")
                }
                NavigationLink {
                    SettingsView()
                } label: {
                    Label(l.scan("高级识别参数", "Advanced detection"), systemImage: "slider.horizontal.3")
                }
            } header: {
                Text(l.scan("真机测试", "Device testing"))
            } footer: {
                Text(
                    l.scan(
                        "依次显示候选数量、单帧耗时、复核分数与内存占用。画面仅保留在本次运行的内存中。",
                        "Candidate count, processing time, mosquito score and memory use. Images stay in memory for this run."
                    )
                )
            }.listRowBackground(Color.scanPanel)
            HStack(spacing: 12) {
                FinderMark(side: 34)
                Text(l.scan("猎蚊者", "Mosquito Finder")).font(.headline)
                Spacer()
                Text(Bundle.main.scanVersion).font(.subheadline.monospacedDigit()).foregroundStyle(
                    Color.scanSecondary)
            }
            .listRowBackground(Color.scanPanel)
        }
        .scrollContentBackground(.hidden).background(Color.scanInk)
        .navigationTitle(l.scan("设置", "Settings"))
    }
}

extension Bundle {
    var scanVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}

struct ScanHistory: View {
    @Environment(\.locale) private var l
    @ObservedObject private var store = HuntingStatsStore.shared
    @State var reference: LocationFrame?
    let forget: () -> Void
    var body: some View {
        List {
            if let frame = reference {
                Section(l.scan("上次位置 · 本次运行有效", "Last position · This run only")) {
                    MarkedFrame(frame: frame, inspectable: true).frame(height: 300)
                    Button(l.scan("清除参考图", "Clear reference"), role: .destructive) {
                        forget()
                        reference = nil
                    }
                }.listRowBackground(Color.scanPanel)
            }
            if store.hits.isEmpty && reference == nil {
                VStack(spacing: 14) {
                    FinderMark(side: 78)
                    Text(l.scan("还没有记录", "No finds yet")).font(.title2.bold())
                    Text(l.scan("定格后点「找到了」，就会记下时间。", "Tap Found it to record a sighting."))
                        .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Color.scanSecondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 54)
                .listRowBackground(Color.clear)
            } else if !store.hits.isEmpty {
                Section(l.scan("最近记录", "Recent activity")) {
                    ForEach(store.hits.prefix(30)) { record in
                        HStack {
                            Image(systemName: record.byUser == true ? "checkmark.circle.fill" : "clock")
                                .foregroundStyle(Color.scanYellow)
                            Text(
                                record.byUser == true
                                    ? l.scan("我找到了", "Found it") : l.scan("旧版识别", "Legacy detection"))
                            Spacer()
                            Text(record.timestamp, format: .dateTime.month().day().hour().minute())
                                .foregroundStyle(.secondary)
                        }
                    }
                }.listRowBackground(Color.scanPanel)
            }
        }
        .scrollContentBackground(.hidden).background(Color.scanInk)
        .navigationTitle(l.scan("位置记录", "History"))
    }
}

#Preview("Settings") {
    NavigationStack { ScanSettings() }.tint(.scanYellow).preferredColorScheme(.dark)
}
