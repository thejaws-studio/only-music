import AppKit
import AudioSplitEngine
import AVFoundation
import CoreAudio
import Foundation

// 自动测试用的小工具，不随 App 发布。
//
//   audio-check devices                       列出设备
//   audio-check default-output [UID]          查看或设置系统输出
//   audio-check sample-rate <UID> <Hz>        改一台设备的采样率
//   audio-check volume <UID> [0…1]            查看或设置一台设备的音量，静音时后面多一个 muted
//   audio-check press <volume-up|volume-down|mute>   像键盘那样按一下音量键
//   audio-check menu-panel <bundle ID> <次数>   反复点菜单栏图标，数面板开了几次、关了几次
//   audio-check permission-changed            通知各 App“辅助功能”权限变了，系统设置里改完也会这样通知
//   audio-check tone <Hz> [先静几秒]           一直放一个音，直到被结束；收到 SIGUSR1 就暂停或继续
//   audio-check helper-tone <Hz>              自己不出声，让包里的附属程序来放，不少播放器和浏览器就是这样
//   audio-check listen <秒> <文件> <UID>...    同时听几台设备，写出每 50 毫秒里各个音有多响

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("audio-check: \(message)\n".utf8))
    exit(1)
}

/// 像人一样反复点菜单栏图标，数面板真的开了几次、关了几次。
func togglePanel(of bundleID: String, times: Int) -> (opened: Int, closed: Int) {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    else { fail("没在运行：\(bundleID)") }
    guard AXIsProcessTrusted() else { fail("测试工具没有“辅助功能”权限，点不到菜单栏图标") }

    func attribute<T>(_ element: AXUIElement, _ name: String, as: T.Type) -> T? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value as? T
    }
    func icon() -> AXUIElement? {
        attribute(AXUIElementCreateApplication(app.processIdentifier), "AXExtrasMenuBar", as: AXUIElement.self)
            .flatMap { attribute($0, "AXChildren", as: [AXUIElement].self)?.first }
    }
    func click() {
        guard let icon = icon(),
              let position = attribute(icon, "AXPosition", as: AXValue.self),
              let size = attribute(icon, "AXSize", as: AXValue.self)
        else { return }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(position, .cgPoint, &origin)
        AXValueGetValue(size, .cgSize, &extent)
        let center = CGPoint(x: origin.x + extent.width / 2, y: origin.y + extent.height / 2)
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: center, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
    /// 面板宽 320，主窗口比它宽得多。
    func isOpen() -> Bool {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            let bounds = window[kCGWindowBounds as String] as? [String: Any]
            return window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier
                && bounds?["Width"] as? Double == 320
        }
    }

    /// 等面板变成想要的样子，最多三秒。之后再停一下，让动画放完。
    func becomes(open: Bool) -> Bool {
        for _ in 0 ..< 30 {
            if isOpen() == open {
                Thread.sleep(forTimeInterval: 0.3)
                return true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    var opened = 0, closed = 0
    for _ in 0 ..< times where !app.isTerminated {
        click()
        if becomes(open: true) { opened += 1 }
        click()
        if becomes(open: false) { closed += 1 }
    }
    // 旁白和自动化工具不用鼠标，直接“按下”图标。macOS 26 上只有这样点才崩溃过；
    // macOS 27 上这样点没有反应，所以只看崩不崩，不数开关。
    for _ in 0 ..< times where !app.isTerminated {
        if let icon = icon() { AXUIElementPerformAction(icon, kAXPressAction as CFString) }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return (opened, closed)
}

/// 测试用到的两个音：一个扮演音乐，一个扮演微信。
let probeFrequencies: [Double] = [440, 1000]

// MARK: - 放音

/// 像普通 App 那样跟着系统默认输出走。
/// `silence`：先放这么多秒静音，像开头很安静的歌，或者还在缓冲的播放器。
func playTone(_ frequency: Double, silence: Double = 0) throws -> Never {
    let rate = 48000
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(Int(frequency)).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate))!
    buffer.frameLength = AVAudioFrameCount(rate)
    for channel in 0 ..< 2 {
        for frame in 0 ..< rate {
            // 1 秒里正好是整数个周期，循环时没有接缝。
            buffer.floatChannelData![channel][frame] =
                0.25 * Float(sin(2 * Double.pi * frequency * Double(frame) / Double(rate)))
        }
    }
    // 文件要先关上，里面的内容才完整。
    try autoreleasepool {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        try file.write(from: buffer)
    }
    let player = try AVAudioPlayer(contentsOf: url)
    player.numberOfLoops = -1
    player.volume = silence > 0 ? 0 : 1
    guard player.play() else { fail("放不出声音") }
    DispatchQueue.main.asyncAfter(deadline: .now() + silence) { player.volume = 1 }
    signal(SIGUSR1, SIG_IGN)
    let toggle = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    toggle.setEventHandler { if player.isPlaying { player.pause() } else { player.play() } }
    toggle.resume()
    withExtendedLifetime((player, toggle)) { RunLoop.main.run() }
    exit(0)
}

// MARK: - 听音

final class Recorder {
    let device: AudioDeviceInfo
    private var samples: [Float]
    private var count = 0
    private var startedAt: Double = 0
    private var procID: AudioDeviceIOProcID?

    init(device: AudioDeviceInfo, seconds: Double) {
        self.device = device
        samples = [Float](repeating: 0, count: Int(device.nominalSampleRate * (seconds + 1)))
    }

    func start() {
        let queue = DispatchQueue(label: "listen.\(device.uid)", qos: .userInteractive)
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, device.objectID, queue) { [self] _, input, _, _, _ in
            if startedAt == 0 { startedAt = Date().timeIntervalSince1970 }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, let data = first.mData else { return }
            let channels = max(Int(first.mNumberChannels), 1)
            let values = data.assumingMemoryBound(to: Float.self)
            for frame in 0 ..< Int(first.mDataByteSize) / 4 / channels where count < samples.count {
                samples[count] = values[frame * channels]
                count += 1
            }
        }
        guard status == noErr, let procID else { fail("听不了 \(device.name)：\(status)") }
        guard AudioDeviceStart(device.objectID, procID) == noErr else { fail("启动不了 \(device.name)") }
    }

    func stop() {
        guard let procID else { return }
        AudioDeviceStop(device.objectID, procID)
        AudioDeviceDestroyIOProcID(device.objectID, procID)
    }

    /// 某个频率在一段声音里的振幅（Goertzel 算法）。
    private func amplitude(of frequency: Double, in block: ArraySlice<Float>) -> Double {
        let coefficient = 2 * cos(2 * Double.pi * frequency / device.nominalSampleRate)
        var (previous, beforePrevious) = (0.0, 0.0)
        for sample in block {
            let current = Double(sample) + coefficient * previous - beforePrevious
            (beforePrevious, previous) = (previous, current)
        }
        let power = previous * previous + beforePrevious * beforePrevious - coefficient * previous * beforePrevious
        return 2 * max(power, 0).squareRoot() / Double(block.count)
    }

    func report() -> [String: Any] {
        let length = Int(device.nominalSampleRate / 20)
        let blocks = stride(from: 0, to: max(count - length, 0), by: length).map { start -> [Double] in
            let block = samples[start ..< start + length]
            return [startedAt + Double(start) / device.nominalSampleRate]
                + probeFrequencies.map { amplitude(of: $0, in: block) }
        }
        return ["name": device.name, "rate": device.nominalSampleRate, "frames": count, "blocks": blocks]
    }
}

