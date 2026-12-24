import Foundation
import SpeakerLogic

/// 当前状态用人话怎么说，以及用户能做什么。
struct StatusMessage {
    enum Tone { case working, ready, idle, problem }

    var tone: Tone
    var title: String
    var detail: String?
    var button: String?
    var action: (@MainActor () -> Void)?

    init(
        tone: Tone,
        title: String,
        detail: String? = nil,
        button: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        self.tone = tone
        self.title = title.spacedForReading
        self.detail = detail?.spacedForReading
        self.button = button
        self.action = action
    }
}

extension String {
    /// 设备名和 App 名多半是英文，和中文之间空一格才好读：“走 MacBook Pro 扬声器”。
    var spacedForReading: String {
        func isChinese(_ character: Character) -> Bool {
            character.unicodeScalars.allSatisfy { (0x4E00 ... 0x9FFF).contains($0.value) }
        }
        func isLatin(_ character: Character) -> Bool {
            character.isASCII && (character.isLetter || character.isNumber)
        }
        var result = ""
        for character in self {
            if let last = result.last,
               isChinese(last) && isLatin(character) || isLatin(last) && isChinese(character) {
                result.append(" ")
            }
            result.append(character)
        }
        return result
    }
}

extension [String] {
    /// 中文用顿号，英文用逗号。
    var listed: String { joined(separator: String(localized: "、")) }
}

extension AppModel {
    var message: StatusMessage {
        let speaker = speakerName ?? String(localized: "你的音箱")
        let other = otherOutputName ?? String(localized: "这台 Mac")

        if status == .active, let routeProblem {
            return StatusMessage(
                tone: .problem,
                title: String(localized: "音乐没能送到音箱"),
                detail: String(localized: "现在从\(other)播放。原因：\(routeProblem)"),
                button: String(localized: "再试一次"),
                action: retry
            )
        }

        switch status {
        case .off:
            return StatusMessage(
                tone: .idle,
                title: String(localized: "已关闭"),
                detail: String(localized: "所有声音都按 macOS 的设置播放。")
            )
        case .needsSpeaker:
            return StatusMessage(
                tone: .ready,
                title: String(localized: "先选一台音箱"),
                detail: String(localized: "在 Mac 上连好蓝牙音箱，再选中它。"),
                button: speakers.isEmpty ? String(localized: "打开蓝牙设置") : nil,
                action: SystemSettings.openBluetooth
            )
        case .waitingForSpeaker:
            return StatusMessage(
                tone: .ready,
                title: String(localized: "等\(speaker)连接"),
                detail: String(localized: "打开音箱，连上后自动开始。"),
                button: String(localized: "打开蓝牙设置"),
                action: SystemSettings.openBluetooth
            )
        case .needsPermission where permission == .denied:
            return StatusMessage(
                tone: .problem,
                title: String(localized: "还没有录音权限"),
                detail: String(localized: "在系统设置的“仅系统录音”里打开“\(AppInfo.name)”，回来会自动开始。"),
                button: String(localized: "打开系统设置"),
                action: grantPermission
            )
        case .needsPermission:
            return StatusMessage(
                tone: .problem,
                title: String(localized: "需要你允许一次"),
                detail: String(localized: "macOS 要求先授权，才能转送其他 App 的声音。声音只在这台 Mac 上转送，不保存，也不上传。"),
                button: String(localized: "允许"),
                action: grantPermission
            )
        case .noOtherOutput:
            return StatusMessage(
                tone: .problem,
                title: String(localized: "没有别的喇叭可用"),
                detail: String(localized: "其他声音没有地方去，所以暂时分不开。")
            )
        case .pausedByUser:
            return StatusMessage(
                tone: .ready,
                title: String(localized: "已暂停"),
                detail: String(localized: "你把系统输出切到了\(speaker)，所有声音都会从它出来。"),
                button: String(localized: "恢复只放音乐"),
                action: retry
            )
        case .pausedByConflict:
            return StatusMessage(
                tone: .problem,
                title: String(localized: "已暂停"),
                detail: String(localized: "有别的软件一直把系统输出切回\(speaker)。先关掉那个软件的自动切换，再试一次。"),
                button: String(localized: "再试一次"),
                action: retry
            )
        case .active:
            guard musicApps.contains(where: \.isOn) else {
                return StatusMessage(
                    tone: .ready,
                    title: String(localized: "还没选音乐 App"),
                    detail: String(localized: "至少打开一个，音乐才会去音箱。")
                )
            }
            let names = musicApps.filter { playing.contains($0.bundleID) }.map(\.title)
            guard !names.isEmpty else {
                return StatusMessage(
                    tone: .working,
                    title: String(localized: "已就绪"),
                    detail: String(localized: "放音乐时走\(speaker)，其他声音走\(other)。")
                )
            }
            return StatusMessage(
                tone: .working,
                title: String(localized: "\(names.listed)正在\(speaker)播放"),
                detail: String(localized: "其他声音走\(other)。")
            )
        }
    }

    var menuBarSymbol: String {
        switch message.tone {
        case .problem: "exclamationmark.triangle"
        case .working: playing.isEmpty ? "hifispeaker" : "hifispeaker.fill"
        case .ready, .idle: "hifispeaker"
        }
    }
}
