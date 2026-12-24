import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 主页：开关、两类声音各去哪儿、哪些 App 算音乐。
struct HomePage: View {
    let model: AppModel

    var body: some View {
        let message = model.message
        Form {
            Section {
                header(message)
                if message.tone == .ready || message.tone == .problem {
                    NextAction(message: message)
                }
            }
            Section("声音去哪儿") {
                Lane(symbol: "music.note", color: .accentColor, title: "音乐", detail: musicNames) {
                    if model.speakers.isEmpty {
                        Button("打开蓝牙设置") { SystemSettings.openBluetooth() }
                    } else {
                        SpeakerPicker(model: model)
                        SpeakerVolume(model: model)
                    }
                }
                Lane(symbol: "bell.fill", color: .gray, title: "其他所有声音", detail: String(localized: "微信、视频、提示音")) {
                    Label(model.otherOutputName ?? String(localized: "这台 Mac"), systemImage: "laptopcomputer")
                    Text("用键盘音量键调节").font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("从音箱播放的 App") {
                MusicAppRows(model: model)
            }
        }
        .formStyle(.grouped)
    }

    private func header(_ message: StatusMessage) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("音箱只放音乐").font(.title3.weight(.semibold))
                HStack(spacing: 5) {
                    StatusSymbol(tone: message.tone)
                    Text(message.title)
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            MainSwitch(model: model).controlSize(.large)
        }
        .padding(.vertical, 4)
    }

    private var musicNames: String {
        let names = model.musicApps.filter(\.isOn).compactMap { InstalledApp($0) }.map(\.app.title)
        return names.isEmpty ? String(localized: "还没选 App") : names.listed
    }
}

/// 需要用户做点什么时，说清楚做什么。
private struct NextAction: View {
    let message: StatusMessage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(message.detail ?? "")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let title = message.button, let action = message.action {
                Button(title) { action() }.buttonStyle(.borderedProminent)
            }
        }
    }
}

/// 一类声音从左边去右边。
private struct Lane<Destination: View>: View {
    let symbol: String
    let color: Color
    let title: LocalizedStringKey
    let detail: String
    @ViewBuilder let destination: Destination

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) { destination }
                .frame(width: 210, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

/// 勾选哪些 App 的声音去音箱，也可以添加别的播放器。
private struct MusicAppRows: View {
    let model: AppModel

    var body: some View {
        let apps = model.musicApps.compactMap { InstalledApp($0) }
        if apps.isEmpty {
            Text("没找到常见的音乐 App，点下面的按钮添加你用的播放器。").foregroundStyle(.secondary)
        }
        ForEach(apps) { item in
            HStack {
                Image(nsImage: item.icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                Text(item.app.title)
                if model.playing.contains(item.id) {
                    Label("正在播放", systemImage: "speaker.wave.2.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                }
                Spacer()
                if !item.app.isPreset {
                    Button {
                        model.removeMusicApp(item.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("从名单移除")
                    .accessibilityLabel("从名单移除")
                }
                Toggle(item.app.title, isOn: Binding(
                    get: { item.app.isOn },
                    set: { model.setMusicApp(item.id, on: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        Menu("添加播放器") {
            ForEach(model.candidates) { app in
                Button(app.isProducingOutput ? String(localized: "\(app.displayName)（正在播放）") : app.displayName) {
                    model.addMusicApp(app)
                }
            }
            if !model.candidates.isEmpty { Divider() }
            Button("从应用程序里选…") { chooseFromApplications() }
        }
        .fixedSize()
    }

    private func chooseFromApplications() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "添加")
        if panel.runModal() == .OK, let url = panel.url { model.addMusicApp(at: url) }
    }
}
