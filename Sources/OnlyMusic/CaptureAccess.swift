import CoreFoundation
import Foundation
import SpeakerLogic

/// 查询和申请“系统录音”权限。
///
/// macOS 没有公开的查询接口。没有权限时，系统也不报错，只会给一串静音，
/// 所以这里用系统自己用的 TCC 函数，运行时查找。哪天苹果改了名字，
/// `current()` 会返回 `.unknown`，App 改靠 `CaptureHealth` 判断，不会崩。
enum CaptureAccess {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (
        CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void
    ) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString

    private static let preflightFunction = function("TCCAccessPreflight", as: Preflight.self)
    private static let requestFunction = function("TCCAccessRequest", as: Request.self)

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW),
              let symbol = dlsym(library, name)
        else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    static func current() -> CapturePermission {
        guard let preflight = preflightFunction else { return .unknown }
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .notAsked
        }
    }

    /// 弹出系统的授权窗口。用户选完后在主线程回调。
    static func request(_ completion: @escaping @MainActor () -> Void) {
        guard let request = requestFunction else {
            Task { @MainActor in completion() }
            return
        }
        request(service, nil) { _ in
            Task { @MainActor in completion() }
        }
    }

    static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"
    )!
}
