#if APP_STORE
import CoreFoundation
import Foundation
import SpeakerLogic

/// 查询和申请“系统录音”权限，App Store 版。
///
/// 苹果没有公开的查询接口，商店又只许用公开的，所以靠 `CaptureProbe` 实际试一次。
/// 每次新建通道都会重新认权限，用户在系统设置里改了，下一次就能试出来，不用重开 App。
enum CaptureAccess {
    /// 上次试出来的结果，下次打开 App 时先照它做，再马上重新试一次。
    private static let key = "audioCaptureAnswer"

    @MainActor private static var answer: CapturePermission = {
        switch UserDefaults.standard.string(forKey: key) {
        case "granted": .granted
        case "denied": .denied
        default: .notAsked
        }
    }()

    @MainActor static func current() -> CapturePermission { answer }

    /// 重新试一次。从没问过用户时不试，因为一试系统就会弹窗。
    @MainActor static func refresh(_ completion: @escaping @MainActor () -> Void) {
        guard answer != .notAsked else { return completion() }
        listen(for: oneTry, completion)
    }

    /// 试一次。从没问过用户时，系统会弹出授权窗口，等用户选完。
    ///
    /// 用户选了“不允许”，系统不会告诉我们，和还没选分不出来，所以等一会儿没有声音就当作没允许。
    /// 之后用户再去选“允许”也来得及：`AppModel` 会隔一会儿再试。
    @MainActor static func request(_ completion: @escaping @MainActor () -> Void) {
        listen(for: answer == .notAsked ? 20 : oneTry, completion)
    }

    /// 有权限时，一般几百毫秒就能听到自己。
    private static let oneTry: TimeInterval = 1.5

    @MainActor private static func listen(for seconds: TimeInterval, _ completion: @escaping @MainActor () -> Void) {
        Task.detached(priority: .userInitiated) {
            let deadline = Date(timeIntervalSinceNow: seconds)
            var problem: String?
            var hasHeard = false
            // 通道建好时没有权限，之后再允许也还是静音，所以隔一会儿就新建一个。
            repeat {
                let probe = CaptureProbe()
                problem = probe.start()
                let end = Date(timeIntervalSinceNow: oneTry)
                while problem == nil, !probe.hasHeard, Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
                hasHeard = probe.hasHeard
                probe.stop()
            } while problem == nil && !hasHeard && Date() < deadline
            await MainActor.run { [problem, hasHeard] in
                if let problem {
                    // 没试成，不能说明有没有权限，保持原来的判断。
                    Log.write("试不出录音权限：\(problem)")
                } else {
                    answer = hasHeard ? .granted : .denied
                    UserDefaults.standard.set(hasHeard ? "granted" : "denied", forKey: key)
                }
                completion()
            }
        }
    }
}
#else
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

    /// 另起进程问到的答案，比本进程记住的新。
    @MainActor private static var latest: CapturePermission?

    @MainActor static func current() -> CapturePermission { latest ?? remembered() }

    private static func remembered() -> CapturePermission {
        guard let preflight = preflightFunction else { return .unknown }
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .notAsked
        }
    }

    // MARK: - 问到最新的答案

    private static let askOnlyArgument = "--ask-permission"
    private static let grantedStatus: Int32 = 10
    private static let deniedStatus: Int32 = 11

    /// 系统会让每个进程一直记着第一次问到的答案：用户后来在系统设置里打开或关掉，
    /// 已经在运行的进程怎么问都是旧的。所以另起一个自己，问一句就退出。
    @MainActor static func refresh(_ completion: @escaping @MainActor () -> Void) {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [askOnlyArgument]
        process.terminationHandler = { process in
            let status = process.terminationStatus
            Task { @MainActor in
                if status == grantedStatus { latest = .granted }
                if status == deniedStatus { latest = .denied }
                completion()
            }
        }
        do { try process.run() } catch { completion() }
    }

    /// 被 `refresh` 启动的那一份：用退出码回答，不显示任何界面。
    static func answerAndExitIfAsked() {
        guard CommandLine.arguments.contains(askOnlyArgument) else { return }
        exit(remembered() == .granted ? grantedStatus : deniedStatus)
    }

    // MARK: - 申请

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
}
#endif
