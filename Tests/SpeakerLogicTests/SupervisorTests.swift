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

    /// 每秒看一次，返回有动作的时刻。
    private func verdicts(_ seconds: Int, _ health: inout CaptureHealth, from start: Int = 0,
                          state: (Int) -> (isPlaying: Bool, peak: Float)) -> [(Int, CaptureHealth.Verdict)] {
        (start ..< start + seconds).compactMap { second in
            let (isPlaying, peak) = state(second)
            let verdict = health.tick(isPlaying: isPlaying, peak: peak, now: Double(second))
            return verdict == .fine ? nil : (second, verdict)
        }
    }

    @Test("从没接到过声音又一直在放，判断为没权限")
    func silentCapture() {
        var health = CaptureHealth()
        let found = verdicts(9, &health) { _ in (true, 0) }
        #expect(found.map(\.0) == [3, 6, 8])
        #expect(found.map(\.1) == [.rebuild, .rebuild, .neverHeard])
        #expect(!health.hasHeardAudio)
    }

    @Test("一开始放就是静音，两三秒内就重建")
    func silentFromTheStart() {
        var health = CaptureHealth(hasHeardAudio: true)
        #expect(verdicts(20, &health) { second in (true, second < 4 ? 0 : 0.2) }.map(\.0) == [3])
        // 停下再放，又从头静音，也一样快。
        #expect(verdicts(20, &health, from: 20) { second in (second > 25, second < 30 ? 0 : 0.2) }.map(\.0) == [29])
    }

    @Test("歌曲开头的静音不算")
    func quietIntro() {
        var health = CaptureHealth(hasHeardAudio: true)
        #expect(verdicts(60, &health) { second in (second % 20 != 0, second % 20 < 4 ? 0 : 0.2) }.isEmpty)
    }

    @Test("播放器退出重开，接上的新通道没有声音，也一样快")
    func silentAfterReopening() {
        var health = CaptureHealth()
        #expect(verdicts(10, &health) { _ in (true, 0.2) }.isEmpty)
        // 播放器退出后通道就拆掉了，重开之前不会有人来看。
        health.connected(now: 12)
        #expect(verdicts(10, &health, from: 12) { _ in (true, 0) }.map(\.0) == [15, 18])
    }

    @Test("一直静音的播放器，重建四次就不再折腾；自己重建的不重新算")
    func silentForever() {
        var health = CaptureHealth(hasHeardAudio: true)
        var rebuilds: [Int] = []
        for second in 0 ..< 600 {
            // 重建后的那一秒，系统常常认为没在放。
            let isPlaying = rebuilds.last != second - 1
            guard health.tick(isPlaying: isPlaying, peak: 0, now: Double(second)) == .rebuild else { continue }
            rebuilds.append(second)
            health.connected(now: Double(second))
        }
        #expect(rebuilds == [3, 6, 12, 40])
    }

    @Test("放着放着变成静音，重建两次，之后不再折腾")
    func goesSilent() {
        var health = CaptureHealth()
        let found = verdicts(600, &health) { second in (true, second < 10 ? 0.2 : 0) }
        #expect(found.map(\.0) == [18, 48])
        #expect(found.allSatisfy { $0.1 == .rebuild })
    }

    @Test("又听到声音之后，下次静音重新算")
    func recovers() {
        var health = CaptureHealth()
        let found = verdicts(200, &health) { second in (true, second % 100 < 80 ? 0.2 : 0) }
        #expect(found.map(\.0) == [88, 188])
    }

    @Test("暂停后几秒内关掉输出的播放器，不用重建")
    func ordinaryPause() {
        var health = CaptureHealth()
        let found = verdicts(300, &health) { second in
            let phase = second % 60
            return (phase < 37, phase < 30 ? 0.2 : 0)
        }
        #expect(found.isEmpty)
    }

    @Test("没在放音乐时不怀疑")
    func notPlaying() {
        var health = CaptureHealth()
        #expect(verdicts(100, &health) { _ in (false, 0) }.isEmpty)
    }
}
