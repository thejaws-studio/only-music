import AppKit
import AudioSplitEngine
import SwiftUI

/// 菜单栏面板，也是首次打开时的窗口内容。
struct PanelView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            StatusCard(message: model.message)
            speakerSection
            appSection
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 330)
        .onAppear { model.panelAppeared() }
        .onDisappear { model.panelDisappeared() }
    }

    private var header: some View {
        HStack {
            Text("音箱只放音乐").font(.headline)
            Spacer()
            Toggle("音箱只放音乐", isOn: Binding(get: { model.isOn }, set: { model.setOn($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var speakerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("音箱")
                Spacer()
                Picker("音箱", selection: Binding(get: { model.speakerUID }, set: { model.chooseSpeaker($0) })) {
                    Text("请选择").tag(String?.none)
                    ForEach(model.speakers) { speaker in
                        Text(speaker.isConnected ? speaker.name : "\(speaker.name)（未连接）")
                            .tag(String?.some(speaker.uid))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if let volume = model.speakerVolume {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                    Slider(
                        value: Binding(
                            get: { Double(volume) },
                            set: { model.setSpeakerVolume(Float($0)) }
                        ),
                        in: 0 ... 1
                    )
                    .accessibilityLabel("音箱音量")
                    Image(systemName: "speaker.wave.3.fill")
                }
                .foregroundStyle(.secondary)
                if model.status == .active {
                    Text("音箱音量在这里调，键盘音量键调的是其他声音。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("从音箱播放的 App")
                Spacer()
                Menu("添加") {
                    if model.candidates.isEmpty {
                        Text("先在那个 App 里放一下声音，再来添加")
                    }
                    ForEach(model.candidates) { app in
                        Button(app.isProducingOutput ? "\(app.displayName)（正在播放）" : app.displayName) {
                            model.addMusicApp(app)
                        }
                    }
                }
                .fixedSize()
            }
            let apps = model.musicApps.compactMap { InstalledApp($0) }
            if apps.isEmpty {
                Text("没找到常见的音乐 App。打开你用的播放器，再点“添加”。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(apps) { item in
                AppRow(item: item, isPlaying: model.playing.contains(item.id), model: model)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(
                "开机时自动启动",
                isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchesAtLogin($0) })
            )
            .toggleStyle(.checkbox)
            if let problem = model.loginProblem {
                Text(problem).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("复制诊断信息") { model.copyDiagnostics() }
                    .help("遇到问题时，把它粘贴给开发者")
                Spacer()
                Button("退出") { NSApplication.shared.terminate(nil) }
            }
        }
    }
}

private struct StatusCard: View {
    let message: StatusMessage

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(message.title).fontWeight(.medium)
                if let detail = message.detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let title = message.button, let action = message.action {
                    Button(title) { action() }
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var symbol: String {
        switch message.tone {
        case .working: "checkmark.circle.fill"
        case .ready: "circle.dotted"
        case .idle: "pause.circle"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch message.tone {
        case .working: .green
        case .ready, .idle: .secondary
        case .problem: .orange
        }
    }
}

/// 名单里装在这台 Mac 上的 App。没装的不显示。
private struct InstalledApp: Identifiable {
    let app: MusicApp
    let icon: NSImage
    var id: String { app.bundleID }

    @MainActor
    init?(_ app: MusicApp) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return nil }
        self.app = app
        icon = NSWorkspace.shared.icon(forFile: url.path)
    }
}

private struct AppRow: View {
    let item: InstalledApp
    let isPlaying: Bool
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { item.app.isOn },
                set: { model.setMusicApp(item.app.bundleID, on: $0) }
            )) {
                HStack(spacing: 6) {
                    Image(nsImage: item.icon).resizable().frame(width: 18, height: 18)
                    Text(item.app.name)
                }
            }
            .toggleStyle(.checkbox)
            Spacer()
            if isPlaying {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("正在音箱播放")
            }
            if !item.app.isPreset {
                Button {
                    model.removeMusicApp(item.app.bundleID)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("从名单移除")
            }
        }
    }
}
