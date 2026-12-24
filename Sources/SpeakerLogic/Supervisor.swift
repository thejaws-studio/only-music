import Foundation

/// 盯着分流有没有真的在工作，每秒看一次。
///
/// 要处理两件用户会直接感觉到的事：
/// - 音乐在放，但声音没有送出去（比如音箱换了采样率、系统音频服务重启）。要重建。
/// - 音乐早停了，通道还开着。这会让 Mac 不能自动睡眠、音箱不能自动关机。要歇下来。
public struct Supervisor: Sendable {
    public enum Action: Equatable, Sendable {
        case none
        /// 拆掉重建。
        case rebuild
        /// 停一下再启动，重新等音乐响。
        case rearm
        /// 重建多次都没用。停止分流，让音乐从系统默认的地方出来，总比没声音好。
        case giveUp
    }

    /// 蓝牙音箱从休眠到出声要一两秒，给足四秒。每秒看一次，取半秒是为了不受定时抖动影响。
    public static let stallLimit: TimeInterval = 3.5
    public static let idleLimit: TimeInterval = 20
    /// 卡住时很可能哪里都没声音，所以试两次就算了，十来秒内让音乐回来。
    public static let maxRebuilds = 2
    public static let rebuildSpan: TimeInterval = 60

    private var lastCycles: UInt64?
    private var stalledSince: TimeInterval?
    private var idleSince: TimeInterval?
    private var rebuilds: [TimeInterval] = []

    public init() {}

    /// - Parameters:
    ///   - isPlaying: 系统认为音乐 App 正在出声。
    ///   - cycles: 通道至今处理过多少批声音，只增不减；重建后可以从 0 开始。
    public mutating func tick(isPlaying: Bool, cycles: UInt64, now: TimeInterval) -> Action {
        let isMoving = lastCycles.map { cycles != $0 } ?? true
        lastCycles = cycles

        if isPlaying {
            idleSince = nil
            guard !isMoving else {
                stalledSince = nil
                return .none
            }
            let since = stalledSince ?? now
            stalledSince = since
            guard now - since >= Self.stallLimit else { return .none }
            stalledSince = nil
            rebuilds.removeAll { now - $0 >= Self.rebuildSpan }
            guard rebuilds.count < Self.maxRebuilds else { return .giveUp }
            rebuilds.append(now)
            lastCycles = 0
            stalledSince = now
            return .rebuild
        }

        stalledSince = nil
        guard isMoving else {
            idleSince = nil
            return .none
        }
        let since = idleSince ?? now
        idleSince = since
        guard now - since >= Self.idleLimit else { return .none }
        idleSince = nil
        lastCycles = nil
        return .rearm
    }

    public mutating func reset() {
        self = Supervisor()
    }
}

/// 发现“看起来正常，其实接到的全是静音”。
///
/// 没有录音权限时系统不报错，只给一串 0，而音乐原来的声音又被我们关掉了，
/// 结果就是哪里都没声音。查得到权限时用不上它；查不到时靠它兜底。
public struct CaptureHealth: Sendable {
    public static let silenceLimit: TimeInterval = 8

    public private(set) var hasHeardAudio: Bool
    private var silentSince: TimeInterval?

    public init(hasHeardAudio: Bool = false) {
        self.hasHeardAudio = hasHeardAudio
    }

    /// 返回 `true` 表示很可能没有权限，应当停止分流。
    ///
    /// 只要成功接到过一次声音就不再怀疑：很多播放器暂停后还会输出一阵静音。
    public mutating func tick(isPlaying: Bool, peak: Float, now: TimeInterval) -> Bool {
        if peak > 0 { hasHeardAudio = true }
        guard !hasHeardAudio, isPlaying else {
            silentSince = nil
            return false
        }
        let since = silentSince ?? now
        silentSince = since
        return now - since >= Self.silenceLimit
    }
}
