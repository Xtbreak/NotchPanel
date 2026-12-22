// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchPanel",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "NotchPanelApp", targets: ["NotchPanelApp"]),
        .library(name: "NotchPanelCore", targets: ["NotchPanelCore"]),
        .library(name: "NotchPanelUI", targets: ["NotchPanelUI"]),
        .library(name: "NotchPanelBackend", targets: ["NotchPanelBackend"]),
    ],
    targets: [
        // 契约层：领域模型、服务协议与可交互 Mock。由 Antigravity 定义维护，后端只读。
        .target(
            name: "NotchPanelCore",
            dependencies: [],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
            ]
        ),
        // 前端层：仅依赖 NotchPanelCore，编译期禁止 import NotchPanelBackend。
        .target(
            name: "NotchPanelUI",
            dependencies: ["NotchPanelCore"],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
            ]
        ),
        // 后端层：仅依赖 NotchPanelCore，编译期禁止 import NotchPanelUI。
        .target(
            name: "NotchPanelBackend",
            dependencies: ["NotchPanelCore"],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        // 薄组装层：唯一允许同时依赖 UI 与 Backend 的入口。
        .executableTarget(
            name: "NotchPanelApp",
            dependencies: [
                "NotchPanelCore",
                "NotchPanelUI",
                "NotchPanelBackend",
            ]
        ),
        .testTarget(
            name: "NotchPanelCoreTests",
            dependencies: [
                "NotchPanelCore",
                "NotchPanelUI",
            ]
        ),
        .testTarget(
            name: "NotchPanelBackendTests",
            dependencies: [
                "NotchPanelCore",
                "NotchPanelBackend",
            ]
        ),
    ]
)
