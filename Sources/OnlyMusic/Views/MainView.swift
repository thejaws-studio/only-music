import SwiftUI

/// 主窗口：左边选页面，右边看内容。
struct MainView: View {
    let model: AppModel
    let mainWindow: MainWindow

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: selection) { page in
                Label(page.title, systemImage: page.symbol)
            }
            .navigationSplitViewColumnWidth(180)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch mainWindow.page {
                case .home: HomePage(model: model)
                case .guide: GuidePage(model: model, mainWindow: mainWindow)
                case .settings: SettingsPage(model: model)
                case .help: HelpPage(model: model, mainWindow: mainWindow)
                }
            }
            .navigationTitle(mainWindow.page.title)
        }
        .frame(minWidth: 700, minHeight: 480)
        .onAppear { model.viewAppeared() }
        .onDisappear { model.viewDisappeared() }
    }

    private var selection: Binding<Page?> {
        Binding(get: { mainWindow.page }, set: { if let page = $0 { mainWindow.page = page } })
    }
}