// MARK: - 入口

@MainActor
func run() throws {
    switch arguments.first {
    case "devices":
        for device in try DeviceStore.allDevices() {
            let ports = "\(device.inputChannelCount) 入 \(device.outputChannelCount) 出"
            print("\(device.uid)\t\(device.name)\t\(device.transportDescription)\t\(ports)")
        }

    case "default-output":
        if arguments.count > 1 { try DeviceStore.setDefaultOutputDevice(uid: arguments[1]) }
        let current = try DeviceStore.defaultOutputDeviceID().flatMap { DeviceStore.info(for: $0) }
        print(current?.uid ?? "none")

    case "sample-rate":
        guard arguments.count > 2, let rate = Double(arguments[2]),
              let device = try DeviceStore.device(withUID: arguments[1])
        else { fail("用法：sample-rate <UID> <Hz>") }
        try AudioObjects.setValue(
            device.objectID,
            AudioObjects.address(kAudioDevicePropertyNominalSampleRate),
            to: rate,
            operation: "set sample rate"
        )

    case "volume":
        guard arguments.count > 1, let device = try DeviceStore.device(withUID: arguments[1])
        else { fail("用法：volume <UID> [0…1]") }
        if arguments.count > 2, let volume = Float(arguments[2]) { try DeviceStore.setVolume(volume, of: device) }
        let isMuted = DeviceStore.isMuted(of: device) == true
        print(String(format: "%.4f", DeviceStore.volume(of: device) ?? -1) + (isMuted ? " muted" : ""))

    case "press":
        let keys = ["volume-up": 0, "volume-down": 1, "mute": 7]
        guard arguments.count > 1, let key = keys[arguments[1]] else { fail("用法：press <volume-up|volume-down|mute>") }
        for state in [0x0A, 0x0B] { // 按下、松开
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state) << 8),
                timestamp: 0, windowNumber: 0, context: nil,
                subtype: 8, data1: key << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.03)
        }

    case "menu-panel":
        guard arguments.count > 2, let times = Int(arguments[2]) else { fail("用法：menu-panel <bundle ID> <次数>") }
        let (opened, closed) = togglePanel(of: arguments[1], times: times)
        print("\(opened) \(closed)")

    case "permission-changed":
        DistributedNotificationCenter.default().postNotificationName(
            .init("com.apple.accessibility.api"), object: nil, userInfo: nil, deliverImmediately: true
        )
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))

    case "helper-tone":
        let helper = Process()
        helper.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Frameworks/Helper.app/Contents/MacOS/tone")
        helper.arguments = ["tone"] + arguments.dropFirst()
        try helper.run()
        helper.waitUntilExit()

    case "tone":
        guard arguments.count > 1, let frequency = Double(arguments[1]) else { fail("用法：tone <Hz> [先静几秒]") }
        try playTone(frequency, silence: arguments.count > 2 ? Double(arguments[2]) ?? 0 : 0)

    case "listen":
        guard arguments.count > 3, let seconds = Double(arguments[1]) else { fail("用法：listen <秒> <文件> <UID>...") }
        let recorders = try arguments[3...].map { uid -> Recorder in
            guard let device = try DeviceStore.device(withUID: uid) else { fail("没有设备 \(uid)") }
            return Recorder(device: device, seconds: seconds)
        }
        recorders.forEach { $0.start() }
        Thread.sleep(forTimeInterval: seconds)
        recorders.forEach { $0.stop() }
        let report = Dictionary(uniqueKeysWithValues: recorders.map { ($0.device.uid, $0.report()) })
        try JSONSerialization.data(withJSONObject: report).write(to: URL(fileURLWithPath: arguments[2]))

    default:
        fail("用法：devices | default-output [UID] | sample-rate <UID> <Hz> | volume <UID> [0…1] | press <键> | menu-panel <bundle ID> <次数> | permission-changed | tone <Hz> | helper-tone <Hz> | listen <秒> <文件> <UID>...")
    }
}

do { try MainActor.assumeIsolated { try run() } } catch { fail(String(describing: error)) }
