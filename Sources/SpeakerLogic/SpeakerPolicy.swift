import Foundation

/// 用户想要的：开没开、哪台是音箱。
public struct Goal: Equatable, Sendable {
    public var isOn: Bool
    public var speakerUID: String?

    public init(isOn: Bool, speakerUID: String?) {
        self.isOn = isOn
        self.speakerUID = speakerUID
    }
}

public enum Status: Equatable, Sendable {
    case off
    case needsSpeaker
    case waitingForSpeaker
    case needsPermission
    /// 除了音箱没有别的设备能出声，分不开。
    case noOtherOutput
    /// 用户自己把系统输出切到了音箱，先不插手。
    case pausedByUser
    /// 有别的软件一直把输出切回音箱，不和它抢。
    case pausedByConflict
    case active
}

/// 接下来要做的事。为空的项表示不用动。
public struct Plan: Equatable, Sendable {
    public var status: Status
    /// 音乐 App 要送去的音箱；`nil` 表示不分流。先做这一步，再改系统输出，
    /// 这样音乐不会先跳回 Mac 喇叭再跳到音箱。
    public var musicSpeakerUID: String?
    public var setDefaultOutputUID: String?
    public var setAlertOutputUID: String?
    public var setDefaultInputUID: String?
    /// 过这么多秒再检查一次。
    public var recheckAfter: TimeInterval?

    public init(status: Status, musicSpeakerUID: String? = nil) {
        self.status = status
        self.musicSpeakerUID = musicSpeakerUID
    }
}

/// 决定音箱什么时候只放音乐。只做判断，不碰系统，所以能完整测试。
///
/// 难点是区分两种情况，它们在系统里看起来一模一样，都是“默认输出变成了音箱”：
/// - 音箱刚连上，macOS 自动切过去的。要切回来。
/// - 用户自己在控制中心选的。要尊重，不能抢。
///
/// 判断依据是时间：设备刚增减、刚唤醒、刚打开开关后的几秒内算自动，其余算手动。
public struct SpeakerPolicy: Sendable {
    /// 设备变动后多久内的切换算系统自动切的。
    public static let autoSwitchWindow: TimeInterval = 10
    /// `conflictSpan` 秒内切回去这么多次还被切走，就认定有别的软件在抢。
    public static let conflictLimit = 4
    public static let conflictSpan: TimeInterval = 15
    /// 改完默认输出后，等系统把提示音输出跟着改过去的时间。
    public static let settleDelay: TimeInterval = 1

    private enum Pause: Sendable { case user, conflict }
    private struct Move: Sendable { var from: String; var to: String }

    private var pause: Pause?
    private var lastOutputUID: String?
    private var lastInputUID: String?
    private var windowEndsAt: TimeInterval = -.infinity
    private var outputMoves: [TimeInterval] = []
    private var inputMoves: [TimeInterval] = []
    private var movedOutput: Move?
    private var movedAlert: Move?
    private var movedInput: Move?

    public init() {}

    /// 设备列表变了，或刚从睡眠唤醒。
    public mutating func devicesChanged(at now: TimeInterval) {
        windowEndsAt = now + Self.autoSwitchWindow
    }

    /// 换了一台音箱。之前替旧音箱做的改动不再还原，否则其他声音会跑到旧音箱去。
    public mutating func speakerChanged() {
        pause = nil
        forgetMoves()
    }

    /// 用户打开了开关、换了音箱，或点了“恢复”。
    public mutating func userAskedToStart(at now: TimeInterval) {
        pause = nil
        outputMoves = []
        inputMoves = []
        devicesChanged(at: now)
    }

