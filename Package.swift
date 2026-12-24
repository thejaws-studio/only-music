// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = []
var targets: [Target] = [
    .target(name: "SpeakerLogic"),
    .testTarget(name: "SpeakerLogicTests", dependencies: ["SpeakerLogic"]),
]

// 判断逻辑在任何系统上都能编译和测试；其余部分要用 macOS 的音频接口。
#if os(macOS)
products = [
    .executable(name: "OnlyMusic", targets: ["OnlyMusic"]),
    .executable(name: "audio-check", targets: ["audio-check"]),
]
targets += [
    .target(name: "CAudioSplitAtomics"),
    .target(
        name: "AudioSplitEngine",
        dependencies: ["CAudioSplitAtomics"],
        exclude: ["LICENSE", "README.md"]
    ),
    .testTarget(name: "AudioSplitEngineTests", dependencies: ["AudioSplitEngine"]),
    .executableTarget(
        name: "OnlyMusic",
        dependencies: ["AudioSplitEngine", "SpeakerLogic"],
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    // 自动测试用：放测试音、听每台设备里有什么声音。
    .executableTarget(
        name: "audio-check",
        dependencies: ["AudioSplitEngine"],
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
]
#endif

let package = Package(
    name: "OnlyMusic",
    platforms: [.macOS("14.4")],
    products: products,
    targets: targets
)
