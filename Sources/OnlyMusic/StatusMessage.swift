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

extension AppModel {
    var message: StatusMessage {
        let speaker = speakerName ?? "音箱"
        let other = otherOutputName ?? "Mac"

        if status == .active, let routeProblem {
            return StatusMessage(
                tone: .problem,
                title: "音乐没能送到音箱",
                detail: "现在从\(other)播放。原因：\(routeProblem)",
                button: "再试一次",
                action: retry
            )
        }

        switch status {
        case .off:
            return StatusMessage(tone: .idle, title: "已关闭", detail: "所有声音按系统设置播放。")
        case .needsSpeaker:
            return StatusMessage(tone: .ready, title: "先选一台音箱", detail: "在 Mac 上连好蓝牙音箱，再从下面选中它。")
        case .waitingForSpeaker:
            return StatusMessage(tone: .ready, title: "等\(speaker)连接", detail: "连上后自动开始，不用再操作。")
        case .needsPermission:
            return StatusMessage(
                tone: .problem,
                title: "需要“系统录音”权限",
                detail: permission == .denied
                    ? "在系统设置里允许“\(AppInfo.name)”录制系统音频，回来会自动开始。"
                    : "macOS 要求授权后才能转送其他 App 的声音。声音只在本机转送，不会录下来，也不会上传。",
                button: permission == .denied ? "打开系统设置" : "允许",
                action: grantPermission
            )
        case .noOtherOutput:
            return StatusMessage(tone: .problem, title: "没有别的喇叭可用", detail: "其他声音没有地方去，所以暂时分不开。")
        case .pausedByUser:
            return StatusMessage(
                tone: .ready,
                title: "已暂停",
                detail: "你把系统输出切到了\(speaker)，所有声音都会从它出来。",
                button: "恢复只放音乐",
                action: retry
            )
        case .pausedByConflict:
            return StatusMessage(
                tone: .problem,
                title: "已暂停",
                detail: "有别的软件一直把系统输出切回\(speaker)。先关掉那个软件的自动切换，再试一次。",
                button: "再试一次",
                action: retry
            )
        case .active:
            guard musicApps.contains(where: \.isOn) else {
                return StatusMessage(tone: .ready, title: "还没选音乐 App", detail: "在下面至少勾选一个。")
            }
            let names = musicApps.filter { playing.contains($0.bundleID) }.map(\.name)
            guard !names.isEmpty else {
                return StatusMessage(tone: .working, title: "已就绪", detail: "放音乐时走\(speaker)，其他声音走\(other)。")
            }
            return StatusMessage(
                tone: .working,
                title: "\(names.joined(separator: "、"))正在\(speaker)播放",
                detail: "其他声音走\(other)。"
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
