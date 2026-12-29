import AppKit
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        #if !APP_STORE
        CaptureAccess.answerAndExitIfAsked()
        #endif
        OnlyMusicApp.main()
    }
}

struct OnlyMusicApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(model: .shared)
        } label: {
            MenuBarIcon(model: .shared)
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { MainWindow.shared.show(.settings) }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Button("快速上手") { MainWindow.shared.show(.guide) }
                Button("遇到问题") { MainWindow.shared.show(.help) }
            }
        }
    }
}

private struct MenuBarIcon: View {
    let model: AppModel

    var body: some View {
        Image(systemName: model.menuBarSymbol)
            .accessibilityLabel(AppInfo.name)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var terminationSignal: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        DockIcon.apply()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 开机自动启动时不弹窗口，安静地待在后台。这个标记只有在这里才读得到。
        let isLoginLaunch = wasLaunchedAtLogin
        guard replaceOtherCopies() else { return NSApp.terminate(nil) }
        quitWhenAsked()
        quitCleanlyWhenTerminated()
        AppModel.shared.start()
        if !isLoginLaunch { MainWindow.shared.showAtLaunch() }
    }

    /// 点程序坞图标，或再双击一次 App。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainWindow.shared.show()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppModel.shared.becameActive()
    }

    /// 关掉窗口只是收起来，音乐照样走音箱。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutDown()
    }

    private var wasLaunchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// 两份同时运行会抢同一个 App 的声音，结果谁都放不出来。所以后打开的接手，
    /// 更新版本时也就不用先手动退出旧的。返回 `false` 表示没能接手，自己应该退出。
    private func replaceOtherCopies() -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.bundleID)
            .filter { $0.processIdentifier != getpid() }
        guard !others.isEmpty else { return true }
        Log.write("请正在运行的另一份退出")
        // 沙盒里的 App 不能直接关掉别的程序，只能请它自己退出。
        DistributedNotificationCenter.default().postNotificationName(Self.makeWay, object: String(getpid()), deliverImmediately: true)
        others.forEach { $0.terminate() }
        let deadline = Date(timeIntervalSinceNow: 5)
        while others.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        guard let stubborn = others.first(where: { !$0.isTerminated && kill($0.processIdentifier, 0) == 0 }) else { return true }
        Log.write("另一份没有退出，让它继续")
        stubborn.activate()
        return false
    }

    private static let makeWay = Notification.Name("app.onlymusic.makeWay")

    /// 又打开了一份时，让给它。
    private func quitWhenAsked() {
        DistributedNotificationCenter.default().addObserver(forName: Self.makeWay, object: nil, queue: .main) { notification in
            guard notification.object as? String != String(getpid()) else { return }
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
    }

    /// 被 `kill` 或系统结束时也走正常退出流程，把系统设置还原。
    private func quitCleanlyWhenTerminated() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        terminationSignal = source
    }
}
