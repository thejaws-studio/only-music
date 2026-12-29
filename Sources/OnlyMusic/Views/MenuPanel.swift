import AppKit
import SwiftUI

/// 点菜单栏图标弹出的小面板：平时要动的都在这里，设置和帮助到主窗口里看。
struct MenuPanel: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("音箱只放音乐").font(.headline)
                Spacer()
                MainSwitch(model: model)
            }
            StatusCard(message: model.message)
                .padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            SpeakerPicker(model: model)
            SpeakerVolume(model: model)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("从音箱播放的 App").font(.callout).foregroundStyle(.secondary)
                MusicAppRows(model: model)
            }
            #if !APP_STORE
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                VolumeKeysPicker(model: model, isNarrow: true)
                if model.needsAccessibility { AccessibilityNote(model: model) }
            }
            #endif
            Divider()
            HStack {
                Button("打开主窗口") {
                    dismiss()
                    MainWindow.shared.show()
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }
        }
        .environment(\.closePanel) { dismiss() }
        .padding(16)
        .frame(width: 320)
        .onAppear { model.viewAppeared() }
        .onDisappear { model.viewDisappeared() }
    }
}
