import Testing
@testable import SpeakerLogic

@Suite("快速上手")
struct GuideTests {
    private let fresh = GuideProgress(
        isSpeakerConnected: false, isSpeakerChosen: false, isOn: false, permission: .notAsked, hasHeardMusic: false
    )

    @Test("一步一步往下走，每步都按真实状态打勾")
    func walkthrough() {
        var progress = fresh
        #expect(progress.current == .connect)
        progress.isSpeakerConnected = true
        #expect(progress.current == .choose)
        progress.isSpeakerChosen = true
        #expect(progress.current == .allow)
        progress.isOn = true
        #expect(progress.current == .allow)
        progress.permission = .granted
        #expect(progress.current == .listen)
        progress.hasHeardMusic = true
        #expect(progress.current == nil)
    }

    @Test("用户点了不允许，停在这一步")
    func denied() {
        var progress = fresh
        progress.isSpeakerConnected = true
        progress.isSpeakerChosen = true
        progress.isOn = true
        progress.permission = .denied
        #expect(progress.current == .allow)
        // 以前放成功过也不算数，现在放不出来。
        progress.hasHeardMusic = true
        #expect(!progress.isDone(.listen))
    }

    @Test("查不到权限时不拦着，让用户放歌试")
    func unknownPermission() {
        var progress = fresh
        progress.isSpeakerConnected = true
        progress.isSpeakerChosen = true
        progress.isOn = true
        progress.permission = .unknown
        #expect(progress.current == .listen)
    }

    @Test("做完以后音箱断开，回到第一步，其他步仍然打着勾")
    func speakerGone() {
        var progress = GuideProgress(
            isSpeakerConnected: true, isSpeakerChosen: true, isOn: true, permission: .granted, hasHeardMusic: true
        )
        progress.isSpeakerConnected = false
        #expect(progress.current == .connect)
        #expect(progress.isDone(.listen))
    }
}
