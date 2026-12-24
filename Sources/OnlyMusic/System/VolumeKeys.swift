import AppKit

/// 接管键盘上的音量键。
///
/// 只登记“系统按键”这一类事件（音量、亮度、播放），收不到用户打的字。
/// 系统要求有“辅助功能”权限才能这样做，没有就建不起来。
@MainActor
final class VolumeKeys {
    /// 编号来自系统头文件 IOKit/hidsystem/ev_keymap.h。
    enum Key: Int {
        case up = 0, down = 1, mute = 7
    }

    private static let systemKeyEvent: UInt32 = 14
    private static let mediaKeySubtype: Int16 = 8

    /// 返回 `true` 表示已经处理，系统就不会再去调 Mac 的音量。
    private let handle: (_ key: Key, _ isFine: Bool) -> Bool
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// 按下时接管了的键，松开时也要接管，免得系统收到半个按键。
    private var held: Set<Key> = []

    init(handle: @escaping (_ key: Key, _ isFine: Bool) -> Bool) {
        self.handle = handle
    }

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// 请用户在系统设置里打开“辅助功能”权限。
    ///
    /// 没有正式签名的 App 更新后，系统设置里旧的开关还亮着，其实已经不算数，
    /// 用户怎么点都没反应。所以先清掉旧的记录，再重新申请。
    static func askForPermission() {
        let reset = Process()
        reset.executableURL = URL(filePath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", AppInfo.bundleID]
        reset.standardOutput = nil
        reset.terminationHandler = { _ in
            Task { @MainActor in
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            }
        }
        do { try reset.run() } catch { reset.terminationHandler?(reset) }
    }

    /// 开始接管。已经在接管时顺便检查一下：系统嫌慢时会悄悄停掉它。
    func start() -> Bool {
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: 1 << Self.systemKeyEvent,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let keys = Unmanaged<VolumeKeys>.fromOpaque(context).takeUnretainedValue()
                let isHandled = MainActor.assumeIsolated { keys.receive(type, event) }
                return isHandled ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        held = []
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == Self.systemKeyEvent,
              let press = NSEvent(cgEvent: event),
              press.subtype.rawValue == Self.mediaKeySubtype,
              let key = Key(rawValue: (press.data1 & 0xFFFF_0000) >> 16)
        else { return false }

        let isDown = (press.data1 & 0xFF00) >> 8 == 0x0A
        guard isDown else { return held.remove(key) != nil }

        let modifiers = press.modifierFlags.intersection([.shift, .option])
        // 只按着 ⌥ 是“打开声音设置”，留给系统。
        guard modifiers != .option, handle(key, modifiers == [.shift, .option]) else { return false }
        held.insert(key)
        return true
    }
}
