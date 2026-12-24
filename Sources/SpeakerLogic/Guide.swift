/// 快速上手的四步。按真实状态打勾，不靠用户自己点“下一步”。
public enum GuideStep: Int, CaseIterable, Sendable {
    /// 连上蓝牙音箱。
    case connect
    /// 选中它。
    case choose
    /// 打开开关，并允许录制系统音频。
    case allow
    /// 放首歌，听到它从音箱出来。
    case listen
}

public struct GuideProgress: Equatable, Sendable {
    public var isSpeakerConnected: Bool
    public var isSpeakerChosen: Bool
    public var isOn: Bool
    public var permission: CapturePermission
    public var hasHeardMusic: Bool

    public init(
        isSpeakerConnected: Bool,
        isSpeakerChosen: Bool,
        isOn: Bool,
        permission: CapturePermission,
        hasHeardMusic: Bool
    ) {
        self.isSpeakerConnected = isSpeakerConnected
        self.isSpeakerChosen = isSpeakerChosen
        self.isOn = isOn
        self.permission = permission
        self.hasHeardMusic = hasHeardMusic
    }

    public func isDone(_ step: GuideStep) -> Bool {
        switch step {
        case .connect: isSpeakerConnected
        case .choose: isSpeakerChosen
        // 查不到权限时不拦着，放歌那一步会见分晓。
        case .allow: isOn && (permission == .granted || permission == .unknown)
        case .listen: isDone(.allow) && hasHeardMusic
        }
    }

    /// 现在该做的一步。都做完了是 `nil`。
    public var current: GuideStep? {
        GuideStep.allCases.first { !isDone($0) }
    }
}
