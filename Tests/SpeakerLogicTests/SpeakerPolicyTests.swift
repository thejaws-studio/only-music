import Testing
@testable import SpeakerLogic

private let speaker = "AA-BB-CC-DD-EE-FF:output"
private let speakerMic = "AA-BB-CC-DD-EE-FF:input"
private let mac = Device(uid: "BuiltInSpeakerDevice", name: "MacBook Pro扬声器", kind: .builtIn)
private let macMic = Device(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro麦克风", kind: .builtIn)
private let jbl = Device(uid: speaker, name: "JBL Flip 6", kind: .bluetooth)
private let jblMic = Device(uid: speakerMic, name: "JBL Flip 6", kind: .bluetooth)
private let airPods = Device(uid: "11-22-33-44-55-66:output", name: "AirPods", kind: .bluetooth)
private let blackHole = Device(uid: "BlackHole2ch_UID", name: "BlackHole 2ch", kind: .virtual)
private let goal = Goal(isOn: true, speakerUID: speaker)

/// 一台假的 Mac：执行 `Plan`，并像真系统一样在音箱连上时自动切过去。
private struct FakeMac {
    var world = World(outputs: [mac], inputs: [macMic], defaultOutputUID: mac.uid,
                      alertOutputUID: mac.uid, defaultInputUID: macMic.uid)
    var policy = SpeakerPolicy()
    var goal = Goal(isOn: true, speakerUID: speaker)
    var now = 100.0
    var musicSpeaker: String?
    var outputMoves = 0
    /// 提示音是否像真系统那样跟着默认输出走。
    var alertFollowsOutput = true

    @discardableResult
    mutating func evaluate() -> Plan {
        let plan = policy.evaluate(world, goal: goal, now: now)
        apply(plan)
        return plan
    }

    mutating func apply(_ plan: Plan) {
        musicSpeaker = plan.musicSpeakerUID
        if let uid = plan.setDefaultOutputUID {
            outputMoves += 1
            setOutput(uid)
        }
        if let uid = plan.setAlertOutputUID { world.alertOutputUID = uid }
        if let uid = plan.setDefaultInputUID { world.defaultInputUID = uid }
    }

    mutating func setOutput(_ uid: String) {
        world.defaultOutputUID = uid
        if alertFollowsOutput { world.alertOutputUID = uid }
    }

    mutating func connectSpeaker(withMic: Bool = false) {
        world.outputs.append(jbl)
        if withMic { world.inputs.append(jblMic) }
        policy.devicesChanged(at: now)
        evaluate()
        now += 0.3
        setOutput(speaker)
        if withMic { world.defaultInputUID = speakerMic }
        evaluate()
    }

    mutating func disconnectSpeaker() {
        world.outputs.removeAll { $0.uid == speaker }
        world.inputs.removeAll { $0.uid == speakerMic }
        if world.defaultOutputUID == speaker { setOutput(mac.uid) }
        if world.defaultInputUID == speakerMic { world.defaultInputUID = macMic.uid }
        policy.devicesChanged(at: now)
        evaluate()
    }
}

@Suite("音箱策略")
struct SpeakerPolicyTests {
    @Test("关着、没选音箱、音箱没连上时，什么都不动")
    func idleStates() {
        var policy = SpeakerPolicy()
        let world = World(outputs: [mac], defaultOutputUID: mac.uid)
        let plan1 = policy.evaluate(world, goal: Goal(isOn: false, speakerUID: speaker), now: 0)
        #expect(plan1 == Plan(status: .off))
        let plan2 = policy.evaluate(world, goal: Goal(isOn: true, speakerUID: nil), now: 0)
        #expect(plan2 == Plan(status: .needsSpeaker))
        let plan3 = policy.evaluate(world, goal: goal, now: 0)
        #expect(plan3 == Plan(status: .waitingForSpeaker))
    }

    @Test("音箱连上：音乐去音箱，系统自动切走的输出切回 Mac 喇叭")
    func connecting() {
        var fake = FakeMac()
        fake.evaluate()
        fake.connectSpeaker()
        #expect(fake.world.defaultOutputUID == mac.uid)
        #expect(fake.musicSpeaker == speaker)
        #expect(fake.outputMoves == 1)

        fake.now += 5
        let plan4 = fake.evaluate()
        #expect(plan4 == Plan(status: .active, musicSpeakerUID: speaker))
    }

    @Test("启动时音箱已经是默认输出，也要接管")
    func alreadyDefaultAtLaunch() {
        var fake = FakeMac()
        fake.world.outputs = [jbl, mac]
        fake.setOutput(speaker)
        fake.policy.userAskedToStart(at: fake.now)
        let plan = fake.evaluate()
        #expect(plan.status == .active)
        #expect(plan.setDefaultOutputUID == mac.uid)
    }

    @Test("用户自己选了音箱：尊重，不抢；切走后自动恢复")
    func manualChoice() {
        var fake = FakeMac()
        fake.connectSpeaker()
        fake.now += 60
        fake.setOutput(speaker)
        let plan5 = fake.evaluate()
        #expect(plan5.status == .pausedByUser)
        #expect(fake.world.defaultOutputUID == speaker)
        #expect(fake.musicSpeaker == nil)

        // 暂停期间插了别的设备，也不能趁机抢回来。
        fake.world.outputs.append(airPods)
        fake.policy.devicesChanged(at: fake.now)
        let plan6 = fake.evaluate()
        #expect(plan6.status == .pausedByUser)

        fake.setOutput(mac.uid)
        let plan7 = fake.evaluate()
        #expect(plan7.status == .active)
        #expect(fake.musicSpeaker == speaker)
    }

    @Test("暂停后点恢复，马上重新接管")
    func resumeButton() {
        var fake = FakeMac()
        fake.connectSpeaker()
        fake.now += 60
        fake.setOutput(speaker)
        fake.evaluate()
        fake.policy.userAskedToStart(at: fake.now)
        let plan8 = fake.evaluate()
        #expect(plan8.status == .active)
        #expect(fake.world.defaultOutputUID == mac.uid)
    }

    @Test("暂停后音箱断开再连上，重新接管")
    func pauseEndsOnReconnect() {
        var fake = FakeMac()
        fake.connectSpeaker()
        fake.now += 60
        fake.setOutput(speaker)
        fake.evaluate()
        fake.disconnectSpeaker()
        fake.now += 60
        fake.connectSpeaker()
        #expect(fake.world.defaultOutputUID == mac.uid)
        #expect(fake.musicSpeaker == speaker)
    }

    @Test("戴着 AirPods 时，其他声音留在 AirPods；摘掉后回 Mac 喇叭，不会漏进音箱")
    func airPodsComeAndGo() {
        var fake = FakeMac()
        fake.world.outputs = [mac, airPods]
        fake.setOutput(airPods.uid)
        fake.evaluate()
        fake.connectSpeaker()
        #expect(fake.world.defaultOutputUID == airPods.uid)

        fake.now += 300
        fake.world.outputs.removeAll { $0 == airPods }
        fake.setOutput(speaker)
        fake.policy.devicesChanged(at: fake.now)
        fake.evaluate()
        #expect(fake.world.defaultOutputUID == mac.uid)
        #expect(fake.musicSpeaker == speaker)
    }

    @Test("有别的软件一直抢，几次后停手")
    func conflict() {
        var fake = FakeMac()
        fake.connectSpeaker()
        var last = Plan(status: .active)
        for _ in 0 ..< 10 {
            fake.now += 0.5
            fake.setOutput(speaker)
            last = fake.evaluate()
        }
        #expect(last.status == .pausedByConflict)
        #expect(fake.outputMoves == SpeakerPolicy.conflictLimit)
        #expect(fake.musicSpeaker == nil)
    }

    @Test("没有录音权限：不分流，也不动系统输出")
    func withoutPermission() {
        for permission in [CapturePermission.denied, .notAsked] {
            var fake = FakeMac()
            fake.world.permission = permission
            fake.connectSpeaker()
            let plan9 = fake.evaluate()
            #expect(plan9 == Plan(status: .needsPermission))
            #expect(fake.world.defaultOutputUID == speaker)
        }
    }

    @Test("查不到权限状态时照常工作")
    func unknownPermission() {
        var fake = FakeMac()
        fake.world.permission = .unknown
        fake.connectSpeaker()
        #expect(fake.world.defaultOutputUID == mac.uid)
        #expect(fake.musicSpeaker == speaker)
    }

    @Test("没有别的设备能出声时如实说，不乱切")
    func nothingElseToUse() {
        var policy = SpeakerPolicy()
        policy.userAskedToStart(at: 0)
        let world = World(outputs: [jbl, blackHole], defaultOutputUID: speaker)
        let plan10 = policy.evaluate(world, goal: goal, now: 0)
        #expect(plan10 == Plan(status: .noOtherOutput))
    }

    @Test("虚拟声卡不会被主动选中，但用户本来在用就留着")
    func virtualDevices() {
        var policy = SpeakerPolicy()
        policy.userAskedToStart(at: 0)
        let onSpeaker = World(outputs: [blackHole, jbl, mac], defaultOutputUID: speaker)
        let plan11 = policy.evaluate(onSpeaker, goal: goal, now: 0)
        #expect(plan11.setDefaultOutputUID == mac.uid)

        var second = SpeakerPolicy()
        second.userAskedToStart(at: 0)
        _ = second.evaluate(World(outputs: [blackHole, jbl, mac], defaultOutputUID: blackHole.uid), goal: goal, now: 0)
        let plan12 = second.evaluate(onSpeaker, goal: goal, now: 1)
        #expect(plan12.setDefaultOutputUID == blackHole.uid)
    }

    @Test("提示音自己跟过来就不动它；没跟过来才改，而且只改一次")
    func alertSounds() {
        var following = FakeMac()
        following.connectSpeaker()
        following.now += 2
        let plan13 = following.evaluate()
        #expect(plan13.setAlertOutputUID == nil)

        var stuck = FakeMac()
        stuck.alertFollowsOutput = false
        stuck.connectSpeaker()
        stuck.world.alertOutputUID = speaker
        let early = stuck.evaluate()
        #expect(early.setAlertOutputUID == nil)
        #expect((early.recheckAfter ?? 0) > 0)
        stuck.now += 1.5
        let plan14 = stuck.evaluate()
        #expect(plan14.setAlertOutputUID == mac.uid)
        let plan15 = stuck.evaluate()
        #expect(plan15.setAlertOutputUID == nil)
    }

    @Test("音箱自带麦克风：录音设备也切回 Mac；用户手动选的不动")
    func microphone() {
        var fake = FakeMac()
        fake.evaluate()
        fake.connectSpeaker(withMic: true)
        #expect(fake.world.defaultInputUID == macMic.uid)

        fake.now += 60
        fake.world.defaultInputUID = speakerMic
        let plan = fake.evaluate()
        #expect(plan.setDefaultInputUID == nil)
        #expect(plan.status == .active)
    }

    @Test("没有别的麦克风时不动录音设备")
    func onlySpeakerMicrophone() {
        var fake = FakeMac()
        fake.world.inputs = []
        fake.world.defaultInputUID = nil
        fake.connectSpeaker(withMic: true)
        #expect(fake.world.defaultInputUID == speakerMic)
        #expect(fake.world.defaultOutputUID == mac.uid)
    }

    @Test("关掉开关：我们改过的都还原")
    func stoppingRestores() {
        var fake = FakeMac()
        fake.evaluate()
        fake.connectSpeaker(withMic: true)
        let plan = fake.policy.planForStopping(fake.world)
        #expect(plan.setDefaultOutputUID == speaker)
        #expect(plan.setDefaultInputUID == speakerMic)
        #expect(plan.musicSpeakerUID == nil)
        let plan16 = fake.policy.planForStopping(fake.world)
        #expect(plan16 == Plan(status: .off))
    }

    @Test("换音箱后关掉，不会把其他声音切回旧音箱")
    func stoppingAfterChangingSpeaker() {
        let sonos = Device(uid: "99-88-77-66-55-44:output", name: "另一台音箱", kind: .bluetooth)
        var fake = FakeMac()
        fake.world.outputs = [mac, sonos]
        fake.evaluate()
        fake.connectSpeaker()
        fake.policy.speakerChanged()
        fake.goal.speakerUID = sonos.uid
        fake.policy.userAskedToStart(at: fake.now)
        let plan = fake.evaluate()
        #expect(plan.musicSpeakerUID == sonos.uid)
        #expect(fake.world.defaultOutputUID == mac.uid)
        let stop = fake.policy.planForStopping(fake.world)
        #expect(stop == Plan(status: .off))
    }

    @Test("用户后来自己改过的设置，关掉时不碰")
    func stoppingRespectsLaterChoice() {
        var fake = FakeMac()
        fake.world.outputs = [mac, airPods]
        fake.evaluate()
        fake.connectSpeaker()
        fake.now += 60
        fake.setOutput(airPods.uid)
        fake.evaluate()
        let plan17 = fake.policy.planForStopping(fake.world)
        #expect(plan17.setDefaultOutputUID == nil)
    }

    @Test("音箱已经断开时关掉，不会切到不存在的设备")
    func stoppingAfterDisconnect() {
        var fake = FakeMac()
        fake.connectSpeaker()
        fake.disconnectSpeaker()
        let plan18 = fake.policy.planForStopping(fake.world)
        #expect(plan18 == Plan(status: .off))
    }

    @Test("认得出同一台蓝牙设备的喇叭和麦克风")
    func hardwareMatching() {
        #expect(isSameHardware(speaker, speakerMic))
        #expect(isSameHardware("aa-bb-cc-dd-ee-ff:Output", speakerMic))
        #expect(!isSameHardware(speaker, airPods.uid))
        #expect(!isSameHardware("BuiltInSpeakerDevice", "BuiltInMicrophoneDevice"))
        #expect(isSameHardware("USB:1", "USB:1"))
    }

    /// 随机折腾一万步，检查几条在任何情况下都必须成立的规矩。
    @Test("随机事件下始终守规矩", arguments: 1 ... 40)
    func randomEvents(seed: UInt64) {
        var random = SplitMix(state: seed)
        var fake = FakeMac()
        fake.alertFollowsOutput = random.next() % 2 == 0
        var userChoseSpeaker = false

        for _ in 0 ..< 250 {
            fake.now += Double(random.next() % 200) / 10
            let connected = fake.world.outputs.contains(jbl)
            switch random.next() % 7 {
            case 0 where !connected:
                fake.connectSpeaker(withMic: random.next() % 2 == 0)
                userChoseSpeaker = false
            case 1 where connected:
                fake.disconnectSpeaker()
                userChoseSpeaker = false
            case 2 where connected:
                fake.now += SpeakerPolicy.autoSwitchWindow + 1
                fake.setOutput(speaker)
                userChoseSpeaker = fake.world.permission == .granted
            case 3:
                fake.setOutput(mac.uid)
                userChoseSpeaker = false
            case 4:
                fake.world.permission = random.next() % 4 == 0 ? .denied : .granted
                if fake.world.permission == .denied { userChoseSpeaker = false }
            case 5:
                fake.policy.userAskedToStart(at: fake.now)
                userChoseSpeaker = false
            default:
                break
            }

            let before = fake.world
            let plan = fake.evaluate()

            // 1. 平时绝不会主动把输出切到音箱。
            #expect(plan.setDefaultOutputUID != speaker)
            #expect(plan.setAlertOutputUID != speaker)
            // 2. 没在分流时，不改任何系统设置。
            if plan.status != .active {
                #expect(plan == Plan(status: plan.status))
                #expect(fake.world == before)
            }
            // 3. 说在分流，就真的分开了：音乐去音箱，其他声音不在音箱。
            if plan.status == .active {
                #expect(plan.musicSpeakerUID == speaker)
                #expect(fake.world.defaultOutputUID != speaker)
            }
            // 4. 用户自己选了音箱，就不能抢。
            if userChoseSpeaker {
                #expect(plan.setDefaultOutputUID == nil)
            }
        }
    }
}

private struct SplitMix {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
