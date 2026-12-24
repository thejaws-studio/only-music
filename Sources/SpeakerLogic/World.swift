import Foundation

/// 一台能出声或能录音的设备。只保留做决定要用的信息。
public struct Device: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case builtIn
        case bluetooth
        /// 软件虚拟出来的声卡。除非用户本来就在用它，否则不会主动切过去。
        case virtual
        case other
    }

    public var uid: String
    public var name: String
    public var kind: Kind

    public init(uid: String, name: String, kind: Kind) {
        self.uid = uid
        self.name = name
        self.kind = kind
    }
}

/// 系统是否允许我们接管别的 App 的声音。
public enum CapturePermission: Equatable, Sendable {
    case granted
    case denied
    /// 还没问过用户。
    case notAsked
    /// 查不到（系统接口变了）。照常工作，靠 `CaptureHealth` 发现问题。
    case unknown
}

/// 某一刻系统里的声音设备状态。
public struct World: Equatable, Sendable {
    public var outputs: [Device]
    public var inputs: [Device]
    public var defaultOutputUID: String?
    /// 提示音走的设备，系统里和默认输出是分开的一项。
    public var alertOutputUID: String?
    public var defaultInputUID: String?
    public var permission: CapturePermission

    public init(
        outputs: [Device],
        inputs: [Device] = [],
        defaultOutputUID: String?,
        alertOutputUID: String? = nil,
        defaultInputUID: String? = nil,
        permission: CapturePermission = .granted
    ) {
        self.outputs = outputs
        self.inputs = inputs
        self.defaultOutputUID = defaultOutputUID
        self.alertOutputUID = alertOutputUID
        self.defaultInputUID = defaultInputUID
        self.permission = permission
    }
}

/// 两个 UID 是不是同一台机器。
///
/// 蓝牙设备的喇叭和麦克风在 macOS 里是两个设备，UID 只差结尾，
/// 例如 `AA-BB-CC-DD-EE-FF:output` 和 `AA-BB-CC-DD-EE-FF:input`。
public func isSameHardware(_ a: String, _ b: String) -> Bool {
    a == b || hardwareID(a) == hardwareID(b)
}

private func hardwareID(_ uid: String) -> String {
    for suffix in [":output", ":input"] where uid.lowercased().hasSuffix(suffix) {
        return String(uid.dropLast(suffix.count)).lowercased()
    }
    return uid.lowercased()
}
