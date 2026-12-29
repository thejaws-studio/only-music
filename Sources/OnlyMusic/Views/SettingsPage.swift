import SwiftUI

struct SettingsPage: View {
    let model: AppModel
    @AppStorage(DockIcon.key) private var showsDockIcon = true
    @State private var language = Language.chosen
    @State private var languageAtOpen = Language.chosen

    var body: some View {
        Form {
            Section("启动和显示") {
                LaunchAtLoginToggle(model: model)
                Toggle(isOn: $showsDockIcon) {
                    Text("在程序坞显示图标")
                    Text("关掉后，点菜单栏里的小音箱也能打开这个窗口。")
                }
                .onChange(of: showsDockIcon) { DockIcon.changed() }
            }
            Section("语言") {
                Picker("界面语言", selection: $language) {
                    ForEach(Language.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                .onChange(of: language) { Language.chosen = language }
                if language != languageAtOpen {
                    HStack {
                        Text("重新打开后生效。").foregroundStyle(.secondary)
                        Spacer()
                        #if !APP_STORE
                        if !AppInfo.isInTemporaryPlace {
                            Button("现在重新打开") { relaunch(at: .settings) }
                        }
                        #endif
                    }
                }
            }
            Section("权限") {
                LabeledContent {
                    if model.permission == .granted {
                        Label("已允许", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button(model.permission == .denied ? "打开系统设置" : "允许") { model.grantPermission() }
                    }
                } label: {
                    Text("录制系统音频")
                    Text("用来把音乐转送到音箱。不保存，也不上传。")
                }
            }
            Section("关于") {
                LabeledContent("版本", value: AppInfo.version)
                LabeledContent("官网") {
                    HStack(spacing: 14) {
                        #if !APP_STORE // 商店版由商店更新
                        Link("看有没有新版本", destination: Links.home)
                        #endif
                        Link("隐私政策", destination: Links.privacy)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 设置和快速上手都用得到。
struct LaunchAtLoginToggle: View {
    let model: AppModel

    var body: some View {
        Toggle(isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchesAtLogin($0) })) {
            Text("开机时自动启动")
            if let problem = model.loginProblem {
                Text(problem)
            } else {
                Text("在后台启动，不弹出窗口。")
            }
        }
    }
}
