import Testing
@testable import SpeakerLogic

@Suite("运行监督")
struct SupervisorTests {
    /// 从 0 秒起每秒看一次，返回非 `.none` 的动作和发生的时刻。
    private func run(_ seconds: Int, _ supervisor: inout Supervisor, from start: Int = 0,
                     state: (Int) -> (isPlaying: Bool, cycles: UInt64)) -> [(Int, Supervisor.Action)] {
        (start ..< start + seconds).compactMap { second in
            let (isPlaying, cycles) = state(second)
            let action = supervisor.tick(isPlaying: isPlaying, cycles: cycles, now: Double(second))
            return action == .none ? nil : (second, action)
        }
    }

    @Test("正常放音乐时不插手")
    func healthy() {
        var supervisor = Supervisor()
        let actions = run(600, &supervisor) { (true, UInt64($0) * 90) }
        #expect(actions.isEmpty)
    }

    @Test("音乐在放但通道不动，4 秒后重建")
    func stalled() {
        var supervisor = Supervisor()
        let actions = run(10, &supervisor) { (true, $0 < 5 ? UInt64($0) : 4) }
        #expect(actions.first?.0 == 9)
        #expect(actions.first?.1 == .rebuild)
    }

    @Test("定时器有几毫秒抖动，反应时间也不变")
    func jitter() {
        for offset in [-0.004, 0.004] {
            var supervisor = Supervisor()
            let actions = (0 ..< 20).map { second in
                supervisor.tick(isPlaying: true, cycles: 0, now: Double(second) + (second % 2 == 0 ? offset : 0))
            }
            #expect(actions.firstIndex(of: .rebuild) == 5)
            #expect(actions.firstIndex(of: .giveUp) == 13)
        }
    }

    @Test("一直救不活就放弃，让音乐从默认设备出来")
    func givesUp() {
        var supervisor = Supervisor()
        let actions = run(40, &supervisor) { _ in (true, 0) }
        #expect(actions.prefix(3).map(\.1) == [.rebuild, .rebuild, .giveUp])
        #expect(actions[2].0 <= 13)
    }

    @Test("偶尔出一次问题不会累计到放弃")
    func occasionalStalls() {
        var supervisor = Supervisor()
        var actions: [Supervisor.Action] = []
        for round in 0 ..< 10 {
            let start = round * 100
            actions += run(100, &supervisor, from: start) { second in
                (true, second - start < 6 ? 1 : UInt64(second))
            }.map(\.1)
        }
        #expect(actions == Array(repeating: .rebuild, count: 10))
    }

    @Test("音乐停了 20 秒还在空转，歇下来")
    func idle() {
        var supervisor = Supervisor()
        let actions = run(60, &supervisor) { second in
            (second < 10, second < 30 ? UInt64(second) : 30)
        }
        #expect(actions.map(\.1) == [.rearm])
        #expect(actions.first?.0 == 30)
    }

    @Test("等音乐响的时候通道不动是正常的")
    func waiting() {
        var supervisor = Supervisor()
        let actions = run(300, &supervisor) { _ in (false, 0) }
        #expect(actions.isEmpty)
    }

    @Test("短暂停顿不会歇下来")
    func shortPause() {
        var supervisor = Supervisor()
        let actions = run(200, &supervisor) { second in (second % 15 != 0, UInt64(second)) }
        #expect(actions.isEmpty)
    }

    @Test("从没接到过声音又一直在放，判断为没权限")
    func silentCapture() {
        var health = CaptureHealth()
        let verdicts = (0 ..< 12).map { health.tick(isPlaying: true, peak: 0, now: Double($0)) }
        #expect(verdicts.firstIndex(of: true) == Int(CaptureHealth.silenceLimit))
        #expect(verdicts.last == true)
    }

    @Test("接到过声音之后，静音就是静音")
    func silenceAfterAudio() {
        var health = CaptureHealth()
        let first = health.tick(isPlaying: true, peak: 0.2, now: 0)
        #expect(!first)
        for second in 1 ..< 100 {
            let suspicious = health.tick(isPlaying: true, peak: 0, now: Double(second))
            #expect(!suspicious)
        }
        #expect(health.hasHeardAudio)
    }

    @Test("没在放音乐时不怀疑")
    func notPlaying() {
        var health = CaptureHealth()
        for second in 0 ..< 100 {
            let suspicious = health.tick(isPlaying: false, peak: 0, now: Double(second))
            #expect(!suspicious)
        }
    }
}
