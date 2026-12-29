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
/// 这时系统不报错，只给一串 0，而音乐原来的声音又被我们关掉了，结果就是哪里都没声音。
/// 有两种原因：没有录音权限，或者通道坏了，要整个拆掉重建才好。
/// 反正正静着，拆掉重建也听不出来。
public struct CaptureHealth: Sendable {
    public enum Verdict: Equatable, Sendable {
        case fine
        /// 通道可能坏了，拆掉重建。
        case rebuild
        /// 从没接到过声音，很可能没有权限。应当停止分流。
        case neverHeard
    }

    /// 刚开始放就一直静音：macOS 26 上播放器重新打开时，偶尔会接上一个没有声音的通道。
    /// 歌曲开头也可能本来就静，或者播放器在等网络，所以留一点余地。
    public static let silentStartLimit: TimeInterval = 2.5
    /// 放着放着静音了：多半只是暂停。很多播放器暂停后还会输出几秒静音。
    public static let silenceLimit: TimeInterval = 7.5
    /// 从静音开始算起，到这些时刻各重建一次。都试过就不再折腾。
    /// 重建出来的通道偶尔也没有声音，所以开头试得勤一点：本来就是静音，重建时听不出来。
    private static let startSchedule = [silentStartLimit, 6, 12, 40]
    private static let pauseSchedule = [silenceLimit, 37.5]
    /// 刚重建完，系统会有一小会儿认为没在放，这不算停下。
    private static let settling: TimeInterval = 3

    public private(set) var hasHeardAudio: Bool
    /// 这次播放以来听到过声音。
    private var hasHeardThisTime = false
    private var silentSince: TimeInterval?
    private var rebuilds = 0
    private var lastRebuild = -TimeInterval.infinity

    public init(hasHeardAudio: Bool = false) {
        self.hasHeardAudio = hasHeardAudio
    }

    /// 接上了新的通道。旧通道里听到过声音，不能说明新的也是好的。
    /// 因为静音而重建出来的不算，那还是同一次静音。
    public mutating func connected(now: TimeInterval) {
        if now - lastRebuild >= Self.settling { startOver(hasHeard: false) }
    }

    public mutating func tick(isPlaying: Bool, peak: Float, now: TimeInterval) -> Verdict {
        guard isPlaying else {
            if now - lastRebuild >= Self.settling { startOver(hasHeard: false) }
            return .fine
        }
        guard peak <= 0 else {
            hasHeardAudio = true
            startOver(hasHeard: true)
            return .fine
        }
        let since = silentSince ?? now
        silentSince = since
        let silence = now - since
        if !hasHeardAudio, silence >= Self.silenceLimit { return .neverHeard }

        let schedule = hasHeardThisTime ? Self.pauseSchedule : Self.startSchedule
        guard rebuilds < schedule.count, silence >= schedule[rebuilds] else { return .fine }
        rebuilds += 1
        lastRebuild = now
        return .rebuild
    }

    private mutating func startOver(hasHeard: Bool) {
        hasHeardThisTime = hasHeard
        silentSince = nil
        rebuilds = 0
    }
}
