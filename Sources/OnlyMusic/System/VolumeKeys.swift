#if !APP_STORE // App Store 版不带音量键
import AppKit
import os

/// 接管键盘上的音量键。
///
/// 只登记“系统按键”这一类事件（音量、亮度、播放），收不到用户打的字。
/// 系统要求有“辅助功能”权限才能这样做，没有就建不起来。
///
/// 每次按键，系统都要等我们答复才继续。主线程接音箱时可能要忙上一两秒，
/// 所以答复放在单独的线程上，不让整台 Mac 的按键跟着卡住。
final class VolumeKeys: @unchecked Sendable {
    /// 编号来自系统头文件 IOKit/hidsystem/ev_keymap.h。
    enum Key: Int {
        case up = 0, down = 1, mute = 7
    }

    private static let systemKeyEvent: UInt32 = 14
    private static let mediaKeySubtype: Int16 = 8

    private let onPress: @MainActor (_ key: Key, _ isFine: Bool) -> Void
    private let takesOverNow = OSAllocatedUnfairLock(initialState: false)
    /// 按下时接管了的键，松开时也要接管，免得系统收到半个按键。只在答复按键的线程上用。
    private var held: Set<Key> = []
    @MainActor private var tap: CFMachPort?
    @MainActor private var source: CFRunLoopSource?

    @MainActor init(onPress: @escaping @MainActor (_ key: Key, _ isFine: Bool) -> Void) {
        self.onPress = onPress
    }

    /// `true`：音量键归我们，系统不再去调 Mac 的音量。`false`：原样放行。
    var takesOver: Bool {
        get { takesOverNow.withLock { $0 } }
        set { takesOverNow.withLock { $0 = newValue } }
    }

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// 请用户在系统设置里打开“辅助功能”权限。
    ///
    /// 从没有正式签名的旧版（0.3.0 以前）更新后，系统设置里旧的开关还亮着，其实已经不算数，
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
    @MainActor func start() -> Bool {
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
                return keys.takes(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(Self.runLoop, source, .commonModes)
        self.tap = tap
        self.source = source
        return true
    }

    @MainActor func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(Self.runLoop, source, .commonModes)
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
    }

    /// 在答复按键的线程上运行，要快。返回 `true` 表示这个按键归我们。
    private func takes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard type.rawValue == Self.systemKeyEvent,
              let press = NSEvent(cgEvent: event),
              press.subtype.rawValue == Self.mediaKeySubtype,
              let key = Key(rawValue: (press.data1 & 0xFFFF_0000) >> 16)
        else { return false }

        let wasHeld = held.remove(key) != nil
        let isDown = (press.data1 & 0xFF00) >> 8 == 0x0A
        guard isDown else { return wasHeld }

        let modifiers = press.modifierFlags.intersection([.shift, .option])
        // 只按着 ⌥ 是“打开声音设置”，留给系统。
        guard takesOver, modifiers != .option else { return false }
        held.insert(key)
        let isFine = modifiers == [.shift, .option]
        Task { @MainActor in onPress(key, isFine) }
        return true
    }

    /// 答复按键的线程。第一次用到时才开，之后一直留着。
    private static let runLoop: CFRunLoop = {
        let isReady = DispatchSemaphore(value: 0)
        var runLoop: CFRunLoop?
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            // 没有东西可等的 run loop 会马上结束，放一个空端口占位。
            RunLoop.current.add(NSMachPort(), forMode: .common)
            isReady.signal()
            CFRunLoopRun()
        }
        thread.name = "volume keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        isReady.wait()
        return runLoop!
    }()
}
#endif
