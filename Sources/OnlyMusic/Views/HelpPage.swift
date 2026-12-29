import SwiftUI

/// 帮助：先看现在正不正常，再按遇到的问题找做法。
struct HelpPage: View {
    let model: AppModel
    let mainWindow: MainWindow
    @State private var hasCopied = false

    var body: some View {
        Form {
            Section("现在的状态") {
                StatusCard(message: model.message)
            }
            Section("遇到问题") {
                Question("音乐没有从音箱出来") {
                    Line(1, "到主页看看开关有没有打开，音箱是不是已连接。")
                    Line(2, "确认你用的播放器在“从音箱播放的 App”里是打开的。")
                    Line(3, "还是不行，点下面的按钮重新连接。")
                    Button("重新连接") { model.retry() }
                }
                Question("其他声音还是从音箱出来") {
                    Line(1, "如果声音来自手机，说明音箱连的是手机。这个 App 只管 Mac 的声音，请让音箱连这台 Mac。")
                    Line(2, "如果主页显示“已暂停”，点“恢复只放音乐”。")
                    Line(3, "用浏览器听歌时，整个浏览器的声音都会去音箱，建议换成音乐 App。")
                }
                Question("找不到我的音箱") {
                    Line(1, "打开音箱，并确认它没有连着手机或别的电脑。")
                    Line(2, "在这台 Mac 的蓝牙设置里连上它，它就会出现在主页。")
                    Button("打开蓝牙设置") { SystemSettings.openBluetooth() }
                }
                Question("没有我用的播放器") {
                    Line(1, "在主页点“添加播放器”。")
                    Line(2, "列表里没有的话，点“从应用程序里选…”。")
                    Button("去主页") { mainWindow.show(.home) }
                }
                #if !APP_STORE
                Question("想用键盘音量键调音箱") {
                    Line(1, "在主页把“键盘音量键”改成“自动”或“音箱”。")
                    Line(2, "macOS 会问要不要让它“控制这台 Mac”，接管音量键必须有这个权限。点“打开系统设置”，再在列表里打开“\(AppInfo.name)”。")
                    Line(3, "如果开关已经是打开的却没反应，回到主页点“允许…”，重新来一次。")
                    Button("去主页") { mainWindow.show(.home) }
                }
                #endif
                Question("关掉窗口后，它还在工作吗") {
                    Text("还在。它会待在菜单栏，点那个小音箱或程序坞里的图标，就能再打开窗口。不想用了，选“退出”。")
                }
                Question("菜单栏里的紫色圆点是什么") {
                    Text("macOS 用它提示“有 App 正在接收系统声音”。放音乐时看到它，说明正在工作。声音不会保存，也不会上传。")
                }
                #if !APP_STORE
                Question("更新后又问我要不要允许") {
                    Text("从 0.3.0 或更早的版本更新时，macOS 会再问一次，点“允许”就好。以后的更新不会再问。")
                }
                #endif
                Question("怎么卸载") {
                    Text("先退出，再把它从“应用程序”拖进废纸篓。它没有装驱动，也不会留下后台程序。")
                }
            }
            Section("还是不行？") {
                LabeledContent {
                    Button(hasCopied ? "已复制" : "复制诊断信息") {
                        model.copyDiagnostics()
                        hasCopied = true
                    }
                } label: {
                    Text("第一步：复制诊断信息")
                    Text("里面只有设备名、App 名和最近的动作，没有声音内容。")
                }
                LabeledContent {
                    Link("打开网页", destination: Links.contact)
                } label: {
                    Text("第二步：发给我们")
                    Text("在网页最下面留言，说说你遇到了什么，再把诊断信息粘贴进去。")
                }
            }
            Section {
                Button("再看一遍快速上手") { mainWindow.show(.guide) }
            }
        }
        .formStyle(.grouped)
    }
}

/// 点整行都能展开。
private struct Question<Answer: View>: View {
    let title: LocalizedStringKey
    let answer: Answer
    @State private var isOpen = false

    init(_ title: LocalizedStringKey, @ViewBuilder answer: () -> Answer) {
        self.title = title
        self.answer = answer()
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            VStack(alignment: .leading, spacing: 8) { answer }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        } label: {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { withAnimation { isOpen.toggle() } }
        }
    }
}

private struct Line: View {
    let number: Int
    let text: LocalizedStringKey

    init(_ number: Int, _ text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
