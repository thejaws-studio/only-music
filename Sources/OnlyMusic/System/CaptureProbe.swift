#if APP_STORE
import CoreAudio
import Foundation
import os

/// 只用公开的接口，试出有没有“系统录音”权限。App Store 版用。
///
/// 没有权限时系统不报错，只给一串静音，和“没在放音乐”分不出来。
/// 所以自己放一个小到听不见的声音，再接自己的声音来听：听到了就是有权限。
/// 从没问过用户时，接的这一下会让系统弹出授权窗口。
final class CaptureProbe: @unchecked Sendable {
    /// 约 -94 分贝，任何喇叭都放不出能听见的动静，但足够和真正的静音区分开。
    private static let loudness: Float = 0.00002

    private let peak = OSAllocatedUnfairLock(initialState: Float(0))
    private let queue = DispatchQueue(label: "app.onlymusic.probe", qos: .userInitiated)
    private var output = AudioObjectID(kAudioObjectUnknown)
    private var player: AudioDeviceIOProcID?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?

    /// 听到过自己放的声音。
    var hasHeard: Bool { peak.withLock { $0 } > Self.loudness / 10 }

    /// 开始放、开始听。返回哪一步没成功，都成功就是 `nil`。只进记录，不翻译。
    func start() -> String? {
        guard let speaker: AudioObjectID = Self.read(kAudioHardwarePropertyDefaultOutputDevice), speaker != kAudioObjectUnknown
        else { return "没有能放声音的设备" }
        output = speaker
        var phase = 0.0
        var status = AudioDeviceCreateIOProcIDWithBlock(&player, output, queue) { _, _, _, buffers, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { continue }
                let channels = Int(buffer.mNumberChannels)
                for frame in 0 ..< Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels {
                    let sample = Float(sin(phase)) * Self.loudness
                    phase += 0.13
                    for channel in 0 ..< channels { data[frame * channels + channel] = sample }
                }
            }
        }
        guard status == noErr else { return "放不出声音：\(status)" }
        leaveInputAlone()
        status = AudioDeviceStart(output, player)
        guard status == noErr else { return "放不出声音：\(status)" }

        // 刚开始放时，系统要过一会儿才把我们列进“在放声音的 App”。
        var me: AudioObjectID?
        for _ in 0 ..< 20 where me == nil {
            me = Self.read(kAudioHardwarePropertyTranslatePIDToProcessObject, about: getpid())
            if me == kAudioObjectUnknown { me = nil }
            if me == nil { usleep(25000) }
        }
        guard let me else { return "系统里还没有这个 App 的声音" }
        let description = CATapDescription(stereoMixdownOfProcesses: [me])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { return "接不了声音：\(status)" }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "OnlyMusic Permission Check",
            kAudioAggregateDeviceUIDKey: "app.onlymusic.probe.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        status = AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device)
        guard status == noErr else { return "建不了通道：\(status)" }
        status = AudioDeviceCreateIOProcIDWithBlock(&callback, device, queue) { [peak] _, input, _, _, _ in
            var found: Float = 0
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for index in 0 ..< Int(buffer.mDataByteSize) / MemoryLayout<Float>.size { found = max(found, abs(data[index])) }
            }
            let loudest = found
            peak.withLock { $0 = max($0, loudest) }
        }
        guard status == noErr else { return "听不了通道：\(status)" }
        status = AudioDeviceStart(device, callback)
        return status == noErr ? nil : "通道开不了：\(status)"
    }

    func stop() {
        if let callback {
            AudioDeviceStop(device, callback)
            AudioDeviceDestroyIOProcID(device, callback)
        }
        callback = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        if let player {
            AudioDeviceStop(output, player)
            AudioDeviceDestroyIOProcID(output, player)
        }
        player = nil
    }

    /// 有的设备又能放又能录，打开它时系统会连录音口一起打开，算成在用麦克风。我们只放不录，所以关掉。
    private func leaveInputAlone() {
        guard let player else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(output, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioHardwareIOProcStreamUsage>.size
        else { return }
        let memory = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment
        )
        defer { memory.deallocate() }
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: Int(size))
        let usage = memory.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        usage.pointee.mIOProc = unsafeBitCast(player, to: UnsafeMutableRawPointer.self)
        guard AudioObjectGetPropertyData(output, &address, 0, nil, &size, memory) == noErr else { return }
        // 结构体末尾是一串开关，每个录音口一个，全部关掉。
        let switches = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        for index in 0 ..< Int(usage.pointee.mNumberStreams) {
            memory.storeBytes(of: 0, toByteOffset: switches + index * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        AudioObjectSetPropertyData(output, &address, 0, nil, size, memory)
    }

    /// 读系统的一项音频属性；`about` 是要问的对象。
    private static func read(_ selector: AudioObjectPropertySelector, about subject: pid_t? = nil) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = subject ?? 0
        var answer = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            subject == nil ? 0 : UInt32(MemoryLayout<pid_t>.size), &pid, &size, &answer
        )
        return status == noErr ? answer : nil
    }
}
#endif