    public mutating func evaluate(_ world: World, goal: Goal, now: TimeInterval) -> Plan {
        guard goal.isOn else { return Plan(status: .off) }
        guard let speaker = goal.speakerUID else { return Plan(status: .needsSpeaker) }

        remember(world, speaker: speaker)

        guard world.outputs.contains(where: { $0.uid == speaker }) else {
            // 音箱断开后一切从头来，下次连上重新接管。
            pause = nil
            forgetMoves()
            return Plan(status: .waitingForSpeaker)
        }

        // 没有权限就接不了音乐。这时去改系统输出只会让音乐也离开音箱，所以什么都不动。
        guard world.permission == .granted || world.permission == .unknown else {
            return Plan(status: .needsPermission)
        }

        if pause != nil, let current = world.defaultOutputUID, current != speaker {
            pause = nil
            outputMoves = []
        }
        switch pause {
        case .user: return Plan(status: .pausedByUser)
        case .conflict: return Plan(status: .pausedByConflict)
        case nil: break
        }

        var plan = Plan(status: .active, musicSpeakerUID: speaker)

        if world.defaultOutputUID == speaker {
            guard now <= windowEndsAt else {
                pause = .user
                forgetMoves()
                return Plan(status: .pausedByUser)
            }
            guard let target = otherOutput(in: world, speaker: speaker) else {
                return Plan(status: .noOtherOutput)
            }
            outputMoves.removeAll { now - $0 >= Self.conflictSpan }
            guard outputMoves.count < Self.conflictLimit else {
                pause = .conflict
                forgetMoves()
                return Plan(status: .pausedByConflict)
            }
            outputMoves.append(now)
            movedOutput = Move(from: speaker, to: target)
            plan.setDefaultOutputUID = target
            plan.recheckAfter = Self.settleDelay
        } else if world.alertOutputUID == speaker, let target = world.defaultOutputUID {
            // 提示音通常会自己跟着默认输出走。等它一会儿，真没跟过来再改，
            // 免得把用户的“跟随所选输出”改成固定某台设备。
            if let last = outputMoves.last, now - last < Self.settleDelay {
                plan.recheckAfter = Self.settleDelay - (now - last)
            } else {
                movedAlert = Move(from: speaker, to: target)
                plan.setAlertOutputUID = target
            }
        }

        // 用音箱的麦克风录音会让蓝牙退回通话音质，音乐会变得很难听。
        if let input = world.defaultInputUID,
           isSameHardware(input, speaker),
           now <= windowEndsAt,
           let target = otherInput(in: world, speaker: speaker) {
            inputMoves.removeAll { now - $0 >= Self.conflictSpan }
            if inputMoves.count < Self.conflictLimit {
                inputMoves.append(now)
                movedInput = Move(from: input, to: target)
                plan.setDefaultInputUID = target
            }
        }

        return plan
    }

    /// 关掉开关或退出时调用：把我们改过的设置还原，像没装过一样。
    /// 用户后来又自己改过的，不动。
    public mutating func planForStopping(_ world: World) -> Plan {
        var plan = Plan(status: .off)
        defer {
            pause = nil
            forgetMoves()
        }
        func isConnected(_ uid: String, in devices: [Device]) -> Bool {
            devices.contains { $0.uid == uid }
        }
        if let move = movedOutput, world.defaultOutputUID == move.to,
           isConnected(move.from, in: world.outputs) {
            plan.setDefaultOutputUID = move.from
        }
        if let move = movedAlert, world.alertOutputUID == move.to,
           isConnected(move.from, in: world.outputs) {
            plan.setAlertOutputUID = move.from
        }
        if let move = movedInput, world.defaultInputUID == move.to,
           isConnected(move.from, in: world.inputs) {
            plan.setDefaultInputUID = move.from
        }
        return plan
    }

    // MARK: - 选设备

    private mutating func remember(_ world: World, speaker: String) {
        if let output = world.defaultOutputUID, !isSameHardware(output, speaker) {
            lastOutputUID = output
        }
        if let input = world.defaultInputUID, !isSameHardware(input, speaker) {
            lastInputUID = input
        }
    }

    private func otherOutput(in world: World, speaker: String) -> String? {
        pick(from: world.outputs, speaker: speaker, last: lastOutputUID)
    }

    private func otherInput(in world: World, speaker: String) -> String? {
        pick(from: world.inputs, speaker: speaker, last: lastInputUID)
    }

    /// 先选刚才在用的，其次 Mac 自带的，再次任何真实设备。
    private func pick(from devices: [Device], speaker: String, last: String?) -> String? {
        let candidates = devices.filter { !isSameHardware($0.uid, speaker) }
        if let last, candidates.contains(where: { $0.uid == last }) { return last }
        return (candidates.first { $0.kind == .builtIn }
            ?? candidates.first { $0.kind != .virtual })?.uid
    }

    private mutating func forgetMoves() {
        movedOutput = nil
        movedAlert = nil
        movedInput = nil
        outputMoves = []
        inputMoves = []
    }
}
