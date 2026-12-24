import Foundation

/// 键盘音量键归谁管。
public enum VolumeKeysMode: String, CaseIterable, Sendable {
    /// 放音乐时调音箱，平时调 Mac。
    case automatic
    /// 音箱连着就调音箱。
    case speaker
    /// 不接管，和没装这个 App 时一样。
    case mac

    /// - Parameters:
    ///   - isReady: 音箱连着，音乐会送过去。
    ///   - isPlaying: 音乐正在音箱里放。
    public func controlsSpeaker(isReady: Bool, isPlaying: Bool) -> Bool {
        switch self {
        case .automatic: isReady && isPlaying
        case .speaker: isReady
        case .mac: false
        }
    }
}

/// 按一下音量键该调到多少。和 macOS 一样分 16 格；按住 ⇧⌥ 时，每格再分成 4 小格。
public struct VolumeStepper: Sendable {
    private static let steps: Float = 16
    private static let fineSteps: Float = 64
    /// 离某一格这么近，就当作正好在那一格上。
    private static let tolerance: Float = 0.3
    /// 隔这么久没按，就重新从音箱现在的音量算起。
    private static let memory: TimeInterval = 2

    private var wanted: Float?
    private var lastPress = -TimeInterval.infinity

    public init() {}

    /// 音箱自己的档位常常没这么细，报回来的音量会和设的差一点。
    /// 连续按的时候以上次想要的为准，不然会卡在一档上下不去。
    public mutating func press(up: Bool, isFine: Bool, current: Float, now: TimeInterval) -> Float {
        var base = current
        if let wanted, now - lastPress < Self.memory, abs(wanted - current) < 0.1 { base = wanted }
        let grid = isFine ? Self.fineSteps : Self.steps
        let position = base * grid
        let next = up
            ? (position + Self.tolerance).rounded(.down) + 1
            : (position - Self.tolerance).rounded(.up) - 1
        let volume = min(max(next / grid, 0), 1)
        wanted = volume
        lastPress = now
        return volume
    }
}
