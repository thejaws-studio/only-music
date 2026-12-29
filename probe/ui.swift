// ui tree <bundle id> [只看包含的字]   ui press <bundle id> <按钮文字>...
import AppKit
import ApplicationServices
func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v }
func label(_ e: AXUIElement) -> String { ["AXTitle", "AXDescription", "AXValue"].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }.joined(separator: " / ") }
func walk(_ e: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
    if visit(e, depth) { return true }
    return depth < 30 && ((get(e, "AXChildren") as? [AXUIElement]) ?? []).contains { walk($0, depth + 1, visit) }
}
let a = CommandLine.arguments
if a[1] == "windows" || a.count > 2 {} else { exit(9) }
guard AXIsProcessTrusted() else { print("没有辅助功能权限"); exit(3) }
if a[1] == "windows" {  // 所有开着窗口的程序，用来找系统弹窗是谁弹的
    for app in NSWorkspace.shared.runningApplications where !["com.apple.finder", "com.apple.dock"].contains(app.bundleIdentifier ?? "") {
        guard let w = get(AXUIElementCreateApplication(app.processIdentifier), "AXWindows") as? [AXUIElement], !w.isEmpty else { continue }
        print("    \(app.bundleIdentifier ?? "?") \(app.localizedName ?? "")：\(w.map { label($0) })")
    }
    exit(0)
}
if a[1] == "login" {  // 像开机自动启动那样打开：带上系统给登录项的那个标记
    let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication, targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
    let c = NSWorkspace.OpenConfiguration(); c.appleEvent = event; c.createsNewApplicationInstance = true
    let done = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: URL(filePath: a[2]), configuration: c) { app, error in print("登录项方式打开：\(error.map { "\($0)" } ?? "成功")"); done.signal() }
    done.wait(); exit(0)
}
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: a[2])
if apps.isEmpty { print("没在运行：\(a[2])"); exit(2) }
func tree(_ e: AXUIElement, _ d: Int = 0) {
    let role = get(e, "AXRole") as? String ?? "", text = label(e)
    if role == "AXMenuBar" || d > 30 { return }
    if !text.isEmpty { print("    " + String(repeating: " ", count: min(d, 12)) + "\(role): \(text.prefix(260))") }
    for c in (get(e, "AXChildren") as? [AXUIElement]) ?? [] { tree(c, d + 1) }
}
for app in apps {
    let root = AXUIElementCreateApplication(app.processIdentifier)
    if a[1] == "extras" {  // 点菜单栏图标
        guard let bar = get(root, "AXExtrasMenuBar"), let item = (get(bar as! AXUIElement, "AXChildren") as? [AXUIElement])?.first else { print("没有菜单栏图标"); continue }
        print("菜单栏图标：\(label(item)) → \(AXUIElementPerformAction(item, kAXPressAction as CFString).rawValue)"); continue
    }
    if a[1] == "close" {  // 点窗口左上角的红色按钮
        guard let w = (get(root, "AXWindows") as? [AXUIElement])?.first, let b = get(w, "AXCloseButton") else { print("没有窗口"); continue }
        print("关窗口 → \(AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString).rawValue)"); continue
    }
    if a[1] == "clickextras" {  // 用鼠标点菜单栏图标
        guard let bar = get(root, "AXExtrasMenuBar"), let item = (get(bar as! AXUIElement, "AXChildren") as? [AXUIElement])?.first,
              let p = get(item, "AXPosition"), let z = get(item, "AXSize") else { print("没有菜单栏图标"); continue }
        var at = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &at); AXValueGetValue(z as! AXValue, .cgSize, &size)
        let c = CGPoint(x: at.x + size.width / 2, y: at.y + size.height / 2)
        for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(80000) }
        print("鼠标点了菜单栏图标 \(Int(c.x)),\(Int(c.y))"); continue
    }
    if a[1] == "click" {  // 像真人一样用鼠标点
        for exact in [true, false] where walk(root, 0, { e, _ in // 先找名字完全一样的
            guard exact ? label(e) == a[3] : label(e).contains(a[3]), get(e, "AXRole") as? String != "AXApplication", let p = get(e, "AXPosition"), let z = get(e, "AXSize") else { return false }
            var at = CGPoint.zero, size = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &at); AXValueGetValue(z as! AXValue, .cgSize, &size)
            let c = CGPoint(x: at.x + size.width / 2, y: at.y + size.height / 2)
            for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(60000) }
            print("鼠标点了 \(label(e)) \(Int(c.x)),\(Int(c.y))"); return true
        }) { break }
        continue
    }
    if a[1] == "count" { print(((get(root, "AXWindows") as? [AXUIElement]) ?? []).count); continue }
    if a[1] == "frame" {  // 第一个窗口的位置和大小
        guard let w = (get(root, "AXWindows") as? [AXUIElement])?.first, let p = get(w, "AXPosition"), let z = get(w, "AXSize") else { continue }
        var at = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &at); AXValueGetValue(z as! AXValue, .cgSize, &size)
        print("\(Int(at.x)),\(Int(at.y)),\(Int(size.width)),\(Int(size.height))"); continue
    }
    if a[1] == "row" {  // 按下和某个字在同一行的开关
        func isSwitch(_ e: AXUIElement) -> Bool {
            let role = get(e, "AXRole") as? String ?? "", sub = get(e, "AXSubrole") as? String ?? ""
            return ["AXCheckBox", "AXSwitch", "AXToggle", "AXPopUpButton"].contains(role) || ["AXSwitch", "AXToggle"].contains(sub)
        }
        func middle(_ e: AXUIElement) -> CGFloat {
            var at = CGPoint.zero, size = CGSize.zero
            if let p = get(e, "AXPosition") { AXValueGetValue(p as! AXValue, .cgPoint, &at) }
            if let z = get(e, "AXSize") { AXValueGetValue(z as! AXValue, .cgSize, &size) }
            return at.y + size.height / 2
        }
        func outline(_ e: AXUIElement, _ d: Int) {
            print("      " + String(repeating: " ", count: d) + "\(get(e, "AXRole") as? String ?? "?")/\(get(e, "AXSubrole") as? String ?? "") \(label(e).prefix(40))")
            if d < 6 { for c in (get(e, "AXChildren") as? [AXUIElement]) ?? [] { outline(c, d + 1) } }
        }
        _ = walk(root) { e, _ in
            guard get(e, "AXRole") as? String == "AXStaticText", label(e) == a[3] else { return false }
            var up = e
            for level in 0 ..< 6 {
                guard let p = get(up, "AXParent") else { break }
                up = p as! AXUIElement
                var found: [AXUIElement] = []
                _ = walk(up, 0, { c, _ in if isSwitch(c) { found.append(c) }; return false })
                if let c = found.min(by: { abs(middle($0) - middle(e)) < abs(middle($1) - middle(e)) }) {
                    print("\(a[3])：现在是 \(get(c, "AXValue").map { "\($0)" } ?? "?")，按下 → \(AXUIElementPerformAction(c, kAXPressAction as CFString).rawValue)"); return true
                }
                if level == 2 { print("    这一行的结构："); outline(up, 0) }
            }
            return true
        }
        continue
    }
    if a[1] == "tree" {
        tree(root)
    } else {
        let roles = ["AXButton", "AXPopUpButton", "AXMenuItem", "AXCheckBox", "AXSwitch", "AXMenuButton"]
        func press(_ matches: (String) -> Bool) -> Bool {
            walk(root) { e, _ in
                guard roles.contains(get(e, "AXRole") as? String ?? ""), matches(label(e)) else { return false }
                print("按下：\(label(e)) → \(AXUIElementPerformAction(e, kAXPressAction as CFString).rawValue)"); return true
            }
        }
        // 先找完全一样的，免得把“不允许”当成“允许”。
        let hit = a[3...].contains { want in press { $0 == want } } || a[3...].contains { want in press { $0.contains(want) && !$0.hasPrefix("不") } }
        if hit { exit(0) }
    }
}
exit(a[1] == "tree" ? 0 : 1)
