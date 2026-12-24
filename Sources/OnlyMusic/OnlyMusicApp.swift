import AppKit
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        CaptureAccess.answerAndExitIfAsked()
        OnlyMusicApp.main()
    }
}

struct OnlyMusicApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: .shared)
        } label: {
            MenuBarIcon(model: .shared)
        }
        .menuBarExtraStyle(.window)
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
    private var window: NSWindow?
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 两份同时运行会抢同一个 App 的声音，结果谁都放不出来。
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.bundleID)
        guard copies.count <= 1 else {
            NSApp.terminate(nil)
            return
        }
        quitCleanlyWhenTerminated()
        AppModel.shared.start()
        // 只有菜单栏图标的 App，第一次打开容易让人以为没反应。
        if AppModel.shared.speakerUID == nil { showWindow() }
    }

    /// 图标被刘海挡住时，再双击一次 App 也能打开面板。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutDown()
    }

    private func showWindow() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: PanelView(model: .shared)))
        window.title = AppInfo.name
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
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
