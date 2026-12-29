import AppKit
import SwiftUI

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
                    SpeakerPicker(model: model)
                    SpeakerVolume(model: model)
                    #if !APP_STORE
                    if model.volumeKeysControlSpeaker { VolumeKeysHint() }
                    #endif
                }
                Lane(symbol: "bell.fill", color: .gray, title: "其他所有声音", detail: String(localized: "微信、视频、提示音")) {
                    Label(model.otherOutputName ?? String(localized: "这台 Mac"), systemImage: model.otherOutputSymbol)
                    #if !APP_STORE
                    if !model.volumeKeysControlSpeaker { VolumeKeysHint() }
                    #endif
                }
                #if !APP_STORE
                VolumeKeysPicker(model: model)
                if model.needsAccessibility { AccessibilityNote(model: model) }
                #endif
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
