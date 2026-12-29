import Foundation
import os

/// 记录最近发生的事，供“复制诊断信息”使用。只留在内存里，也不联网。
@MainActor
enum Log {
    private static let logger = Logger(subsystem: AppInfo.bundleID, category: "app")
    private static let limit = 200
    private(set) static var lines: [String] = []

    /// 自动测试用：设置了这个环境变量就同时写到文件。`-` 是标准输出，沙盒里写不了别处的文件。
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["ONLYMUSIC_LOG"] else { return nil }
        if path == "-" { return .standardOutput }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ message: String) {
        logger.info("\(message, privacy: .public)")
        let line = "\(clock.string(from: Date())) \(message)"
        lines.append(line)
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
        try? file?.write(contentsOf: Data((line + "\n").utf8))
    }

    /// 只在自动测试时记录的细节，不进诊断信息。
    static func trace(_ message: @autoclosure () -> String) {
        guard let file else { return }
        try? file.write(contentsOf: Data("\(clock.string(from: Date())) \(message())\n".utf8))
    }
}

/// 蓝牙设备的 UID 里有硬件地址，分享诊断信息前遮住。
func maskedUID(_ uid: String) -> String {
    uid.replacingOccurrences(
        of: "([0-9A-Fa-f]{2}[-:]){5}(?=[0-9A-Fa-f]{2})",
        with: "**-",
        options: .regularExpression
    )
}
