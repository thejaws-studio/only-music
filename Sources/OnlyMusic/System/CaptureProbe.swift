#if APP_STORE
import AudioToolbox
import AVFoundation
import CoreAudio
import os

/// 只用公开的接口，试出有没有“系统录音”权限。App Store 版用。
///
/// 没有权限时系统不报错，只给一串静音，和“没在放音乐”分不出来。
/// 所以自己放一个小到听不见的声音，再接自己的声音来听：听到了就是有权限。
/// 从没问过用户时，接的这一下会让系统弹出授权窗口。
final class CaptureProbe: @unchecked Sendable {
    /// 约 -94 分贝，任何喇叭都放不出能听见的动静，但足够和真正的静音区分开。
    private static let loudness: Float = 0.00002

    private let engine = AVAudioEngine()
    private let peak = OSAllocatedUnfairLock(initialState: Float(0))
    private let queue = DispatchQueue(label: "app.onlymusic.probe")
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?

    /// 听到过自己放的声音。
    var hasHeard: Bool { peak.withLock { $0 } > Self.loudness / 10 }

    /// 开始放、开始听。返回哪一步没成功，都成功就是 `nil`。只进记录，不翻译。
    func start() -> String? {
        let format = engine.outputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "没有能放声音的设备" }
        var phase = 0.0
        let step = 2 * Double.pi * 1000 / format.sampleRate
        let source = AVAudioSourceNode(format: format) { _, _, frames, buffers in
            let channels = UnsafeMutableAudioBufferListPointer(buffers)
            for frame in 0 ..< Int(frames) {
                let sample = Float(sin(phase)) * Self.loudness
                phase += step
                for channel in channels { channel.mData?.assumingMemoryBound(to: Float.self)[frame] = sample }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { return "放不出声音：\(error.localizedDescription)" }

        guard let me = Self.myProcess() else { return "系统里还没有这个 App 的声音" }
        let description = CATapDescription(stereoMixdownOfProcesses: [me])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var status = AudioHardwareCreateProcessTap(description, &tap)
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
        engine.stop()
    }

    private static func myProcess() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
#endif
