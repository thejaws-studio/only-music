import AppKit
import SwiftUI

/// 点菜单栏图标弹出的小面板：只放最常用的，其余到主窗口里看。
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
            HStack {
                Text("音箱")
                Spacer()
                SpeakerPicker(model: model).fixedSize()
            }
            SpeakerVolume(model: model)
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
        .padding(16)
        .frame(width: 320)
        .onAppear { model.viewAppeared() }
        .onDisappear { model.viewDisappeared() }
    }
}
