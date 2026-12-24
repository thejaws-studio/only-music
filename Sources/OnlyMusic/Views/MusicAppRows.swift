import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 哪些 App 的声音去音箱，也可以添加别的播放器。主窗口和菜单栏面板共用。
struct MusicAppRows: View {
    let model: AppModel
    @Environment(\.closePanel) private var closePanel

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
        closePanel()
        // 从菜单栏面板点过来时，我们还不是当前 App，选择窗口会被压在后面。
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "添加")
        if panel.runModal() == .OK, let url = panel.url { model.addMusicApp(at: url) }
    }
}
