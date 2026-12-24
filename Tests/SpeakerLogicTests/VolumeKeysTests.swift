import Testing
@testable import SpeakerLogic

@Suite("键盘音量键")
struct VolumeKeysTests {
    @Test("自动：放音乐时调音箱，停了就调 Mac")
    func automatic() {
        #expect(VolumeKeysMode.automatic.controlsSpeaker(isReady: true, isPlaying: true))
        #expect(!VolumeKeysMode.automatic.controlsSpeaker(isReady: true, isPlaying: false))
        #expect(!VolumeKeysMode.automatic.controlsSpeaker(isReady: false, isPlaying: true))
    }

    @Test("音箱没连上，或者暂停了，选了音箱也照常调 Mac")
    func speakerGone() {
        #expect(VolumeKeysMode.speaker.controlsSpeaker(isReady: true, isPlaying: false))
        #expect(!VolumeKeysMode.speaker.controlsSpeaker(isReady: false, isPlaying: false))
    }

    @Test("选了 Mac 就什么都不管")
    func mac() {
        #expect(!VolumeKeysMode.mac.controlsSpeaker(isReady: true, isPlaying: true))
    }

    /// 一台只有 `levels` 档的音箱：设什么都会被它取整。返回一路按到头经过的音量。
    private func walk(up: Bool, isFine: Bool = false, levels: Float, gap: Double) -> [Float] {
        var stepper = VolumeStepper()
        var current: Float = up ? 0 : 1
        var seen: [Float] = []
        for press in 0 ..< 200 {
            current = (stepper.press(up: up, isFine: isFine, current: current, now: Double(press) * gap) * levels)
                .rounded() / levels
            seen.append(current)
            if current == (up ? 1 : 0) { break }
        }
        return seen
    }

    @Test("从头到尾正好按 16 下，和 macOS 一样", arguments: [Float(127), 100, 64, 32, 30, 16])
    func sixteenSteps(levels: Float) {
        for up in [true, false] {
            // 一口气按，和每次都隔很久再按，都不能卡住。
            for gap in [0.1, 10] {
                let seen = walk(up: up, levels: levels, gap: gap)
                #expect(seen.last == (up ? 1 : 0), "\(levels) 档，隔 \(gap) 秒")
                #expect(seen.count == 16, "\(levels) 档，隔 \(gap) 秒，按了 \(seen.count) 下")
            }
        }
    }

    @Test("⇧⌥ 细调：一口气按 64 下走完，档位很粗的音箱也不卡", arguments: [Float(127), 30, 16])
    func fineSteps(levels: Float) {
        let seen = walk(up: true, isFine: true, levels: levels, gap: 0.1)
        #expect(seen.last == 1)
        #expect(seen.count <= 64)
    }

    @Test("到头了再按，停在头上")
    func limits() {
        var stepper = VolumeStepper()
        #expect(stepper.press(up: true, isFine: false, current: 1, now: 0) == 1)
        #expect(stepper.press(up: false, isFine: false, current: 0, now: 10) == 0)
    }

    @Test("中间用滑块拖过，从新的位置接着调")
    func draggedInBetween() {
        var stepper = VolumeStepper()
        _ = stepper.press(up: true, isFine: false, current: 0.5, now: 0)
        #expect(stepper.press(up: true, isFine: false, current: 0.25, now: 0.5) == 0.3125)
    }
}
