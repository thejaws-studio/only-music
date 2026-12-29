import AppKit
import SpeakerLogic
import SwiftUI

extension EnvironmentValues {
    /// 收起菜单栏面板。它盖在所有窗口上面，要弹出别的窗口就得先收起来。在主窗口里什么也不做。
    @Entry var closePanel: () -> Void = {}
}

/// 总开关。
struct MainSwitch: View {
    let model: AppModel

    var body: some View {
        Toggle("音箱只放音乐", isOn: Binding(get: { model.isOn }, set: { model.setOn($0) }))
            .toggleStyle(.switch)
            .labelsHidden()
    }
}

struct SpeakerPicker: View {
    let model: AppModel

    var body: some View {
        let current = model.speakers.first { $0.uid == model.speakerUID }
        Menu {
            Picker("音箱", selection: Binding(get: { model.speakerUID }, set: { model.chooseSpeaker($0) })) {
                ForEach(model.speakers) { speaker in
                    Text(name(of: speaker)).tag(String?.some(speaker.uid))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("蓝牙设置…") { SystemSettings.openBluetooth() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "hifispeaker.fill").accessibilityHidden(true)
                // 只写名字。连“（未连接）”一起写，长了会被截断，意思就反了。
                Text(current?.name ?? String(localized: "请选择")).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(current?.isConnected == true ? .primary : .secondary)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(.rect)
        }
        // 自己画外框：表单里的菜单默认没有边框，名字长了还会顶出去。
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("音箱")
        .accessibilityValue(current.map(name) ?? String(localized: "请选择"))
    }

    private func name(of speaker: AppModel.Speaker) -> String {
        speaker.isConnected ? speaker.name : String(localized: "\(speaker.name)（未连接）")
    }
}

/// 音箱自己的音量。有的音箱不让电脑调，那就不显示。
struct SpeakerVolume: View {
    let model: AppModel

    var body: some View {
        if let volume = model.speakerVolume {
            HStack(spacing: 8) {
                Image(systemName: model.isSpeakerMuted ? "speaker.slash.fill" : "speaker.fill")
                Slider(
                    value: Binding(get: { Double(volume) }, set: { model.setSpeakerVolume(Float($0)) }),
                    in: 0 ... 1
                )
                .labelsHidden()
                .accessibilityLabel("音箱音量")
                Image(systemName: "speaker.wave.3.fill")
            }
            .imageScale(.small)
            .foregroundStyle(.secondary)
        }
    }
}

#if !APP_STORE
/// 键盘音量键归谁管。
struct VolumeKeysPicker: View {
    let model: AppModel
    /// 面板窄，标题和选项各占一行，不然有的语言放不下。
    /// 不要用 ViewThatFits 自动判断：在 macOS 26 的菜单栏面板里会偶尔崩溃。
    var isNarrow = false

    var body: some View {
        VStack(alignment: .leading, spacing: isNarrow ? 6 : 4) {
            if isNarrow {
                title
                choices
            } else {
                HStack {
                    title
                    Spacer()
                    choices
                }
            }
            Text(explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: some View {
        Text("键盘音量键").accessibilityHidden(true)
    }

    private var choices: some View {
        Picker("键盘音量键", selection: Binding(
            get: { model.volumeKeysMode },
            set: { model.setVolumeKeysMode($0) }
        )) {
            Text("自动").tag(VolumeKeysMode.automatic)
            Text("音箱").tag(VolumeKeysMode.speaker)
            Text(verbatim: "Mac").tag(VolumeKeysMode.mac)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var explanation: LocalizedStringKey {
        if model.volumeKeysMode != .mac, model.isSpeakerVolumeFixed { return "这个音箱只能在它自己身上调音量。" }
        return switch model.volumeKeysMode {
        case .automatic: "放音乐时调音箱，平时调 Mac。"
        case .speaker: "音箱连着时一直调音箱。"
        case .mac: "只调 Mac 上的其他声音。"
        }
    }
}

/// 标在音量键现在管着的那一边。
struct VolumeKeysHint: View {
    var body: some View {
        Label("键盘音量键调这里", systemImage: "keyboard")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

/// 选了要接管音量键，还差系统的权限。
struct AccessibilityNote: View {
    let model: AppModel
    @Environment(\.closePanel) private var closePanel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusSymbol(tone: .problem)
            VStack(alignment: .leading, spacing: 6) {
                Text("还差一步：点“允许…”，再到系统设置的列表里打开“\(AppInfo.name)”。系统会说成“控制这台 Mac”，其实它只认音量键，看不到你打的字。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("允许…") {
                    closePanel()
                    model.grantAccessibility()
                }
            }
            Spacer(minLength: 0)
        }
    }
}
#endif

struct StatusSymbol: View {
    let tone: StatusMessage.Tone

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch tone {
        case .working: "checkmark.circle.fill"
        case .ready: "circle.dotted"
        case .idle: "pause.circle"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch tone {
        case .working: .green
        case .ready, .idle: .secondary
        case .problem: .orange
        }
    }
}

/// 现在怎么样，以及能做什么。
struct StatusCard: View {
    let message: StatusMessage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusSymbol(tone: message.tone)
            VStack(alignment: .leading, spacing: 4) {
                Text(message.title).fontWeight(.medium)
                if let detail = message.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                if let title = message.button, let action = message.action {
                    Button(title) { action() }.padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// 名单里装在这台 Mac 上的 App。没装的不显示。
struct InstalledApp: Identifiable {
    let app: MusicApp
    let url: URL
    let icon: NSImage
    var id: String { app.bundleID }

    @MainActor
    init?(_ app: MusicApp) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return nil }
        self.app = app
        self.url = url
        icon = NSWorkspace.shared.icon(forFile: url.path)
    }

    @MainActor
    func open() {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// 官网上的页面。界面是中文就打开中文页。
enum Links {
    static let home = page("")
    static let privacy = page("privacy/")
    /// 帮助页最下面的留言表单。
    static let contact = page("support/#contact")

    private static func page(_ path: String) -> URL {
        let isChinese = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false
        return URL(string: "https://thejaws.org/\(isChinese ? "zh/" : "")works/onlymusic/\(path)")!
    }
}
