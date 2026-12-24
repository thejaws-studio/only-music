import AudioSplitEngine
import CoreAudio
import SpeakerLogic

/// 在系统的声音设备和 `SpeakerLogic` 的简化描述之间转换。
@MainActor
enum SystemAudio {
    struct Snapshot {
        var devices: [AudioDeviceInfo]
        var world: World
    }

    static func snapshot(permission: CapturePermission) -> Snapshot {
        // 分流用的聚合设备只有本进程看得到，不算真设备。
        let devices = ((try? DeviceStore.allDevices()) ?? []).filter {
            !AudioSplitIdentifiers.isAudioSplitAggregate(uid: $0.uid)
        }
        func uid(_ objectID: AudioObjectID?) -> String? {
            guard let objectID else { return nil }
            return devices.first { $0.objectID == objectID }?.uid
        }
        let world = World(
            outputs: devices.filter(\.canOutput).map(\.logicDevice),
            inputs: devices.filter(\.canInput).map(\.logicDevice),
            defaultOutputUID: uid(try? DeviceStore.defaultOutputDeviceID()),
            alertOutputUID: uid(try? DeviceStore.defaultSystemOutputDeviceID()),
            defaultInputUID: uid(try? DeviceStore.defaultInputDeviceID()),
            permission: permission
        )
        return Snapshot(devices: devices, world: world)
    }

    static func setAlertOutput(uid: String) throws {
        guard let device = try DeviceStore.device(withUID: uid) else { return }
        try AudioObjects.setValue(
            AudioObjects.system,
            AudioObjects.address(kAudioHardwarePropertyDefaultSystemOutputDevice),
            to: device.objectID,
            operation: "set alert output device"
        )
    }
}

extension AudioDeviceInfo {
    var logicDevice: Device {
        let kind: Device.Kind = switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: .virtual
        default: .other
        }
        return Device(uid: uid, name: name, kind: kind)
    }
}
