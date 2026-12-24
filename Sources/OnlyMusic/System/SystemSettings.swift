import AppKit

/// 直接打开系统设置里要用到的那一页。
@MainActor
enum SystemSettings {
    static func openBluetooth() {
        open("com.apple.BluetoothSettings")
    }

    /// “录屏与系统录音”，里面有“仅系统录音”的开关。
    static func openAudioCapture() {
        open("com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")
    }

    private static func open(_ page: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(page)")!)
    }
}
