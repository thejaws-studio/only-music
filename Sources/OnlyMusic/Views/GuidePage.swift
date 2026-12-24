import AppKit
import SpeakerLogic
import SwiftUI

/// 快速上手：一步一步来，每一步按真实状态自动打勾，只展开现在该做的那步。
struct GuidePage: View {
    let model: AppModel
    let mainWindow: MainWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let guide = model.guide
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                introduction.padding(.bottom, 26)
                step(.connect, "连上蓝牙音箱", result: String(localized: "已连接")) { connect }
                step(.choose, "选中这台音箱", result: model.speakerName ?? "") { choose }
                step(.allow, "打开开关，允许转送声音", result: String(localized: "已允许")) { allow }
                step(.listen, "放首歌试试", result: String(localized: "音乐已经从音箱出来了")) { listen }
                if guide.current == nil { finished }
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .animation(reduceMotion ? nil : .snappy, value: guide)
    }

    /// 新用户第一眼看到的，先说清楚这个 App 是干什么的。
    private var introduction: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 60, height: 60)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("让音箱只放音乐").font(.title2.weight(.semibold))
                Text("音乐从蓝牙音箱出来，微信、视频和提示音留在 Mac。跟着下面四步做，做完一步会自动打勾。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(
        _ step: GuideStep,
        _ title: LocalizedStringKey,
        result: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        let guide = model.guide
        let state: StepRow.State = guide.isDone(step) ? .done : guide.current == step ? .current : .later
        return StepRow(
            number: step.rawValue + 1,
            title: title,
            state: state,
            result: result,
            isLast: step == GuideStep.allCases.last,
            content: AnyView(content())
        )
    }

    // MARK: - 每一步做什么

    @ViewBuilder private var connect: some View {
        if let name = model.speakerName {
            Text(String(localized: "打开\(name)，它一般会自动连上。没连上的话，到蓝牙设置里点一下它。").spacedForReading)
        } else {
            Text("打开音箱，在这台 Mac 的蓝牙设置里连上它。音箱要连 Mac，不是连手机。")
        }
        Button("打开蓝牙设置") { SystemSettings.openBluetooth() }
    }

    @ViewBuilder private var choose: some View {
        Text("音乐会从选中的音箱出来，其他声音留在 Mac。")
        SpeakerPicker(model: model).frame(width: 260)
    }

    @ViewBuilder private var allow: some View {
        if model.permission == .denied {
            Text("刚才没有允许。到系统设置的“仅系统录音”里打开“\(AppInfo.name)”，回来会自动继续。")
            Button("打开系统设置") { turnOn() }.buttonStyle(.borderedProminent)
        } else {
            if model.permission != .granted {
                Text("点“打开”后，macOS 会问能不能录制系统音频，请选“允许”。声音只在这台 Mac 上转送，不保存，也不上传。")
            }
            Button("打开") { turnOn() }.buttonStyle(.borderedProminent)
        }
    }

    private func turnOn() {
        if model.isOn { model.grantPermission() } else { model.setOn(true) }
    }

    @ViewBuilder private var listen: some View {
        let players = model.musicApps.filter(\.isOn).compactMap { InstalledApp($0) }
        if players.isEmpty {
            Text("先到主页添加你用的播放器，再放一首歌。")
            Button("去主页") { mainWindow.show(.home) }
        } else {
            Text("打开播放器放一首歌，它应该从音箱出来。")
            HStack {
                ForEach(players.prefix(3)) { player in
                    Button { player.open() } label: {
                        Label { Text("打开 \(player.app.title)") } icon: {
                            Image(nsImage: player.icon).resizable().frame(width: 16, height: 16)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 做完以后

    private var finished: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("都好了").font(.title2.weight(.semibold))
            Text("以后音箱一连上就自动生效，关掉这个窗口也不影响。")
            HStack(alignment: .firstTextBaseline) {
                Button("放一声提示音") { NSSound(named: "Glass")?.play() }
                Text("它应该从 Mac 响起，不会进音箱。").font(.callout).foregroundStyle(.secondary)
            }
            LaunchAtLoginToggle(model: model).toggleStyle(.checkbox)
            Button("去主页") { mainWindow.show(.home) }.buttonStyle(.borderedProminent)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .padding(.top, 4)
    }
}

private struct StepRow: View {
    enum State { case done, current, later }

    let number: Int
    let title: LocalizedStringKey
    let state: State
    let result: String
    let isLast: Bool
    let content: AnyView

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 6) {
                badge
                if !isLast {
                    Capsule().fill(.quaternary).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(state == .later ? .secondary : .primary)
                    Spacer()
                    if state == .done {
                        Text(result).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(minHeight: 26)
                if state == .current { content }
            }
            .padding(.bottom, state == .current ? 26 : 16)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityValue(state == .done ? Text("已完成") : Text(verbatim: ""))
    }

    private var badge: some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(.green)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            case .current:
                Circle().fill(Color.accentColor)
                Text(verbatim: "\(number)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            case .later:
                Circle().strokeBorder(.tertiary, lineWidth: 1.5)
                Text(verbatim: "\(number)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}
