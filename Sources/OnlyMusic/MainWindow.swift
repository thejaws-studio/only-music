import AppKit
import Observation
import SwiftUI

/// 主窗口里的四页。
enum Page: String, CaseIterable, Identifiable {
    case home, guide, settings, help

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .home: "主页"
        case .guide: "快速上手"
        case .settings: "设置"
        case .help: "帮助"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .guide: "list.number"
        case .settings: "gearshape"
        case .help: "questionmark.circle"
        }
    }
}

/// 主窗口。关掉它不影响工作，随时可以从程序坞或菜单栏再打开。
@MainActor
@Observable
final class MainWindow {
    static let shared = MainWindow()

    var page = Page.home
    @ObservationIgnored private var window: NSWindow?

    func show(_ page: Page? = nil) {
        if let page { self.page = page }
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        Log.write("打开主窗口：\(self.page.rawValue)")
    }

    /// 刚打开 App 时看哪一页：没选过音箱的新用户先看快速上手。
    /// 启动参数 `-page settings` 可以指定，换语言后重新打开时用。
    func showAtLaunch() {
        let requested = UserDefaults.standard.string(forKey: "page").flatMap(Page.init(rawValue:))
        show(requested ?? (AppModel.shared.speakerUID == nil ? .guide : .home))
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: MainView(model: .shared, mainWindow: self))
        content.sceneBridgingOptions = .all
        let window = NSWindow(contentViewController: content)
        window.title = AppInfo.name
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 760, height: 580))
        window.center()
        window.setFrameAutosaveName("main")
        return window
    }
}

/// 程序坞图标。关掉后 App 只待在菜单栏。
@MainActor
enum DockIcon {
    static let key = "showsDockIcon"

    static var isShown: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func apply() {
        NSApp.setActivationPolicy(isShown ? .regular : .accessory)
    }
}
