import Foundation
import SpeakerLogic

struct MusicApp: Identifiable, Hashable {
    var bundleID: String
    var name: String
    var isOn: Bool

    var id: String { bundleID }

    /// 默认走音箱的播放器。没装的不会显示，也不影响使用。
    static let presets = [
        MusicApp(bundleID: "com.apple.Music", name: "Apple Music", isOn: true),
        MusicApp(bundleID: "com.spotify.client", name: "Spotify", isOn: true),
        MusicApp(bundleID: "com.netease.163music", name: "网易云音乐", isOn: true),
        MusicApp(bundleID: "com.tencent.QQMusicMac", name: "QQ音乐", isOn: true),
    ]

    var isPreset: Bool { Self.presets.contains { $0.bundleID == bundleID } }

    /// 界面上显示的名字。预设的按当前语言，其他的用添加时的名字。
    var title: String {
        switch bundleID {
        case "com.netease.163music": String(localized: "网易云音乐")
        case "com.tencent.QQMusicMac": String(localized: "QQ音乐")
        default: name
        }
    }
}

/// 存在 UserDefaults 里的设置。
struct Preferences {
    var isOn = false
    var speakerUID: String?
    var speakerName: String?
    var musicApps = MusicApp.presets
    #if !APP_STORE
    var volumeKeys = VolumeKeysMode.mac
    #endif

    private static let store = UserDefaults.standard

    static func load() -> Preferences {
        var preferences = Preferences()
        preferences.isOn = store.bool(forKey: "isOn")
        preferences.speakerUID = store.string(forKey: "speakerUID")
        preferences.speakerName = store.string(forKey: "speakerName")
        #if !APP_STORE
        preferences.volumeKeys = store.string(forKey: "volumeKeys").flatMap(VolumeKeysMode.init(rawValue:)) ?? .mac
        #endif
        if let saved = store.array(forKey: "musicApps") as? [[String: Any]] {
            let apps = saved.compactMap { item -> MusicApp? in
                guard let bundleID = item["id"] as? String else { return nil }
                return MusicApp(
                    bundleID: bundleID,
                    name: item["name"] as? String ?? bundleID,
                    isOn: item["on"] as? Bool ?? true
                )
            }
            // 以后新版本多带的播放器，老用户也能看到。
            let known = Set(apps.map(\.bundleID))
            preferences.musicApps = apps + MusicApp.presets.filter { !known.contains($0.bundleID) }
        }
        return preferences
    }

    func save() {
        Self.store.set(isOn, forKey: "isOn")
        Self.store.set(speakerUID, forKey: "speakerUID")
        Self.store.set(speakerName, forKey: "speakerName")
        #if !APP_STORE
        Self.store.set(volumeKeys.rawValue, forKey: "volumeKeys")
        #endif
        Self.store.set(
            musicApps.map { ["id": $0.bundleID, "name": $0.name, "on": $0.isOn] as [String: Any] },
            forKey: "musicApps"
        )
    }

    /// 成功接到过一次声音就记下来，之后不再怀疑权限。换版本要重新确认，
    /// 因为没有正式签名的 App 更新后，系统会把它当成新 App 重新要权限。
    static var hasHeardAudio: Bool {
        get { store.string(forKey: "heardAudioVersion") == AppInfo.version }
        set { store.set(newValue ? AppInfo.version : nil, forKey: "heardAudioVersion") }
    }
}

enum AppInfo {
    /// 跟随语言：中文是“只放音乐”，英文是 OnlyMusic。
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "OnlyMusic"
    static let bundleID = Bundle.main.bundleIdentifier ?? "app.onlymusic"
    /// 没拖进“应用程序”就打开时，macOS 会让它从临时位置运行，退出后那个位置就没了。
    static let isInTemporaryPlace = Bundle.main.bundlePath.contains("/AppTranslocation/")
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
}
