import AppKit

/// 界面语言。默认跟随系统，也可以只给这个 App 单独选。
enum Language: String, CaseIterable, Identifiable {
    case system = ""
    case chinese = "zh-Hans"
    case english = "en"

    var id: Self { self }

    /// 每种语言都用它自己的文字写，看不懂当前界面的人也能找到。
    var title: String {
        switch self {
        case .system: String(localized: "跟随系统")
        case .chinese: "简体中文" // 不翻译
        case .english: "English"
        }
    }

    /// macOS 用这一项决定 App 的语言，启动时读一次，所以改完要重新打开才生效。
    private static let key = "AppleLanguages"

    static var chosen: Language {
        get {
            let own = UserDefaults.standard.persistentDomain(forName: AppInfo.bundleID)?[key] as? [String]
            guard let code = own?.first else { return .system }
            return allCases.first { $0 != .system && code.hasPrefix($0.rawValue) } ?? .system
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: key)
            }
        }
    }
}

#if !APP_STORE // 沙盒里不能另起程序来重新打开自己
/// 退出再打开，回到指定的页面。
@MainActor
func relaunch(at page: Page) {
    let helper = Process()
    helper.executableURL = URL(filePath: "/bin/sh")
    // 等这一份退出后再打开，否则系统只会把正在运行的切到前面。
    helper.arguments = [
        "-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; open "$1" --args -page "$2""#,
        String(getpid()), Bundle.main.bundlePath, page.rawValue,
    ]
    do {
        try helper.run()
        NSApp.terminate(nil)
    } catch {
        Log.write("重新打开失败：\(error)")
    }
}
#endif
